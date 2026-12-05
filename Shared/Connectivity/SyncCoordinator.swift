import Foundation
import Combine

/// Applies `SyncEnvelope`s received from the other device and produces the
/// snapshots that get sent.
///
/// Conflict rules:
/// * Configuration: providers/models/assistants are merged by id, and the row
///   with the newer `updatedAt` wins. Rows that only exist locally survive —
///   deleting from one device is not propagated implicitly.
/// * Preferences are a single value, so only a snapshot at least as new as the
///   last one applied may replace them.
/// * Chat: messages are immutable once written; conflicts are resolved by id
///   so duplicated transmissions never create duplicates.
@MainActor
public final class SyncCoordinator: NSObject, WatchLinkDelegate, ObservableObject {
    @Published public private(set) var dataVersion: Int = 0
    @Published public private(set) var lastSyncAt: Date?
    @Published public private(set) var pendingSync: Bool = false
    @Published public private(set) var lastConfigurationConfirmedAt: Date?
    @Published public private(set) var lastConfigurationError: String?

    private let link: any WatchLinking
    private let chatStore: any ChatStore
    private let configurationStore: any ConfigurationStore
    private let secrets: any SecretStore
    private let preferences: PreferencesStore
    private let persistentStorageAvailable: Bool
    private let logger = AppLogger(category: "Sync")

    private var configurationPushRequested = false
    private var lastHistorySyncAt: Date = .distantPast
    /// Last time the counterpart was asked for a full resync.
    private var lastResyncRequestAt: Date = .distantPast
    /// Highest configuration snapshot version whose preferences were adopted.
    private var appliedPhonePreferencesAt: Date = .distantPast

    /// Incoming envelopes are applied strictly in arrival order. One `Task`
    /// per envelope used to race: two chunks of the same history could be
    /// written out of order, and a duplicate delivery could insert twice.
    private struct InboxItem {
        let envelope: SyncEnvelope
        let completion: (@MainActor (String?) -> Void)?
    }

    private var inbox: [InboxItem] = []
    private var isDraining = false
    /// Envelope ids already applied, so a retried `transferUserInfo` or a
    /// re-delivered application context is not applied twice.
    private var appliedEnvelopeIDs: Set<UUID> = []
    private var appliedEnvelopeOrder: [UUID] = []
    private static let appliedHistoryLimit = 128

    public init(
        link: any WatchLinking,
        chatStore: any ChatStore,
        configurationStore: any ConfigurationStore,
        secrets: any SecretStore,
        preferences: PreferencesStore,
        persistentStorageAvailable: Bool = true
    ) {
        self.link = link
        self.chatStore = chatStore
        self.configurationStore = configurationStore
        self.secrets = secrets
        self.preferences = preferences
        self.persistentStorageAvailable = persistentStorageAvailable
        super.init()
        link.delegate = self
        // When the concrete link supports it, apply through the async hook so
        // the ack is only sent after the data has been written.
        if let watchLink = link as? WatchLink {
            watchLink.envelopeHandler = { [weak self] envelope in
                guard let self else { return "同步器已释放" }
                return await self.applyAndReport(envelope)
            }
        }
    }

    public func activate() { link.activate() }

    private var origin: SyncOrigin {
        #if os(watchOS)
        return .watch
        #else
        return .phone
        #endif
    }

    /// Sends a configuration snapshot and follows it with live Keychain sync.
    public func pushConfiguration() {
        guard persistentStorageAvailable else {
            lastConfigurationError = "本地持久化存储不可用。重新打开 App 后再同步。"
            return
        }
        configurationPushRequested = true
        guard !pendingSync else { return }
        pendingSync = true
        Task {
            defer { pendingSync = false }
            // A save or a reconnection can happen while an earlier snapshot is awaiting a reply.
            while configurationPushRequested {
                configurationPushRequested = false
                dataVersion += 1
                lastConfigurationError = nil
                do {
                    try await sendConfiguration(version: dataVersion)
                } catch {
                    lastConfigurationError = error.localizedDescription
                }
            }
        }
    }

    private func sendConfiguration(version: Int) async throws {
        let providers = try await configurationStore.fetchProviders().map(Self.sanitized)
        let snapshot = ConfigurationSnapshot(
            providers: providers,
            models: try await configurationStore.fetchModels(),
            assistants: try await configurationStore.fetchAssistants(),
            preferences: preferences.preferences,
            voice: preferences.preferences.voiceSettings,
            version: version,
            preferencesUpdatedAt: preferences.lastModifiedAt
        )
        let configuration = makeEnvelope(.configuration, version: version, payload: SyncPayload(configuration: snapshot))
        guard link.state.isReachable else {
            link.send(configuration)
            lastConfigurationError = "对端暂时不可达。配置等待投递，API Key 会在可达后重试。"
            return
        }

        do {
            try await requireAcknowledgement(of: configuration)
        } catch {
            link.send(configuration)
            throw error
        }

        var firstKeyError: Error?
        for provider in providers where !provider.isArchived && provider.hasAPIKey != false {
            do {
                guard let current = try await configurationStore.fetchProviders().first(where: { $0.id == provider.id }),
                      current.updatedAt == provider.updatedAt else {
                    throw PeerSyncError.rejected("服务在同步期间发生变更，请重新同步。")
                }
                guard let key = try secrets.get(provider.apiKeyReference), !key.isEmpty else {
                    if origin == .phone && current.hasAPIKey == true {
                        throw PeerSyncError.rejected("iPhone 上缺少「\(provider.name)」的 API Key，请在服务设置中重新保存。")
                    }
                    continue
                }
                let payload = APIKeyPayload(
                    providerID: provider.id,
                    reference: provider.apiKeyReference,
                    apiKey: key,
                    providerUpdatedAt: provider.updatedAt
                )
                try await requireAcknowledgement(of: makeEnvelope(
                    .apiKeys, version: version, payload: SyncPayload(apiKeys: [payload])
                ))
            } catch {
                firstKeyError = firstKeyError ?? error
                if !link.state.isReachable { break }
            }
        }
        if let firstKeyError { throw firstKeyError }
        lastConfigurationConfirmedAt = Date()
    }

    private func makeEnvelope(_ kind: SyncKind, version: Int, payload: SyncPayload) -> SyncEnvelope {
        SyncEnvelope(
            kind: kind,
            deviceID: link.deviceID,
            metadata: SyncMetadata(
                dataVersion: version,
                origin: origin,
                isFullSnapshot: kind == .configuration,
                excludesSecrets: kind != .apiKeys
            ),
            payload: payload
        )
    }

    private func requireAcknowledgement(of envelope: SyncEnvelope) async throws {
        let response = try await link.sendInteractive(envelope)
        guard let ack = response.payload.ack, ack.acknowledgedID == envelope.id else {
            throw APIError.invalidResponse
        }
        if let error = ack.error { throw PeerSyncError.rejected(error) }
    }

    private enum PeerSyncError: LocalizedError {
        case rejected(String)

        var errorDescription: String? {
            switch self {
            case .rejected(let message): return message
            }
        }
    }

    /// Queue a finalized turn through WatchConnectivity's background transport.
    public func pushChatChanges(sessionID: UUID, since date: Date) {
        guard persistentStorageAvailable, preferences.preferences.syncChatHistory else { return }
        Task {
            do {
                guard let session = try await chatStore.fetchSession(id: sessionID) else { return }
                let changes = try await chatStore.changes(since: date)
                let messages = changes.messages.filter { $0.sessionID == sessionID && !$0.isStreaming }
                guard !messages.isEmpty else { return }
                link.send(makeEnvelope(
                    .incremental, version: dataVersion,
                    payload: SyncPayload(sessions: [session], messages: messages)
                ))
            } catch {
                logger.error("Could not queue changes for the completed conversation turn")
            }
        }
    }

    public func pushUpdatedSession(_ session: ChatSession) {
        guard persistentStorageAvailable, preferences.preferences.syncChatHistory else { return }
        link.send(makeEnvelope(
            .incremental, version: dataVersion, payload: SyncPayload(sessions: [session])
        ))
    }

    public func pushDeletedSession(id: UUID) {
        guard persistentStorageAvailable, preferences.preferences.syncChatHistory else { return }
        link.send(makeEnvelope(
            .incremental, version: dataVersion, payload: SyncPayload(deletedSessionIDs: [id])
        ))
    }

    /// Sends the full chat history, chunked into envelopes below the size limit.
    public func pushChatHistory() {
        guard persistentStorageAvailable, preferences.preferences.syncChatHistory else { return }
        let version = dataVersion
        Task {
            let sessions = (try? await chatStore.fetchSessions()) ?? []
            let messages = ((try? await chatStore.fetchAllMessages()) ?? []).filter { !$0.isStreaming }
            let deleted = Array((try? await chatStore.fetchDeletedSessionIDs()) ?? [])

            // Chunk by encoded size, not by a fixed count: a handful of long
            // messages can exceed the WatchConnectivity payload limit.
            let maxChunkBytes = 100_000
            var index = 0
            var isFirst = true
            while index < messages.count {
                var slice: [ChatMessage] = []
                var sliceBytes = 0
                while index < messages.count {
                    let candidate = messages[index]
                    let candidateBytes = (try? AppJSON.encoder.encode(candidate).count) ?? 0
                    if !slice.isEmpty && sliceBytes + candidateBytes > maxChunkBytes { break }
                    slice.append(candidate)
                    sliceBytes += candidateBytes
                    index += 1
                }
                let envelope = SyncEnvelope(
                    kind: .chatHistory,
                    deviceID: link.deviceID,
                    metadata: SyncMetadata(
                        dataVersion: version,
                        origin: origin,
                        isFullSnapshot: isFirst,
                        excludesSecrets: true
                    ),
                    payload: SyncPayload(
                        sessions: isFirst ? sessions : nil,
                        messages: slice,
                        deletedSessionIDs: isFirst ? deleted : nil
                    )
                )
                link.send(envelope)
                isFirst = false
            }
            if messages.isEmpty {
                link.send(SyncEnvelope(
                    kind: .chatHistory,
                    deviceID: link.deviceID,
                    metadata: SyncMetadata(
                        dataVersion: version,
                        origin: origin,
                        isFullSnapshot: true,
                        excludesSecrets: true
                    ),
                    payload: SyncPayload(sessions: sessions, messages: [], deletedSessionIDs: deleted)
                ))
            }
        }
    }

    /// Asks the counterpart for a full snapshot. Called when the watch comes
    /// back to the foreground; throttled because scene activation is chatty.
    public func requestResync(force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastResyncRequestAt) > 15 else { return }
        lastResyncRequestAt = now
        let envelope = SyncEnvelope(
            kind: .resyncRequest,
            deviceID: link.deviceID,
            metadata: SyncMetadata(
                dataVersion: dataVersion,
                origin: origin,
                isFullSnapshot: false,
                excludesSecrets: true
            ),
            payload: .empty()
        )
        Task {
            do {
                _ = try await link.sendInteractive(envelope)
            } catch {
                // Queue the request without replacing the latest configuration context.
                link.send(envelope)
            }
        }
    }

    // MARK: - WatchLinkDelegate

    public func watchLink(_ link: any WatchLinking, didChangeState state: WatchLinkState) {
        // When the counterpart becomes reachable, re-send configuration and
        // API keys (keys only travel the live channel) and catch up on chat.
        guard state.isReachable else { return }
        pushConfiguration()
        let now = Date()
        guard now.timeIntervalSince(lastHistorySyncAt) > 5 else { return }
        lastHistorySyncAt = now
        pushChatHistory()
    }

    public func watchLink(_ link: any WatchLinking, didReceive envelope: SyncEnvelope) {
        enqueue(InboxItem(envelope: envelope, completion: nil))
    }

    /// Applies an envelope and reports the failure message, if any. Used by the
    /// `WatchLink` hook that builds the ack.
    private func applyAndReport(_ envelope: SyncEnvelope) async -> String? {
        await withCheckedContinuation { continuation in
            enqueue(InboxItem(envelope: envelope) { message in
                continuation.resume(returning: message)
            })
        }
    }

    private func enqueue(_ item: InboxItem) {
        inbox.append(item)
        guard !isDraining else { return }
        isDraining = true
        Task { [weak self] in
            await self?.drainInbox()
        }
    }

    private func drainInbox() async {
        while !inbox.isEmpty {
            let item = inbox.removeFirst()
            let failure = await apply(item.envelope)
            item.completion?(failure)
        }
        isDraining = false
    }

    private func apply(_ envelope: SyncEnvelope) async -> String? {
        // Our own broadcasts are echoed back by WatchConnectivity; applying
        // them would duplicate history and bump versions on both sides.
        guard envelope.deviceID != link.deviceID else { return nil }
        guard persistentStorageAvailable else { return "接收端的本地持久化存储不可用。" }
        guard !appliedEnvelopeIDs.contains(envelope.id) else { return nil }
        let failure: String?
        switch envelope.kind {
        case .configuration:
            failure = await applyConfiguration(envelope)
        case .chatHistory, .incremental:
            failure = await applyChat(envelope)
        case .apiKeys:
            failure = await applyKeys(envelope)
        case .resyncRequest:
            pushConfiguration()
            pushChatHistory()
            failure = nil
        case .ack:
            failure = envelope.payload.ack?.error
        }

        if failure == nil {
            markApplied(envelope.id)
            if envelope.kind == .configuration || envelope.kind == .apiKeys {
                lastSyncAt = Date()
            }
        }
        return failure
    }

    private func markApplied(_ id: UUID) {
        appliedEnvelopeIDs.insert(id)
        appliedEnvelopeOrder.append(id)
        if appliedEnvelopeOrder.count > Self.appliedHistoryLimit {
            let overflow = appliedEnvelopeOrder.count - Self.appliedHistoryLimit
            for stale in appliedEnvelopeOrder.prefix(overflow) {
                appliedEnvelopeIDs.remove(stale)
            }
            appliedEnvelopeOrder.removeFirst(overflow)
        }
    }

    private func applyConfiguration(_ envelope: SyncEnvelope) async -> String? {
        guard let snapshot = envelope.payload.configuration else { return "配置快照为空" }
        let existing = (try? await configurationStore.fetchProviders()) ?? []
        let existingAssistants = (try? await configurationStore.fetchAssistants()) ?? []
        var failure: String?

        // Merge field by field. Never replace the whole store from a remote
        // snapshot: a device that has not seen a locally-created provider yet
        // must not delete it. Real deletions need explicit tombstones.
        for provider in snapshot.providers {
            let winner: APIProvider
            if let local = existing.first(where: { $0.id == provider.id }) {
                winner = provider.updatedAt > local.updatedAt ? provider : local
            } else {
                winner = provider
            }
            do {
                if let local = existing.first(where: { $0.id == winner.id }),
                   winner.hasAPIKey == false || !ServiceConfiguration.sameOrigin(local.baseURL, winner.baseURL) {
                    try secrets.remove(local.apiKeyReference)
                }
                try await configurationStore.saveProvider(Self.sanitized(winner))
            } catch {
                failure = failure ?? error.localizedDescription
            }
        }
        do {
            let models = try await configurationStore.fetchModels()
            let localByID = Dictionary(models.map { ($0.id, $0) }, uniquingKeysWith: { current, _ in current })
            let accepted = snapshot.models.filter { model in
                guard let local = localByID[model.id] else { return true }
                if let incoming = model.modifiedAt {
                    if let current = local.modifiedAt {
                        return incoming > current
                    }
                    return true
                }
                return local.modifiedAt == nil && envelope.metadata.origin == .phone
            }
            try await configurationStore.saveModels(accepted)
        } catch {
            failure = failure ?? error.localizedDescription
        }
        for assistant in snapshot.assistants {
            let winner: AssistantProfile
            if let local = existingAssistants.first(where: { $0.id == assistant.id }) {
                winner = assistant.updatedAt > local.updatedAt ? assistant : local
            } else {
                winner = assistant
            }
            do {
                try await configurationStore.saveAssistant(winner)
            } catch {
                failure = failure ?? error.localizedDescription
            }
        }

        if failure == nil, origin == .watch, envelope.metadata.origin == .phone,
           let updatedAt = snapshot.preferencesUpdatedAt, updatedAt > appliedPhonePreferencesAt {
            appliedPhonePreferencesAt = updatedAt
            preferences.mergeFromPhone(snapshot.preferences, modifiedAt: updatedAt)
        }

        return failure
    }

    /// Drops credentials that a user may have pasted into custom headers; the
    /// configuration snapshot is declared secret-free.
    private static func sanitized(_ provider: APIProvider) -> APIProvider {
        var copy = provider
        copy.customHeaders = SecretRedactor.safeMetadataHeaders(copy.customHeaders)
        if var url = URLComponents(url: copy.baseURL, resolvingAgainstBaseURL: false) {
            url.user = nil
            url.password = nil
            url.query = nil
            url.fragment = nil
            if let cleaned = url.url { copy.baseURL = cleaned }
        }
        return copy
    }

    private func applyChat(_ envelope: SyncEnvelope) async -> String? {
        guard preferences.preferences.syncChatHistory else { return nil }
        var failure: String?

        // Explicit tombstones first, so a later chunk in the same envelope
        // cannot resurrect a session the peer just deleted.
        if let deleted = envelope.payload.deletedSessionIDs, !deleted.isEmpty {
            for id in deleted {
                do {
                    try await chatStore.deleteSession(id: id)
                } catch {
                    failure = failure ?? error.localizedDescription
                }
            }
        }

        guard let deletedIDs = try? await chatStore.fetchDeletedSessionIDs() else { return "无法读取对话删除记录。" }
        var knownSessionIDs = Set(((try? await chatStore.fetchSessions()) ?? []).map(\.id))

        if let sessions = envelope.payload.sessions {
            for session in sessions where !deletedIDs.contains(session.id) {
                if knownSessionIDs.contains(session.id) {
                    guard let local = try? await chatStore.fetchSession(id: session.id) else { continue }
                    let incomingWins = session.revision > local.revision
                        || (session.revision == local.revision && session.updatedAt > local.updatedAt)
                    if !incomingWins { continue }
                    var winner = session
                    winner.messageCount = local.messageCount
                    do {
                        try await chatStore.updateSession(winner)
                    } catch {
                        failure = failure ?? error.localizedDescription
                    }
                } else {
                    do {
                        var newSession = session
                        newSession.messageCount = 0
                        try await chatStore.createSession(newSession)
                        knownSessionIDs.insert(session.id)
                    } catch {
                        failure = failure ?? error.localizedDescription
                    }
                }
            }
        }

        if let messages = envelope.payload.messages, !messages.isEmpty {
            // Upsert by id — streaming updates only travel once completed, so a
            // remote message with identical id replaces the local copy. Track
            // ids written in *this* batch too: a slice that repeats a message
            // would otherwise insert it twice.
            var existingIDs = Set(((try? await chatStore.fetchAllMessages()) ?? []).map(\.id))
            for message in messages where !message.isStreaming && !deletedIDs.contains(message.sessionID) {
                if existingIDs.contains(message.id) {
                    do {
                        try await chatStore.updateMessage(message)
                    } catch {
                        failure = failure ?? error.localizedDescription
                    }
                    continue
                }
                // A chunk can arrive before the chunk that carries its session
                // (or the session was pruned locally). Insert a stub so the
                // message is not orphaned and invisible forever.
                if !knownSessionIDs.contains(message.sessionID),
                   (try? await chatStore.fetchSession(id: message.sessionID)) == nil {
                    let stub = ChatSession(
                        id: message.sessionID,
                        title: "已同步对话",
                        modelID: message.modelID,
                        createdAt: message.createdAt,
                        updatedAt: message.createdAt,
                        // Any real session (revision >= 0) must win over the
                        // stub when its own chunk arrives later.
                        revision: -1
                    )
                    if (try? await chatStore.createSession(stub)) != nil {
                        knownSessionIDs.insert(message.sessionID)
                    }
                }
                do {
                    try await chatStore.appendMessage(message)
                    existingIDs.insert(message.id)
                } catch {
                    failure = failure ?? error.localizedDescription
                }
            }
        }
        return failure
    }

    private func applyKeys(_ envelope: SyncEnvelope) async -> String? {
        guard let keys = envelope.payload.apiKeys, !keys.isEmpty else { return "密钥数据为空。" }
        guard let providers = try? await configurationStore.fetchProviders() else {
            return "无法读取接收端的服务配置。"
        }
        var failure: String?
        for payload in keys {
            // Only the canonical provider-key namespace is writable; never let
            // a peer choose an arbitrary Keychain account name.
            guard payload.reference == SecretStoreKeys.apiKeyReference(for: payload.providerID) else {
                failure = failure ?? "密钥引用与服务不匹配。"
                logger.error("rejected API key payload with foreign reference")
                continue
            }
            guard let provider = providers.first(where: { $0.id == payload.providerID }),
                  provider.apiKeyReference == payload.reference,
                  provider.hasAPIKey != false,
                  let version = payload.providerUpdatedAt,
                  abs(provider.updatedAt.timeIntervalSince(version)) < 0.001,
                  !payload.apiKey.isEmpty else {
                failure = failure ?? "接收端服务版本已变更，请同步配置后重试 API Key。"
                continue
            }
            do {
                try secrets.set(payload.apiKey, for: payload.reference)
            } catch {
                failure = failure ?? error.localizedDescription
            }
        }
        return failure
    }
}
