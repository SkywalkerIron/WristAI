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
                .preferredColorScheme(colorScheme)
        }
    }

    private var colorScheme: ColorScheme? {
        switch container.preferencesStore.preferences.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Dependency injection hub. Built once per process, injected into every
/// SwiftUI scene as an environment object.
@MainActor
public final class AppContainer: ObservableObject {
    public static let shared = AppContainer()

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
        syncCoordinator.activate()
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

/// Stable device identifier used to stamp sync envelopes.
public enum DeviceID {
    public static var current: String {
        #if os(iOS)
        return UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        #else
        return UUID().uuidString
        #endif
    }
}

#if os(iOS)
import UIKit
#endif

/// Bottom tab root: 对话 / 模型 / 手表 / 设置.
struct RootTabView: View {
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
    }
}
