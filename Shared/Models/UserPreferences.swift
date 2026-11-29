import Foundation

public enum InputMode: String, Codable, CaseIterable, Hashable, Sendable {
    case voice
    case keyboard

    public var displayName: String {
        switch self {
        case .voice: return "语音"
        case .keyboard: return "键盘"
        }
    }
}

/// Non-secret user preferences. Persisted in `UserDefaults` via
/// `PreferencesStore`; secrets never live here.
public struct UserPreferences: Codable, Hashable, Sendable {
    public var defaultModelID: ModelIdentifier?
    public var watchDefaultModelID: ModelIdentifier?
    public var defaultAssistantID: UUID?
    public var appearance: AppearanceMode
    /// Maximum number of history messages sent as context.
    public var maxContextMessages: Int
    /// Soft token budget used to trim long conversations.
    public var maxContextTokens: Int
    /// `nil` keeps history forever.
    public var historyRetentionDays: Int?
    public var defaultInputMode: InputMode
    /// Submit final dictation automatically when confirmation is disabled.
    public var sendOnDictationComplete: Bool
    public var confirmBeforeSend: Bool
    public var syncChatHistory: Bool
    public var streamByDefault: Bool
    public var showTimestamps: Bool
    public var hapticsEnabled: Bool
    public var reduceMotion: Bool
    /// Auto-speak AI replies and voice settings.
    public var voiceEnabled: Bool
    public var voiceSettings: VoiceSettings

    public init(
        defaultModelID: ModelIdentifier? = nil,
        watchDefaultModelID: ModelIdentifier? = nil,
        defaultAssistantID: UUID? = nil,
        appearance: AppearanceMode = .system,
        maxContextMessages: Int = 20,
        maxContextTokens: Int = 8000,
        historyRetentionDays: Int? = nil,
        defaultInputMode: InputMode = .voice,
        sendOnDictationComplete: Bool = false,
        confirmBeforeSend: Bool = false,
        syncChatHistory: Bool = true,
        streamByDefault: Bool = true,
        showTimestamps: Bool = false,
        hapticsEnabled: Bool = true,
        reduceMotion: Bool = false,
        voiceEnabled: Bool = true,
        voiceSettings: VoiceSettings = .default
    ) {
        self.defaultModelID = defaultModelID
        self.watchDefaultModelID = watchDefaultModelID
        self.defaultAssistantID = defaultAssistantID
        self.appearance = appearance
        self.maxContextMessages = maxContextMessages
        self.maxContextTokens = maxContextTokens
        self.historyRetentionDays = historyRetentionDays
        self.defaultInputMode = defaultInputMode
        self.sendOnDictationComplete = sendOnDictationComplete
        self.confirmBeforeSend = confirmBeforeSend
        self.syncChatHistory = syncChatHistory
        self.streamByDefault = streamByDefault
        self.showTimestamps = showTimestamps
        self.hapticsEnabled = hapticsEnabled
        self.reduceMotion = reduceMotion
        self.voiceEnabled = voiceEnabled
        self.voiceSettings = voiceSettings
    }

    private enum CodingKeys: String, CodingKey {
        case defaultModelID
        case watchDefaultModelID
        case defaultAssistantID
        case appearance
        case maxContextMessages
        case maxContextTokens
        case historyRetentionDays
        case defaultInputMode
        case sendOnDictationComplete
        case confirmBeforeSend
        case syncChatHistory
        case streamByDefault
        case showTimestamps
        case hapticsEnabled
        case reduceMotion
        case voiceEnabled
        case voiceSettings
    }

    /// Tolerant decoding. Preferences live in a single `UserDefaults` JSON
    /// blob, so a field added in a later release (for example `voiceEnabled`)
    /// must not make the whole blob undecodable and silently reset every other
    /// setting. Missing or malformed fields fall back to the current defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = UserPreferences.default
        defaultModelID = (try? container.decode(ModelIdentifier.self, forKey: .defaultModelID))
            ?? fallback.defaultModelID
        watchDefaultModelID = try? container.decode(ModelIdentifier.self, forKey: .watchDefaultModelID)
        defaultAssistantID = (try? container.decode(UUID.self, forKey: .defaultAssistantID))
            ?? fallback.defaultAssistantID
        appearance = (try? container.decode(AppearanceMode.self, forKey: .appearance))
            ?? fallback.appearance
        maxContextMessages = (try? container.decode(Int.self, forKey: .maxContextMessages))
            ?? fallback.maxContextMessages
        maxContextTokens = (try? container.decode(Int.self, forKey: .maxContextTokens))
            ?? fallback.maxContextTokens
        historyRetentionDays = (try? container.decode(Int.self, forKey: .historyRetentionDays))
            ?? fallback.historyRetentionDays
        defaultInputMode = (try? container.decode(InputMode.self, forKey: .defaultInputMode))
            ?? fallback.defaultInputMode
        sendOnDictationComplete = (try? container.decode(Bool.self, forKey: .sendOnDictationComplete))
            ?? fallback.sendOnDictationComplete
        confirmBeforeSend = (try? container.decode(Bool.self, forKey: .confirmBeforeSend))
            ?? fallback.confirmBeforeSend
        syncChatHistory = (try? container.decode(Bool.self, forKey: .syncChatHistory))
            ?? fallback.syncChatHistory
        streamByDefault = (try? container.decode(Bool.self, forKey: .streamByDefault))
            ?? fallback.streamByDefault
        showTimestamps = (try? container.decode(Bool.self, forKey: .showTimestamps))
            ?? fallback.showTimestamps
        hapticsEnabled = (try? container.decode(Bool.self, forKey: .hapticsEnabled))
            ?? fallback.hapticsEnabled
        reduceMotion = (try? container.decode(Bool.self, forKey: .reduceMotion))
            ?? fallback.reduceMotion
        voiceEnabled = (try? container.decode(Bool.self, forKey: .voiceEnabled))
            ?? fallback.voiceEnabled
        voiceSettings = (try? container.decode(VoiceSettings.self, forKey: .voiceSettings))
            ?? fallback.voiceSettings
    }

    public static let `default` = UserPreferences()
}
