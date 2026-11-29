import Foundation
import XCTest

final class SpeechQueueTests: XCTestCase {
    func testSynthesizerCompletionAdvancesToNextChunk() async {
        let synthesizer = RecordingSynthesizer()
        let queue = SpeechQueue(synthesizer: synthesizer)
        let first = await queue.enqueue(request("First sentence."))
        let second = await queue.enqueue(request("Second sentence."))

        XCTAssertEqual(synthesizer.requests.map(\.identifier), [first])
        if let utteranceID = synthesizer.requests.first?.identifier {
            await queue.complete(identifier: utteranceID)
        }
        XCTAssertEqual(synthesizer.requests.map(\.identifier), [first, second])
        await queue.complete(identifier: second)

        let remaining = await queue.count
        XCTAssertEqual(remaining, 0)
    }

    private func request(_ text: String) -> SpeechRequest {
        SpeechRequest(text: text, language: "en-US", rate: 0.5, pitch: 1, volume: 1, voiceIdentifier: nil)
    }
}

private final class RecordingSynthesizer: SpeechSynthesizing, @unchecked Sendable {
    weak var delegate: SpeechSynthesizerDelegate?
    private let lock = NSLock()
    private var spoken: [SpeechRequest] = []

    var requests: [SpeechRequest] { lock.withLock { spoken } }
    var isSpeaking: Bool { false }
    var isPaused: Bool { false }

    func speak(_ utterance: SpeechRequest) { lock.withLock { spoken.append(utterance) } }
    func pause() {}
    func resume() {}
    func stop() {}
    func refreshAvailableVoices() -> [SpeechVoice] { [] }
}
