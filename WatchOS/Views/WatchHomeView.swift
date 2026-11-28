import SwiftUI
import Combine

/// Watch home screen: voice button front and center, model + assistant at top.
public struct WatchHomeView: View {
    @EnvironmentObject private var container: WatchContainer
    @StateObject private var viewModel = WatchHomeViewModel()
    @State private var showingModelPicker = false
    @State private var showingHistory = false
    @State private var showingDictation = false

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
                        viewModel.createSession()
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
            .sheet(isPresented: $showingModelPicker) {
                WatchModelPickerView()
            }
            .sheet(isPresented: $showingHistory) {
                WatchHistoryView()
            }
            .sheet(isPresented: $showingDictation) {
                WatchDictationView()
            }
            .onAppear {
                viewModel.configure(with: container)
                viewModel.refresh()
            }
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
            do {
                let models = try await container.configurationStore.fetchModels()
                let defaultID = container.preferencesStore.preferences.defaultModelID
                await MainActor.run {
                    self.currentModel = models.first(where: { $0.id == defaultID }) ?? models.first
                }
            } catch {
                await MainActor.run {
                    self.currentModel = nil
                }
            }
        }
    }

    public func createSession() {
        guard let container else { return }
        Task {
            let session = ChatSession()
            do {
                try await container.chatStore.createSession(session)
            } catch {
                // Ignore errors for now
            }
        }
    }
}

/// Dictation screen using the watch's built-in text input (dictation).
public struct WatchDictationView: View {
    @EnvironmentObject private var container: WatchContainer
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isProcessing = false

    public init() {}

    public var body: some View {
        VStack(spacing: AppSpacing.m) {
            Text("请说话…")
                .font(.headline)
            TextField("", text: $text)
                .disabled(isProcessing)
            Button("发送") {
                send()
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("取消") {
                dismiss()
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .padding()
        .onAppear {
            // This uses the watch's built-in text input controller, which
            // presents the system dictation UI when the user taps the field.
        }
    }

    private func send() {
        // Hand off to the chat screen.
        let session = ChatSession()
        Task {
            try await container.chatStore.createSession(session)
            await MainActor.run {
                dismiss()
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
                            Text(message.content)
                                .font(.caption)
                                .textSelection(.enabled)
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
        .sheet(isPresented: $showingDictation) {
            WatchDictationView()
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

    private func loadHistory() {
        guard let container, let session else { return }
        Task {
            let messages = try await container.chatStore.fetchMessages(sessionID: session.id)
            await MainActor.run { self.messages = messages }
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

    private func load() {
        Task {
            let models = try await container.configurationStore.fetchModels()
            let defaultID = container.preferencesStore.preferences.defaultModelID
            await MainActor.run {
                self.models = models
                self.currentModelID = defaultID
            }
        }
    }
}

/// History list for the watch.
public struct WatchHistoryView: View {
    @EnvironmentObject private var container: WatchContainer
    @Environment(\.dismiss) private var dismiss
    @State private var sessions: [ChatSession] = []

    public init() {}

    public var body: some View {
        List {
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
                    dismiss()
                }
            }
        }
        .onAppear {
            load()
        }
    }

    private func load() {
        Task {
            let sessions = try await container.chatStore.fetchSessions()
            await MainActor.run { self.sessions = sessions }
        }
    }
}
