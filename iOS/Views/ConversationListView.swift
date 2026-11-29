import SwiftUI
import Combine

/// Conversation list (chat list) home screen.
public struct ConversationListView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = ConversationListViewModel()
    @State private var showingSetup = false
    @State private var configuredModel: AIModel?

    public init() {}

    public var body: some View {
        NavigationStack(path: $viewModel.path) {
            Group {
                if viewModel.isLoading && viewModel.sessions.isEmpty {
                    LoadingStateView()
                } else if !viewModel.canStartConversation && viewModel.sessions.isEmpty {
                    EmptyStateView(
                        title: "添加 API 服务",
                        subtitle: "填写服务地址和 API Key，测试连接并选择模型，然后发送第一条消息。",
                        icon: "server.rack",
                        actionTitle: "添加 API 服务",
                        action: { showingSetup = true }
                    )
                } else if viewModel.sessions.isEmpty {
                    EmptyStateView(
                        title: "还没有对话",
                        subtitle: "点击右上角新建对话，开始与 AI 聊天。",
                        icon: "bubble.left",
                        actionTitle: "新建对话",
                        action: { viewModel.createSession() }
                    )
                } else if viewModel.filteredSessions.isEmpty {
                    ContentUnavailableView(
                        "没有匹配的对话",
                        systemImage: "magnifyingglass",
                        description: Text("换个关键词试试。")
                    )
                } else {
                    listContent
                }
            }
            .navigationTitle("对话")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if viewModel.canStartConversation {
                            viewModel.createSession()
                        } else {
                            showingSetup = true
                        }
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(viewModel.isCreating)
                }
            }
            .searchable(text: $viewModel.searchText, prompt: "搜索对话")
            .navigationDestination(for: ChatSession.self) { session in
                ChatView(session: session)
            }
        }
        .sheet(isPresented: $showingSetup, onDismiss: finishSetup) {
            NavigationStack {
                ProviderEditView(onReady: { configuredModel = $0 })
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showingSetup = false }
                        }
                    }
            }
        }
        .onAppear {
            viewModel.configure(with: container)
            viewModel.refresh()
        }
        .onChange(of: viewModel.path) { _, newPath in
            // The chat screen may have renamed the session (auto title), so
            // reload whenever the stack returns to the list.
            if newPath.isEmpty {
                viewModel.refresh()
            }
        }
        .onReceive(container.syncCoordinator.$lastSyncAt.dropFirst()) { _ in
            viewModel.refresh()
        }
        .alert("错误", isPresented: $viewModel.showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "未知错误")
        }
    }

    private func finishSetup() {
        viewModel.refresh()
        guard let model = configuredModel else { return }
        configuredModel = nil
        viewModel.createSession(model: model)
    }

    private var listContent: some View {
        List {
            ForEach(viewModel.filteredSessions) { session in
                NavigationLink(value: session) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.title.isEmpty ? "新对话" : session.title)
                                .font(.headline)
                                .lineLimit(1)
                            if !session.lastMessagePreview.isEmpty {
                                Text(session.lastMessagePreview)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(session.updatedAt, style: .relative)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if session.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
                .swipeActions {
                    Button("删除", role: .destructive) {
                        viewModel.deleteSession(session)
                    }
                    Button("置顶") {
                        viewModel.togglePin(session)
                    }
                    .tint(.orange)
                }
            }
        }
        .refreshable { viewModel.refresh() }
    }
}

@MainActor
public final class ConversationListViewModel: ObservableObject {
    @Published var sessions: [ChatSession] = []
    @Published var searchText = ""
    @Published var isLoading = true
    @Published var canStartConversation = false
    @Published var isCreating = false
    /// Drives the `NavigationStack`; appending a freshly created session pushes
    /// its chat screen immediately.
    @Published var path: [ChatSession] = []
    @Published var showError = false
    @Published var errorMessage: String?

    private var container: AppContainer?

    public func configure(with container: AppContainer) {
        self.container = container
    }

    public var filteredSessions: [ChatSession] {
        guard !searchText.isEmpty else { return sessions }
        let needle = searchText.lowercased()
        return sessions.filter {
            $0.title.lowercased().contains(needle)
                || $0.lastMessagePreview.lowercased().contains(needle)
        }
    }

    public func refresh() {
        guard let container else { return }
        isLoading = true
        Task {
            do {
                self.sessions = try await container.chatStore.fetchSessions()
                let services = ServiceConfiguration(store: container.configurationStore, secrets: container.secrets)
                self.canStartConversation = !(try await services.availableModels()).isEmpty
            } catch {
                self.canStartConversation = false
                self.presentError(error.localizedDescription)
            }
            self.isLoading = false
        }
    }

    public func createSession(model: AIModel? = nil) {
        guard let container, !isCreating else { return }
        isCreating = true
        Task {
            do {
                let assistants = try await container.configurationStore.fetchAssistants()
                let assistant = assistants.first(where: { $0.isDefault }) ?? .builtInDefault
                let services = ServiceConfiguration(store: container.configurationStore, secrets: container.secrets)
                let models = try await services.availableModels()
                let defaultID = container.preferencesStore.preferences.defaultModelID
                guard let chosen = model ?? models.first(where: { $0.id == defaultID }) ?? models.first else {
                    throw APIError.notConfigured
                }
                let session = ChatSession(
                    modelID: chosen.id,
                    assistantID: assistant.id
                )
                try await container.chatStore.createSession(session)
                self.isCreating = false
                self.refresh()
                self.path.append(session)
            } catch {
                self.isCreating = false
                self.presentError("新建对话失败：\(APIError.from(error).errorDescription)")
            }
        }
    }

    public func deleteSession(_ session: ChatSession) {
        guard let container else { return }
        Task {
            do {
                try await container.chatStore.deleteSession(id: session.id)
                container.syncCoordinator.pushDeletedSession(id: session.id)
                self.sessions.removeAll { $0.id == session.id }
            } catch {
                self.presentError("删除对话失败：\(APIError.from(error).errorDescription)")
            }
            self.refresh()
        }
    }

    public func togglePin(_ session: ChatSession) {
        guard let container else { return }
        var copy = session
        copy.isPinned.toggle()
        let updated = copy
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index] = updated
        }
        Task {
            do {
                try await container.chatStore.updateSession(updated)
                self.sessions = MessageOrdering.sorted(self.sessions)
            } catch {
                self.presentError("置顶失败：\(APIError.from(error).errorDescription)")
                self.refresh()
            }
        }
    }

    private func presentError(_ message: String) {
        errorMessage = message
        showError = true
    }
}
