import Foundation

/// Provider adapter seam. `OpenAIClient` implements this today; Anthropic,
/// Gemini and the Responses API can be added later without touching the
/// conversation layer.
///
/// This refines `AIChatProviding` instead of repeating its requirements, so the
/// two protocols cannot drift apart: an adapter is a chat provider that also
/// carries a stable `name`.
public protocol ProviderAdapter: AIChatProviding {
    var name: String { get }
}

extension OpenAIClient: ProviderAdapter {
    public var name: String { "openai-compatible" }
}
