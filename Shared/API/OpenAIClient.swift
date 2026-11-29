import Foundation

/// OpenAI compatible client covering `GET /models` and `POST /chat/completions`
/// in both streaming and non-streaming mode.
public struct OpenAIClient: AIChatProviding {
    private let transport: any HTTPTransport
    private let logger: AppLogger

    public init(transport: (any HTTPTransport)? = nil, logger: AppLogger = AppLogger(category: "API")) {
        self.transport = transport ?? URLSessionTransport()
        self.logger = logger
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        return decoder
    }

    // MARK: - Models

    public func fetchModels(provider: APIProvider, apiKey: String) async throws -> [AIModel] {
        let request = try Self.makeURLRequest(
            provider: provider,
            apiKey: apiKey,
            endpoint: .models,
            body: nil,
            acceptsEventStream: false
        )
        let (data, _) = try await Self.fetchData(request, transport: transport)

        let decoded: ModelsResponseDTO
        do {
            decoded = try Self.makeDecoder().decode(ModelsResponseDTO.self, from: data)
        } catch {
            throw APIError.decodingFailed("models 响应不是预期的 JSON 结构")
        }
        guard let models = decoded.data else {
            throw APIError.decodingFailed("服务器已响应，但 /models 未返回模型列表")
        }
        return models
            // Embedding / speech / image / moderation models cannot answer a
            // chat completion; listing them only makes the picker unusable.
            .filter { Self.isChatModel($0.id) }
            .map { dto in
                AIModel(
                    id: ModelIdentifier(providerID: provider.id, modelID: dto.id),
                    displayName: dto.id,
                    contextWindow: dto.contextWindow,
                    capabilities: dto.capabilities ?? []
                )
            }
    }

    // MARK: - Chat

    public func complete(request: ChatRequest) async throws -> ChatCompletionResult {
        let dto = try Self.buildBody(for: request, stream: false)
        let urlRequest = try Self.makeURLRequest(
            provider: request.provider,
            apiKey: request.apiKey,
            endpoint: .chatCompletions,
            body: try JSONEncoder().encode(dto),
            acceptsEventStream: false
        )
        // Chat requests are deliberately not retried: a duplicate completion
        // would double-bill and could answer twice.
        let (data, _) = try await Self.fetchData(urlRequest, transport: transport, attempts: 1)

        let chunk: ChatChunkDTO
        do {
            chunk = try Self.makeDecoder().decode(ChatChunkDTO.self, from: data)
        } catch {
            throw APIError.decodingFailed("chat/completions 响应不是预期的 JSON 结构")
        }
        if let error = chunk.error {
            throw Self.mapBodyError(error, apiKey: request.apiKey)
        }
        guard let choice = chunk.choices?.first else {
            throw APIError.decodingFailed("响应中没有 choices")
        }
        let payload = choice.message ?? choice.delta
        return ChatCompletionResult(
            content: payload?.content ?? "",
            reasoningContent: payload?.reasoning,
            finishReason: choice.finishReason,
            totalTokens: chunk.usage?.totalTokens
        )
    }

    public func stream(request: ChatRequest) -> AsyncThrowingStream<StreamingEvent, Error> {
        let transport = self.transport
        let logger = self.logger

        return AsyncThrowingStream { continuation in
            let task = Task(priority: .userInitiated) {
                let decoder = Self.makeDecoder()
                do {
                    let dto = try Self.buildBody(for: request, stream: true)
                    let body = try JSONEncoder().encode(dto)
                    let urlRequest = try Self.makeURLRequest(
                        provider: request.provider,
                        apiKey: request.apiKey,
                        endpoint: .chatCompletions,
                        body: body,
                        acceptsEventStream: true
                    )
                    let bytes = try await transport.bytes(for: urlRequest)

                    var lineDecoder = SSELineDecoder()
                    var parser = SSEParser()
                    var pending: [UInt8] = []
                    var sawText = false
                    var lastFinishReason: String?
                    var finished = false

                    /// Feeds one parsed event into the stream. Returns `true`
                    /// once the terminal event has been delivered.
                    func handle(_ event: ServerSentEvent) throws -> Bool {
                        if event.data == "[DONE]" {
                            continuation.yield(.finished(finishReason: lastFinishReason))
                            return true
                        }
                        guard let payload = event.data.data(using: .utf8),
                              let chunk = try? decoder.decode(ChatChunkDTO.self, from: payload)
                        else {
                            // Tolerate a single malformed frame (keep-alive,
                            // vendor banner) instead of killing the stream.
                            logger.debug("skipping unparsable SSE frame")
                            return false
                        }
                        if let error = chunk.error {
                            throw Self.mapBodyError(error, apiKey: request.apiKey)
                        }
                        if let total = chunk.usage?.totalTokens {
                            continuation.yield(.usage(totalTokens: total))
                        }
                        for choice in chunk.choices ?? [] {
                            let delta = choice.delta ?? choice.message
                            if let reasoning = delta?.reasoning, !reasoning.isEmpty {
                                continuation.yield(.reasoningDelta(reasoning))
                                sawText = true
                            }
                            if let content = delta?.content, !content.isEmpty {
                                continuation.yield(.contentDelta(content))
                                sawText = true
                            }
                            if let reason = choice.finishReason {
                                lastFinishReason = reason
                            }
                        }
                        return false
                    }

                    for try await byte in bytes {
                        try Task.checkCancellation()
                        if byte == 0x0A {
                            pending.append(byte)
                            let lines = lineDecoder.feed(pending)
                            pending.removeAll(keepingCapacity: true)
                            for line in lines {
                                if let event = parser.feed(line: line), try handle(event) {
                                    finished = true
                                    break
                                }
                            }
                            if finished { break }
                        } else {
                            pending.append(byte)
                            if pending.count > 1_048_576 {
                                throw APIError.payloadTooLarge
                            }
                        }
                    }

                    if !finished {
                        // `feed` may already have complete lines buffered from
                        // the last read; they must not be dropped at EOF.
                        for line in lineDecoder.feed(pending) {
                            if let event = parser.feed(line: line), try handle(event) {
                                finished = true
                                break
                            }
                        }
                        if !finished, let trailing = lineDecoder.flush(), let event = parser.feed(line: trailing) {
                            finished = try handle(event)
                        }
                        if !finished, let event = parser.flush() {
                            finished = try handle(event)
                        }
                    }

                    if !finished {
                        // Only [DONE] or a finish_reason proves the answer is
                        // complete. A role-only frame or a dropped connection
                        // is an interruption, not a successful empty answer.
                        guard sawText, lastFinishReason != nil else {
                            throw APIError.streamInterrupted
                        }
                        continuation.yield(.finished(finishReason: lastFinishReason))
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: APIError.cancelled)
                } catch let error as APIError {
                    let mapped = APIError.from(error, endpoint: request.provider.baseURL)
                    logger.error("stream failed: \(mapped.errorDescription)")
                    continuation.finish(throwing: mapped)
                } catch {
                    let mapped = APIError.from(error, endpoint: request.provider.baseURL)
                    logger.error("stream failed: \(mapped.errorDescription)")
                    continuation.finish(throwing: mapped)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Connectivity test

    public func test(provider: APIProvider, apiKey: String) async throws -> ConnectivityTestResult {
        let started = Date()
        let request = try Self.makeURLRequest(
            provider: provider,
            apiKey: apiKey,
            endpoint: .models,
            body: nil,
            acceptsEventStream: false,
            timeoutOverride: min(provider.timeoutSeconds, 15)
        )
        let (data, response) = try await Self.fetchData(
            request,
            transport: transport,
            // A 404/405 here means "reachable, but no /models": a valid
            // OpenAI compatible service that needs manual model IDs.
            accepting: [404, 405]
        )
        let latency = Int(Date().timeIntervalSince(started) * 1000)

        if response.statusCode == 404 || response.statusCode == 405 {
            // The endpoint answers but does not implement /models. That is a
            // valid OpenAI compatible service which needs manual model IDs.
            return ConnectivityTestResult(
                latencyMilliseconds: latency,
                modelCount: 0,
                message: "服务可达，但未提供 /models 接口，请手动填写模型 ID"
            )
        }
        try Self.ensureSuccess(response, data: data, request: request)

        guard let decoded = try? Self.makeDecoder().decode(ModelsResponseDTO.self, from: data),
              let models = decoded.data else {
            throw APIError.decodingFailed("服务器已响应，但 /models 未返回模型列表")
        }
        let count = models.filter { Self.isChatModel($0.id) }.count
        return ConnectivityTestResult(latencyMilliseconds: latency, modelCount: count)
    }

    // MARK: - Request building

    private static func makeURLRequest(
        provider: APIProvider,
        apiKey: String,
        endpoint: BaseURLNormalizer.Endpoint,
        body: Data?,
        acceptsEventStream: Bool,
        timeoutOverride: Double? = nil
    ) throws -> URLRequest {
        let normalizer = BaseURLNormalizer(url: provider.baseURL)
        var request = URLRequest(url: try normalizer.endpointURL(for: endpoint))
        request.httpMethod = body == nil ? "GET" : "POST"
        // A timeout of 0 (or a negative value typed into the editor) makes
        // every request fail instantly; clamp it to something usable.
        let configuredTimeout = timeoutOverride ?? provider.timeoutSeconds
        request.timeoutInterval = min(max(configuredTimeout, 5), 600)
        // /models must never be served from the HTTP cache.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(acceptsEventStream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        if acceptsEventStream {
            // Some proxies buffer an event stream unless told otherwise.
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        }
        for (name, value) in SecretRedactor.safeMetadataHeaders(provider.customHeaders) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body {
            request.httpBody = body
        }
        return request
    }

    private static func buildBody(for request: ChatRequest, stream: Bool) throws -> ChatCompletionRequestDTO {
        let parameters = request.parameters.merged(over: request.provider.defaultParameters)
        var extra = parameters.extraBody
        // Vendor extensions may not overwrite protocol-owned fields.
        let reserved: Set<String> = [
            "model", "messages", "stream", "stream_options", "temperature",
            "top_p", "max_tokens", "max_completion_tokens", "presence_penalty",
            "frequency_penalty", "seed", "stop", "reasoning_effort"
        ]
        extra = extra.filter { !reserved.contains($0.key) }
        if let enableThinking = parameters.enableThinking {
            extra["enable_thinking"] = .bool(enableThinking)
        }
        return ChatCompletionRequestDTO(
            model: request.model.modelID,
            messages: request.messages.map { RequestMessageDTO(role: $0.role, content: $0.content) },
            stream: stream,
            temperature: parameters.temperature,
            topP: parameters.topP,
            maxTokens: parameters.maxTokens,
            presencePenalty: parameters.presencePenalty,
            frequencyPenalty: parameters.frequencyPenalty,
            seed: parameters.seed,
            stop: parameters.stop,
            reasoningEffort: parameters.reasoningEffort,
            extra: extra,
            streamOptions: nil
        )
    }

    private static func ensureSuccess(_ response: HTTPURLResponse, data: Data, request: URLRequest) throws {
        guard (200..<300).contains(response.statusCode) else {
            let detail = request.redactingCredential(in: String(decoding: data, as: UTF8.self))
            throw APIError.from(status: response.statusCode, body: detail, hasAPIKey: request.hasAPIKey)
        }
    }

    /// `GET /models` and the connectivity probe are idempotent, so a transient
    /// 429/5xx/timeout is retried with a short backoff. `accepting` lists
    /// statuses the caller handles itself (they are returned, never retried).
    private static func fetchData(
        _ request: URLRequest,
        transport: any HTTPTransport,
        attempts: Int = 3,
        accepting acceptedStatuses: Set<Int> = []
    ) async throws -> (Data, HTTPURLResponse) {
        var lastError: APIError = .invalidResponse
        for attempt in 0..<max(attempts, 1) {
            do {
                let (data, response) = try await transport.data(for: request)
                if acceptedStatuses.contains(response.statusCode) {
                    return (data, response)
                }
                try ensureSuccess(response, data: data, request: request)
                return (data, response)
            } catch {
                let mapped = APIError.from(error)
                lastError = mapped
                guard mapped.isRetryable, attempt < attempts - 1 else {
                    throw APIError.from(mapped, endpoint: request.url)
                }
                // Cancellation must not be swallowed by the backoff sleep.
                do {
                    try await Task.sleep(for: .milliseconds(300 * (attempt + 1)))
                } catch {
                    throw APIError.cancelled
                }
            }
        }
        throw lastError
    }

    /// Models that cannot serve `chat/completions` are filtered out of the
    /// picker. Matching is on the model id, which is all `/models` gives us.
    private static func isChatModel(_ modelID: String) -> Bool {
        let lowered = modelID.lowercased()
        let nonChatMarkers = [
            "embedding", "embed", "whisper", "tts", "dall-e", "moderation", "rerank",
            "text-similarity", "text-search", "code-search", "image-generation"
        ]
        return !nonChatMarkers.contains(where: { lowered.contains($0) })
    }

    private static func mapBodyError(_ error: APIErrorDTO, apiKey: String) -> APIError {
        let message = error.message.map { SecretRedactor.redact($0, credential: apiKey) }
        let text = SecretRedactor.redact(
            [error.message, error.type, error.code].compactMap { $0 }.joined(separator: " · "),
            credential: apiKey
        )
        // Some servers put the machine readable reason in `type` instead of
        // `code`; both are checked.
        let key = (error.code ?? error.type)?.lowercased() ?? ""
        switch key {
        case "invalid_api_key", "invalid_api_key_error", "authentication_error":
            return apiKey.isEmpty ? .missingAPIKey : .unauthorized
        case "insufficient_quota", "insufficient_user_quota", "billing_hard_limit_reached":
            return .insufficientQuota
        case "model_not_found", "model_not_available", "model_decommissioned":
            return .modelNotFound(message ?? "未知模型")
        case "context_length_exceeded", "string_above_max_length", "max_tokens_exceeded":
            return .payloadTooLarge
        case "rate_limit_exceeded", "too_many_requests", "overloaded_error":
            return .rateLimited
        case "server_error", "internal_error", "api_error":
            return .http(status: 500, message: message)
        default:
            break
        }
        if let message = error.message {
            let lowered = message.lowercased()
            if lowered.contains("invalid api key") || lowered.contains("incorrect api key") {
                return apiKey.isEmpty ? .missingAPIKey : .unauthorized
            }
            if lowered.contains("context length") || lowered.contains("maximum context")
                || lowered.contains("too many tokens") || lowered.contains("prompt is too long") {
                return .payloadTooLarge
            }
            if lowered.contains("quota") || lowered.contains("余额") || lowered.contains("insufficient") {
                return .insufficientQuota
            }
            if lowered.contains("rate limit") || lowered.contains("too many requests")
                || lowered.contains("overloaded") {
                return .rateLimited
            }
        }
        return .decodingFailed(text.isEmpty ? "服务返回了错误" : text)
    }
}
