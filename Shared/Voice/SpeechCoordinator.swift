import Foundation

/// Coordinates high-level speech features (auto speak, chunked streaming TTS,
/// playback controls) without any UI dependency.
public final class SpeechCoordinator: Sendable {
    private let synthesizer: any SpeechSynthesizing
    private let driver: SpeechQueueDriver
    public let queue: SpeechQueue

    public init(synthesizer: any SpeechSynthesizing) {
        self.synthesizer = synthesizer
        let queue = SpeechQueue(synthesizer: synthesizer)
        self.queue = queue
        self.driver = SpeechQueueDriver(queue: queue, synthesizer: synthesizer)
    }

    /// Speaks a complete message immediately (manual play button).
    public func speak(_ text: String, settings: VoiceSettings) {
        let cleaned = SpeechCleaner.clean(text)
        guard !cleaned.isEmpty else { return }
        let request = makeRequest(cleaned, settings: settings)
        Task {
            // One actor call: clear-then-enqueue from the outside could let a
            // late `didCancel` from the previous utterance slip in between.
            _ = await queue.replace(with: request)
        }
    }

    /// Streams growing text into the queue, speaking chunks as they arrive.
    public func streamChunker(settings: VoiceSettings) -> SpeechChunker {
        SpeechChunker(language: settings.language, mode: settings.chunking)
    }

    public func enqueue(_ chunk: String, settings: VoiceSettings) async {
        let cleaned = SpeechCleaner.clean(chunk)
        guard !cleaned.isEmpty else { return }
        await queue.enqueue(makeRequest(cleaned, settings: settings))
    }

    public func stop() {
        Task { await queue.clear() }
    }

    public func availableVoices() -> [SpeechVoice] { synthesizer.refreshAvailableVoices() }

    public func pause() { synthesizer.pause() }
    public func resume() { synthesizer.resume() }

    private func makeRequest(_ text: String, settings: VoiceSettings) -> SpeechRequest {
        SpeechRequest(
            text: text,
            language: settings.language,
            rate: settings.rate,
            pitch: settings.pitch,
            volume: settings.volume,
            voiceIdentifier: settings.voiceIdentifier
        )
    }
}
