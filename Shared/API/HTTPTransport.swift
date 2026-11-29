import Foundation

/// Seam between the API client and `URLSession`, so unit tests can inject a
/// mock transport without touching the network stack.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    func bytes(for request: URLRequest) async throws -> HTTPResponseBytes
}


/// Keeps URLSession's pull-based byte iteration while allowing fixture streams.
public enum HTTPResponseBytes: AsyncSequence, Sendable {
    case urlSession(URLSession.AsyncBytes)
    case injected(AsyncThrowingStream<UInt8, Error>)

    public enum AsyncIterator: AsyncIteratorProtocol {
        case urlSession(URLSession.AsyncBytes.AsyncIterator)
        case injected(AsyncThrowingStream<UInt8, Error>.AsyncIterator)

        public mutating func next() async throws -> UInt8? {
            switch self {
            case .urlSession(var iterator):
                let byte = try await iterator.next()
                self = .urlSession(iterator)
                return byte
            case .injected(var iterator):
                let byte = try await iterator.next()
                self = .injected(iterator)
                return byte
            }
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        switch self {
        case .urlSession(let bytes): return .urlSession(bytes.makeAsyncIterator())
        case .injected(let bytes): return .injected(bytes.makeAsyncIterator())
        }
    }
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

    public func bytes(for request: URLRequest) async throws -> HTTPResponseBytes {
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
            throw APIError.from(status: http.statusCode, body: detail, hasAPIKey: request.hasAPIKey)
        }
        return .urlSession(bytes)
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
    var hasAPIKey: Bool { value(forHTTPHeaderField: "Authorization") != nil }


    func redactingCredential(in text: String) -> String {
        let authorization = value(forHTTPHeaderField: "Authorization") ?? ""
        let key = authorization.hasPrefix("Bearer ") ? String(authorization.dropFirst(7)) : ""
        return SecretRedactor.redact(text, credential: key)
    }
}
