import Foundation

/// Generation parameters that are attached to a `chat/completions` request.
///
/// Every field is optional: an `nil` value means "do not send the field", which
/// keeps the client compatible with services that reject unknown or unsupported
/// parameters. `extraBody` is merged verbatim into the request body.
public struct ModelParameters: Codable, Hashable, Sendable {
    public var temperature: Double?
    public var topP: Double?
    public var maxTokens: Int?
    public var presencePenalty: Double?
    public var frequencyPenalty: Double?
    public var seed: Int?
    public var stop: [String]?
    /// Vendor specific reasoning switch, e.g. `"low"`, `"medium"`, `"high"`.
    public var reasoningEffort: String?
    /// Vendor specific thinking toggle (Qwen / DeepSeek style `"enable_thinking"`).
    public var enableThinking: Bool?
    /// Arbitrary JSON merged into the request body.
    public var extraBody: [String: JSONValue]

    public init(
        temperature: Double? = nil,
        topP: Double? = nil,
        maxTokens: Int? = nil,
        presencePenalty: Double? = nil,
        frequencyPenalty: Double? = nil,
        seed: Int? = nil,
        stop: [String]? = nil,
        reasoningEffort: String? = nil,
        enableThinking: Bool? = nil,
        extraBody: [String: JSONValue] = [:]
    ) {
        self.temperature = temperature
        self.topP = topP
        self.maxTokens = maxTokens
        self.presencePenalty = presencePenalty
        self.frequencyPenalty = frequencyPenalty
        self.seed = seed
        self.stop = stop
        self.reasoningEffort = reasoningEffort
        self.enableThinking = enableThinking
        self.extraBody = extraBody
    }

    public static let `default` = ModelParameters()

    /// Returns a copy of `base` where every field set on `override` wins.
    public func merged(over base: ModelParameters) -> ModelParameters {
        var result = base
        if let temperature { result.temperature = temperature }
        if let topP { result.topP = topP }
        if let maxTokens { result.maxTokens = maxTokens }
        if let presencePenalty { result.presencePenalty = presencePenalty }
        if let frequencyPenalty { result.frequencyPenalty = frequencyPenalty }
        if let seed { result.seed = seed }
        if let stop { result.stop = stop }
        if let reasoningEffort { result.reasoningEffort = reasoningEffort }
        if let enableThinking { result.enableThinking = enableThinking }
        if !extraBody.isEmpty { result.extraBody.merge(extraBody) { _, new in new } }
        return result
    }

    public var isEmpty: Bool {
        temperature == nil && topP == nil && maxTokens == nil
            && presencePenalty == nil && frequencyPenalty == nil && seed == nil
            && (stop?.isEmpty ?? true) && reasoningEffort == nil
            && enableThinking == nil && extraBody.isEmpty
    }
}
