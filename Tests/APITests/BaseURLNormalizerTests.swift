import Foundation
import XCTest

final class BaseURLNormalizerTests: XCTestCase {
    func testNormalizesPlainDomain() throws {
        let normalizer = BaseURLNormalizer("example.com")
        XCTAssertEqual(normalizer?.url.absoluteString, "https://example.com")
    }

    func testStripsTrailingSlash() throws {
        let normalizer = BaseURLNormalizer("https://example.com/")
        XCTAssertEqual(normalizer?.url.absoluteString, "https://example.com")
    }

    func testKeepsV1Path() throws {
        let normalizer = BaseURLNormalizer("https://example.com/v1")
        XCTAssertEqual(normalizer?.url.absoluteString, "https://example.com/v1")
    }

    func testChatEndpointDoesNotDuplicateV1() throws {
        let normalizer = BaseURLNormalizer("https://example.com/v1")!
        XCTAssertEqual(normalizer.endpoint(for: .chatCompletions).absoluteString,
                       "https://example.com/v1/chat/completions")
    }

    func testChatEndpointAddsV1() throws {
        let normalizer = BaseURLNormalizer("https://example.com")!
        XCTAssertEqual(normalizer.endpoint(for: .chatCompletions).absoluteString,
                       "https://example.com/v1/chat/completions")
    }

    func testModelsEndpointAddsV1() throws {
        let normalizer = BaseURLNormalizer("https://example.com")!
        XCTAssertEqual(normalizer.endpoint(for: .models).absoluteString,
                       "https://example.com/v1/models")
    }

    func testCustomPathIsPreserved() throws {
        let normalizer = BaseURLNormalizer("https://example.com/custom/v1")!
        XCTAssertEqual(normalizer.endpoint(for: .chatCompletions).absoluteString,
                       "https://example.com/custom/v1/chat/completions")
    }

    func testRejectsInvalidURL() throws {
        XCTAssertNil(BaseURLNormalizer("not a url"))
        XCTAssertNil(BaseURLNormalizer(""))
    }

    func testRejectsPlainHTTPIncludingSavedProviders() throws {
        for address in ["http://example.com", "http://localhost:1234", "http://127.0.0.1:8080"] {
            XCTAssertThrowsError(try BaseURLNormalizer.validate(address).get()) {
                XCTAssertEqual($0 as? APIError, .insecureEndpoint)
            }
            let savedURL = try XCTUnwrap(URL(string: address))
            XCTAssertThrowsError(try BaseURLNormalizer(url: savedURL).endpointURL(for: .chatCompletions))
        }
    }

    func testRejectsCredentialsAndQueryStringsInBaseURL() {
        XCTAssertTrue(BaseURLNormalizer.validate("https://user:password@example.com").isFailure)
        XCTAssertTrue(BaseURLNormalizer.validate("https://example.com/v1?key=secret").isFailure)
    }

}

extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }

    var isFailure: Bool { !isSuccess }
}
