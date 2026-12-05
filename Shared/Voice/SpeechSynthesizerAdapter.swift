import Foundation
import AVFoundation
import os

/// Real `SpeechSynthesizing` implementation backed by `AVSpeechSynthesizer`.
/// Used by both iOS and watchOS (available since watchOS 2).
@MainActor
public final class AVSpeechSynthesizerAdapter: NSObject, SpeechSynthesizing {
    public weak var delegate: SpeechSynthesizerDelegate?

    private var synthesizer: AVSpeechSynthesizer?
    /// AVSpeechUtterance has no identifier of its own, and delegate callbacks
    /// can arrive after a new utterance has already started. Keying by the
    /// utterance object prevents a late `didCancel` from completing the next
    /// queued item. Resolve the identifier before crossing from the callback to the main actor.
    private let identifiers = OSAllocatedUnfairLock(initialState: [ObjectIdentifier: String]())

    public var isSpeaking: Bool { synthesizer?.isSpeaking ?? false }
    public var isPaused: Bool { synthesizer?.isPaused ?? false }

    public func speak(_ request: SpeechRequest) {
        let synthesizer = self.synthesizer ?? AVSpeechSynthesizer()
        if self.synthesizer == nil {
            // Keep playback separate from the audio session used for dictation.
            synthesizer.usesApplicationAudioSession = false
            synthesizer.delegate = self
            self.synthesizer = synthesizer
        }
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
        let utteranceID = ObjectIdentifier(utterance)
        identifiers.withLock { $0[utteranceID] = request.identifier }
        synthesizer.speak(utterance)
    }

    public func pause() { synthesizer?.pauseSpeaking(at: .word) }
    public func resume() { synthesizer?.continueSpeaking() }
    public func stop() {
        identifiers.withLock { $0.removeAll() }
        synthesizer?.stopSpeaking(at: .immediate)
    }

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
}

extension AVSpeechSynthesizerAdapter: AVSpeechSynthesizerDelegate {
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let utteranceID = ObjectIdentifier(utterance)
        guard let id = identifiers.withLock({ $0[utteranceID] }) else { return }
        Task { @MainActor in
            delegate?.speechSynthesizer(self, didStart: id)
        }
    }
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let utteranceID = ObjectIdentifier(utterance)
        guard let id = identifiers.withLock({ $0.removeValue(forKey: utteranceID) }) else { return }
        Task { @MainActor in
            delegate?.speechSynthesizer(self, didFinish: id)
        }
    }
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let utteranceID = ObjectIdentifier(utterance)
        guard let id = identifiers.withLock({ $0.removeValue(forKey: utteranceID) }) else { return }
        Task { @MainActor in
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
