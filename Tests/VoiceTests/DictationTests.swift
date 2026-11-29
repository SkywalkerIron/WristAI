import Foundation
import XCTest

final class DictationTests: XCTestCase {
    func testInputModeRoundTripsAndDefaultsForOldPreferences() throws {
        for mode in InputMode.allCases {
            let settings = UserPreferences(defaultInputMode: mode)
            let encoded = try JSONEncoder().encode(settings)
            XCTAssertEqual(try JSONDecoder().decode(UserPreferences.self, from: encoded).defaultInputMode, mode)
        }
        let legacy = Data(#"{"maxContextMessages":12,"sendOnDictationComplete":true}"#.utf8)
        let decoded = try JSONDecoder().decode(UserPreferences.self, from: legacy)
        XCTAssertEqual(decoded.defaultInputMode, .voice)
        XCTAssertEqual(decoded.maxContextMessages, 12)
        XCTAssertTrue(decoded.sendOnDictationComplete)
        XCTAssertFalse(UserPreferences.default.sendOnDictationComplete)
    }

    func testDictationRoutesToEditableDraftOrDirectSend() {
        var router = DictationRouter()
        var settings = UserPreferences.default
        XCTAssertEqual(router.finish(" hello ", attempt: router.attemptID, preferences: settings), .edit("hello"))

        settings.sendOnDictationComplete = true
        XCTAssertEqual(router.finish("hello", attempt: router.attemptID, preferences: settings), .send("hello"))

        settings.confirmBeforeSend = true
        XCTAssertEqual(router.finish("hello", attempt: router.attemptID, preferences: settings), .edit("hello"))
    }

    func testBlankAndDuplicateFinalResultsDoNotSend() {
        var router = DictationRouter()
        let settings = UserPreferences(sendOnDictationComplete: true)
        XCTAssertNil(router.finish(" \n", attempt: router.attemptID, preferences: settings))
        let first = router.attemptID
        XCTAssertEqual(router.finish("hello", attempt: first, preferences: settings), .send("hello"))
        XCTAssertNil(router.finish("hello", attempt: first, preferences: settings))
        XCTAssertEqual(router.finish("hello", attempt: router.attemptID, preferences: settings), .send("hello"))
    }
}

final class SpeechRecognitionControllerTests: XCTestCase {
    @MainActor
    func testStartsUpdatesEditableTextAndFinishesOnce() async {
        let recognizer = MockSpeechRecognizer()
        let speech = SpeechRecognitionController(recognizer: recognizer)
        var draft = ""
        var finals = 0
        speech.start { text, final in
            draft = text
            if final { finals += 1 }
        }
        XCTAssertEqual(speech.phase, .authorizing)
        await recognizer.waitForCapture()
        XCTAssertEqual(speech.phase, .recording)

        recognizer.deliver?(.partial("hello"))
        XCTAssertEqual(draft, "hello")
        speech.stop()
        XCTAssertEqual(speech.phase, .finishing)
        XCTAssertEqual(recognizer.audioStops, 1)
        recognizer.deliver?(.final("hello world"))
        recognizer.deliver?(.final("late duplicate"))
        XCTAssertEqual(draft, "hello world")
        XCTAssertEqual(finals, 1)
        XCTAssertEqual(speech.phase, .idle)
        XCTAssertEqual(recognizer.cancellations, 1)
    }

    @MainActor
    func testFailureAndExitReleaseCaptureAndIgnoreLateResults() async {
        let recognizer = MockSpeechRecognizer()
        let speech = SpeechRecognitionController(recognizer: recognizer)
        speech.start { _, _ in XCTFail("Failed recognition should produce no text") }
        await recognizer.waitForCapture()
        recognizer.deliver?(.failure("recognition failed"))
        XCTAssertEqual(speech.error, "recognition failed")
        XCTAssertEqual(speech.phase, .idle)
        XCTAssertEqual(recognizer.cancellations, 1)

        speech.start { _, _ in XCTFail("Exiting the page should ignore late text") }
        await recognizer.waitForCapture()
        speech.cancel()
        recognizer.deliver?(.final("late result"))
        XCTAssertNil(speech.error)
        XCTAssertEqual(speech.phase, .idle)
        XCTAssertEqual(recognizer.cancellations, 2)
    }

    @MainActor
    func testCancellationDuringAuthorizationNeverStartsCapture() async {
        let recognizer = MockSpeechRecognizer()
        recognizer.waitForPermission = true
        let speech = SpeechRecognitionController(recognizer: recognizer)
        speech.start { _, _ in XCTFail("Cancelled recognition should produce no text") }
        await recognizer.waitForAuthorization()
        speech.cancel()
        recognizer.permission?.resume()
        await Task.yield()
        XCTAssertNil(recognizer.deliver)
        XCTAssertEqual(recognizer.cancellations, 1)
        XCTAssertEqual(speech.phase, .idle)
    }
}

@MainActor
private final class MockSpeechRecognizer: DictationRecognizing {
    var deliver: (@MainActor (SpeechRecognitionEvent) -> Void)?
    var audioStops = 0
    var cancellations = 0
    var waitForPermission = false
    var permission: CheckedContinuation<Void, Never>?
    private var captureStarts = 0
    private var observedStarts = 0

    func authorize() async throws {
        if waitForPermission {
            await withCheckedContinuation { permission = $0 }
        }
    }

    func start(deliver: @escaping @MainActor (SpeechRecognitionEvent) -> Void) throws {
        self.deliver = deliver
        captureStarts += 1
    }

    func finishAudio() { audioStops += 1 }
    func cancel() { cancellations += 1 }

    func waitForCapture() async {
        let deadline = ContinuousClock.now + .seconds(1)
        while captureStarts == observedStarts && ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertGreaterThan(captureStarts, observedStarts)
        observedStarts = captureStarts
    }

    func waitForAuthorization() async {
        let deadline = ContinuousClock.now + .seconds(1)
        while permission == nil && ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertNotNil(permission)
    }
}
