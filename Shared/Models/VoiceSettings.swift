import Foundation

public enum AppearanceMode: String, Codable, Hashable, Sendable, CaseIterable {
    case system
    case light
    case dark

    public var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

/// How the watch reaches the model.
public enum WatchNetworkingMode: String, Codable, Hashable, Sendable, CaseIterable {
    /// The watch calls the provider directly from its own URLSession.
    case direct
    /// Prefer asking the paired iPhone; fall back to a direct request.
    case relayPreferred

    public var displayName: String {
        switch self {
        case .direct: return "手表直连"
        case .relayPreferred: return "优先经 iPhone 中继"
        }
    }
}

/// Text-to-speech configuration, shared between iPhone and Watch.
public struct VoiceSettings: Codable, Hashable, Sendable {
    public var autoSpeak: Bool
    /// BCP-47 language tag, e.g. `zh-CN`, `en-US`.
    public var language: String
    public var voiceIdentifier: String?
    /// `AVSpeechUtterance` rate (0.0 - 1.0, default 0.5).
    public var rate: Double
    /// `AVSpeechUtterance` pitch (0.5 - 2.0, default 1.0).
    public var pitch: Double
    public var volume: Double
    /// How streaming text is chunked before synthesis.
    public var chunking: SpeechChunkMode
    /// Reasoning content is never spoken unless the user opts in explicitly.
    public var speakReasoning: Bool
    public var prefersExternalAudio: Bool

    public init(
        autoSpeak: Bool = true,
        language: String = "zh-CN",
        voiceIdentifier: String? = nil,
        rate: Double = 0.5,
        pitch: Double = 1.0,
        volume: Double = 1.0,
        chunking: SpeechChunkMode = .sentence,
        speakReasoning: Bool = false,
        prefersExternalAudio: Bool = false
    ) {
        self.autoSpeak = autoSpeak
        self.language = language
        self.voiceIdentifier = voiceIdentifier
        self.rate = rate
        self.pitch = pitch
        self.volume = volume
        self.chunking = chunking
        self.speakReasoning = speakReasoning
        self.prefersExternalAudio = prefersExternalAudio
    }

    public static let `default` = VoiceSettings()
}

public enum SpeechChunkMode: String, Codable, Hashable, Sendable, CaseIterable {
    case sentence
    case paragraph
    case off

    public var displayName: String {
        switch self {
        case .sentence: return "按句播报"
        case .paragraph: return "按段播报"
        case .off: return "整段结束后播报"
        }
    }
}
