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

public struct ChatTurn: Sendable {
    public let events: AsyncThrowingStream<ChatEvent, Error>
    fileprivate let producer: Task<Void, Never>

    public func stop() { producer.cancel() }
}

/// Fixed strings the conversation layer writes into `ChatMessage.content`.
/// `ContextBuilder` recognises them so synthetic rows never become context.
public enum ChatPlaceholder {
    /// Stored when the user stops a reply before the first token arrived.
    public static let stopped = "（已停止生成）"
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
/// Both devices use this service with their local stores and API client.
public final class ChatService: Sendable {
    private let chatStore: any ChatStore
    private let configurationStore: any ConfigurationStore
    private let secrets: any SecretStore
    private let client: any AIChatProviding
    private let logger: AppLogger
    private let gate = TurnGate()
    private let sweep = StartupSweep()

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
        beginTurn(request).events
    }

    public func beginTurn(_ request: TurnRequest) -> ChatTurn {
        let (stream, continuation) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
        let task = Task(priority: .userInitiated) { [self] in
            let sessionID = request.session.id
            // Two concurrent turns for one session would interleave their
            // placeholder rows and persist half-written snapshots of each
            // other's message. The second caller is rejected instead.
            guard await gate.begin(sessionID) else {
                continuation.finish(throwing: APIError.http(
                    status: 409,
                    message: "该对话正在生成回复，请先停止"
                ))
                return
            }
            await recoverInterruptedMessagesIfNeeded()
            let failure: Error?
            do {
                try Task.checkCancellation()
                try await run(request, continuation: continuation)
                failure = nil
            } catch let error as APIError {
                logger.error("turn failed: \(error.errorDescription)")
                failure = error
            } catch is CancellationError {
                failure = APIError.cancelled
            } catch {
                let mapped = APIError.from(error)
                logger.error("turn failed: \(mapped.errorDescription)")
                failure = mapped
            }
            await gate.end(sessionID)
            continuation.finish(throwing: failure)
        }
        continuation.onTermination = { _ in task.cancel() }
        return ChatTurn(events: stream, producer: task)
    }

    private func run(
        _ request: TurnRequest,
        continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation
    ) async throws {
        let provider = try await configurationStore.fetchProviders()
            .first { $0.id == request.model.providerID }
        guard let provider else { throw APIError.notConfigured }

        // A locked keychain or a corrupted item is not "no key configured";
        // surface the real failure instead of silently asking the user to
        // paste the key again.
        let apiKey: String
        do {
            apiKey = provider.hasAPIKey == false ? "" : try secrets.get(provider.apiKeyReference) ?? ""
        } catch {
            logger.error("keychain read failed: \(error)")
            throw APIError.network("无法读取 API Key（\(error.localizedDescription)）")
        }
        if provider.hasAPIKey == true && apiKey.isEmpty {
            throw APIError.missingAPIKey
        }

        let parameters = request.model.parameterOverrides.merged(over: provider.defaultParameters)

        // 1. Build the context *before* writing anything: regeneration fails
        //    here when the session has no user message, and a placeholder
        //    persisted first would stay `isStreaming` forever.
        var contextHistory = request.history
        let contextInput = request.input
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
            contextWindow: request.model.contextWindow,
            reservedOutputTokens: parameters.maxTokens ?? ContextBuilder.defaultReservedOutputTokens
        )
        logger.debug("context built: \(context.messages.count) messages, ~\(context.estimatedTokens) tokens")

        // 2. The session must still exist: a turn started from a list row that
        //    was deleted meanwhile would only create orphan messages.
        guard try await chatStore.fetchSession(id: request.session.id) != nil else {
            throw APIError.decodingFailed("对话已被删除")
        }

        // 3. Record which model this conversation uses.
        await adoptModel(request.model.id, sessionID: request.session.id)

        let now = Date()
        let order = now.timeIntervalSinceReferenceDate

        // 4. Persist the user message.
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

        // 5. Create the assistant placeholder so the UI can show progress.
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

        let shouldStream = request.preferences.streamByDefault && provider.supportsStreaming
        let chatRequest = ChatRequest(
            provider: provider,
            apiKey: apiKey,
            model: request.model.id,
            messages: context.messages,
            parameters: parameters,
            stream: shouldStream
        )

        do {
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
                    session: request.session,
                    continuation: continuation
                )
            }
        } catch {
            // The reply loops handle their own failures; this covers errors
            // raised while persisting the final snapshot. The row must still
            // reach a terminal state, and the failure is reported as an event
            // (like every other generation error) rather than thrown.
            let mapped = APIError.from(error)
            logger.error("turn finalisation failed: \(mapped.errorDescription)")
            let failed = placeholder.updating(isStreaming: false, error: mapped.errorDescription)
            try? await chatStore.updateMessage(failed)
            continuation.yield(.failed(failed, mapped))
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
        var finishReason: String?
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
                case .finished(let reason):
                    finishReason = reason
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
                    do {
                        try await chatStore.updateMessage(snapshot)
                    } catch {
                        // The answer is still in memory and is written by the
                        // terminal update; do not abort the stream for it.
                        logger.error("stream snapshot persist failed: \(error)")
                    }
                }
            }
            try Task.checkCancellation()
        } catch {
            let mapped = APIError.from(error)
            if mapped == .cancelled {
                // "Stop generating" — keep whatever arrived, no error banner.
                let final = placeholder.updating(
                    content: content.isEmpty ? ChatPlaceholder.stopped : content,
                    reasoning: reasoning,
                    isStreaming: false
                )
                try? await chatStore.updateMessage(final)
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

        // A stream that ends without any text leaves an empty bubble behind;
        // report it instead of pretending the answer was empty on purpose.
        if content.isEmpty, reasoning.isEmpty {
            let mapped = APIError.decodingFailed("模型没有返回任何内容")
            let failed = placeholder.updating(isStreaming: false, error: mapped.errorDescription)
            try? await chatStore.updateMessage(failed)
            continuation.yield(.failed(failed, mapped))
            return
        }

        var final = placeholder.updating(
            content: content,
            reasoning: reasoning,
            isStreaming: false,
            tokens: tokenCount
        )
        if finishReason == "length", !final.content.isEmpty {
            final.content += "\n\n（回答因长度限制被截断）"
        }
        try await chatStore.updateMessage(final)
        await autoTitleIfNeeded(session: session)
        continuation.yield(.completed(final))
    }

    private func completeReply(
        _ chatRequest: ChatRequest,
        placeholder: ChatMessage,
        session: ChatSession,
        continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation
    ) async throws {
        do {
            let result = try await client.complete(request: chatRequest)
            if result.content.isEmpty, (result.reasoningContent ?? "").isEmpty {
                let mapped = APIError.decodingFailed("模型没有返回任何内容")
                let failed = placeholder.updating(isStreaming: false, error: mapped.errorDescription)
                try? await chatStore.updateMessage(failed)
                continuation.yield(.failed(failed, mapped))
                return
            }
            if !result.content.isEmpty {
                continuation.yield(.contentDelta(result.content))
            }
            var final = placeholder.updating(
                content: result.content,
                reasoning: result.reasoningContent,
                isStreaming: false,
                tokens: result.totalTokens
            )
            if result.finishReason == "length", !final.content.isEmpty {
                // Same marker as the streaming path, so a truncated answer is
                // never mistaken for a complete one.
                final.content += "\n\n（回答因长度限制被截断）"
            }
            try await chatStore.updateMessage(final)
            await autoTitleIfNeeded(session: session)
            continuation.yield(.completed(final))
        } catch {
            let mapped = APIError.from(error)
            if mapped == .cancelled {
                let stopped = placeholder.updating(
                    content: ChatPlaceholder.stopped,
                    isStreaming: false
                )
                try? await chatStore.updateMessage(stopped)
                continuation.yield(.completed(stopped))
                return
            }
            let failed = placeholder.updating(
                content: "",
                isStreaming: false,
                error: mapped.errorDescription
            )
            try? await chatStore.updateMessage(failed)
            continuation.yield(.failed(failed, mapped))
        }
    }

    /// Records the model used for this conversation. Re-reads the row first:
    /// the caller's snapshot predates the turn and would roll back
    /// `messageCount`/`updatedAt`/`revision` if written back as-is.
    private func adoptModel(_ model: ModelIdentifier, sessionID: UUID) async {
        guard var current = try? await chatStore.fetchSession(id: sessionID) else { return }
        guard current.modelID != model else { return }
        current.modelID = model
        do {
            try await chatStore.updateSession(current)
        } catch {
            logger.error("session model write-back failed: \(error)")
        }
    }

    /// Turns "新对话" into a short title based on the first user message.
    private func autoTitleIfNeeded(session: ChatSession) async {
        guard session.title == "新对话" || session.title.isEmpty else { return }
        let messages = (try? await chatStore.fetchMessages(sessionID: session.id)) ?? []
        guard let firstUser = messages.first(where: { $0.role == .user }),
              !firstUser.content.isEmpty else { return }
        // Re-read the row: the caller's snapshot predates the user message and
        // would roll back messageCount/updatedAt/revision if written back.
        guard var updated = try? await chatStore.fetchSession(id: session.id) else { return }
        guard updated.title == "新对话" || updated.title.isEmpty else { return }
        let trimmed = firstUser.content
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        updated.title = String(trimmed.prefix(24))
        do {
            try await chatStore.updateSession(updated)
        } catch {
            logger.error("auto title failed: \(error)")
        }
    }

    /// Repairs rows left `isStreaming` by a previous process. Runs once per
    /// service instance, before the first turn, so a missing app-level call
    /// site only delays the cleanup instead of losing it.
    private func recoverInterruptedMessagesIfNeeded() async {
        guard await sweep.claim() else { return }
        do {
            let recovered = try await ChatStoreRecovery.recoverInterruptedMessages(in: chatStore)
            if recovered > 0 {
                logger.notice("recovered \(recovered) interrupted message(s)")
            }
        } catch {
            logger.error("interrupted message sweep failed: \(error)")
        }
    }
}

/// Serialises turns per session (one in-flight generation per conversation).
private actor TurnGate {
    private var active: Set<UUID> = []

    func begin(_ id: UUID) -> Bool {
        guard !active.contains(id) else { return false }
        active.insert(id)
        return true
    }

    func end(_ id: UUID) {
        active.remove(id)
    }
}

/// One-shot latch for the startup sweep.
private actor StartupSweep {
    private var done = false

    func claim() -> Bool {
        if done { return false }
        done = true
        return true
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
