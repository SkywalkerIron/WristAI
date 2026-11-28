import Foundation

/// Seam between the API client and `URLSession`, so unit tests can inject a
/// mock transport without touching the network stack.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    func bytes(for request: URLRequest) async throws -> URLSession.AsyncBytes
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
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
            throw APIError.from(status: http.statusCode, body: String(decoding: raw, as: UTF8.self))
        }
        return bytes
    }
}
