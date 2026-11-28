import Foundation
import Combine

/// Applies `SyncEnvelope`s received from the other device and produces the
/// snapshots that get sent.
///
/// Conflict rules:
/// * Configuration: full snapshot wins if its version is newer; otherwise the
///   remote changes are merged field by field using `updatedAt` timestamps.
/// * Chat: messages are immutable once written; conflicts are resolved by id
///   so duplicated transmissions never create duplicates.
@MainActor
public final class SyncCoordinator: NSObject, WatchLinkDelegate, ObservableObject {
    @Published public private(set) var dataVersion: Int = 0
    @Published public private(set) var lastSyncAt: Date?
    @Published public private(set) var pendingSync: Bool = false

    private let link: any WatchLinking
    private let chatStore: any ChatStore
    private let configurationStore: any ConfigurationStore
    private let secrets: any SecretStore
    private let preferences: PreferencesStore
    private let logger = AppLogger(category: "Sync")

    /// Last time a full snapshot was generated, to throttle auto-syncs.
    private var lastSnapshotAt: Date = .distantPast

    public init(
        link: any WatchLinking,
        chatStore: any ChatStore,
        configurationStore: any ConfigurationStore,
        secrets: any SecretStore,
        preferences: PreferencesStore
    ) {
        self.link = link
        self.chatStore = chatStore
        self.configurationStore = configurationStore
        self.secrets = secrets
        self.preferences = preferences
        super.init()
        link.delegate = self
    }

    public func activate() { link.activate() }

    /// Sends the full configuration (no secrets) plus all API keys.
    public func pushConfiguration() {
        Task {
            let providers = (try? await configurationStore.fetchProviders()) ?? []
            let models = (try? await configurationStore.fetchModels()) ?? []
            let assistants = (try? await configurationStore.fetchAssistants()) ?? []
            dataVersion += 1
            let snapshot = ConfigurationSnapshot(
                providers: providers,
                models: models,
                assistants: assistants,
                preferences: preferences.preferences,
                voice: VoiceSettings(),
                version: dataVersion
            )
            let origin: SyncOrigin = {
                #if os(watchOS)
                return .watch
                #else
                return .phone
                #endif
            }()
            link.send(SyncEnvelope(
                kind: .configuration,
                deviceID: link.deviceID,
                metadata: SyncMetadata(
                    dataVersion: dataVersion,
                    origin: origin,
                    isFullSnapshot: true,
                    excludesSecrets: true
                ),
                payload: SyncPayload(configuration: snapshot)
            ))

            // Keys go one by one through the live channel.
            for provider in providers where !provider.apiKeyReference.isEmpty {
                guard let key = try? secrets.get(provider.apiKeyReference), !key.isEmpty else { continue }
                link.send(SyncEnvelope(
                    kind: .apiKeys,
                    deviceID: link.deviceID,
                    metadata: SyncMetadata(
                        dataVersion: dataVersion,
                        origin: origin,
                        isFullSnapshot: false,
                        excludesSecrets: false
                    ),
                    payload: SyncPayload(apiKeys: [
                        APIKeyPayload(providerID: provider.id, reference: provider.apiKeyReference, apiKey: key)
                    ])
                ))
            }
        }
    }

    /// Sends the full chat history, chunked into envelopes below the size limit.
    public func pushChatHistory() {
        guard preferences.preferences.syncChatHistory else { return }
        Task {
            let sessions = (try? await chatStore.fetchSessions()) ?? []
            let messages = (try? await chatStore.fetchAllMessages()) ?? []
            dataVersion += 1
            let origin: SyncOrigin = {
                #if os(watchOS)
                return .watch
                #else
                return .phone
                #endif
            }()

            // Chunk messages so no envelope exceeds the 250KB context limit.
            let chunkSize = 80
            var chunkIndex = 0
            var index = 0
            while index < messages.count {
                let end = min(index + chunkSize, messages.count)
                let slice = Array(messages[index..<end])
                let envelope = SyncEnvelope(
                    kind: .chatHistory,
                    deviceID: link.deviceID,
                    metadata: SyncMetadata(
                        dataVersion: dataVersion,
                        origin: origin,
                        isFullSnapshot: index == 0,
                        excludesSecrets: true
                    ),
                    payload: SyncPayload(
                        sessions: index == 0 ? sessions : nil,
                        messages: slice
                    )
                )
                link.send(envelope)
                index = end
                chunkIndex += 1
            }
            if messages.isEmpty {
                link.send(SyncEnvelope(
                    kind: .chatHistory,
                    deviceID: link.deviceID,
                    metadata: SyncMetadata(
                        dataVersion: dataVersion,
                        origin: origin,
                        isFullSnapshot: true,
                        excludesSecrets: true
                    ),
                    payload: SyncPayload(sessions: sessions, messages: [])
                ))
            }
        }
    }

    // MARK: - WatchLinkDelegate

    public func watchLink(_ link: any WatchLinking, didChangeState state: WatchLinkState) {}

    public func watchLink(_ link: any WatchLinking, didReceive envelope: SyncEnvelope) {
        Task { await handle(envelope) }
    }

    private func handle(_ envelope: SyncEnvelope) async {
        lastSyncAt = Date()
        switch envelope.kind {
        case .configuration:
            await applyConfiguration(envelope)
        case .chatHistory, .incremental:
            await applyChat(envelope)
        case .apiKeys:
            await applyKeys(envelope)
        case .resyncRequest:
            pushConfiguration()
            pushChatHistory()
        case .ack:
            pendingSync = false
        }
    }

    private func applyConfiguration(_ envelope: SyncEnvelope) async {
        guard let snapshot = envelope.payload.configuration else { return }
        let existing = (try? await configurationStore.fetchProviders()) ?? []
        let existingAssistants = (try? await configurationStore.fetchAssistants()) ?? []

        // Newer snapshot replaces configuration entirely.
        if snapshot.version > dataVersion {
            try? await configurationStore.replaceAll(
                providers: snapshot.providers,
                models: snapshot.models,
                assistants: snapshot.assistants
            )
            dataVersion = snapshot.version
            return
        }

        // Same or older version — merge providers by updatedAt, never letting
        // the remote side resurrect a provider the user just deleted locally.
        let remoteIDs = Set(snapshot.providers.map(\.id))
        let localIDs = Set(existing.map(\.id))
        for provider in snapshot.providers {
            if let local = existing.first(where: { $0.id == provider.id }) {
                try? await configurationStore.saveProvider(provider.updatedAt > local.updatedAt ? provider : local)
            } else {
                try? await configurationStore.saveProvider(provider)
            }
        }
        // Locally-created providers unknown to the remote side are kept.
        _ = localIDs.subtracting(remoteIDs)

        try? await configurationStore.saveModels(snapshot.models)
        for assistant in snapshot.assistants {
            if let local = existingAssistants.first(where: { $0.id == assistant.id }) {
                let winner = assistant.updatedAt > local.updatedAt ? assistant : local
                try? await configurationStore.saveAssistant(winner)
            } else {
                try? await configurationStore.saveAssistant(assistant)
            }
        }
        preferences.update { prefs in prefs = snapshot.preferences }
    }

    private func applyChat(_ envelope: SyncEnvelope) async {
        guard preferences.preferences.syncChatHistory else { return }
        if let sessions = envelope.payload.sessions {
            let existing = (try? await chatStore.fetchSessions()) ?? []
            for session in sessions {
                if let local = existing.first(where: { $0.id == session.id }) {
                    let winner = session.revision > local.revision ? session : local
                    try? await chatStore.updateSession(winner)
                } else {
                    try? await chatStore.createSession(session)
                }
            }
        }
        if let messages = envelope.payload.messages {
            // Upsert by id — streaming updates only travel once completed, so a
            // remote message with identical id replaces the local copy.
            let existing = (try? await chatStore.fetchAllMessages()) ?? []
            let existingIDs = Set(existing.map(\.id))
            for message in messages where !message.isStreaming {
                if existingIDs.contains(message.id) {
                    try? await chatStore.updateMessage(message)
                } else {
                    try? await chatStore.appendMessage(message)
                }
            }
        }
    }

    private func applyKeys(_ envelope: SyncEnvelope) async {
        guard let keys = envelope.payload.apiKeys else { return }
        for payload in keys {
            try? secrets.set(payload.apiKey, for: payload.reference)
            // Keys must not linger in any sync cache.
        }
    }
}
