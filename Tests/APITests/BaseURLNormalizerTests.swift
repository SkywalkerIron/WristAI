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

    func testAllowsPlainHTTP() throws {
        // 自建端点（局域网 / 反代 / ollama）常用 http，不再拦在保存前；
        // 明文风险由编辑器里的警告提示。
        let result = BaseURLNormalizer.validate("http://example.com")
        XCTAssertTrue(result.isSuccess)
        if case .success(let url) = result {
            XCTAssertEqual(url.absoluteString, "http://example.com")
        }
    }

    func testAllowsLoopbackHTTP() throws {
        let result = BaseURLNormalizer.validate("http://localhost:1234")
        XCTAssertTrue(result.isSuccess)
    }

    func testAllowsLoopbackIPHTTP() throws {
        let result = BaseURLNormalizer.validate("http://127.0.0.1:8080")
        XCTAssertTrue(result.isSuccess)
    }
}

extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }

    var isFailure: Bool { !isSuccess }
}
