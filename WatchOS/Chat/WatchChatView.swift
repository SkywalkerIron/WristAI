import SwiftUI
import Combine
import WatchKit

struct WatchChatView: View {
    @EnvironmentObject private var container: WatchContainer
    @EnvironmentObject private var preferences: PreferencesStore
    @StateObject private var viewModel = WatchChatViewModel()
    @State private var activeSheet: InputSheet?
    @State private var pendingText: String?
    @State private var didLoad = false
    @State private var isPlaying = false
    @State private var speechPaused = false

    let session: ChatSession
    var initialPrompt: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: AppSpacing.m) {
                    Button {
                        activeSheet = .models
                    } label: {
                        Label(viewModel.model?.displayName ?? "选模型", systemImage: "cpu")
                            .font(.caption)
                            .lineLimit(2)
                    }
                    .disabled(viewModel.isGenerating || viewModel.isLoading)
                    if viewModel.isLoading {
                        ProgressView("载入对话")
                    } else if viewModel.messages.isEmpty {
                        Text("说出或输入你的问题。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(viewModel.messages) { message in
                        messageRow(message)
                    }
                    if viewModel.isGenerating {
                        ProgressView(viewModel.isStopping ? "正在停止" : "正在生成")
                            .font(.caption)
                    }
                    if let error = viewModel.error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    Color.clear.frame(height: 1).id("latest")
                }
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        proxy.scrollTo("latest", anchor: .bottom)
                    } label: {
                        Image(systemName: "arrow.down")
                            .accessibilityLabel("跳到最新")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { actions }
        .navigationTitle(viewModel.title.isEmpty ? session.title : viewModel.title)
        .sheet(item: $activeSheet, onDismiss: submitPendingText) { sheet in
            switch sheet {
            case .text(let draft):
                WatchPromptEditor(
                    title: "文字输入", draft: draft, requiresConfirmation: preferences.preferences.confirmBeforeSend
                ) { pendingText = $0 }
            case .confirmation(let draft):
                WatchPromptEditor(title: "确认听写", draft: draft) { pendingText = $0 }
            case .models:
                NavigationStack {
                    WatchModelPickerView(selectedID: viewModel.model?.id) { viewModel.model = $0 }
                }
            }
        }
        .task {
            guard !didLoad else { return }
            await viewModel.load(container: container, session: session)
            guard !Task.isCancelled else { return }
            didLoad = true
            if let initialPrompt { viewModel.send(initialPrompt) }
        }
        .task {
            for await playing in container.speechCoordinator.queue.playbackStates() {
                isPlaying = playing
                if !playing { speechPaused = false }
            }
        }
        .onDisappear {
            viewModel.stop()
        }
    }

    private var actions: some View {
        HStack {
            if viewModel.isGenerating {
                Button {
                    viewModel.stop()
                } label: {
                    Image(systemName: "stop.fill")
                        .accessibilityLabel("停止生成")
                }
                .disabled(viewModel.isStopping)
            } else {
                WatchDictationLink(prompt: "继续提问", onResult: acceptDictation) {
                    Image(systemName: "mic.fill").accessibilityLabel("继续语音提问")
                }
                .tint(.accentColor)
                .disabled(viewModel.isLoading)
                Button {
                    activeSheet = .text(viewModel.failedDraft ?? "")
                } label: {
                    Image(systemName: "keyboard").accessibilityLabel("输入文字")
                }
                .disabled(viewModel.isLoading)
                if viewModel.canRegenerate && !isPlaying {
                    Button {
                        viewModel.retry()
                    } label: {
                        Image(systemName: "arrow.clockwise").accessibilityLabel("重试或重新生成")
                    }
                }
            }
            if isPlaying {
                Button {
                    speechPaused.toggle()
                    if speechPaused {
                        container.speechCoordinator.pause()
                    } else {
                        container.speechCoordinator.resume()
                    }
                } label: {
                    Image(systemName: speechPaused ? "play.fill" : "pause.fill")
                        .accessibilityLabel(speechPaused ? "继续朗读" : "暂停朗读")
                }
                Button {
                    viewModel.stopSpeaking()
                } label: {
                    Image(systemName: "speaker.slash.fill").accessibilityLabel("停止朗读")
                }
            }
        }
        .buttonStyle(.bordered)
        .padding(.vertical, 3)
        .background(.regularMaterial)
    }

    private func messageRow(_ message: ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(message.role == .user ? "我" : "AI")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            if let reasoning = message.reasoningContent, !reasoning.isEmpty {
                ReasoningView(text: reasoning)
            }
            if !message.content.isEmpty {
                SimpleMarkdownView(message.content, compact: true)
            }
            if let error = message.errorText {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
            if preferences.preferences.voiceEnabled, message.role == .assistant,
               !message.isStreaming, !message.content.isEmpty, message.content != ChatPlaceholder.stopped {
                Button {
                    viewModel.speak(message.content)
                } label: {
                    Label("朗读", systemImage: "speaker.wave.2")
                }
                .font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppSpacing.s)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: AppRadius.medium))
    }

    private func acceptDictation(_ destination: DictationRouter.Destination) {
        viewModel.stopSpeaking()
        WatchPromptInput.play(.success, preferences: preferences.preferences)
        switch destination {
        case .edit(let text): activeSheet = .confirmation(text)
        case .send(let text): viewModel.send(text)
        }
    }

    private func submitPendingText() {
        guard let text = pendingText else { return }
        pendingText = nil
        viewModel.send(text)
    }

    private enum InputSheet: Identifiable {
        case text(String), confirmation(String), models

        var id: String {
            switch self {
            case .text: return "text"
            case .confirmation: return "confirmation"
            case .models: return "models"
            }
        }
    }

    private struct ReasoningView: View {
        @State private var expanded = false
        let text: String

        var body: some View {
            Button(expanded ? "收起思考过程" : "查看思考过程") { expanded.toggle() }
                .font(.caption)
            if expanded { Text(text).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

@MainActor
final class WatchChatViewModel: ObservableObject {
    @Published var model: AIModel?
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var isGenerating = false
    @Published private(set) var isStopping = false
    @Published private(set) var isLoading = true
    @Published private(set) var error: String?
    @Published private(set) var failedDraft: String?
    @Published private(set) var title = ""

    private var container: WatchContainer?
    private var session: ChatSession?
    private var generation: ChatTurn?
    private var streamingID: UUID?
    private var automaticSpeech = false

    var canRegenerate: Bool {
        !isLoading && (failedDraft != nil || messages.contains { $0.role == .user })
    }

    func load(container: WatchContainer, session: ChatSession) async {
        self.container = container
        self.session = session
        defer { isLoading = false }
        do {
            messages = try await container.chatStore.fetchMessages(sessionID: session.id)
            let settings = container.preferencesStore.preferences
            let services = ServiceConfiguration(store: container.configurationStore, secrets: container.secrets)
            let models = try await services.availableModels()
            model = models.first(where: { $0.id == session.modelID })
                ?? models.first(where: { $0.id == settings.defaultModelID })
                ?? models.first(where: \.isFavorite) ?? models.first
        } catch {
            self.error = error.localizedDescription
        }
    }

    func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { generate(input: text) }
    }

    func retry() { generate(input: failedDraft) }

    func stop() {
        guard isGenerating else { return }
        isStopping = true
        generation?.stop()
        stopSpeaking()
    }

    func speak(_ text: String) {
        guard let container else { return }
        container.speechCoordinator.speak(text, settings: container.preferencesStore.preferences.voiceSettings)
    }

    func stopSpeaking() {
        automaticSpeech = false
        container?.speechCoordinator.stop()
    }

    private func generate(input: String?) {
        guard !isGenerating, let container, let session else { return }
        failedDraft = input
        guard let model else {
            error = "请选择可用模型。"
            return
        }
        isGenerating = true
        isStopping = false
        error = nil
        let settings = container.preferencesStore.preferences
        let startedAt = Date()
        automaticSpeech = settings.voiceEnabled && settings.voiceSettings.autoSpeak
        Task {
            defer {
                generation = nil
                streamingID = nil
                isGenerating = false
                isStopping = false
                container.syncCoordinator.pushChatChanges(sessionID: session.id, since: startedAt)
            }
            do {
                container.speechCoordinator.queue.clear()
                let assistants = try await container.configurationStore.fetchAssistants()
                let assistant = assistants.first { $0.id == (session.assistantID ?? settings.defaultAssistantID) }
                    ?? assistants.first(where: \.isDefault) ?? .builtInDefault
                guard !isStopping else { return }
                let history = try await container.chatStore.fetchMessages(sessionID: session.id)
                if input == nil, let last = history.last, last.role == .assistant, last.errorText != nil {
                    try await container.chatStore.deleteMessage(id: last.id)
                    messages.removeAll { $0.id == last.id }
                }
                guard !isStopping else { return }
                let request = TurnRequest(
                    session: session, history: history, input: input, model: model,
                    assistant: assistant, preferences: settings
                )
                let turn = container.chatService.beginTurn(request)
                generation = turn
                var reply = ""
                var chunker = container.speechCoordinator.streamChunker(settings: settings.voiceSettings)
                for try await event in turn.events {
                    switch event {
                    case .userAppended(let message):
                        messages.append(message)
                        failedDraft = nil
                    case .assistantCreated(let message):
                        messages.append(message)
                        streamingID = message.id
                    case .reasoningDelta(let delta):
                        if let index = streamingIndex {
                            messages[index].reasoningContent = (messages[index].reasoningContent ?? "") + delta
                        }
                    case .contentDelta(let delta):
                        reply += delta
                        if let index = streamingIndex { messages[index].content += delta }
                        if automaticSpeech, let chunk = chunker.feed(fullText: reply) {
                            container.speechCoordinator.enqueue(chunk, settings: settings.voiceSettings)
                        }
                    case .completed(let message):
                        replace(message)
                        if !isStopping {
                            if automaticSpeech, let chunk = chunker.feed(fullText: message.content, isFinal: true) {
                                container.speechCoordinator.enqueue(chunk, settings: settings.voiceSettings)
                            }
                            WatchPromptInput.play(.success, preferences: settings)
                        }
                    case .failed(let message, let failure):
                        replace(message)
                        error = failure.errorDescription
                        if failure == .missingAPIKey { container.syncCoordinator.requestResync() }
                        stopSpeaking()
                        WatchPromptInput.play(.failure, preferences: settings)
                    }
                }
                if let updated = try await container.chatStore.fetchSession(id: session.id) {
                    self.session = updated
                    title = updated.title
                }
            } catch {
                if !isStopping && APIError.from(error) != .cancelled {
                    self.error = error.localizedDescription
                    if (error as? APIError) == .missingAPIKey { container.syncCoordinator.requestResync() }
                    WatchPromptInput.play(.failure, preferences: settings)
                }
            }
        }
    }

    private var streamingIndex: Int? {
        messages.lastIndex { $0.id == streamingID }
    }

    private func replace(_ message: ChatMessage) {
        if let index = messages.lastIndex(where: { $0.id == message.id }) {
            messages[index] = message
        }
    }
}
