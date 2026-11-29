import Foundation
import Combine

/// Observable wrapper around the non-secret user preferences.
///
/// Persisted as a single JSON blob in `UserDefaults`. API keys never pass
/// through here.
@MainActor
public final class PreferencesStore: ObservableObject {
    @Published public private(set) var preferences: UserPreferences {
        didSet { persist() }
    }

    public private(set) var lastModifiedAt: Date
    private let defaults: UserDefaults
    private let storageKey: String

    public init(defaults: UserDefaults = .standard, storageKey: String = "com.wristai.preferences.v1") {
        self.defaults = defaults
        self.storageKey = storageKey
        self.lastModifiedAt = defaults.object(forKey: storageKey + ".modified") as? Date ?? .distantPast
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? AppJSON.decoder.decode(UserPreferences.self, from: data) {
            self.preferences = decoded
        } else {
            self.preferences = .default
        }
    }

    public func update(_ mutate: (inout UserPreferences) -> Void) {
        var next = preferences
        mutate(&next)
        guard next != preferences else { return }
        lastModifiedAt = Date()
        preferences = next
    }

    public func reset() {
        update { $0 = .default }
    }

    /// iPhone supplies shared settings. Keep watch-specific choices and newer
    /// local changes when a delayed snapshot arrives.
    public func mergeFromPhone(_ incoming: UserPreferences, modifiedAt: Date) {
        guard modifiedAt >= lastModifiedAt else { return }
        var merged = incoming
        merged.defaultModelID = incoming.watchDefaultModelID ?? preferences.defaultModelID ?? incoming.defaultModelID
        merged.syncChatHistory = incoming.syncChatHistory && preferences.syncChatHistory
        merged.appearance = preferences.appearance
        merged.defaultInputMode = preferences.defaultInputMode
        merged.confirmBeforeSend = preferences.confirmBeforeSend
        merged.sendOnDictationComplete = preferences.sendOnDictationComplete
        lastModifiedAt = modifiedAt
        preferences = merged
    }

    private func persist() {
        guard let data = try? AppJSON.encoder.encode(preferences) else { return }
        defaults.set(data, forKey: storageKey)
        defaults.set(lastModifiedAt, forKey: storageKey + ".modified")
    }
}
