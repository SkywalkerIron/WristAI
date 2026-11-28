import Foundation
import AVFoundation

/// Real `SpeechSynthesizing` implementation backed by `AVSpeechSynthesizer`.
/// Used by both iOS and watchOS (available since watchOS 2).
public final class AVSpeechSynthesizerAdapter: NSObject, SpeechSynthesizing {
    public weak var delegate: SpeechSynthesizerDelegate?

    private let synthesizer = AVSpeechSynthesizer()
    private var activeIdentifier: String?

    public var isSpeaking: Bool { synthesizer.isSpeaking }
    public var isPaused: Bool { synthesizer.isPaused }

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    public func speak(_ request: SpeechRequest) {
        let utterance = AVSpeechUtterance(string: request.text)
        if let identifier = request.voiceIdentifier,
           let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: request.language)
        }
        utterance.rate = Float(clamping: request.rate)
        utterance.pitchMultiplier = Float(clamping: request.pitch)
        utterance.volume = Float(clamping: request.volume)
        activeIdentifier = request.identifier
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
}

extension AVSpeechSynthesizerAdapter: AVSpeechSynthesizerDelegate {
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        if let id = activeIdentifier { delegate?.speechSynthesizer(self, didStart: id) }
    }
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        if let id = activeIdentifier {
            delegate?.speechSynthesizer(self, didFinish: id)
            activeIdentifier = nil
        }
    }
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        if let id = activeIdentifier {
            delegate?.speechSynthesizer(self, didCancel: id)
            activeIdentifier = nil
        }
    }
}

private extension Float {
    init(clamping value: Double) {
        self.init(min(max(value, 0.0), 2.0))
    }
}
