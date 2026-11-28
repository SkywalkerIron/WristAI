import SwiftUI
import Combine

/// Watch home screen: voice button front and center, model + assistant at top.
public struct WatchHomeView: View {
    @EnvironmentObject private var container: WatchContainer
    @StateObject private var viewModel = WatchHomeViewModel()
    @State private var showingModelPicker = false
    @State private var showingHistory = false
    @State private var showingDictation = false
    @State private var activeSession: ChatSession?
    /// Filled by the dictation sheet and opened once it has dismissed, so the
    /// navigation push does not race the sheet animation.
    @State private var pendingSession: ChatSession?

    public init() {}

    public var body: some View {
        NavigationStack {
            VStack(spacing: AppSpacing.m) {
                // Current model chip
                Button {
                    showingModelPicker = true
                } label: {
                    Label(viewModel.currentModel?.displayName ?? "选择模型", systemImage: "cpu")
                        .font(.caption)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)

                // Voice input button — main visual element
                Button {
                    showingDictation = true
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.white)
                        .frame(width: 100, height: 100)
                        .background(AppColors.accent, in: Circle())
                        .shadow(radius: 8)
                }
                .buttonStyle(.plain)

                if viewModel.isGenerating {
                    ProgressView()
                        .progressViewStyle(.circular)
                }

                // Session shortcuts
                HStack(spacing: AppSpacing.s) {
                    Button {
                        createAndOpenSession()
                    } label: {
                        Label("新建", systemImage: "plus")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    Button {
                        showingHistory = true
                    } label: {
                        Label("历史", systemImage: "clock")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("WristAI")
            .navigationDestination(item: $activeSession) { session in
                WatchChatView(session: session)
            }
            .sheet(isPresented: $showingModelPicker) {
                // A sheet has no navigation container of its own; without this
                // the title and toolbar of the picker never render.
                NavigationStack { WatchModelPickerView() }
            }
            .sheet(isPresented: $showingHistory) {
                NavigationStack { WatchHistoryView() }
            }
            .sheet(isPresented: $showingDictation, onDismiss: { openPendingSession() }) {
                WatchDictationView(onComplete: { pendingSession = $0 })
            }
            .onOpenURL { handle($0) }
            .onAppear {
                viewModel.configure(with: container)
                viewModel.refresh()
            }
            .onReceive(container.syncCoordinator.$lastSyncAt) { _ in
                // A configuration sync may have changed the model list.
                viewModel.refresh()
            }
        }
    }

    @MainActor
    private func createAndOpenSession() {
        Task {
            if let session = await viewModel.createSession() {
                activeSession = session
            }
        }
    }

    @MainActor
    private func openPendingSession() {
        guard let session = pendingSession else { return }
        pendingSession = nil
        activeSession = session
    }

    /// `wristai://new-chat` and `wristai://dictation` are used by the
    /// complication, which cannot otherwise reach into the app.
    @MainActor
    private func handle(_ url: URL) {
        guard url.scheme == "wristai" else { return }
        switch url.host {
        case "new-chat":
            createAndOpenSession()
        case "dictation", "voice":
            showingDictation = true
        default:
            break
        }
    }
}

@MainActor
public final class WatchHomeViewModel: ObservableObject {
    @Published var currentModel: AIModel?
    @Published var isGenerating = false

    private var container: WatchContainer?

    public func configure(with container: WatchContainer) {
        self.container = container
    }

    public func refresh() {
        guard let container else { return }
        Task {
            let models = (try? await container.configurationStore.fetchModels()) ?? []
            let defaultID = container.preferencesStore.preferences.defaultModelID
            currentModel = models.first(where: { $0.id == defaultID }) ?? models.first
        }
    }

    /// Creates a session and returns it so the caller can navigate into it.
    /// Creating a row without navigating left the user on the home screen
    /// with no visible effect.
    @discardableResult
    public func createSession() async -> ChatSession? {
        guard let container else { return nil }
        let session = ChatSession()
        do {
            try await container.chatStore.createSession(session)
            return session
        } catch {
            return nil
        }
    }
}

/// Dictation screen using the watch's built-in text input (dictation).
public struct WatchDictationView: View {
    @EnvironmentObject private var container: WatchContainer
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isProcessing = false
    @State private var errorText: String?

    /// When opened from a chat, append to that conversation instead of
    /// silently creating a new one.
    public let session: ChatSession?
    /// Called with the conversation the prompt was written to, so the caller
    /// can show the reply instead of dropping the user back on the home screen.
    private let onComplete: ((ChatSession) -> Void)?

    public init(session: ChatSession? = nil, onComplete: ((ChatSession) -> Void)? = nil) {
        self.session = session
        self.onComplete = onComplete
    }

    public var body: some View {
        VStack(spacing: AppSpacing.m) {
            Text(isProcessing ? "正在生成…" : "请说话…")
                .font(.headline)
            TextField("", text: $text)
                .disabled(isProcessing)
            Button("发送") {
                send()
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(isProcessing || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("取消") {
                dismiss()
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(isProcessing)
            if let errorText {
                Text(errorText)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
        .padding()
    }

    @MainActor
    private func send() {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isProcessing else { return }
        isProcessing = true
        errorText = nil
        let existingSession = session
        let completion = onComplete
        Task {
            do {
                let models = try await container.configurationStore.fetchModels()
                let defaultID = container.preferencesStore.preferences.defaultModelID
                guard let model = models.first(where: { $0.id == defaultID }) ?? models.first else {
                    errorText = "请先在 iPhone 上同步一个模型"
                    isProcessing = false
                    return
                }
                let assistants = try await container.configurationStore.fetchAssistants()
                let assistant = assistants.first(where: { $0.isDefault }) ?? AssistantProfile.builtInDefault
                let target: ChatSession
                let history: [ChatMessage]
                if let existingSession {
                    target = existingSession
                    history = (try? await container.chatStore.fetchMessages(sessionID: existingSession.id)) ?? []
                } else {
                    target = ChatSession(modelID: model.id, assistantID: assistant.id)
                    try await container.chatStore.createSession(target)
                    history = []
                }
                let request = TurnRequest(
                    session: target,
                    history: history,
                    input: prompt,
                    model: model,
                    assistant: assistant,
                    preferences: container.preferencesStore.preferences
                )
                // Drain the stream; ChatService persists the final message.
                for try await _ in container.chatService.turn(request) {}
                completion?(target)
                dismiss()
            } catch {
                errorText = error.localizedDescription
                isProcessing = false
            }
        }
    }
}

/// Compact chat screen for the watch.
public struct WatchChatView: View {
    @EnvironmentObject private var container: WatchContainer
    @StateObject private var viewModel = WatchChatViewModel()
    @State private var showingDictation = false

    let session: ChatSession

    public init(session: ChatSession) {
        self.session = session
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: AppSpacing.s) {
                    ForEach(viewModel.messages) { message in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(message.role == .user ? "我" : "AI")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(message.displayContent)
                                .font(.caption)
                        }
                        .id(message.id)
                    }
                    if viewModel.isGenerating {
                        ProgressView()
                            .progressViewStyle(.circular)
                    }
                }
                .padding(AppSpacing.s)
            }
            .onChange(of: viewModel.messages.count) { _, _ in
                if let last = viewModel.messages.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
        .navigationTitle(session.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingDictation = true
                } label: {
                    Image(systemName: "mic")
                }
            }
        }
        .sheet(isPresented: $showingDictation, onDismiss: { viewModel.reload() }) {
            WatchDictationView(session: session)
        }
        .onAppear {
            viewModel.configure(with: container, session: session)
        }
    }
}

@MainActor
public final class WatchChatViewModel: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var isGenerating = false

    private var container: WatchContainer?
    private var session: ChatSession?

    public func configure(with container: WatchContainer, session: ChatSession) {
        self.container = container
        self.session = session
        loadHistory()
    }

    /// Re-reads the thread. The dictation sheet writes new messages while it is
    /// presented, and `onAppear` does not fire again when it dismisses.
    public func reload() {
        loadHistory()
    }

    private func loadHistory() {
        guard let container, let session else { return }
        Task {
            let messages = (try? await container.chatStore.fetchMessages(sessionID: session.id)) ?? []
            self.messages = messages
        }
    }
}

/// Model picker for the watch.
public struct WatchModelPickerView: View {
    @EnvironmentObject private var container: WatchContainer
    @Environment(\.dismiss) private var dismiss
    @State private var models: [AIModel] = []
    @State private var currentModelID: ModelIdentifier?

    public init() {}

    public var body: some View {
        List {
            Section("收藏") {
                ForEach(models.filter(\.isFavorite)) { model in
                    modelRow(model)
                }
            }
            Section("全部") {
                ForEach(models) { model in
                    modelRow(model)
                }
            }
        }
        .navigationTitle("模型")
        .onAppear {
            load()
        }
    }

    private func modelRow(_ model: AIModel) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(model.displayName)
                    .font(.caption)
                Text(model.modelID)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.id == currentModelID {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            container.preferencesStore.update { prefs in prefs.defaultModelID = model.id }
            currentModelID = model.id
            dismiss()
        }
    }

    @MainActor
    private func load() {
        Task {
            let models = (try? await container.configurationStore.fetchModels()) ?? []
            let defaultID = container.preferencesStore.preferences.defaultModelID
            self.models = models
            self.currentModelID = defaultID
        }
    }
}

/// History list for the watch.
public struct WatchHistoryView: View {
    @EnvironmentObject private var container: WatchContainer
    @State private var sessions: [ChatSession] = []
    @State private var created: ChatSession?
    @State private var isCreating = false

    public init() {}

    public var body: some View {
        List {
            if sessions.isEmpty {
                Text("还没有对话")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(sessions) { session in
                NavigationLink {
                    WatchChatView(session: session)
                } label: {
                    VStack(alignment: .leading) {
                        Text(session.title)
                            .font(.caption)
                            .lineLimit(1)
                        Text(session.lastMessagePreview)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .navigationTitle("历史")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("新建") {
                    createSession()
                }
                .disabled(isCreating)
            }
        }
        .navigationDestination(item: $created) { session in
            WatchChatView(session: session)
        }
        .onAppear {
            load()
        }
    }

    @MainActor
    private func createSession() {
        guard !isCreating else { return }
        isCreating = true
        Task {
            let session = ChatSession()
            do {
                try await container.chatStore.createSession(session)
                isCreating = false
                created = session
            } catch {
                isCreating = false
            }
        }
    }

    @MainActor
    private func load() {
        Task {
            let sessions = (try? await container.chatStore.fetchSessions()) ?? []
            self.sessions = sessions
        }
    }
}
