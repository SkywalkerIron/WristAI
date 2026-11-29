import Foundation

/// Seam between the API client and `URLSession`, so unit tests can inject a
/// mock transport without touching the network stack.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    func bytes(for request: URLRequest) async throws -> URLSession.AsyncBytes
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        self.session = session ?? URLSession(
            configuration: .ephemeral,
            delegate: RejectRedirects(),
            delegateQueue: nil
        )
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        return (data, http)
    }

    public func bytes(for request: URLRequest) async throws -> URLSession.AsyncBytes {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            // Drain the (short) error body so the user sees the server's message.
            var raw: [UInt8] = []
            for try await byte in bytes {
                raw.append(byte)
                if raw.count > 65_536 { break }
            }
            let detail = request.redactingCredential(in: String(decoding: raw, as: UTF8.self))
            throw APIError.from(status: http.statusCode, body: detail)
        }
        return bytes
    }
}


// Base URLs are user-configured. Redirects must not forward credentials to a
// different origin or resubmit a billable completion.
private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

extension URLRequest {
    func redactingCredential(in text: String) -> String {
        let authorization = value(forHTTPHeaderField: "Authorization") ?? ""
        let key = authorization.hasPrefix("Bearer ") ? String(authorization.dropFirst(7)) : ""
        return SecretRedactor.redact(text, credential: key)
    }
}
