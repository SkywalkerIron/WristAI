import Foundation

/// Events emitted while a chat completion is streaming.
public enum StreamingEvent: Equatable, Sendable {
    /// Incremental chain-of-thought text.
    case reasoningDelta(String)
    /// Incremental answer text.
    case contentDelta(String)
    /// Usage statistics reported at the end of the stream.
    case usage(totalTokens: Int?)
    /// Stream finished normally.
    case finished(finishReason: String?)
    /// The stream failed. Terminal event.
    case failed(APIError)
}

/// Non-streaming completion result.
public struct ChatCompletionResult: Equatable, Sendable {
    public var content: String
    public var reasoningContent: String?
    public var finishReason: String?
    public var totalTokens: Int?

    public init(
        content: String,
        reasoningContent: String? = nil,
        finishReason: String? = nil,
        totalTokens: Int? = nil
    ) {
        self.content = content
        self.reasoningContent = reasoningContent
        self.finishReason = finishReason
        self.totalTokens = totalTokens
    }
}

/// Result of a provider connectivity probe.
public struct ConnectivityTestResult: Equatable, Sendable {
    public var latencyMilliseconds: Int?
    public var modelCount: Int
    public var message: String?

    public init(latencyMilliseconds: Int?, modelCount: Int, message: String? = nil) {
        self.latencyMilliseconds = latencyMilliseconds
        self.modelCount = modelCount
        self.message = message
    }
}
