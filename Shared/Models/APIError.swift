import Foundation

/// Errors surfaced by the networking layer. Everything is `Equatable` so view
/// models and tests can compare outcomes without matching on `Error` existentials.
public enum APIError: Error, Equatable, Sendable {
    case invalidBaseURL(String)
    case invalidURL
    case missingAPIKey
    case invalidResponse
    case http(status: Int, message: String?)
    case unauthorized
    case forbidden
    case modelNotFound(String)
    case rateLimited
    case insufficientQuota
    case network(String)
    case timeout
    case cancelled
    case decodingFailed(String)
    case streamInterrupted
    case noModelsAvailable
    case payloadTooLarge
    case notConfigured
    case relayUnavailable

    /// Short, human readable description. Never contains the API key.
    public var errorDescription: String {
        switch self {
        case .invalidBaseURL(let raw):
            return "API 地址无法解析：\(raw)"
        case .invalidURL:
            return "API 地址格式不正确"
        case .missingAPIKey:
            return "尚未配置 API Key"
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
        case .relayUnavailable:
            return "iPhone 当前不可达，无法使用中继"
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
    public static func from(status: Int, body: String?) -> APIError {
        switch status {
        case 401:
            return .unauthorized
        case 403:
            return .forbidden
        case 404:
            if let body, body.localizedCaseInsensitiveContains("model") {
                return .modelNotFound("unknown")
            }
            return .http(status: status, message: trimmed(body))
        case 408:
            return .timeout
        case 413:
            return .payloadTooLarge
        case 429:
            if let body, body.localizedCaseInsensitiveContains("quota")
                || body.localizedCaseInsensitiveContains("insufficient")
                || body.localizedCaseInsensitiveContains("余额") {
                return .insufficientQuota
            }
            return .rateLimited
        case 500...599:
            return .http(status: status, message: trimmed(body))
        default:
            return .http(status: status, message: trimmed(body))
        }
    }

    public static func from(_ error: Error) -> APIError {
        if let apiError = error as? APIError { return apiError }
        if error is CancellationError { return .cancelled }
        #if canImport(FoundationNetworking)
        return .network(error.localizedDescription)
        #else
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return .cancelled
            case .timedOut:
                return .timeout
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return .network(urlError.localizedDescription)
            default:
                return .network(urlError.localizedDescription)
            }
        }
        if error is DecodingError {
            return .decodingFailed(String(describing: error))
        }
        return .network(error.localizedDescription)
        #endif
    }

    private static func trimmed(_ body: String?) -> String? {
        guard let body else { return nil }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(300))
    }
}
