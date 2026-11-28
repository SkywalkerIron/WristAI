import Foundation

/// Provider adapter seam. `OpenAIClient` implements this today; Anthropic,
/// Gemini and the Responses API can be added later without touching the
/// conversation layer.
public protocol ProviderAdapter: Sendable {
    var name: String { get }
    func fetchModels(provider: APIProvider, apiKey: String) async throws -> [AIModel]
    func stream(request: ChatRequest) -> AsyncThrowingStream<StreamingEvent, Error>
    func complete(request: ChatRequest) async throws -> ChatCompletionResult
    func test(provider: APIProvider, apiKey: String) async throws -> ConnectivityTestResult
}

extension OpenAIClient: ProviderAdapter {
    public var name: String { "openai-compatible" }
}
