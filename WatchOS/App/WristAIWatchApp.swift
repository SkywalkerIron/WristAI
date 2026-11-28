import SwiftUI
import Combine

/// Watch app root. Owns a lightweight dependency container — the watch keeps
/// its own SwiftData store and Keychain, and only falls back to the iPhone
/// relay when explicitly configured.
@main
struct WristAIWatchApp: App {
    @StateObject private var container = WatchContainer.shared

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environmentObject(container)
                .environmentObject(container.preferencesStore)
        }
    }
}

@MainActor
public final class WatchContainer: ObservableObject {
    public static let shared = WatchContainer()

    public let secrets: any SecretStore
    public let chatStore: any ChatStore
    public let configurationStore: any ConfigurationStore
    public let client: any AIChatProviding
    public let chatService: ChatService
    public let preferencesStore: PreferencesStore
    public let watchLink: any WatchLinking
    public let syncCoordinator: SyncCoordinator
    public let speechCoordinator: SpeechCoordinator
    public let relayClient: WatchRelayClient

    private init() {
        let secrets = KeychainStore()
        let container = try! DataStore.makeContainer()
        let chatStore = SwiftDataChatStore(container: container)
        let configurationStore = SwiftDataConfigurationStore(container: container)
        let client = OpenAIClient()
        let preferencesStore = PreferencesStore()
        let watchLink = WatchLink(deviceID: DeviceID.current)
        let syncCoordinator = SyncCoordinator(
            link: watchLink,
            chatStore: chatStore,
            configurationStore: configurationStore,
            secrets: secrets,
            preferences: preferencesStore
        )
        self.secrets = secrets
        self.chatStore = chatStore
        self.configurationStore = configurationStore
        self.client = client
        self.preferencesStore = preferencesStore
        self.watchLink = watchLink
        self.syncCoordinator = syncCoordinator
        self.chatService = ChatService(
            chatStore: chatStore,
            configurationStore: configurationStore,
            secrets: secrets,
            client: client
        )
        self.speechCoordinator = SpeechCoordinator(synthesizer: AVSpeechSynthesizerAdapter())
        self.relayClient = WatchRelayClient(link: watchLink)
        syncCoordinator.activate()
    }
}

/// Optional iPhone relay client. Only used when the user has chosen the
/// `relayPreferred` networking mode and the counterpart is reachable.
public final class WatchRelayClient: AIChatProviding {
    private let link: any WatchLinking

    public init(link: any WatchLinking) {
        self.link = link
    }

    public func fetchModels(provider: APIProvider, apiKey: String) async throws -> [AIModel] {
        throw APIError.relayUnavailable
    }

    public func stream(request: ChatRequest) -> AsyncThrowingStream<StreamingEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                // Package the chat request into a sync envelope. The phone will
                // stream back chunks through repeated `sendMessage` calls.
                let payload = SyncPayload()
                let envelope = SyncEnvelope(
                    kind: .resyncRequest,
                    deviceID: link.deviceID,
                    metadata: SyncMetadata(
                        dataVersion: 0,
                        origin: .watch,
                        isFullSnapshot: false,
                        excludesSecrets: true
                    ),
                    payload: payload
                )
                // For now the relay is not implemented end-to-end; it falls back
                // to the direct client.
                continuation.finish(throwing: APIError.relayUnavailable)
            }
        }
    }

    public func complete(request: ChatRequest) async throws -> ChatCompletionResult {
        throw APIError.relayUnavailable
    }

    public func test(provider: APIProvider, apiKey: String) async throws -> ConnectivityTestResult {
        throw APIError.relayUnavailable
    }
}
