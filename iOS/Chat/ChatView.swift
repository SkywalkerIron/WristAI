import SwiftUI
import Combine
import UIKit

/// Full chat screen for one conversation.
public struct ChatView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = ChatViewModel()
    @State private var isPlaying = false
    @State private var speechPaused = false
    @FocusState private var composerFocused: Bool

    let session: ChatSession

    public init(session: ChatSession) {
        self.session = session
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            messageArea
            Divider()
            inputBar
        }
        .navigationTitle(viewModel.sessionTitle.isEmpty ? "新对话" : viewModel.sessionTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.configure(with: container, session: session)
        }
        .task {
            for await playing in await container.speechCoordinator.queue.playbackStates() {
                isPlaying = playing
                if !playing { speechPaused = false }
            }
        }
        .onDisappear {
            viewModel.stopGenerating()
        }
        .alert("错误", isPresented: $viewModel.showError) {
            if viewModel.canRetry {
                Button("重试") { viewModel.retry() }
            }
            Button("好", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "未知错误")
        }
    }

    private var header: some View {
        HStack(spacing: AppSpacing.s) {
            Menu {
                if viewModel.availableModels.isEmpty {
                    NavigationLink("配置 API 服务") { ProviderListView() }
                } else {
                    ForEach(viewModel.availableModels) { model in
                        Button {
                            viewModel.selectModel(model)
                        } label: {
                            if viewModel.isSelected(model) {
                                Label(model.displayName, systemImage: "checkmark")
                            } else {
                                Text(model.displayName)
                            }
                        }
                    }
                }
            } label: {
                Label(viewModel.model?.displayName ?? "选择模型", systemImage: "cpu")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(viewModel.isGenerating)
            Menu {
                ForEach(viewModel.assistants) { assistant in
                    Button {
                        viewModel.selectAssistant(assistant)
                    } label: {
                        if viewModel.assistant?.id == assistant.id {
                            Label(assistant.name, systemImage: "checkmark")
                        } else {
                            Text(assistant.name)
                        }
                    }
                }
            } label: {
                Label(viewModel.assistant?.name ?? "助手", systemImage: "sparkles")
                    .font(.caption)
            }
            .disabled(viewModel.isGenerating)
            Spacer()
            if isPlaying {
                Menu {
                    Button(speechPaused ? "继续朗读" : "暂停朗读") {
                        speechPaused.toggle()
                        if speechPaused {
                            container.speechCoordinator.pause()
                        } else {
                            container.speechCoordinator.resume()
                        }
                    }
                    Button("停止朗读") { viewModel.stopSpeak() }
                } label: {
                    Image(systemName: speechPaused ? "pause.circle.fill" : "speaker.wave.2.fill")
                        .accessibilityLabel("朗读控制")
                }
            }
            if viewModel.isGenerating {
                GeneratingIndicator()
            }
        }
        .padding(.horizontal, AppSpacing.m)
        .padding(.vertical, AppSpacing.s)
    }

    @ViewBuilder
    private var messageArea: some View {
        if viewModel.isLoading && viewModel.messages.isEmpty {
            LoadingStateView()
        } else if viewModel.messages.isEmpty {
            EmptyStateView(
                title: "开始新的对话",
                subtitle: "在下方输入消息并发送，AI 的回复会显示在这里。",
                icon: "bubble.left.and.bubble.right"
            )
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: AppSpacing.m) {
                        ForEach(viewModel.messages) { message in
                            MessageBubble(
                                message: message,
                                isStreaming: viewModel.streamingMessageID == message.id,
                                voiceEnabled: container.preferencesStore.preferences.voiceEnabled,
                                onCopy: { viewModel.copy(message) },
                                onSpeak: { viewModel.speak(message) },
                                onStopSpeak: { viewModel.stopSpeak() },
                                onRetry: retryAction(for: message)
                            )
                            .id(message.id)
                            .contextMenu {
                                Button("复制", systemImage: "doc.on.doc") { viewModel.copy(message) }
                                Button("删除消息", systemImage: "trash", role: .destructive) {
                                    viewModel.delete(message)
                                }
                            }
                        }
                        if viewModel.isGenerating {
                            HStack {
                                GeneratingIndicator()
                                Spacer()
                            }
                            .padding(.horizontal, AppSpacing.m)
                            .id("generating")
                        }
                    }
                    .padding(AppSpacing.m)
                }
                .onChange(of: viewModel.messages.count) { _, _ in
                    scrollToBottom(proxy)
                }
                .onChange(of: viewModel.messages.last?.content.count) { _, _ in
                    // Streaming appends characters without changing the count,
                    // so keep the newest text in view as it arrives.
                    scrollToBottom(proxy)
                }
            }
        }
    }

    private var inputBar: some View {
        VStack(spacing: 0) {
            if viewModel.streamingReasoning != nil {
                HStack {
                    Image(systemName: "brain")
                        .foregroundStyle(.purple)
                    Text("思考中…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, AppSpacing.s)
            }
            HStack(spacing: AppSpacing.s) {
                TextField("输入消息或使用键盘听写", text: $viewModel.inputText, axis: .vertical)
                    .focused($composerFocused)
                    .lineLimit(1...4)
                    .padding(AppSpacing.m)
                    .background(AppColors.assistantBubble, in: RoundedRectangle(cornerRadius: AppRadius.medium))

                if viewModel.isGenerating {
                    Button {
                        viewModel.stopGenerating()
                    } label: {
                        Image(systemName: "stop.fill")
                            .foregroundStyle(.red)
                    }
                } else {
                    Button {
                        viewModel.send()
                        composerFocused = false
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(AppColors.accent)
                    }
                    .disabled(viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(AppSpacing.m)
        }
    }

    private func retryAction(for message: ChatMessage) -> (() -> Void)? {
        guard message.role == .assistant, !viewModel.isGenerating, message.id == viewModel.messages.last?.id else { return nil }
        return { viewModel.retry(message) }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        if let last = viewModel.messages.last {
            proxy.scrollTo(last.id, anchor: .bottom)
        } else {
            proxy.scrollTo("generating", anchor: .bottom)
        }
    }
}

@MainActor
public final class ChatViewModel: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var inputText = ""
    @Published var isGenerating = false
    @Published var isLoading = false
    @Published var showError = false
    @Published var errorMessage: String?
    @Published var streamingMessageID: UUID?
    @Published var streamingReasoning: String?
    @Published var model: AIModel?
    @Published var availableModels: [AIModel] = []
    /// Mirrors the stored session title so auto-titling is visible without
    /// popping the screen (the `ChatSession` passed to `init` never changes).
    @Published var sessionTitle = ""
    @Published var assistants: [AssistantProfile] = []
    @Published var assistant: AssistantProfile?

    private var container: AppContainer?
    private var session: ChatSession?
    private var generation: ChatTurn?
    private var isStopping = false
    private var automaticSpeech = false
    /// Text of a turn that failed before it was persisted, so it can be
    /// restored into the input field instead of being lost.
    private var pendingInput: String?

    public func configure(with container: AppContainer, session: ChatSession) async {
        guard !isGenerating else { return }
        self.container = container
        self.session = session
        isLoading = true
        defer { isLoading = false }
        do {
            let current = try await container.chatStore.fetchSession(id: session.id) ?? session
            self.session = current
            sessionTitle = current.title
            messages = try await container.chatStore.fetchMessages(sessionID: current.id)
            let services = ServiceConfiguration(store: container.configurationStore, secrets: container.secrets)
            let visible = try await services.availableModels()
            availableModels = visible
            let settings = container.preferencesStore.preferences
            let preferred = current.modelID ?? settings.defaultModelID
            model = visible.first(where: { $0.id == preferred })
                ?? visible.first(where: \.isFavorite) ?? visible.first
            assistants = try await container.configurationStore.fetchAssistants()
            if !assistants.contains(where: { $0.id == AssistantProfile.builtInDefault.id }) {
                assistants.insert(.builtInDefault, at: 0)
            }
            let assistantID = current.assistantID ?? settings.defaultAssistantID
            assistant = assistants.first(where: { $0.id == assistantID })
                ?? assistants.first(where: \.isDefault) ?? .builtInDefault
        } catch {
            presentError(error.localizedDescription)
        }
    }

    public var canRetry: Bool {
        !isGenerating && inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && messages.contains { $0.role == .user }
    }

    public func isSelected(_ model: AIModel) -> Bool {
        self.model?.id == model.id
    }

    public func send() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        generate(input: text)
    }

    public func stopGenerating() {
        guard isGenerating else { return }
        isStopping = true
        generation?.stop()
        stopSpeak()
    }

    public func retry(_ message: ChatMessage? = nil) {
        guard !isGenerating, message == nil || message?.id == messages.last?.id else { return }
        generate(input: nil)
    }

    public func delete(_ message: ChatMessage) {
        guard !isGenerating, let container, let session else { return }
        Task {
            do {
                try await container.chatStore.deleteMessage(id: message.id)
                messages = try await container.chatStore.fetchMessages(sessionID: session.id)
            } catch {
                presentError(error.localizedDescription)
            }
        }
    }

    public func selectAssistant(_ assistant: AssistantProfile) {
        self.assistant = assistant
        guard let container, let session else { return }
        Task {
            do {
                guard var latest = try await container.chatStore.fetchSession(id: session.id) else { return }
                latest.assistantID = assistant.id
                latest.updatedAt = Date()
                latest.revision += 1
                try await container.chatStore.updateSession(latest)
                self.session = latest
                container.syncCoordinator.pushUpdatedSession(latest)
            } catch {
                presentError(error.localizedDescription)
            }
        }
    }

    private func generate(input: String?) {
        guard !isGenerating, !isLoading, let container, let session else { return }
        guard let model else {
            presentError("请先添加 API 服务并选择模型。")
            return
        }
        if input != nil { inputText = "" }
        pendingInput = input
        isGenerating = true
        isStopping = false
        streamingReasoning = nil
        let settings = container.preferencesStore.preferences
        let selectedAssistant = assistant
        let startedAt = Date()
        automaticSpeech = settings.voiceEnabled && settings.voiceSettings.autoSpeak

        Task {
            defer {
                generation = nil
                isGenerating = false
                isStopping = false
                streamingMessageID = nil
                streamingReasoning = nil
                container.syncCoordinator.pushChatChanges(sessionID: session.id, since: startedAt)
            }
            do {
                await container.speechCoordinator.queue.clear()
                guard !isStopping else {
                    restoreDraft()
                    return
                }
                let history = try await container.chatStore.fetchMessages(sessionID: session.id)
                messages = history
                if input == nil, let last = history.last, last.role == .assistant, last.errorText != nil {
                    try await container.chatStore.deleteMessage(id: last.id)
                    messages.removeAll { $0.id == last.id }
                }
                guard !isStopping else {
                    restoreDraft()
                    return
                }
                let request = TurnRequest(
                    session: session, history: history, input: input, model: model,
                    assistant: selectedAssistant, preferences: settings
                )
                let turn = container.chatService.beginTurn(request)
                generation = turn
                var reply = ""
                let voice = settings.voiceSettings
                var chunker = container.speechCoordinator.streamChunker(settings: voice)
                for try await event in turn.events {
                    handle(event)
                    if case .contentDelta(let delta) = event {
                        reply += delta
                        if automaticSpeech, let chunk = chunker.feed(fullText: reply) {
                            await container.speechCoordinator.enqueue(chunk, settings: voice)
                        }
                    }
                    if case .completed(let message) = event, automaticSpeech,
                       let chunk = chunker.feed(fullText: message.content, isFinal: true) {
                        await container.speechCoordinator.enqueue(chunk, settings: voice)
                    }
                }
            } catch {
                restoreDraft()
                if !isStopping && APIError.from(error) != .cancelled {
                    presentError(error.localizedDescription)
                }
            }
        }
    }

    private func restoreDraft() {
        if let pendingInput, inputText.isEmpty {
            inputText = pendingInput
        }
        pendingInput = nil
    }

    public func selectModel(_ model: AIModel) {
        self.model = model
        guard let container, let session else { return }
        Task {
            // Re-read before writing: the snapshot captured by the list screen
            // can be stale and would roll back messageCount/lastMessagePreview.
            guard var latest = try? await container.chatStore.fetchSession(id: session.id) else { return }
            latest.modelID = model.id
            latest.updatedAt = Date()
            latest.revision += 1
            do {
                try await container.chatStore.updateSession(latest)
                self.session = latest
                container.syncCoordinator.pushUpdatedSession(latest)
            } catch {
                presentError(error.localizedDescription)
            }
        }
    }

    public func copy(_ message: ChatMessage) {
        UIPasteboard.general.string = message.content
    }

    public func speak(_ message: ChatMessage) {
        // Unwrap once: the second use (`preferencesStore`) sits inside the
        // argument list, where `container?.` does not carry over.
        guard let container else { return }
        container.speechCoordinator.speak(
            message.content,
            settings: container.preferencesStore.preferences.voiceSettings
        )
    }

    public func stopSpeak() {
        automaticSpeech = false
        container?.speechCoordinator.stop()
    }

    private func handle(_ event: ChatEvent) {
        switch event {
        case .userAppended(let message):
            messages.append(message)
            pendingInput = nil
        case .assistantCreated(let message):
            messages.append(message)
            streamingMessageID = message.id
        case .contentDelta(let delta):
            if let id = streamingMessageID,
               let index = messages.lastIndex(where: { $0.id == id }) {
                messages[index].content += delta
            }
        case .reasoningDelta(let delta):
            streamingReasoning = (streamingReasoning ?? "") + delta
            if let id = streamingMessageID,
               let index = messages.lastIndex(where: { $0.id == id }) {
                messages[index].reasoningContent = (messages[index].reasoningContent ?? "") + delta
            }
        case .completed(let message):
            if let index = messages.firstIndex(where: { $0.id == message.id }) {
                messages[index] = message
            } else {
                messages.append(message)
            }
            refreshSessionTitle()
        case .failed(let message, let error):
            if let index = messages.firstIndex(where: { $0.id == message.id }) {
                messages[index] = message
            }
            stopSpeak()
            presentError(error.errorDescription)
        }
    }

    private func refreshSessionTitle() {
        guard let container, let session else { return }
        Task {
            guard let latest = try? await container.chatStore.fetchSession(id: session.id) else { return }
            self.session = latest
            self.sessionTitle = latest.title
        }
    }

    private func presentError(_ message: String) {
        errorMessage = message
        showError = true
    }
}
