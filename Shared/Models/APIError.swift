import Foundation

/// Errors surfaced by the networking layer. Everything is `Equatable` so view
/// models and tests can compare outcomes without matching on `Error` existentials.
public enum APIError: Error, Equatable, Sendable {
    case invalidBaseURL(String)
    case invalidURL
    case insecureEndpoint
    case missingAPIKey
    case invalidResponse
    case http(status: Int, message: String?)
    case unauthorized
    case forbidden
    case modelNotFound(String)
    case rateLimited
    case insufficientQuota
    case network(String)
    case localNetworkUnavailable
    case timeout
    case cancelled
    case decodingFailed(String)
    case streamInterrupted
    case noModelsAvailable
    case payloadTooLarge
    case notConfigured
    case syncPeerUnavailable

    /// Short, human readable description. Never contains the API key.
    public var errorDescription: String {
        switch self {
        case .invalidBaseURL(let raw):
            return "API 地址无法解析：\(raw)"
        case .invalidURL:
            return "API 地址格式不正确。请填写不含账号、密码或查询参数的 Base URL。"
        case .insecureEndpoint:
            return "公网地址请使用 https://"
        case .missingAPIKey:
            #if os(watchOS)
            return "该服务需要 API Key。请在 iPhone 的「手表」页点「立即同步配置」，也可以在手表上手动填写。"
            #else
            return "该服务需要 API Key，请在服务设置里填写"
            #endif
        case .invalidResponse:
            return "服务器返回了无法识别的内容"
        case .http(let status, let message):
            if let message, !message.isEmpty {
                return "请求失败（HTTP \(status)）：\(message)"
            }
            return "请求失败（HTTP \(status)）"
        case .unauthorized:
            return "API Key 无效或已过期"
        case .forbidden:
            return "没有权限访问该模型或接口"
        case .modelNotFound(let model):
            return "模型不存在或不可用：\(model)"
        case .rateLimited:
            return "请求过于频繁，请稍后再试"
        case .insufficientQuota:
            return "账户余额或额度不足"
        case .network(let detail):
            return "网络连接失败：\(detail)"
        case .localNetworkUnavailable:
            return "无法连接局域网服务。请在设置 → 隐私与安全性 → 本地网络中允许 WristAI，并检查服务地址和设备网络。"
        case .timeout:
            return "请求超时"
        case .cancelled:
            return "已取消"
        case .decodingFailed(let detail):
            return "响应解析失败：\(detail)"
        case .streamInterrupted:
            return "回复中断，连接已断开"
        case .noModelsAvailable:
            return "该服务没有返回可用模型"
        case .payloadTooLarge:
            return "请求内容过大，请缩短上下文"
        case .notConfigured:
            return "尚未配置 API 服务"
        case .syncPeerUnavailable:
            return "对端当前不可达。请在两台设备上打开 WristAI 后重试同步。"
        }
    }

    /// Retry hint. Chat requests are deliberately not auto retried; this flag is
    /// only used for `/models` and connectivity tests.
    public var isRetryable: Bool {
        switch self {
        case .rateLimited, .timeout, .network:
            return true
        case .http(let status, _):
            return status >= 500
        default:
            return false
        }
    }

    /// Maps an HTTP status plus response body onto a typed error.
    public static func from(status: Int, body: String?, hasAPIKey: Bool = true) -> APIError {
        if !hasAPIKey && (status == 401 || status == 403) { return .missingAPIKey }
        switch status {
        case 400, 422:
            // Proxies and some compatible servers report protocol level
            // failures as 400/422 instead of 401/404/413.
            if let kind = classify(body: body) {
                switch kind {
                case .model: return .modelNotFound("unknown")
                case .authentication: return hasAPIKey ? .unauthorized : .missingAPIKey
                case .quota: return .insufficientQuota
                case .contextLength: return .payloadTooLarge
                }
            }
            return .http(status: status, message: trimmed(body))
        case 401:
            return .unauthorized
        case 402:
            // "Payment Required" — the account is out of credit.
            return .insufficientQuota
        case 403:
            return .forbidden
        case 404:
            if let body, body.localizedCaseInsensitiveContains("model") {
                return .modelNotFound("unknown")
            }
            return .http(status: status, message: trimmed(body))
        case 408, 504:
            return .timeout
        case 413:
            return .payloadTooLarge
        case 429:
            if let body, body.localizedCaseInsensitiveContains("quota")
                || body.localizedCaseInsensitiveContains("insufficient")
                || body.localizedCaseInsensitiveContains("余额")
                || body.localizedCaseInsensitiveContains("credit") {
                return .insufficientQuota
            }
            return .rateLimited
        case 500...599:
            return .http(status: status, message: trimmed(body))
        default:
            return .http(status: status, message: trimmed(body))
        }
    }

    private enum BodyKind {
        case model
        case authentication
        case quota
        case contextLength
    }

    /// Best-effort classification of an error body. Only used for statuses
    /// whose meaning depends on the payload (400/422), so a plain "not found"
    /// page cannot be misread as an authentication failure.
    private static func classify(body: String?) -> BodyKind? {
        guard let body else { return nil }
        let lower = body.lowercased()
        let mentionsModel = lower.contains("model")
        if mentionsModel
            && (lower.contains("not found")
                || lower.contains("does not exist")
                || lower.contains("unknown")
                || lower.contains("not available")
                || lower.contains("invalid model")
                || lower.contains("unsupported model")) {
            return .model
        }
        if lower.contains("invalid api key")
            || lower.contains("incorrect api key")
            || lower.contains("invalid_api_key")
            || lower.contains("authentication") {
            return .authentication
        }
        if lower.contains("quota")
            || lower.contains("insufficient")
            || lower.contains("余额")
            || lower.contains("credit") {
            return .quota
        }
        if lower.contains("context length")
            || lower.contains("context_length")
            || lower.contains("maximum context")
            || lower.contains("too many tokens")
            || lower.contains("request too large") {
            return .contextLength
        }
        return nil
    }

    public static func from(_ error: Error) -> APIError {
        if let apiError = error as? APIError { return apiError }
        if error is CancellationError { return .cancelled }
        if error is DecodingError {
            return .decodingFailed(String(describing: error))
        }
        #if canImport(FoundationNetworking)
        return .network(error.localizedDescription)
        #else
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return .cancelled
            case .timedOut:
                return .timeout
            case .badURL, .unsupportedURL:
                return .invalidURL
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return .network(urlError.localizedDescription)
            default:
                return .network(urlError.localizedDescription)
            }
        }
        return .network(error.localizedDescription)
        #endif
    }

    static func from(_ error: Error, endpoint: URL?) -> APIError {
        let mapped = from(error)
        guard let host = endpoint?.host, BaseURLNormalizer.isLocalHost(host) else { return mapped }
        switch mapped {
        case .network, .timeout:
            return .localNetworkUnavailable
        default:
            return mapped
        }
    }

    private static func trimmed(_ body: String?) -> String? {
        guard let body else { return nil }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Provider error bodies sometimes echo the submitted credential
        // ("Incorrect API key provided: sk-..."). This text is shown in the UI
        // and written to the log ring buffer, so redact it at the single funnel
        // every HTTP error passes through.
        return String(SecretRedactor.redact(trimmed).prefix(300))
    }
}

// MARK: - NSError bridging

/// `Error.localizedDescription` (used by the UI for errors that are not
/// matched explicitly) must return the same Chinese text as `errorDescription`.
///
/// `LocalizedError` cannot be used here without breaking the public API:
/// its requirement is `String?`, and a non-optional `String` witness is only
/// accepted for `@objc` protocols. `CustomNSError` supplies the same
/// `NSLocalizedDescriptionKey` during NSError bridging while `errorDescription`
/// stays non-optional for existing log interpolations.
extension APIError: CustomNSError {
    public static var errorDomain: String { "com.wristai.apierror" }

    /// Stable numeric code for logs and crash reports.
    public var errorCode: Int {
        switch self {
        case .invalidBaseURL: return 1
        case .invalidURL: return 2
        case .insecureEndpoint: return 20
        case .missingAPIKey: return 3
        case .invalidResponse: return 4
        case .http: return 5
        case .unauthorized: return 6
        case .forbidden: return 7
        case .modelNotFound: return 8
        case .rateLimited: return 9
        case .insufficientQuota: return 10
        case .network: return 11
        case .localNetworkUnavailable: return 21
        case .timeout: return 12
        case .cancelled: return 13
        case .decodingFailed: return 14
        case .streamInterrupted: return 15
        case .noModelsAvailable: return 16
        case .payloadTooLarge: return 17
        case .notConfigured: return 18
        case .syncPeerUnavailable: return 19
        }
    }

    public var errorUserInfo: [String: Any] {
        [NSLocalizedDescriptionKey: errorDescription]
    }
}

/// Makes `String(describing: error)` / `AppLogger.error(_:)` print the same
/// Chinese text instead of the raw case name.
extension APIError: CustomStringConvertible {
    public var description: String { errorDescription }
}
