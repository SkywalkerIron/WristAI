import SwiftUI
import Combine

/// Watch management screen: link state, sync status, and settings.
public struct WatchManagerView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var sync: SyncCoordinator
    @EnvironmentObject private var preferences: PreferencesStore
    @State private var models: [AIModel] = []
    @StateObject private var viewModel = WatchManagerViewModel()

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                Section("连接状态") {
                    HStack {
                        Label("激活", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(viewModel.linkState == .notSupported ? Color.secondary : Color.green)
                        Spacer()
                        Text(viewModel.stateText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Label("可达", systemImage: "antenna.radiowave.left.and.right")
                        Spacer()
                        Text(viewModel.reachabilityText)
                            .font(.caption)
                            .foregroundStyle(viewModel.isReachable ? Color.green : Color.secondary)
                    }
                    HStack {
                        Label("已安装", systemImage: "applewatch")
                        Spacer()
                        Text(viewModel.installedText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let error = viewModel.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                Section("同步") {
                    HStack {
                        Label("上次确认", systemImage: "arrow.clockwise")
                        Spacer()
                        if let date = sync.lastConfigurationConfirmedAt {
                            Text(date, style: .relative)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("从未")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Picker("手表默认模型", selection: Binding(
                        get: { preferences.preferences.watchDefaultModelID },
                        set: { value in preferences.update { $0.watchDefaultModelID = value } }
                    )) {
                        Text("由手表选择").tag(nil as ModelIdentifier?)
                        ForEach(models) { model in
                            Text(model.displayName).tag(Optional(model.id))
                        }
                    }
                    LabeledContent("配置版本", value: String(sync.dataVersion))
                    if let error = sync.lastConfigurationError {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    if sync.pendingSync {
                        ProgressView("等待手表确认")
                    }
                    Button("立即同步配置") {
                        viewModel.syncConfiguration()
                    }
                    .disabled(sync.pendingSync)
                    Toggle("同步聊天记录", isOn: $viewModel.syncChatHistory)
                        .onChange(of: viewModel.syncChatHistory) { _, newValue in
                            container.preferencesStore.update { prefs in prefs.syncChatHistory = newValue }
                        }
                }

                Section("手表网络") {
                    Label("手表直连", systemImage: "network")
                    Text("手表用本地配置连接 API。若侧载后手表未安装，仍可在 iPhone 上完成配置和聊天。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("手表")
            .task {
                let services = ServiceConfiguration(store: container.configurationStore, secrets: container.secrets)
                do {
                    models = try await services.availableModels()
                } catch {
                    viewModel.lastError = error.localizedDescription
                }
            }
            .onAppear {
                viewModel.configure(with: container)
                viewModel.refresh()
            }
        }
    }
}

@MainActor
public final class WatchManagerViewModel: ObservableObject {
    @Published var linkState: WatchLinkState = .inactive
    @Published var lastError: String?
    @Published var syncChatHistory = true

    private var container: AppContainer?
    private var cancellables = Set<AnyCancellable>()

    public func configure(with container: AppContainer) {
        // `onAppear` fires every time the tab is shown; without clearing, each
        // visit would add another set of subscriptions.
        cancellables.removeAll()
        self.container = container
        syncChatHistory = container.preferencesStore.preferences.syncChatHistory

        guard let link = container.watchLink as? WatchLink else {
            linkState = container.watchLink.state
            return
        }
        linkState = link.state
        lastError = link.lastError
        link.$state
            .sink { [weak self] state in
                Task { @MainActor in self?.linkState = state }
            }
            .store(in: &cancellables)
        link.$lastError
            .sink { [weak self] error in
                Task { @MainActor in self?.lastError = error }
            }
            .store(in: &cancellables)

    }

    public func refresh() {
        // Trigger a state publish.
        container?.watchLink.activate()
    }

    public func syncConfiguration() {
        container?.syncCoordinator.pushConfiguration()
    }

    public var stateText: String {
        switch linkState {
        case .notSupported: return "不支持"
        case .inactive: return "未激活"
        case .activated: return "已激活"
        }
    }

    public var reachabilityText: String {
        switch linkState {
        case .activated(let reachable, _): return reachable ? "可达" : "不可达"
        default: return "—"
        }
    }

    public var isReachable: Bool {
        linkState.isReachable
    }

    public var installedText: String {
        switch linkState {
        case .activated(_, let installed): return installed ? "已安装" : "未安装"
        default: return "—"
        }
    }
}
