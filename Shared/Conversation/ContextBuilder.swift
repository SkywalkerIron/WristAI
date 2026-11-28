import Foundation

/// Rough token estimation used to keep request payloads inside a context
/// budget without shipping a real tokenizer.
public enum TokenEstimator {
    public static func estimate(_ text: String) -> Int {
        var cjk = 0
        var other = 0
        for scalar in text.unicodeScalars {
            if isCJK(scalar) {
                cjk += 1
            } else {
                other += 1
            }
        }
        return cjk + Int((Double(other) / 4.0).rounded(.up))
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF,      // CJK Unified Ideographs
             0x3400...0x4DBF,      // Extension A
             0x3040...0x30FF,      // Hiragana + Katakana
             0xAC00...0xD7AF,      // Hangul
             0x3000...0x303F,      // CJK punctuation
             0xFF00...0xFFEF:      // Full width forms
            return true
        default:
            return false
        }
    }
}

/// Turns stored history plus the new user input into the exact message array
/// that is sent to the provider.
public enum ContextBuilder {
    public struct Result: Equatable, Sendable {
        public let messages: [ConversationMessage]
        public let droppedMessageCount: Int
        public let estimatedTokens: Int

        public init(messages: [ConversationMessage], droppedMessageCount: Int, estimatedTokens: Int) {
            self.messages = messages
            self.droppedMessageCount = droppedMessageCount
            self.estimatedTokens = estimatedTokens
        }
    }

    /// - Parameters:
    ///   - history: messages already stored for the session (any order).
    ///   - input: the new user message, `nil` when regenerating.
    ///   - excludeMessageID: the assistant message being regenerated, if any.
    public static func build(
        history: [ChatMessage],
        input: String?,
        systemPrompt: String?,
        preferences: UserPreferences,
        contextWindow: Int? = nil
    ) -> Result {
        var usable = MessageOrdering.sorted(history).filter { message in
            message.role != .tool
                && !message.isStreaming
                && !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        var dropped = 0

        // Keep at most `maxContextMessages` turns, always preserving the most
        // recent exchange so the model still sees the current question.
        if usable.count > preferences.maxContextMessages {
            dropped += usable.count - preferences.maxContextMessages
            usable.removeFirst(usable.count - preferences.maxContextMessages)
        }

        var budget = min(preferences.maxContextTokens, contextWindow ?? preferences.maxContextTokens)
        budget = max(budget, 512)
        let systemTokens = systemPrompt.map(TokenEstimator.estimate) ?? 0
        let inputTokens = input.map(TokenEstimator.estimate) ?? 0
        var available = budget - systemTokens - inputTokens - 64

        while usable.count > 1 {
            let total = usable.reduce(0) { $0 + TokenEstimator.estimate($1.content) }
            if total <= available {
                break
            }
            usable.removeFirst()
            dropped += 1
        }

        var messages: [ConversationMessage] = []
        if let systemPrompt, !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messages.append(ConversationMessage(role: .system, content: systemPrompt))
        }
        for message in usable where message.role != .system {
            messages.append(ConversationMessage(role: message.role, content: message.content))
        }
        if let input, !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messages.append(ConversationMessage(role: .user, content: input))
        }

        let tokens = messages.reduce(0) { $0 + TokenEstimator.estimate($1.content) }
        return Result(messages: messages, droppedMessageCount: dropped, estimatedTokens: tokens)
    }
}
