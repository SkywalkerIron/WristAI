import Foundation
import XCTest

/// Stub `HTTPTransport` for the request/response (data) path.
///
/// `bytes(for:)` deliberately cannot be stubbed: `URLSession.AsyncBytes` has no
/// public initialiser, so `OpenAIClient.stream(request:)` cannot be exercised
/// through this seam. The streaming pipeline is covered at the parser level
/// instead — see `Tests/SSETests/SSEStreamPipelineTests.swift` and the gap
/// documented in `Docs/TEST_PLAN.md`.
final class MockTransport: HTTPTransport, @unchecked Sendable {
    enum Failure: Error, Equatable {
        case noStubbedResponse
        case streamingNotStubbable
    }

    var dataResponse: (Data, HTTPURLResponse)?
    var error: Error?

    /// Every request that reached the transport, in order. Lets tests assert on
    /// the resolved URL, method and headers without a real network stack.
    private(set) var recordedRequests: [URLRequest] = []

    init(data: (Data, HTTPURLResponse)? = nil, error: Error? = nil) {
        self.dataResponse = data
        self.error = error
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        recordedRequests.append(request)
        if let error { throw error }
        guard let dataResponse else { throw Failure.noStubbedResponse }
        return dataResponse
    }

    func bytes(for request: URLRequest) async throws -> URLSession.AsyncBytes {
        recordedRequests.append(request)
        if let error { throw error }
        throw Failure.streamingNotStubbable
    }
}
