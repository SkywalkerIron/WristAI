import Foundation

// MARK: - /models

public struct ModelsResponseDTO: Decodable, Sendable {
    public let data: [ModelDTO]?
    /// Some compatible servers return a bare array instead of `{"data": [...]}`.
    public let object: String?

    private enum CodingKeys: String, CodingKey {
        case data
        case object
    }

    public init(from decoder: Decoder) throws {
        // Some compatible servers return a bare array instead of `{"data": [...]}`.
        if let container = try? decoder.unkeyedContainer() {
            self.data = Self.decodeLossy(container)
            self.object = nil
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let hasData = container.contains(.data) && ((try? container.decodeNil(forKey: .data)) == false)
        if hasData {
            // A `data` key that is not an array is a broken response, not an
            // empty catalogue: keep failing loudly in that case.
            guard let list = try? container.decodeIfPresent(LossyModelList.self, forKey: .data) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .data,
                    in: container,
                    debugDescription: "data 不是模型数组"
                )
            }
            data = list.models
        } else {
            data = nil
        }
        object = try container.decodeIfPresent(String.self, forKey: .object)
    }

    /// Decodes every element it can and skips the rest. One malformed entry
    /// (missing `id`, unexpected shape) must not throw away the whole
    /// catalogue — several compatible servers mix in non-model objects.
    static func decodeLossy(_ source: any UnkeyedDecodingContainer) -> [ModelDTO] {
        var container = source
        var items: [ModelDTO] = []
        while !container.isAtEnd {
            let before = container.currentIndex
            if let item = try? container.decode(ModelDTO.self) {
                items.append(item)
            } else {
                // Consume the element we could not read, otherwise the
                // container never advances and this loop spins forever.
                _ = try? container.decode(JSONValue.self)
            }
            if container.currentIndex == before { break }
        }
        return items
    }

    private struct LossyModelList: Decodable {
        var models: [ModelDTO]

        init(from decoder: Decoder) throws {
            let container = try decoder.unkeyedContainer()
            models = ModelsResponseDTO.decodeLossy(container)
        }
    }
}

public struct ModelDTO: Decodable, Sendable, Hashable {
    public let id: String
    public let ownedBy: String?
    public let contextWindow: Int?
    public let capabilities: [String]?

    private enum CodingKeys: String, CodingKey {
        case id
        case ownedBy = "owned_by"
        case contextWindow = "context_length"
        case capabilities
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        ownedBy = try container.decodeIfPresent(String.self, forKey: .ownedBy)
        contextWindow = try container.decodeIfPresent(Int.self, forKey: .contextWindow)
        capabilities = try container.decodeIfPresent([String].self, forKey: .capabilities)
    }
}

// MARK: - /chat/completions

public struct ChatChunkDTO: Decodable, Sendable {
    public let id: String?
    public let choices: [ChatChoiceDTO]?
    public let usage: UsageDTO?
    public let error: APIErrorDTO?

    private enum CodingKeys: String, CodingKey {
        case id, choices, usage, error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        choices = try container.decodeIfPresent([ChatChoiceDTO].self, forKey: .choices)
        usage = try container.decodeIfPresent(UsageDTO.self, forKey: .usage)
        error = try container.decodeIfPresent(APIErrorDTO.self, forKey: .error)
    }
}

public struct ChatChoiceDTO: Decodable, Sendable {
    public let index: Int?
    public let delta: MessagePayloadDTO?
    public let message: MessagePayloadDTO?
    public let finishReason: String?

    private enum CodingKeys: String, CodingKey {
        case index, delta, message
        case finishReason = "finish_reason"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        index = try container.decodeIfPresent(Int.self, forKey: .index)
        delta = try container.decodeIfPresent(MessagePayloadDTO.self, forKey: .delta)
        message = try container.decodeIfPresent(MessagePayloadDTO.self, forKey: .message)
        finishReason = try container.decodeIfPresent(String.self, forKey: .finishReason)
    }
}

/// Message body that tolerates the field name variations used by reasoner
/// models: `reasoning_content` (DeepSeek), `reasoning` (OpenRouter),
/// `thinking` (Qwen / MiMo) and `content` given either as a string or as an
/// array of `{type, text}` parts.
public struct MessagePayloadDTO: Decodable, Sendable, Hashable {
    public let role: String?
    public let content: String?
    public let reasoning: String?

    private enum CodingKeys: String, CodingKey {
        case role, content, reasoning, thinking
        case reasoningContent = "reasoning_content"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        role = try container.decodeIfPresent(String.self, forKey: .role)
        content = Self.decodeContent(from: container)
        reasoning = Self.firstNonEmpty(
            try? container.decodeIfPresent(String.self, forKey: .reasoningContent),
            try? container.decodeIfPresent(String.self, forKey: .reasoning),
            try? container.decodeIfPresent(String.self, forKey: .thinking)
        )
    }

    public init(role: String? = nil, content: String? = nil, reasoning: String? = nil) {
        self.role = role
        self.content = content
        self.reasoning = reasoning
    }

    private static func decodeContent(from container: KeyedDecodingContainer<CodingKeys>) -> String? {
        if let text = try? container.decodeIfPresent(String.self, forKey: .content) {
            return text
        }
        // Content as an array of parts.
        if let parts = try? container.decodeIfPresent([ContentPartDTO].self, forKey: .content) {
            let joined = parts.compactMap(\.text).joined()
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private static func firstNonEmpty(_ candidates: String?...) -> String? {
        for candidate in candidates {
            if let candidate, !candidate.isEmpty { return candidate }
        }
        return nil
    }
}

public struct ContentPartDTO: Decodable, Sendable, Hashable {
    public let type: String?
    public let text: String?
}

public struct UsageDTO: Decodable, Sendable, Hashable {
    public let promptTokens: Int?
    public let completionTokens: Int?
    public let totalTokens: Int?

    private enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
    }

    public init(promptTokens: Int? = nil, completionTokens: Int? = nil, totalTokens: Int? = nil) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = totalTokens
    }
}

public struct APIErrorDTO: Decodable, Sendable, Hashable {
    public let message: String?
    public let type: String?
    public let code: String?

    private enum CodingKeys: String, CodingKey {
        case message, type, code
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = try container.decodeIfPresent(String.self, forKey: .message)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        // `code` is sometimes an integer.
        if let text = try? container.decodeIfPresent(String.self, forKey: .code) {
            code = text
        } else if let number = try? container.decodeIfPresent(Int.self, forKey: .code) {
            code = String(number)
        } else {
            code = nil
        }
    }
}

// MARK: - Request body

public struct ChatCompletionRequestDTO: Encodable, Sendable {
    public var model: String
    public var messages: [RequestMessageDTO]
    public var stream: Bool
    public var temperature: Double?
    public var topP: Double?
    public var maxTokens: Int?
    public var presencePenalty: Double?
    public var frequencyPenalty: Double?
    public var seed: Int?
    public var stop: [String]?
    public var reasoningEffort: String?
    /// Vendor extension merged from `ModelParameters.extraBody`.
    public var extra: [String: JSONValue]
    public var streamOptions: StreamOptionsDTO?

    private enum CodingKeys: String, CodingKey {
        case model, messages, stream, temperature
        case topP = "top_p"
        case maxTokens = "max_tokens"
        case presencePenalty = "presence_penalty"
        case frequencyPenalty = "frequency_penalty"
        case seed, stop
        case reasoningEffort = "reasoning_effort"
        case streamOptions = "stream_options"
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(model, forKey: .model)
        try container.encode(messages, forKey: .messages)
        try container.encode(stream, forKey: .stream)
        try container.encodeIfPresent(temperature, forKey: .temperature)
        try container.encodeIfPresent(topP, forKey: .topP)
        try container.encodeIfPresent(maxTokens, forKey: .maxTokens)
        try container.encodeIfPresent(presencePenalty, forKey: .presencePenalty)
        try container.encodeIfPresent(frequencyPenalty, forKey: .frequencyPenalty)
        try container.encodeIfPresent(seed, forKey: .seed)
        try container.encodeIfPresent(stop, forKey: .stop)
        try container.encodeIfPresent(reasoningEffort, forKey: .reasoningEffort)
        try container.encodeIfPresent(streamOptions, forKey: .streamOptions)
        // Vendor extensions are written into the same top level object. A second
        // keyed container is required: `container` is keyed by `CodingKeys`, so
        // it cannot take a `DynamicKey` (that was a compile error).
        if !extra.isEmpty {
            var dynamic = encoder.container(keyedBy: DynamicKey.self)
            for (key, value) in extra {
                try dynamic.encode(value, forKey: DynamicKey(key))
            }
        }
    }

    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }

        init(_ value: String) { stringValue = value }
        // `CodingKey` requires these two failable initializers; the unlabeled
        // one above stays for call sites that already hold a non-empty key.
        init?(stringValue: String) { self.init(stringValue) }
        init?(intValue: Int) { self.init(String(intValue)) }
    }
}

public struct StreamOptionsDTO: Encodable, Sendable, Hashable {
    public var includeUsage: Bool

    public init(includeUsage: Bool) {
        self.includeUsage = includeUsage
    }

    private enum CodingKeys: String, CodingKey {
        case includeUsage = "include_usage"
    }
}

public struct RequestMessageDTO: Encodable, Sendable, Hashable {
    public var role: String
    public var content: String

    public init(role: MessageRole, content: String) {
        self.role = role.rawValue
        self.content = content
    }

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}
