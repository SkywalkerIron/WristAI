import Foundation
import Darwin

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
        _ = try Self.validate(url.absoluteString).get()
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
        // `URLComponents(url:)` already carries the query over.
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

    /// Validates both new endpoints and configurations created by older builds.
    public static func validate(_ raw: String) -> Result<URL, APIError> {
        guard let normalized = BaseURLNormalizer(raw) else {
            return .failure(.invalidURL)
        }
        guard let components = URLComponents(url: normalized.url, resolvingAgainstBaseURL: false),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil else {
            return .failure(.invalidURL)
        }
        if components.scheme?.lowercased() == "http", !isLocalHost(host) {
            return .failure(.insecureEndpoint)
        }
        return .success(normalized.url)
    }

    /// Allows local names and literal private, loopback, or link-local addresses.
    public static func isLocalHost(_ host: String) -> Bool {
        let host = host.lowercased()
        guard !host.contains("\0") else { return false }
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        if name == "localhost" || (name.hasSuffix(".local") && name.count > ".local".count) {
            return true
        }

        var bytes = [UInt8](repeating: 0, count: 16)
        if bytes.withUnsafeMutableBytes({ inet_pton(AF_INET, host, $0.baseAddress) }) == 1 {
            switch (bytes[0], bytes[1]) {
            case (10, _), (127, _), (172, 16...31), (192, 168), (169, 254):
                return true
            default:
                return false
            }
        }

        let literal = host.hasPrefix("[") && host.hasSuffix("]") ? host.dropFirst().dropLast() : host[...]
        let address = String(literal.prefix(while: { $0 != "%" }))
        guard bytes.withUnsafeMutableBytes({ inet_pton(AF_INET6, address, $0.baseAddress) }) == 1 else {
            return false
        }
        return (bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1)
            || (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80)
    }
}
