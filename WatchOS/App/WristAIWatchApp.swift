import SwiftUI
import Combine
import Network

/// Watch app root. Owns a lightweight dependency container — the watch keeps
/// its own SwiftData store, Keychain and direct API client.
@main
struct WristAIWatchApp: App {
    @StateObject private var container = WatchContainer.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environmentObject(container)
                .environmentObject(container.preferencesStore)
                .environmentObject(container.syncCoordinator)
                .onChange(of: scenePhase, initial: true) { _, phase in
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

    @Published public private(set) var hasNetwork = true
    private let pathMonitor = NWPathMonitor()

    public let persistenceWarning: String?
    public let secrets: any SecretStore
    public let chatStore: any ChatStore
    public let configurationStore: any ConfigurationStore
    public let client: any AIChatProviding
    public let chatService: ChatService
    public let preferencesStore: PreferencesStore
    public let watchLink: any WatchLinking
    public let syncCoordinator: SyncCoordinator
    public let speechCoordinator: SpeechCoordinator

    private init() {
        let secrets = KeychainStore()
        let stores = DataStore.openLocalStores()
        let chatStore = stores.chat
        let configurationStore = stores.configuration
        self.persistenceWarning = stores.persistenceWarning
        let client = OpenAIClient()
        let preferencesStore = PreferencesStore()
        let watchLink = WatchLink(deviceID: DeviceID.current)
        let syncCoordinator = SyncCoordinator(
            link: watchLink,
            chatStore: chatStore,
            configurationStore: configurationStore,
            secrets: secrets,
            preferences: preferencesStore,
            persistentStorageAvailable: stores.persistenceWarning == nil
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
        pathMonitor.pathUpdateHandler = { @Sendable [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor in self?.hasNetwork = connected }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.skywalkeriron.wristai.path-monitor"))
        syncCoordinator.activate()
    }

    /// Called when the app returns to the foreground. The coordinator throttles
    /// the request, so repeated activations do not spam the phone.
    public func requestResync() {
        syncCoordinator.requestResync()
    }
}
