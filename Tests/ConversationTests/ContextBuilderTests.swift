import Foundation
import XCTest

final class ContextBuilderTests: XCTestCase {
    // `ChatMessage.order` defaults to the current time, which makes ordering
    // depend on wall-clock resolution (and on the uuid tie-break). Every test
    // below passes an explicit `order` so the expectations are deterministic.

    func testBuildsMessages() {
        let history = [
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi", order: 1),
            ChatMessage(sessionID: UUID(), role: .assistant, content: "Hello", order: 2)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "How are you?",
            systemPrompt: "You are helpful",
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 4)
        XCTAssertEqual(result.messages[0].role, .system)
        XCTAssertEqual(result.messages[1].role, .user)
        XCTAssertEqual(result.messages[2].role, .assistant)
        XCTAssertEqual(result.messages[3].role, .user)
    }

    func testBuildsWithoutSystemPrompt() {
        let history = [
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi", order: 1)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "How are you?",
            systemPrompt: nil,
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 2)
        XCTAssertEqual(result.messages[0].role, .user)
        XCTAssertEqual(result.messages[1].role, .user)
    }

    func testTrimsToMaxContextMessages() {
        var history: [ChatMessage] = []
        for i in 0..<30 {
            history.append(ChatMessage(sessionID: UUID(), role: .user, content: "Message \(i)", order: Double(i)))
        }
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: nil,
            preferences: UserPreferences(maxContextMessages: 10)
        )
        XCTAssertEqual(result.messages.count, 11)
        XCTAssertEqual(result.droppedMessageCount, 20)
    }

    func testTrimsToMaxContextTokens() {
        let longText = String(repeating: "a", count: 10000)
        let history = [
            ChatMessage(sessionID: UUID(), role: .user, content: longText, order: 1)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: nil,
            preferences: UserPreferences(maxContextTokens: 1000)
        )
        // The newest history message is never dropped, even when it alone
        // exceeds the budget.
        XCTAssertEqual(result.messages.count, 2)
    }

    func testPreservesRecentMessages() {
        var history: [ChatMessage] = []
        for i in 0..<30 {
            history.append(ChatMessage(sessionID: UUID(), role: .user, content: "Message \(i)", order: Double(i)))
        }
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: nil,
            preferences: UserPreferences(maxContextMessages: 10)
        )
        // The last 10 history messages are Message 20 ... Message 29, then the
        // new input is appended at the end.
        XCTAssertEqual(result.messages.count, 11)
        XCTAssertEqual(result.messages[0].content, "Message 20")
        XCTAssertEqual(result.messages[9].content, "Message 29")
        XCTAssertEqual(result.messages[10].content, "Hi")
    }

    func testBuildsForRegeneration() {
        let history = [
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi", order: 1),
            ChatMessage(sessionID: UUID(), role: .assistant, content: "Hello", order: 2)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: nil,
            systemPrompt: nil,
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 2)
        XCTAssertEqual(result.messages[0].role, .user)
        XCTAssertEqual(result.messages[1].role, .assistant)
    }

    func testFiltersStreamingMessages() {
        let history = [
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi", isStreaming: true, order: 1),
            ChatMessage(sessionID: UUID(), role: .assistant, content: "Hello", isStreaming: false, order: 2)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: nil,
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 2)
    }

    func testFiltersEmptyMessages() {
        let history = [
            ChatMessage(sessionID: UUID(), role: .user, content: "", order: 1),
            ChatMessage(sessionID: UUID(), role: .assistant, content: "Hello", order: 2)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: nil,
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 2)
    }

    func testPreservesSystemPrompt() {
        let history = [
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi", order: 1)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "How are you?",
            systemPrompt: "You are helpful",
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 3)
        XCTAssertEqual(result.messages[0].role, .system)
        XCTAssertEqual(result.messages[0].content, "You are helpful")
    }

    func testDoesNotRepeatTrailingIdenticalInput() {
        // Retry after a failed turn: the history already ends with the text we
        // are about to send, so it must not be appended a second time.
        let history = [
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi", order: 1)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: nil,
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 1)
        XCTAssertEqual(result.messages[0].content, "Hi")
    }

    func testUsesStoredSystemPromptWhenCallerHasNone() {
        let history = [
            ChatMessage(sessionID: UUID(), role: .system, content: "Stored", order: 1),
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi", order: 2)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "Hello",
            systemPrompt: nil,
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 3)
        XCTAssertEqual(result.messages[0].role, .system)
        XCTAssertEqual(result.messages[0].content, "Stored")
    }

    func testDropsStoppedPlaceholder() {
        let history = [
            ChatMessage(sessionID: UUID(), role: .assistant, content: ChatPlaceholder.stopped, order: 1)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: nil,
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 1)
        XCTAssertEqual(result.messages[0].content, "Hi")
    }

    func testDropsFailedMessages() {
        let history = [
            ChatMessage(
                sessionID: UUID(),
                role: .assistant,
                content: "partial answer",
                errorText: "网络连接失败",
                order: 1
            )
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: nil,
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 1)
        XCTAssertEqual(result.messages[0].content, "Hi")
    }

    func testIgnoresSystemMessagesStoredInHistory() {
        // A system prompt persisted with an old conversation must not leak in
        // next to the currently selected assistant prompt.
        let history = [
            ChatMessage(sessionID: UUID(), role: .system, content: "Old prompt", order: 1),
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi", order: 2)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "Hello",
            systemPrompt: "New prompt",
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 3)
        XCTAssertEqual(result.messages[0].role, .system)
        XCTAssertEqual(result.messages[0].content, "New prompt")
        XCTAssertFalse(result.messages.contains { $0.content == "Old prompt" })
    }

    func testKeepsAtLeastOneHistoryMessageWhenOverBudget() {
        let history = [
            ChatMessage(sessionID: UUID(), role: .user, content: String(repeating: "a", count: 4000), order: 1),
            ChatMessage(sessionID: UUID(), role: .assistant, content: String(repeating: "b", count: 4000), order: 2)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: nil,
            preferences: UserPreferences(maxContextTokens: 600)
        )
        // Budget is clamped to at least 512 tokens; the loop stops at one
        // remaining message so the newest turn survives.
        XCTAssertEqual(result.messages.count, 2)
        XCTAssertEqual(result.droppedMessageCount, 1)
        XCTAssertTrue(result.messages[0].content.hasPrefix("bbb"))
    }
}
