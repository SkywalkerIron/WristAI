import SwiftUI
import Combine
import SwiftData

/// Watch app root. Owns a lightweight dependency container — the watch keeps
/// its own SwiftData store and Keychain, and only falls back to the iPhone
/// relay when explicitly configured.
@main
struct WristAIWatchApp: App {
    @StateObject private var container = WatchContainer.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environmentObject(container)
                .environmentObject(container.preferencesStore)
                .onChange(of: scenePhase) { _, phase in
                    // Coming back to the foreground is the only reliable moment
                    // to ask the phone for changes missed while suspended.
                    if phase == .active {
                        container.requestResync()
                    }
                }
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
        let container: ModelContainer
        do {
            container = try DataStore.makeContainer()
        } catch {
            AppLogger(category: "Watch").error("persistent store failed: \(error); using in-memory")
            // A watch with no usable store is still better than a crash: fall
            // back to memory so dictation and sync keep working for this run.
            do {
                container = try DataStore.makeContainer(inMemory: true)
            } catch {
                fatalError("SwiftData in-memory store unavailable: \(error)")
            }
        }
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

    /// Called when the app returns to the foreground. The coordinator throttles
    /// the request, so repeated activations do not spam the phone.
    public func requestResync() {
        syncCoordinator.requestResync()
    }
}

/// Optional iPhone relay client. Only used when the user has chosen the
/// `relayPreferred` networking mode and the counterpart is reachable.
public final class WatchRelayClient: AIChatProviding, @unchecked Sendable {
    private let deviceID: String

    @MainActor
    public init(link: any WatchLinking) {
        self.deviceID = link.deviceID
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
                    deviceID: deviceID,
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
