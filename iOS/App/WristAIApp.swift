import SwiftUI
import Combine

/// Root iOS app. `AppContainer` owns every long-lived dependency so all view
/// models share the same stores, network client and connectivity session.
@main
struct WristAIApp: App {
    @StateObject private var container = AppContainer.shared

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(container)
                .environmentObject(container.preferencesStore)
                .environmentObject(container.syncCoordinator)
                .task { await container.pruneExpiredHistory() }
        }
    }
}

/// Dependency injection hub. Built once per process, injected into every
/// SwiftUI scene as an environment object.
@MainActor
public final class AppContainer: ObservableObject {
    public static let shared = AppContainer()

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
    public let logger = AppLogger(category: "App")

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
        syncCoordinator.activate()
    }

    func pruneExpiredHistory() async {
        guard let days = preferencesStore.preferences.historyRetentionDays,
              let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return }
        do {
            for session in try await chatStore.fetchSessions() where session.updatedAt < cutoff {
                try await chatStore.deleteSession(id: session.id)
                syncCoordinator.pushDeletedSession(id: session.id)
            }
        } catch {
            logger.error("Could not apply the chat retention setting")
        }
    }

    /// Override point for previews and tests.
    public init(
        secrets: any SecretStore,
        chatStore: any ChatStore,
        configurationStore: any ConfigurationStore,
        client: any AIChatProviding,
        preferencesStore: PreferencesStore,
        watchLink: any WatchLinking,
        syncCoordinator: SyncCoordinator,
        speechCoordinator: SpeechCoordinator
    ) {
        self.persistenceWarning = nil
        self.secrets = secrets
        self.chatStore = chatStore
        self.configurationStore = configurationStore
        self.client = client
        self.preferencesStore = preferencesStore
        self.watchLink = watchLink
        self.syncCoordinator = syncCoordinator
        self.speechCoordinator = speechCoordinator
        self.chatService = ChatService(
            chatStore: chatStore,
            configurationStore: configurationStore,
            secrets: secrets,
            client: client
        )
    }
}

/// Bottom tab root: 对话 / 模型 / 手表 / 设置.
struct RootTabView: View {
    /// `AppContainer` only exposes immutable dependencies, so observing it never
    /// re-runs `App.body`. Observing the preferences store directly is what makes
    /// the appearance setting take effect immediately.
    @EnvironmentObject private var preferencesStore: PreferencesStore
    @EnvironmentObject private var container: AppContainer

    var body: some View {
        TabView {
            ConversationListView()
                .tabItem { Label("对话", systemImage: "bubble.left.and.bubble.right.fill") }
            ModelListView()
                .tabItem { Label("模型", systemImage: "cpu") }
            WatchManagerView()
                .tabItem { Label("手表", systemImage: "applewatch") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let warning = container.persistenceWarning {
                Label(warning, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(.regularMaterial)
            }
        }
        .preferredColorScheme(preferencesStore.preferences.appearance.preferredColorScheme)
    }
}

private extension AppearanceMode {
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
