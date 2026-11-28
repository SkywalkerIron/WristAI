import Foundation
import XCTest

final class TokenEstimatorTests: XCTestCase {
    func testEstimatesEnglishText() {
        let text = "Hello world"
        let tokens = TokenEstimator.estimate(text)
        XCTAssertEqual(tokens, 3)
    }

    func testEstimatesChineseText() {
        let text = "你好世界"
        let tokens = TokenEstimator.estimate(text)
        XCTAssertEqual(tokens, 4)
    }

    func testEstimatesMixedText() {
        let text = "Hello 你好"
        let tokens = TokenEstimator.estimate(text)
        XCTAssertEqual(tokens, 4)
    }

    func testEstimatesEmptyText() {
        let text = ""
        let tokens = TokenEstimator.estimate(text)
        XCTAssertEqual(tokens, 0)
    }
}
