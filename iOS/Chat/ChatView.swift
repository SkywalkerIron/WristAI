import SwiftUI
import Combine
import UIKit

/// Full chat screen for one conversation.
public struct ChatView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = ChatViewModel()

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
        .onAppear {
            viewModel.configure(with: container, session: session)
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
                    Button("还没有可用模型，请先在「设置 → API 服务」中添加") {}
                        .disabled(true)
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
            Spacer()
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
                TextField("输入消息…", text: $viewModel.inputText, axis: .vertical)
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
        guard message.errorText != nil else { return nil }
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

    private var container: AppContainer?
    private var session: ChatSession?
    private var streamTask: Task<Void, Never>?
    /// Text of a turn that failed before it was persisted, so it can be
    /// restored into the input field instead of being lost.
    private var pendingInput: String?

    public func configure(with container: AppContainer, session: ChatSession) {
        self.container = container
        self.session = session
        self.sessionTitle = session.title
        loadHistory()
    }

    /// Only offer "重试" when there is a user turn to regenerate.
    public var canRetry: Bool {
        messages.contains { $0.role == .user }
    }

    public func isSelected(_ model: AIModel) -> Bool {
        self.model?.id == model.id
    }

    private func loadHistory() {
        guard let container, let session else { return }
        isLoading = true
        Task {
            do {
                let stored = try await container.chatStore.fetchMessages(sessionID: session.id)
                let models = try await container.configurationStore.fetchModels()
                let visible = models.filter { !$0.isHidden }
                self.messages = stored
                self.availableModels = visible
                if self.model == nil {
                    let preferred = session.modelID ?? container.preferencesStore.preferences.defaultModelID
                    var resolved: AIModel?
                    if let preferred {
                        resolved = visible.first(where: { $0.id == preferred })
                    }
                    if resolved == nil {
                        resolved = visible.first(where: { $0.isFavorite })
                    }
                    if resolved == nil {
                        resolved = visible.first
                    }
                    self.model = resolved
                }
            } catch {
                self.presentError("加载聊天记录失败：\(APIError.from(error).errorDescription)")
            }
            self.isLoading = false
        }
    }

    public func send() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let container, let session else { return }
        guard let model else {
            presentError("请先选择一个模型")
            return
        }

        inputText = ""
        pendingInput = text
        isGenerating = true
        streamingReasoning = nil
        streamTask?.cancel()

        streamTask = Task { [weak self] in
            guard let self else { return }
            let assistant = await self.resolveAssistant()
            let request = TurnRequest(
                session: session,
                history: self.messages,
                input: text,
                model: model,
                assistant: assistant,
                preferences: container.preferencesStore.preferences
            )
            do {
                for try await event in container.chatService.turn(request) {
                    self.handle(event)
                }
            } catch {
                self.handleError(error)
            }
        }
    }

    private func resolveAssistant() async -> AssistantProfile {
        guard let container,
              let id = container.preferencesStore.preferences.defaultAssistantID else {
            return .builtInDefault
        }
        let assistants = (try? await container.configurationStore.fetchAssistants()) ?? []
        return assistants.first(where: { $0.id == id }) ?? .builtInDefault
    }

    public func stopGenerating() {
        streamTask?.cancel()
        streamTask = nil
        pendingInput = nil
        // Update the UI immediately instead of waiting for the cancellation
        // error to travel back through the stream.
        if let id = streamingMessageID,
           let index = messages.firstIndex(where: { $0.id == id }) {
            messages[index].isStreaming = false
            if messages[index].content.isEmpty {
                messages[index].content = "（已停止生成）"
            }
        }
        isGenerating = false
        streamingMessageID = nil
        streamingReasoning = nil
    }

    public func retry(_ message: ChatMessage? = nil) {
        guard let container, let session else { return }
        guard let model else {
            presentError("请先选择一个模型")
            return
        }
        streamTask?.cancel()

        // Without an explicit target, regenerate the last failed/empty answer.
        let target = message ?? messages.last(where: {
            $0.role == .assistant && ($0.errorText != nil || $0.content.isEmpty)
        })
        if let target {
            messages.removeAll { $0.id == target.id }
            Task {
                // Drop the failed placeholder so it cannot come back on reload.
                try? await container.chatStore.deleteMessage(id: target.id)
            }
        }

        let history = messages
        isGenerating = true
        streamingReasoning = nil
        streamTask = Task { [weak self] in
            guard let self else { return }
            let assistant = await self.resolveAssistant()
            let request = TurnRequest(
                session: session,
                history: history,
                input: nil,
                model: model,
                assistant: assistant,
                preferences: container.preferencesStore.preferences
            )
            do {
                for try await event in container.chatService.turn(request) {
                    self.handle(event)
                }
            } catch {
                self.handleError(error)
            }
        }
    }

    public func selectModel(_ model: AIModel) {
        self.model = model
        guard let container, let session else { return }
        Task {
            // Re-read before writing: the snapshot captured by the list screen
            // can be stale and would roll back messageCount/lastMessagePreview.
            guard var latest = try? await container.chatStore.fetchSession(id: session.id) else { return }
            latest.modelID = model.id
            try? await container.chatStore.updateSession(latest)
            self.session = latest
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
            isGenerating = false
            streamingMessageID = nil
            streamingReasoning = nil
            refreshSessionTitle()
        case .failed(let message, let error):
            if let index = messages.firstIndex(where: { $0.id == message.id }) {
                messages[index] = message
            }
            isGenerating = false
            streamingMessageID = nil
            streamingReasoning = nil
            presentError(error.errorDescription)
        }
    }

    private func handleError(_ error: Error) {
        // Cancellation is a user action ("停止生成"), never an error banner.
        if error is CancellationError {
            pendingInput = nil
            resetAfterCancellation()
            return
        }
        let apiError = APIError.from(error)
        if apiError == .cancelled {
            pendingInput = nil
            resetAfterCancellation()
            return
        }
        // The turn may have failed before the user message was stored; put the
        // text back so it does not have to be typed again.
        if let pending = pendingInput, inputText.isEmpty {
            inputText = pending
        }
        pendingInput = nil
        resetAfterCancellation()
        presentError(apiError.errorDescription)
    }

    private func resetAfterCancellation() {
        isGenerating = false
        streamingMessageID = nil
        streamingReasoning = nil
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
