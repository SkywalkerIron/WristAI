import Foundation

struct DictationRouter {
    enum Destination: Equatable {
        case edit(String)
        case send(String)
    }

    private(set) var attemptID = UUID()

    mutating func finish(_ result: String?, attempt: UUID, preferences: UserPreferences) -> Destination? {
        guard attempt == attemptID else { return nil }
        attemptID = UUID()
        guard let text = result?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return preferences.sendOnDictationComplete && !preferences.confirmBeforeSend ? .send(text) : .edit(text)
    }
}
