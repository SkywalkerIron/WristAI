import SwiftUI
import Combine

/// Full chat screen for one conversation.
public struct ChatView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = ChatViewModel()
    @State private var isVoiceRecording = false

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
        .navigationTitle(session.title.isEmpty ? "新对话" : session.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            viewModel.configure(with: container, session: session)
        }
        .alert("错误", isPresented: $viewModel.showError) {
            Button("重试") { viewModel.retry() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "未知错误")
        }
    }

    private var header: some View {
        HStack {
            Label(viewModel.model?.displayName ?? "未选择模型", systemImage: "cpu")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if viewModel.isGenerating {
                GeneratingIndicator()
            }
        }
        .padding(.horizontal, AppSpacing.m)
        .padding(.vertical, AppSpacing.s)
    }

    private var messageArea: some View {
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
                            onRetry: message.errorText != nil ? { viewModel.retry(message) } : nil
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
                Button {
                    isVoiceRecording.toggle()
                } label: {
                    Image(systemName: isVoiceRecording ? "mic.fill" : "mic")
                        .font(.system(size: 20))
                        .foregroundStyle(isVoiceRecording ? .red : .primary)
                }
                .disabled(viewModel.isGenerating)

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
    @Published var showError = false
    @Published var errorMessage: String?
    @Published var streamingMessageID: UUID?
    @Published var streamingReasoning: String?
    @Published var model: AIModel?

    private var container: AppContainer?
    private var session: ChatSession?
    private var streamTask: Task<Void, Never>?

    public func configure(with container: AppContainer, session: ChatSession) {
        self.container = container
        self.session = session
        loadHistory()
    }

    private func loadHistory() {
        guard let container, let session else { return }
        Task {
            do {
                let messages = try await container.chatStore.fetchMessages(sessionID: session.id)
                let modelID = session.modelID ?? container.preferencesStore.preferences.defaultModelID
                if let modelID {
                    model = try await container.configurationStore.fetchModels().first(where: { $0.id == modelID })
                }
                await MainActor.run {
                    self.messages = messages
                }
            } catch {
                await MainActor.run {
                    self.showError = true
                    self.errorMessage = "加载聊天记录失败"
                }
            }
        }
    }

    public func send() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let container, let session else { return }
        guard let model else { showError = true; errorMessage = "请先选择一个模型"; return }

        inputText = ""
        isGenerating = true
        streamingReasoning = nil

        let assistant: AssistantProfile?
        let assistantID = container.preferencesStore.preferences.defaultAssistantID
        if let id = assistantID {
            do {
                assistant = try await container.configurationStore.fetchAssistants().first(where: { $0.id == id })
            } catch {
                assistant = nil
            }
        } else {
            assistant = nil
        }

        let request = TurnRequest(
            session: session,
            history: messages,
            input: text,
            model: model,
            assistant: assistant ?? AssistantProfile.builtInDefault,
            preferences: container.preferencesStore.preferences
        )

        let events = container.chatService.turn(request)
        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await event in events {
                    await self.handle(event)
                }
            } catch {
                await self.handleError(error)
            }
        }
    }

    public func stopGenerating() {
        streamTask?.cancel()
        streamTask = nil
    }

    public func retry(_ message: ChatMessage? = nil) {
        guard let container, let session, let model else { return }
        let history = messages.filter { $0.id != message?.id }
        isGenerating = true
        let request = TurnRequest(
            session: session,
            history: history,
            input: nil,
            model: model,
            preferences: container.preferencesStore.preferences
        )
        let events = container.chatService.turn(request)
        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await event in events {
                    await self.handle(event)
                }
            } catch {
                await self.handleError(error)
            }
        }
    }

    public func copy(_ message: ChatMessage) {
        UIPasteboard.general.string = message.content
    }

    public func speak(_ message: ChatMessage) {
        container?.speechCoordinator.speak(message.content, settings: container.preferencesStore.preferences.voiceSettings)
    }

    public func stopSpeak() {
        container?.speechCoordinator.stop()
    }

    private func handle(_ event: ChatEvent) async {
        await MainActor.run {
            switch event {
            case .userAppended(let message):
                messages.append(message)
            case .assistantCreated(let message):
                messages.append(message)
                streamingMessageID = message.id
            case .contentDelta(let delta):
                if let index = messages.lastIndex(where: { $0.id == streamingMessageID }) {
                    messages[index].content += delta
                }
            case .reasoningDelta(let delta):
                streamingReasoning = (streamingReasoning ?? "") + delta
                if let index = messages.lastIndex(where: { $0.id == streamingMessageID }) {
                    messages[index].reasoningContent = (messages[index].reasoningContent ?? "") + delta
                }
            case .completed(let message):
                if let index = messages.firstIndex(where: { $0.id == message.id }) {
                    messages[index] = message
                }
                isGenerating = false
                streamingMessageID = nil
                streamingReasoning = nil
            case .failed(let message, let error):
                if let index = messages.firstIndex(where: { $0.id == message.id }) {
                    messages[index] = message
                }
                isGenerating = false
                streamingMessageID = nil
                showError = true
                errorMessage = error.errorDescription
            }
        }
    }

    private func handleError(_ error: Error) async {
        await MainActor.run {
            isGenerating = false
            streamingMessageID = nil
            showError = true
            errorMessage = error.localizedDescription
        }
    }
}
