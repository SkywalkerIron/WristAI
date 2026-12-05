import Foundation

/// Coordinates high-level speech features (auto speak, chunked streaming TTS,
/// playback controls) without any UI dependency.
@MainActor
public final class SpeechCoordinator {
    private let synthesizer: any SpeechSynthesizing
    public let queue: SpeechQueue

    public init(synthesizer: any SpeechSynthesizing) {
        self.synthesizer = synthesizer
        self.queue = SpeechQueue(synthesizer: synthesizer)
    }

    /// Speaks a complete message immediately (manual play button).
    public func speak(_ text: String, settings: VoiceSettings) {
        let cleaned = SpeechCleaner.clean(text)
        guard !cleaned.isEmpty else { return }
        queue.replace(with: makeRequest(cleaned, settings: settings))
    }

    /// Streams growing text into the queue, speaking chunks as they arrive.
    public func streamChunker(settings: VoiceSettings) -> SpeechChunker {
        SpeechChunker(language: settings.language, mode: settings.chunking)
    }

    public func enqueue(_ chunk: String, settings: VoiceSettings) {
        let cleaned = SpeechCleaner.clean(chunk)
        guard !cleaned.isEmpty else { return }
        queue.enqueue(makeRequest(cleaned, settings: settings))
    }

    public func stop() {
        queue.clear()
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
