import Foundation
import XCTest

final class MockTransport: HTTPTransport {
    var dataResponse: (Data, HTTPURLResponse)?
    var bytesResponse: URLSession.AsyncBytes?
    var error: Error?

    init(data: (Data, HTTPURLResponse)? = nil, bytes: URLSession.AsyncBytes? = nil, error: Error? = nil) {
        self.dataResponse = data
        self.bytesResponse = bytes
        self.error = error
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if let error { throw error }
        return dataResponse!
    }

    func bytes(for request: URLRequest) async throws -> URLSession.AsyncBytes {
        if let error { throw error }
        return bytesResponse!
    }
}
