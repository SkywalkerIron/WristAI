import Foundation
import XCTest

final class SSEParserTests: XCTestCase {
    func testParsesSingleLine() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: "data: Hello"))
        let event = parser.feed(line: "")
        XCTAssertEqual(event?.data, "Hello")
    }

    func testParsesMultiLineData() throws {
        var parser = SSEParser()
        _ = parser.feed(line: "data: Hello")
        _ = parser.feed(line: "data: World")
        let event = parser.feed(line: "")
        XCTAssertEqual(event?.data, "Hello\nWorld")
    }

    func testParsesEventAndID() throws {
        var parser = SSEParser()
        _ = parser.feed(line: "event: message")
        _ = parser.feed(line: "id: 123")
        _ = parser.feed(line: "data: Hello")
        let event = parser.feed(line: "")
        XCTAssertEqual(event?.event, "message")
        XCTAssertEqual(event?.id, "123")
    }

    func testIgnoresCommentLines() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: ": comment"))
        XCTAssertNil(parser.feed(line: "data: Hello"))
        XCTAssertEqual(parser.feed(line: "")?.data, "Hello")
    }

    func testIgnoresUnknownFields() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: "unknown: value"))
        XCTAssertNil(parser.feed(line: "data: Hello"))
        XCTAssertEqual(parser.feed(line: "")?.data, "Hello")
    }

    func testParsesDONE() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: "data: [DONE]"))
        XCTAssertFalse(parser.isDone)
        XCTAssertEqual(parser.feed(line: "")?.data, "[DONE]")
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
        _ = parser.feed(line: "data: 你好")
        let event = parser.feed(line: "")
        XCTAssertEqual(event?.data, "你好")
    }

    func testParsesEmptyLine() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: ""))
        XCTAssertNil(parser.feed(line: "data: Hello"))
        XCTAssertEqual(parser.feed(line: "")?.data, "Hello")
    }

    func testStripsBOMInsteadOfDroppingTheLine() throws {
        var parser = SSEParser()
        // A stray BOM is an encoding artefact: the line itself must still be
        // parsed, otherwise the first event of the stream is lost.
        XCTAssertNil(parser.feed(line: "\u{FEFF}data: Hello"))
        XCTAssertEqual(parser.feed(line: "")?.data, "Hello")
    }

    func testBlankLineWithoutDataDoesNotDispatch() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: ""))
        XCTAssertFalse(parser.isDone)
    }

    func testFlushAfterDispatchReturnsNil() throws {
        var parser = SSEParser()
        _ = parser.feed(line: "data: Hello")
        XCTAssertNotNil(parser.feed(line: ""))
        XCTAssertNil(parser.flush())
    }

    func testFeedsMultipleLinesAtOnce() throws {
        var parser = SSEParser()
        let events = parser.feed(lines: ["data: A", "", "data: B", ""])
        XCTAssertEqual(events.map(\.data), ["A", "B"])
    }
}
