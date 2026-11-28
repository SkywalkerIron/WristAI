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

    private let defaults: UserDefaults
    private let storageKey: String

    public init(defaults: UserDefaults = .standard, storageKey: String = "com.wristai.preferences.v1") {
        self.defaults = defaults
        self.storageKey = storageKey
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
        preferences = next
    }

    public func reset() {
        preferences = .default
    }

    private func persist() {
        guard let data = try? AppJSON.encoder.encode(preferences) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
