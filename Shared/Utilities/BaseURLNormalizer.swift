import Foundation

/// Normalises user supplied base URLs and builds endpoint URLs.
///
/// Users paste all of these and expect them to work:
///
/// ```
/// https://api.example.com
/// https://api.example.com/
/// https://api.example.com/v1
/// https://api.example.com/v1/
/// https://api.example.com/custom/v1
/// ```
///
/// `endpoint(for: .chatCompletions)` must never produce `/v1/v1/...`.
public struct BaseURLNormalizer: Sendable {
    public enum Endpoint: String, Sendable {
        case models = "models"
        case chatCompletions = "chat/completions"
    }

    public let url: URL

    public init?(_ raw: String) {
        var candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return nil }

        // Allow "example.com/v1" without a scheme, default to https.
        if !candidate.lowercased().hasPrefix("http://")
            && !candidate.lowercased().hasPrefix("https://") {
            candidate = "https://" + candidate
        }

        // Strip a trailing slash so components never contain an empty segment.
        while candidate.hasSuffix("/") {
            candidate.removeLast()
        }
        guard !candidate.isEmpty, let url = URL(string: candidate), url.host != nil else {
            return nil
        }
        self.url = url
    }

    public init(url: URL) {
        var text = url.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        self.url = URL(string: text) ?? url
    }

    /// Absolute URL for an endpoint, without duplicating an existing `/v1`.
    public func endpoint(for endpoint: Endpoint) -> URL {
        let path = url.path
        let needsVersionPrefix = !path.hasSuffix("/v1")
        var components = URLComponents()
        components.scheme = url.scheme ?? "https"
        components.host = url.host
        components.port = url.port
        components.query = url.query
        let basePath = path.isEmpty ? "" : path
        let prefix = needsVersionPrefix ? basePath + "/v1" : basePath
        components.percentEncodedPath = prefix + "/" + endpoint.rawValue
        return components.url ?? url
    }

    /// The root URL shown back to the user in the provider editor.
    public var displayURL: URL { url }

    /// Whether the URL uses plain HTTP. Only allowed for loopback hosts.
    public var isInsecureLoopback: Bool {
        guard url.scheme?.lowercased() == "http" else { return false }
        return Self.isLoopback(url)
    }

    public static func isLoopback(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    /// Validates a URL for saving. Rejects non-loopback HTTP so the app never
    /// needs a global ATS exception.
    public static func validate(_ raw: String) -> Result<URL, APIError> {
        guard let normalized = BaseURLNormalizer(raw) else {
            return .failure(.invalidBaseURL(raw))
        }
        if normalized.url.scheme?.lowercased() == "http" && !isLoopback(normalized.url) {
            return .failure(.invalidBaseURL("仅允许 https:// 地址，本机地址除外"))
        }
        return .success(normalized.url)
    }
}
