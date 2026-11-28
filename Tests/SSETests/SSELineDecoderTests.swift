import Foundation
import XCTest

final class SSELineDecoderTests: XCTestCase {
    func testParsesSingleLine() throws {
        var decoder = SSELineDecoder()
        let lines = decoder.feed([UInt8]("data: Hello\n".utf8))
        XCTAssertEqual(lines, ["data: Hello"])
    }

    func testParsesMultiLine() throws {
        var decoder = SSELineDecoder()
        let lines = decoder.feed([UInt8]("data: Hello\ndata: World\n".utf8))
        XCTAssertEqual(lines, ["data: Hello", "data: World"])
    }

    func testParsesSplitLines() throws {
        var decoder = SSELineDecoder()
        let lines1 = decoder.feed([UInt8]("data: Hel".utf8))
        let lines2 = decoder.feed([UInt8]("lo\n".utf8))
        XCTAssertEqual(lines1, [])
        XCTAssertEqual(lines2, ["data: Hello"])
    }

    func testParsesChineseCharacters() throws {
        var decoder = SSELineDecoder()
        let bytes = [UInt8]("data: 你好\n".utf8)
        let lines = decoder.feed(bytes)
        XCTAssertEqual(lines, ["data: 你好"])
    }

    func testParsesSplitChineseCharacter() throws {
        var decoder = SSELineDecoder()
        let bytes = [UInt8]("data: 你".utf8)
        let lines1 = decoder.feed(bytes)
        let lines2 = decoder.feed([UInt8]("好\n".utf8))
        XCTAssertEqual(lines1, [])
        XCTAssertEqual(lines2, ["data: 你好"])
    }

    func testParsesCRLF() throws {
        var decoder = SSELineDecoder()
        let lines = decoder.feed([UInt8]("data: Hello\r\n".utf8))
        XCTAssertEqual(lines, ["data: Hello"])
    }

    func testFlush() throws {
        var decoder = SSELineDecoder()
        _ = decoder.feed([UInt8]("data: Hello".utf8))
        let line = decoder.flush()
        XCTAssertEqual(line, "data: Hello")
    }

    func testReset() throws {
        var decoder = SSELineDecoder()
        _ = decoder.feed([UInt8]("data: Hello".utf8))
        decoder.reset()
        XCTAssertEqual(decoder.pendingByteCount, 0)
    }
}
