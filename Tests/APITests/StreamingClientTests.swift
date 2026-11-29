import Foundation
import XCTest

final class StreamingClientTests: XCTestCase {
    func testStreamsReasoningAndChineseContentAndSkipsBrokenFrame() async throws {
        let sse = """
        : keep-alive

        data: malformed-json

        data: {"choices":[
        data: {"delta":{"reasoning_content":"思考","content":"你好"}}]}

        data: {"choices":[{"finish_reason":"stop"}]}

        data: [DONE]

        """
        let transport = MockTransport(stream: fixture(sse))
        let client = OpenAIClient(transport: transport)
        var events: [StreamingEvent] = []
        for try await event in client.stream(request: try request()) {
            events.append(event)
        }
        XCTAssertEqual(events, [.reasoningDelta("思考"), .contentDelta("你好"), .finished(finishReason: "stop")])
        XCTAssertEqual(transport.recordedRequests.map(\.httpMethod), ["POST"])
        XCTAssertEqual(transport.recordedRequests.first?.value(forHTTPHeaderField: "Accept"), "text/event-stream")
        let body = try XCTUnwrap(transport.recordedRequests.first?.httpBody)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertNil(object["stream_options"])
        XCTAssertNil(object["temperature"])
    }

    func testTruncatedStreamFailsWithoutRepeatingThePost() async throws {
        let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"partial\"}}]}\n\n"
        let transport = MockTransport(stream: fixture(sse))
        let client = OpenAIClient(transport: transport)
        var partial: [StreamingEvent] = []
        do {
            for try await event in client.stream(request: try request()) { partial.append(event) }
            XCTFail("EOF without a finish reason should be treated as an interruption")
        } catch let error as APIError {
            XCTAssertEqual(error, .streamInterrupted)
        }
        XCTAssertEqual(partial, [.contentDelta("partial")])
        XCTAssertEqual(transport.recordedRequests.count, 1)
    }

    private func request() throws -> ChatRequest {
        let url = try XCTUnwrap(URL(string: "https://example.com/custom/v1"))
        let provider = APIProvider(name: "Fixture", baseURL: url)
        return ChatRequest(
            provider: provider, apiKey: "fixture-key",
            model: ModelIdentifier(providerID: provider.id, modelID: "fixture-model"),
            messages: [ConversationMessage(role: .user, content: "Hello")],
            parameters: .default, stream: true
        )
    }

    private func fixture(_ sse: String) -> HTTPResponseBytes {
        .injected(AsyncThrowingStream { continuation in
            for byte in sse.utf8 { continuation.yield(byte) }
            continuation.finish()
        })
    }
}
