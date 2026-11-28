import Foundation

/// Domain level events emitted while a turn is being generated.
public enum ChatEvent: Sendable {
    case userAppended(ChatMessage)
    case assistantCreated(ChatMessage)
    case reasoningDelta(String)
    case contentDelta(String)
    case completed(ChatMessage)
    case failed(ChatMessage, APIError)
}

/// Everything needed to produce one assistant reply.
public struct TurnRequest: Sendable {
    public var session: ChatSession
    public var history: [ChatMessage]
    /// `nil` means "regenerate the answer to the last user message".
    public var input: String?
    public var model: AIModel
    public var assistant: AssistantProfile?
    public var preferences: UserPreferences

    public init(
        session: ChatSession,
        history: [ChatMessage],
        input: String?,
        model: AIModel,
        assistant: AssistantProfile? = nil,
        preferences: UserPreferences
    ) {
        self.session = session
        self.history = history
        self.input = input
        self.model = model
        self.assistant = assistant
        self.preferences = preferences
    }
}

/// Orchestrates one conversation turn: resolve the provider, read the key,
/// persist the user message, stream the reply and write the final state.
///
/// Used unchanged by the iPhone and the Watch; only the injected
/// `AIChatProviding` differs (direct client or the iPhone relay).
public final class ChatService: Sendable {
    private let chatStore: any ChatStore
    private let configurationStore: any ConfigurationStore
    private let secrets: any SecretStore
    private let client: any AIChatProviding
    private let logger: AppLogger

    public init(
        chatStore: any ChatStore,
        configurationStore: any ConfigurationStore,
        secrets: any SecretStore,
        client: any AIChatProviding,
        logger: AppLogger = AppLogger(category: "Chat")
    ) {
        self.chatStore = chatStore
        self.configurationStore = configurationStore
        self.secrets = secrets
        self.client = client
        self.logger = logger
    }

    public func turn(_ request: TurnRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task(priority: .userInitiated) { [self] in
                do {
                    try await run(request, continuation: continuation)
                    continuation.finish()
                } catch let error as APIError {
                    logger.error("turn failed: \(error.errorDescription)")
                    continuation.finish(throwing: error)
                } catch is CancellationError {
                    continuation.finish(throwing: APIError.cancelled)
                } catch {
                    let mapped = APIError.from(error)
                    logger.error("turn failed: \(mapped.errorDescription)")
                    continuation.finish(throwing: mapped)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(
        _ request: TurnRequest,
        continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation
    ) async throws {
        let provider = try await configurationStore.fetchProviders()
            .first { $0.id == request.model.providerID }
        guard let provider else { throw APIError.notConfigured }

        let apiKey = (try? secrets.get(provider.apiKeyReference)) ?? ""
        guard !apiKey.isEmpty else { throw APIError.missingAPIKey }

        let now = Date()
        let order = now.timeIntervalSinceReferenceDate

        // 1. Persist the user message.
        if let input = request.input, !input.isEmpty {
            let userMessage = ChatMessage(
                sessionID: request.session.id,
                role: .user,
                content: input,
                createdAt: now,
                modelID: request.model.id,
                order: order
            )
            try await chatStore.appendMessage(userMessage)
            continuation.yield(.userAppended(userMessage))
        }

        // 2. Create the assistant placeholder so the UI can show progress.
        let placeholder = ChatMessage(
            sessionID: request.session.id,
            role: .assistant,
            content: "",
            createdAt: now.addingTimeInterval(0.001),
            isStreaming: true,
            modelID: request.model.id,
            order: order + 0.001
        )
        try await chatStore.appendMessage(placeholder)
        continuation.yield(.assistantCreated(placeholder))

        // 3. Resolve the effective context. For regeneration the last user
        //    message is already part of the history.
        var contextHistory = request.history
        var contextInput = request.input
        if contextInput == nil {
            let sorted = MessageOrdering.sorted(request.history)
            guard let index = sorted.lastIndex(where: { $0.role == .user }) else {
                throw APIError.decodingFailed("没有可以重新生成的消息")
            }
            contextHistory = Array(sorted[...index])
        }

        let context = ContextBuilder.build(
            history: contextHistory,
            input: contextInput,
            systemPrompt: request.assistant?.systemPrompt,
            preferences: request.preferences,
            contextWindow: request.model.contextWindow
        )
        logger.debug("context built: \(context.messages.count) messages, ~\(context.estimatedTokens) tokens")

        let parameters = request.model.parameterOverrides.merged(over: provider.defaultParameters)
        let shouldStream = request.preferences.streamByDefault && provider.supportsStreaming
        let chatRequest = ChatRequest(
            provider: provider,
            apiKey: apiKey,
            model: request.model.id,
            messages: context.messages,
            parameters: parameters,
            stream: shouldStream
        )

        if shouldStream {
            try await streamReply(
                chatRequest,
                placeholder: placeholder,
                session: request.session,
                continuation: continuation
            )
        } else {
            try await completeReply(
                chatRequest,
                placeholder: placeholder,
                continuation: continuation
            )
        }
    }

    private func streamReply(
        _ chatRequest: ChatRequest,
        placeholder: ChatMessage,
        session: ChatSession,
        continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation
    ) async throws {
        var content = ""
        var reasoning = ""
        var tokenCount: Int?
        var lastPersist = Date()

        do {
            for try await event in client.stream(request: chatRequest) {
                switch event {
                case .contentDelta(let delta):
                    content += delta
                    continuation.yield(.contentDelta(delta))
                case .reasoningDelta(let delta):
                    reasoning += delta
                    continuation.yield(.reasoningDelta(delta))
                case .usage(let total):
                    tokenCount = total
                case .finished:
                    break
                case .failed(let error):
                    throw error
                }
                if Date().timeIntervalSince(lastPersist) > 0.7 {
                    lastPersist = Date()
                    let snapshot = placeholder.updating(
                        content: content,
                        reasoning: reasoning,
                        isStreaming: true
                    )
                    try? await chatStore.updateMessage(snapshot)
                }
            }
        } catch {
            let mapped = APIError.from(error)
            if mapped == .cancelled {
                // "Stop generating" — keep whatever arrived, no error banner.
                let final = placeholder.updating(
                    content: content.isEmpty ? "（已停止生成）" : content,
                    reasoning: reasoning,
                    isStreaming: false
                )
                try await chatStore.updateMessage(final)
                continuation.yield(.completed(final))
                return
            }
            let failed = placeholder.updating(
                content: content,
                reasoning: reasoning,
                isStreaming: false,
                error: mapped.errorDescription
            )
            try? await chatStore.updateMessage(failed)
            continuation.yield(.failed(failed, mapped))
            return
        }

        let final = placeholder.updating(
            content: content,
            reasoning: reasoning,
            isStreaming: false,
            tokens: tokenCount
        )
        try await chatStore.updateMessage(final)
        await autoTitleIfNeeded(session: session, placeholder: placeholder)
        continuation.yield(.completed(final))
    }

    private func completeReply(
        _ chatRequest: ChatRequest,
        placeholder: ChatMessage,
        continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation
    ) async throws {
        do {
            let result = try await client.complete(request: chatRequest)
            if !result.content.isEmpty {
                continuation.yield(.contentDelta(result.content))
            }
            let final = placeholder.updating(
                content: result.content,
                reasoning: result.reasoningContent,
                isStreaming: false,
                tokens: result.totalTokens
            )
            try await chatStore.updateMessage(final)
            continuation.yield(.completed(final))
        } catch {
            let mapped = APIError.from(error)
            if mapped == .cancelled { return }
            let failed = placeholder.updating(
                content: "",
                isStreaming: false,
                error: mapped.errorDescription
            )
            try? await chatStore.updateMessage(failed)
            continuation.yield(.failed(failed, mapped))
        }
    }

    /// Turns "新对话" into a short title based on the first user message.
    private func autoTitleIfNeeded(session: ChatSession, placeholder: ChatMessage) async {
        guard session.title == "新对话" || session.title.isEmpty else { return }
        let messages = (try? await chatStore.fetchMessages(sessionID: session.id)) ?? []
        guard let firstUser = messages.first(where: { $0.role == .user }),
              !firstUser.content.isEmpty else { return }
        var updated = session
        let trimmed = firstUser.content
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        updated.title = String(trimmed.prefix(24))
        try? await chatStore.updateSession(updated)
    }
}

extension ChatMessage {
    /// Returns a copy with selected fields replaced.
    func updating(
        content: String? = nil,
        reasoning: String? = nil,
        isStreaming: Bool? = nil,
        error: String? = nil,
        tokens: Int? = nil
    ) -> ChatMessage {
        var copy = self
        if let content { copy.content = content }
        if let reasoning { copy.reasoningContent = reasoning }
        if let isStreaming { copy.isStreaming = isStreaming }
        if let error { copy.errorText = error }
        if let tokens { copy.tokenCount = tokens }
        return copy
    }
}
