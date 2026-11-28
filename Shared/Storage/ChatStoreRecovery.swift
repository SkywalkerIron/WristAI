import Foundation

/// Startup sweep for messages that were left mid-flight by a crash, a watchdog
/// kill or a phone call that tore down the process.
///
/// A message row is written with `isStreaming == true` before the first token
/// arrives and is flipped to `false` when the turn terminates. If the process
/// dies in between, the row stays `isStreaming` forever: the UI shows a
/// spinner that never stops and the message is filtered out of every future
/// context (see `ContextBuilder`), so the conversation silently loses a turn.
///
/// Call `recoverInterruptedMessages(in:)` once after the `ModelContainer` is
/// created and before the first turn:
///
/// ```swift
/// let chatStore = SwiftDataChatStore(container: container)
/// Task { try? await ChatStoreRecovery.recoverInterruptedMessages(in: chatStore) }
/// ```
///
/// `ChatService` also runs the sweep lazily before its first turn, so a missed
/// call site only delays the cleanup instead of losing it.
public enum ChatStoreRecovery {
    /// Error text written into a message whose generation never finished.
    public static let interruptedErrorText = "生成已中断"

    /// Flips every `isStreaming` message to a terminal state.
    /// - Returns: the number of repaired messages.
    @discardableResult
    public static func recoverInterruptedMessages(in store: any ChatStore) async throws -> Int {
        let messages = try await store.fetchAllMessages()
        var recovered = 0
        for message in messages where message.isStreaming {
            var repaired = message
            repaired.isStreaming = false
            if repaired.errorText == nil {
                repaired.errorText = interruptedErrorText
            }
            // A message with neither text nor reasoning would render as an
            // empty bubble; keep the error as its visible content instead.
            try await store.updateMessage(repaired)
            recovered += 1
        }
        return recovered
    }
}
