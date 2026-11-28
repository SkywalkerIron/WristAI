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

    /// Room kept free for the completion when the caller does not know the
    /// model's `max_tokens`. Without it a context that exactly fills the window
    /// leaves the provider no space to answer.
    public static let defaultReservedOutputTokens = 1024

    /// Smallest useful budget, so a tiny `maxContextTokens` still sends the
    /// current question instead of an empty request.
    private static let minimumBudget = 512
    private static let truncationMarker = "\n…（内容过长，已截断）…\n"

    /// - Parameters:
    ///   - history: messages already stored for the session (any order).
    ///   - input: the new user message, `nil` when regenerating.
    ///   - contextWindow: the model's window in tokens, if known.
    ///   - reservedOutputTokens: tokens kept free for the reply.
    public static func build(
        history: [ChatMessage],
        input: String?,
        systemPrompt: String?,
        preferences: UserPreferences,
        contextWindow: Int? = nil,
        reservedOutputTokens: Int = ContextBuilder.defaultReservedOutputTokens
    ) -> Result {
        var usable = MessageOrdering.sorted(history).filter { message in
            message.role != .tool
                && !message.isStreaming
                // A failed answer is not context: it is an error banner.
                && message.errorText == nil
                && !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                // Synthetic "stopped" placeholder, not something the user said.
                && message.content.trimmingCharacters(in: .whitespacesAndNewlines) != ChatPlaceholder.stopped
        }

        // Exactly one system prompt is sent: the assistant's, or the last one
        // stored in the thread when the caller has none. Historical system
        // messages are folded in here instead of being sent a second time.
        let storedSystemPrompt = usable.last(where: { $0.role == .system })?.content
        var effectiveSystemPrompt = systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        if effectiveSystemPrompt?.isEmpty ?? true {
            effectiveSystemPrompt = storedSystemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if effectiveSystemPrompt?.isEmpty ?? true {
            effectiveSystemPrompt = nil
        }
        usable.removeAll { $0.role == .system }

        // The caller may hand over a history that already ends with the text
        // being sent (retry after a failed turn). Sending it twice makes the
        // model answer its own echo.
        var inputToSend = input
        let trimmedInput = input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let last = usable.last, last.role == .user,
           last.content.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedInput {
            inputToSend = nil
        }
        if trimmedInput.isEmpty {
            inputToSend = nil
        }

        var dropped = 0

        // Keep at most `maxContextMessages` turns, always preserving the most
        // recent exchange so the model still sees the current question.
        if usable.count > preferences.maxContextMessages {
            dropped += usable.count - preferences.maxContextMessages
            usable.removeFirst(usable.count - preferences.maxContextMessages)
        }

        var budget = min(preferences.maxContextTokens, contextWindow ?? preferences.maxContextTokens)
        budget = max(budget, minimumBudget)
        let systemTokens = effectiveSystemPrompt.map(TokenEstimator.estimate) ?? 0
        let inputTokens = inputToSend.map(TokenEstimator.estimate) ?? 0
        // Never reserve more than half of the window: a model advertising a
        // 1024 token max_tokens must still get a usable prompt.
        let reservedOutput = min(max(reservedOutputTokens, 0), budget / 2)
        var available = budget - systemTokens - inputTokens - reservedOutput - 64

        // Drop whole messages from the oldest end first.
        var historyTokens = usable.reduce(0) { $0 + TokenEstimator.estimate($1.content) }
        while usable.count > 1, historyTokens > available {
            historyTokens -= TokenEstimator.estimate(usable[0].content)
            usable.removeFirst()
            dropped += 1
        }

        // A single message larger than the whole budget cannot be dropped —
        // it is usually the question. Clip it instead of sending a request the
        // provider will reject with `context_length_exceeded`.
        if available < 32 {
            if !usable.isEmpty {
                dropped += usable.count
                usable.removeAll()
            }
        } else if usable.count == 1,
                  let only = usable.first,
                  TokenEstimator.estimate(only.content) > available {
            var clipped = only
            clipped.content = clip(only.content, toTokens: available)
            if clipped.content.isEmpty {
                dropped += 1
                usable.removeAll()
            } else {
                usable = [clipped]
            }
        }

        var messages: [ConversationMessage] = []
        if let effectiveSystemPrompt {
            messages.append(ConversationMessage(role: .system, content: effectiveSystemPrompt))
        }
        for message in usable where !message.content.isEmpty {
            messages.append(ConversationMessage(role: message.role, content: message.content))
        }
        if let inputToSend, !trimmedInput.isEmpty {
            messages.append(ConversationMessage(role: .user, content: inputToSend))
        }

        let tokens = messages.reduce(0) { $0 + TokenEstimator.estimate($1.content) }
        return Result(messages: messages, droppedMessageCount: dropped, estimatedTokens: tokens)
    }

    /// Clips `text` to fit `limit` estimated tokens, keeping both ends: the
    /// start of a message carries the topic, the end carries the question.
    private static func clip(_ text: String, toTokens limit: Int) -> String {
        guard limit > 0 else { return "" }
        guard TokenEstimator.estimate(text) > limit else { return text }
        let budget = limit - TokenEstimator.estimate(truncationMarker)
        guard budget > 0 else { return "" }

        let characters = Array(text)
        var low = 0
        var high = characters.count
        var best = ""
        while low <= high {
            let mid = (low + high) / 2
            let headCount = mid * 3 / 5
            let tailCount = mid - headCount
            let candidate = String(characters[0..<headCount])
                + truncationMarker
                + String(characters[(characters.count - tailCount)...])
            if TokenEstimator.estimate(candidate) <= budget {
                best = candidate
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return best
    }
}
