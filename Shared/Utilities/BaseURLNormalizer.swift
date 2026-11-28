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
    public enum Endpoint: String, Sendable, Equatable {
        case models = "models"
        case chatCompletions = "chat/completions"
    }

    public let url: URL

    public init?(_ raw: String) {
        var candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return nil }

        // Allow "example.com/v1" without a scheme, default to https. Any other
        // explicit scheme is rejected instead of being prefixed into a bogus
        // "https://ftp://…" URL.
        let lowered = candidate.lowercased()
        if !lowered.hasPrefix("http://") && !lowered.hasPrefix("https://") {
            guard !candidate.contains("://") else { return nil }
            candidate = "https://" + candidate
        }

        guard let parsed = URL(string: candidate), parsed.host != nil else {
            return nil
        }
        self.init(url: parsed)
    }

    public init(url: URL) {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            self.url = url
            return
        }
        // Only the path is trimmed. Stripping trailing slashes from
        // `absoluteString` corrupted query values that end with "/".
        components.percentEncodedPath = Self.trimmedPath(components.percentEncodedPath)
        components.fragment = nil
        self.url = components.url ?? url
    }

    /// Absolute URL for an endpoint, without duplicating an existing `/v1`.
    ///
    /// Throws `APIError.invalidURL` when the endpoint cannot be constructed
    /// instead of silently falling back to the base URL (which would send the
    /// request to the wrong path).
    public func endpointURL(for endpoint: Endpoint) throws -> URL {
        // `URL` has no `percentEncodedPath`; that property lives on
        // `URLComponents`, so read it back through a fresh parse and fall back
        // to the decoded path only if the URL cannot be decomposed.
        let basePath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath
            ?? url.path

        // A pasted full endpoint should not get another version/path suffix.
        if endpoint == .chatCompletions && basePath.hasSuffix("/chat/completions") { return url }
        if endpoint == .models && basePath.hasSuffix("/models") { return url }

        // The *other* endpoint of a pasted endpoint URL still has to resolve
        // correctly: "…/v1/models" + chat/completions → "…/v1/chat/completions",
        // not "…/v1/models/v1/chat/completions".
        var rootPath = basePath
        for suffix in ["/chat/completions", "/models"] where rootPath.hasSuffix(suffix) {
            rootPath.removeLast(suffix.count)
            break
        }

        let lastSegment = rootPath.split(separator: "/").last.map(String.init) ?? ""
        let needsVersionPrefix = !Self.isVersionSegment(lastSegment)
        let prefix = needsVersionPrefix ? rootPath + "/v1" : rootPath

        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host != nil else {
            throw APIError.invalidURL
        }
        // A relative URL has no scheme; default to https like `init?` does.
        if components.scheme == nil { components.scheme = "https" }
        // `URLComponents(url:)` already carries user, password and query over.
        // The path must be written in its percent-encoded form: assigning the
        // decoded `url.path` would double-encode spaces and other escapes.
        components.percentEncodedPath = prefix + "/" + endpoint.rawValue
        components.fragment = nil
        guard let result = components.url else { throw APIError.invalidURL }
        return result
    }

    /// Non-throwing compatibility wrapper. New code should call
    /// `endpointURL(for:)` so construction failures surface as
    /// `APIError.invalidURL`; this wrapper is kept for existing call sites.
    public func endpoint(for endpoint: Endpoint) -> URL {
        do {
            return try endpointURL(for: endpoint)
        } catch {
            // Unreachable for URLs accepted by `init`; fail loudly in debug
            // builds instead of silently requesting the base URL.
            assertionFailure("BaseURLNormalizer could not build \(endpoint.rawValue): \(error)")
            return url
        }
    }

    /// `v1`, `v1beta`, `v3`, `v4` … are version segments, not custom paths.
    private static func isVersionSegment(_ segment: String) -> Bool {
        guard segment.first?.lowercased() == "v" else { return false }
        let rest = segment.dropFirst()
        guard let first = rest.first, first.isNumber else { return false }
        return rest.allSatisfy { $0.isNumber || $0.isLetter }
    }

    private static func trimmedPath(_ path: String) -> String {
        var result = path
        while result.hasSuffix("/") { result.removeLast() }
        return result
    }

    /// The root URL shown back to the user in the provider editor.
    public var displayURL: URL { url }

    /// Whether the URL uses plain HTTP. Self-hosted / LAN endpoints are a
    /// first-class use case, so this is allowed everywhere — the provider
    /// editor only warns that the key travels unencrypted.
    public var isInsecure: Bool {
        url.scheme?.lowercased() == "http"
    }

    /// Whether the URL is plain HTTP *and* loopback (the lowest-risk case).
    public var isInsecureLoopback: Bool {
        isInsecure && Self.isLoopback(url)
    }

    public static func isLoopback(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    /// Validates a URL for saving.
    ///
    /// Plain `http://` is accepted for any host (LAN boxes, reverse proxies,
    /// local Ollama / vLLM): the app relaxes ATS with `NSAllowsArbitraryLoads`
    /// and the editor shows an "unencrypted" warning instead of blocking the
    /// save. Only schemes `URLSession` cannot use are rejected.
    public static func validate(_ raw: String) -> Result<URL, APIError> {
        guard let normalized = BaseURLNormalizer(raw) else {
            return .failure(.invalidBaseURL(raw))
        }
        guard let scheme = normalized.url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return .failure(.invalidBaseURL(raw))
        }
        return .success(normalized.url)
    }
}
