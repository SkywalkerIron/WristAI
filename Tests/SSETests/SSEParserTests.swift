import Foundation
import XCTest

final class SSEParserTests: XCTestCase {
    func testParsesSingleLine() throws {
        var parser = SSEParser()
        let event = parser.feed(line: "data: Hello")
        XCTAssertEqual(event?.data, "Hello")
    }

    func testParsesMultiLineData() throws {
        var parser = SSEParser()
        _ = parser.feed(line: "data: Hello")
        let event = parser.feed(line: "data: World")
        XCTAssertEqual(event?.data, "Hello\nWorld")
    }

    func testParsesEventAndID() throws {
        var parser = SSEParser()
        _ = parser.feed(line: "event: message")
        _ = parser.feed(line: "id: 123")
        let event = parser.feed(line: "data: Hello")
        XCTAssertEqual(event?.event, "message")
        XCTAssertEqual(event?.id, "123")
    }

    func testIgnoresCommentLines() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: ": comment"))
        XCTAssertNil(parser.feed(line: "data: Hello"))
    }

    func testIgnoresUnknownFields() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: "unknown: value"))
        XCTAssertNil(parser.feed(line: "data: Hello"))
    }

    func testParsesDONE() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: "data: [DONE]"))
        XCTAssertTrue(parser.isDone)
    }

    func testFlush() throws {
        var parser = SSEParser()
        _ = parser.feed(line: "data: Hello")
        let event = parser.flush()
        XCTAssertEqual(event?.data, "Hello")
    }

    func testParsesChineseCharacters() throws {
        var parser = SSEParser()
        let event = parser.feed(line: "data: 你好")
        XCTAssertEqual(event?.data, "你好")
    }

    func testParsesEmptyLine() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: ""))
        XCTAssertNil(parser.feed(line: "data: Hello"))
    }

    func testParsesBOM() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: "\u{FEFF}data: Hello"))
        XCTAssertNil(parser.feed(line: "data: Hello"))
    }
}
