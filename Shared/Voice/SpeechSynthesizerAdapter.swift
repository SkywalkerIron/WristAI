import Foundation
import AVFoundation

/// Real `SpeechSynthesizing` implementation backed by `AVSpeechSynthesizer`.
/// Used by both iOS and watchOS (available since watchOS 2).
public final class AVSpeechSynthesizerAdapter: NSObject, SpeechSynthesizing, @unchecked Sendable {
    public weak var delegate: SpeechSynthesizerDelegate?

    private let synthesizer = AVSpeechSynthesizer()
    /// AVSpeechUtterance has no identifier of its own, and delegate callbacks
    /// can arrive after a new utterance has already started. Keying by the
    /// utterance object prevents a late `didCancel` from completing the next
    /// queued item.
    ///
    /// The map is touched from the synthesizer's callback queue and from
    /// whichever executor calls `speak()`, so it is lock protected.
    private let lock = NSLock()
    private var identifiers: [ObjectIdentifier: String] = [:]
    private var audioSessionConfigured = false

    public var isSpeaking: Bool { synthesizer.isSpeaking }
    public var isPaused: Bool { synthesizer.isPaused }

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    public func speak(_ request: SpeechRequest) {
        configureAudioSessionIfNeeded()
        let utterance = AVSpeechUtterance(string: request.text)
        if let identifier = request.voiceIdentifier,
           let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: request.language)
        }
        // AVSpeechUtterance validates rate/pitch/volume; clamping to the
        // documented ranges keeps an out-of-range preference from being
        // silently ignored (or crashing) on device.
        utterance.rate = Float(clampingRate: request.rate)
        utterance.pitchMultiplier = Float(clampingPitch: request.pitch)
        utterance.volume = Float(clampingVolume: request.volume)
        lock.lock()
        identifiers[ObjectIdentifier(utterance)] = request.identifier
        lock.unlock()
        synthesizer.speak(utterance)
    }

    public func pause() { synthesizer.pauseSpeaking(at: .word) }
    public func resume() { synthesizer.continueSpeaking() }
    public func stop() { synthesizer.stopSpeaking(at: .immediate) }

    public func refreshAvailableVoices() -> [SpeechVoice] {
        AVSpeechSynthesisVoice.speechVoices().map { voice in
            SpeechVoice(
                id: voice.identifier,
                name: voice.name,
                language: voice.language,
                quality: voice.quality == .premium ? "premium" : "default"
            )
        }
    }

    /// Speech should be audible even with the silent switch on, which means
    /// owning a `.playback` audio session. It is configured lazily and only
    /// once: re-activating a session on every utterance interrupts whatever
    /// else is playing.
    private func configureAudioSessionIfNeeded() {
        lock.lock()
        let needsConfiguration = !audioSessionConfigured
        audioSessionConfigured = true
        lock.unlock()
        guard needsConfiguration else { return }

        let session = AVAudioSession.sharedInstance()
        #if os(iOS)
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        #else
        // watchOS only needs the category; the spoken-audio mode and ducking
        // options are not available there.
        try? session.setCategory(.playback)
        #endif
        try? session.setActive(true)
    }

    private func identifier(for utterance: AVSpeechUtterance) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return identifiers[ObjectIdentifier(utterance)]
    }

    private func removeIdentifier(for utterance: AVSpeechUtterance) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return identifiers.removeValue(forKey: ObjectIdentifier(utterance))
    }
}

extension AVSpeechSynthesizerAdapter: AVSpeechSynthesizerDelegate {
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        if let id = identifier(for: utterance) {
            delegate?.speechSynthesizer(self, didStart: id)
        }
    }
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        if let id = removeIdentifier(for: utterance) {
            delegate?.speechSynthesizer(self, didFinish: id)
        }
    }
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        if let id = removeIdentifier(for: utterance) {
            delegate?.speechSynthesizer(self, didCancel: id)
        }
    }
}

private extension Float {
    init(clampingRate value: Double) {
        self.init(min(max(value, Double(AVSpeechUtteranceMinimumSpeechRate)),
                      Double(AVSpeechUtteranceMaximumSpeechRate)))
    }

    init(clampingPitch value: Double) {
        self.init(min(max(value, 0.5), 2.0))
    }

    init(clampingVolume value: Double) {
        self.init(min(max(value, 0.0), 1.0))
    }
}
