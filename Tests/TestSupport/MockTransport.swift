import Foundation
import XCTest

/// Records HTTP requests and supplies fixture data or SSE bytes.
final class MockTransport: HTTPTransport, @unchecked Sendable {
    enum Failure: Error, Equatable {
        case noStubbedResponse
    }

    var dataResponse: (Data, HTTPURLResponse)?
    var error: Error?
    var streamResponse: HTTPResponseBytes?

    /// Every request that reached the transport, in order. Lets tests assert on
    /// the resolved URL, method and headers without a real network stack.
    private(set) var recordedRequests: [URLRequest] = []

    init(data: (Data, HTTPURLResponse)? = nil, error: Error? = nil, stream: HTTPResponseBytes? = nil) {
        self.dataResponse = data
        self.error = error
        self.streamResponse = stream
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        recordedRequests.append(request)
        if let error { throw error }
        guard let dataResponse else { throw Failure.noStubbedResponse }
        return dataResponse
    }

    func bytes(for request: URLRequest) async throws -> HTTPResponseBytes {
        recordedRequests.append(request)
        if let error { throw error }
        guard let streamResponse else { throw Failure.noStubbedResponse }
        return streamResponse
    }
}
