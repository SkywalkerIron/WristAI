import SwiftUI
import Combine

/// Conversation list (chat list) home screen.
public struct ConversationListView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = ConversationListViewModel()
    @State private var showingSettings = false

    public init() {}

    public var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading && viewModel.sessions.isEmpty {
                    LoadingStateView()
                } else if viewModel.sessions.isEmpty {
                    EmptyStateView(
                        title: "还没有对话",
                        subtitle: "点击右上角新建对话，开始与 AI 聊天。",
                        icon: "bubble.left",
                        actionTitle: "新建对话",
                        action: { viewModel.createSession() }
                    )
                } else {
                    listContent
                }
            }
            .navigationTitle("对话")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        viewModel.createSession()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                }
            }
            .searchable(text: $viewModel.searchText, prompt: "搜索对话")
            .navigationDestination(for: ChatSession.self) { session in
                ChatView(session: session)
            }
        }
        .onAppear {
            viewModel.configure(with: container)
            viewModel.refresh()
        }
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
    @Published var isLoading = false

    private var container: AppContainer?

    public func configure(with container: AppContainer) {
        self.container = container
    }

    public var filteredSessions: [ChatSession] {
        guard !searchText.isEmpty else { return sessions }
        let lowercased = searchText.lowercased()
        return sessions.filter {
            $0.title.lowercased().contains(lowercased)
                || $0.lastMessagePreview.lowercased().contains(lowercased)
        }
    }

    public func refresh() {
        guard let container else { return }
        isLoading = true
        Task {
            let sessions = try await container.chatStore.fetchSessions()
            await MainActor.run {
                self.sessions = sessions
                self.isLoading = false
            }
        }
    }

    public func createSession() {
        guard let container else { return }
        Task {
            let defaultAssistant = try await container.configurationStore.fetchAssistants()
                .first(where: { $0.isDefault }) ?? AssistantProfile.builtInDefault
            let session = ChatSession(assistantID: defaultAssistant.id)
            try await container.chatStore.createSession(session)
            refresh()
        }
    }

    public func deleteSession(_ session: ChatSession) {
        guard let container else { return }
        Task {
            try await container.chatStore.deleteSession(id: session.id)
            refresh()
        }
    }

    public func togglePin(_ session: ChatSession) {
        guard let container else { return }
        var updated = session
        updated.isPinned.toggle()
        Task {
            try await container.chatStore.updateSession(updated)
            refresh()
        }
    }
}
