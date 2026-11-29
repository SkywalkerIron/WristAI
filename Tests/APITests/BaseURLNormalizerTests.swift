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

    func testRejectsPublicPlainHTTPIncludingSavedProviders() throws {
        for address in [
            "http://example.com", "http://8.8.8.8", "http://172.32.0.1",
            "http://172.15.0.1", "http://192.169.0.1", "http://[2001:db8::1]", "http://localhost.example"
        ] {
            XCTAssertThrowsError(try BaseURLNormalizer.validate(address).get()) {
                XCTAssertEqual($0 as? APIError, .insecureEndpoint)
            }
            let savedURL = try XCTUnwrap(URL(string: address))
            XCTAssertThrowsError(try BaseURLNormalizer(url: savedURL).endpointURL(for: .chatCompletions))
        }
    }

    func testLocalPlainHTTPPreservesHostPortAndVersion() throws {
        let roots = [
            "http://192.168.1.10:11434", "http://192.168.1.10:11434/v1",
            "http://10.0.0.5:8000/v1", "http://172.20.0.1:8080",
            "http://localhost:1234/v1", "http://mac.local:8080/v1",
            "http://127.0.0.2:1234", "http://169.254.1.2:1234",
            "http://[::1]:1234", "http://[fe80::1]:1234/v1"
        ]
        for root in roots {
            let url = try BaseURLNormalizer.validate(root + "/").get()
            XCTAssertEqual(url.absoluteString, root)
            let prefix = root.hasSuffix("/v1") ? root : root + "/v1"
            let normalizer = BaseURLNormalizer(url: url)
            XCTAssertEqual(try normalizer.endpointURL(for: .models).absoluteString, prefix + "/models")
            XCTAssertEqual(try normalizer.endpointURL(for: .chatCompletions).absoluteString, prefix + "/chat/completions")
        }
    }

    func testLocalConnectionFailurePointsToPrivacySettings() throws {
        let url = try XCTUnwrap(URL(string: "http://192.168.1.10:11434"))
        let failure = APIError.from(URLError(.notConnectedToInternet), endpoint: url)
        XCTAssertEqual(failure, .localNetworkUnavailable)
        XCTAssertTrue(failure.errorDescription.contains("设置 → 隐私与安全性 → 本地网络"))
        XCTAssertEqual(APIError.from(URLError(.timedOut), endpoint: url), .localNetworkUnavailable)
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
