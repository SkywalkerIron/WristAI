import Foundation
import XCTest

final class SpeechQueueTests: XCTestCase {
    @MainActor
    func testSynthesizerCompletionAdvancesToNextChunk() async {
        let synthesizer = RecordingSynthesizer()
        let queue = SpeechQueue(synthesizer: synthesizer)
        let first = queue.enqueue(request("First sentence."))
        let second = queue.enqueue(request("Second sentence."))

        XCTAssertEqual(synthesizer.requests.map(\.identifier), [first])
        synthesizer.delegate?.speechSynthesizer(synthesizer, didFinish: first)
        XCTAssertEqual(synthesizer.requests.map(\.identifier), [first, second])
        synthesizer.delegate?.speechSynthesizer(synthesizer, didCancel: first)
        XCTAssertEqual(queue.count, 1)
        synthesizer.delegate?.speechSynthesizer(synthesizer, didFinish: second)

        XCTAssertEqual(queue.count, 0)
    }

    private func request(_ text: String) -> SpeechRequest {
        SpeechRequest(text: text, language: "en-US", rate: 0.5, pitch: 1, volume: 1, voiceIdentifier: nil)
    }
}

@MainActor
private final class RecordingSynthesizer: SpeechSynthesizing {
    weak var delegate: SpeechSynthesizerDelegate?
    private(set) var requests: [SpeechRequest] = []

    var isSpeaking: Bool { false }
    var isPaused: Bool { false }

    func speak(_ utterance: SpeechRequest) { requests.append(utterance) }
    func pause() {}
    func resume() {}
    func stop() {}
    func refreshAvailableVoices() -> [SpeechVoice] { [] }
}
