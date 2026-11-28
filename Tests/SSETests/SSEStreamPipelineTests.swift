import Foundation
import XCTest

/// Exercises the byte → line → event pipeline that `OpenAIClient.stream` drives.
///
/// `HTTPTransport.bytes(for:)` returns `URLSession.AsyncBytes`, which has no
/// public initialiser, so the transport cannot be stubbed and `stream()` itself
/// has no unit test (see `Docs/TEST_PLAN.md`). Everything that can silently
/// break in streaming — packet boundaries, split UTF-8, CRLF, blank-line
/// dispatch, `[DONE]`, EOF flush — lives in `SSELineDecoder` + `SSEParser`, and
/// this test feeds them byte by byte exactly like the client does.
final class SSEStreamPipelineTests: XCTestCase {

    /// Mirrors the loop in `OpenAIClient.stream`: bytes arrive one at a time and
    /// a line is only handed to the parser once its newline was seen.
    private func events(from bytes: [UInt8]) -> [ServerSentEvent] {
        var decoder = SSELineDecoder()
        var parser = SSEParser()
        var pending: [UInt8] = []
        var result: [ServerSentEvent] = []

        func feed(_ line: String) {
            if let event = parser.feed(line: line) {
                result.append(event)
            }
        }

        for byte in bytes {
            if byte == 0x0A {
                pending.append(byte)
                for line in decoder.feed(pending) {
                    feed(line)
                }
                pending.removeAll(keepingCapacity: true)
            } else {
                pending.append(byte)
            }
        }

        // EOF: drain complete lines, then a trailing unterminated line, then
        // whatever the parser still holds.
        for line in decoder.feed(pending) {
            feed(line)
        }
        if let trailing = decoder.flush() {
            feed(trailing)
        }
        if let event = parser.flush() {
            result.append(event)
        }
        return result
    }

    func testDecodesChunkSequenceAndDONE() throws {
        let stream = """
        data: {"choices":[{"delta":{"role":"assistant"}}]}

        data: {"choices":[{"delta":{"content":"你好"}}]}

        data: {"choices":[{"delta":{},"finish_reason":"stop"}]}

        data: [DONE]


        """
        let parsed = events(from: Array(stream.utf8))
        XCTAssertEqual(parsed.count, 4)
        XCTAssertEqual(parsed.last?.data, "[DONE]")

        let first = try JSONDecoder().decode(ChatChunkDTO.self, from: Data(parsed[0].data.utf8))
        XCTAssertEqual(first.choices?.first?.delta?.role, "assistant")

        let second = try JSONDecoder().decode(ChatChunkDTO.self, from: Data(parsed[1].data.utf8))
        XCTAssertEqual(second.choices?.first?.delta?.content, "你好")

        let third = try JSONDecoder().decode(ChatChunkDTO.self, from: Data(parsed[2].data.utf8))
        XCTAssertEqual(third.choices?.first?.finishReason, "stop")
    }

    func testSurvivesSplitUTF8AndCRLF() {
        // "data: 你好\r\n\r\n" fed one byte at a time: the CJK character is split
        // across reads and the blank line arrives as CRLF.
        let parsed = events(from: Array("data: 你好\r\n\r\n".utf8))
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].data, "你好")
    }

    func testFlushesUnterminatedEventAtEOF() {
        // A server that closes the connection without the final blank line.
        let parsed = events(from: Array("data: {\"choices\":[]}".utf8))
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].data, "{\"choices\":[]}")
    }

    func testIgnoresKeepAliveComments() {
        let parsed = events(from: Array(": ping\n\n: ping\n\n".utf8))
        XCTAssertTrue(parsed.isEmpty)
    }

    func testEmptyStreamProducesNoEvents() {
        XCTAssertTrue(events(from: []).isEmpty)
        XCTAssertTrue(events(from: Array("\n\n".utf8)).isEmpty)
    }
}
