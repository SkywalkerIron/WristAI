import Foundation

/// Non-secret user preferences. Persisted in `UserDefaults` via
/// `PreferencesStore`; secrets never live here.
public struct UserPreferences: Codable, Hashable, Sendable {
    public var defaultModelID: ModelIdentifier?
    public var defaultAssistantID: UUID?
    public var appearance: AppearanceMode
    /// Maximum number of history messages sent as context.
    public var maxContextMessages: Int
    /// Soft token budget used to trim long conversations.
    public var maxContextTokens: Int
    /// `nil` keeps history forever.
    public var historyRetentionDays: Int?
    /// Watch: send immediately after dictation instead of asking for confirmation.
    public var sendOnDictationComplete: Bool
    public var confirmBeforeSend: Bool
    public var syncChatHistory: Bool
    public var watchNetworkingMode: WatchNetworkingMode
    public var streamByDefault: Bool
    public var showTimestamps: Bool
    public var hapticsEnabled: Bool
    public var reduceMotion: Bool
    /// Auto-speak AI replies and voice settings.
    public var voiceEnabled: Bool
    public var voiceSettings: VoiceSettings

    public init(
        defaultModelID: ModelIdentifier? = nil,
        defaultAssistantID: UUID? = nil,
        appearance: AppearanceMode = .system,
        maxContextMessages: Int = 20,
        maxContextTokens: Int = 8000,
        historyRetentionDays: Int? = nil,
        sendOnDictationComplete: Bool = true,
        confirmBeforeSend: Bool = false,
        syncChatHistory: Bool = true,
        watchNetworkingMode: WatchNetworkingMode = .direct,
        streamByDefault: Bool = true,
        showTimestamps: Bool = false,
        hapticsEnabled: Bool = true,
        reduceMotion: Bool = false,
        voiceEnabled: Bool = true,
        voiceSettings: VoiceSettings = .default
    ) {
        self.defaultModelID = defaultModelID
        self.defaultAssistantID = defaultAssistantID
        self.appearance = appearance
        self.maxContextMessages = maxContextMessages
        self.maxContextTokens = maxContextTokens
        self.historyRetentionDays = historyRetentionDays
        self.sendOnDictationComplete = sendOnDictationComplete
        self.confirmBeforeSend = confirmBeforeSend
        self.syncChatHistory = syncChatHistory
        self.watchNetworkingMode = watchNetworkingMode
        self.streamByDefault = streamByDefault
        self.showTimestamps = showTimestamps
        self.hapticsEnabled = hapticsEnabled
        self.reduceMotion = reduceMotion
        self.voiceEnabled = voiceEnabled
        self.voiceSettings = voiceSettings
    }

    public static let `default` = UserPreferences()
}
