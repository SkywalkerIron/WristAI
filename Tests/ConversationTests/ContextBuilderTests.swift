import Foundation
import XCTest

final class ContextBuilderTests: XCTestCase {
    func testBuildsMessages() {
        let history = [
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi"),
            ChatMessage(sessionID: UUID(), role: .assistant, content: "Hello")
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
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi")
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
            history.append(ChatMessage(sessionID: UUID(), role: .user, content: "Message \(i)"))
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
            ChatMessage(sessionID: UUID(), role: .user, content: longText)
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: nil,
            preferences: UserPreferences(maxContextTokens: 1000)
        )
        XCTAssertEqual(result.messages.count, 2)
    }

    func testPreservesRecentMessages() {
        var history: [ChatMessage] = []
        for i in 0..<30 {
            history.append(ChatMessage(sessionID: UUID(), role: .user, content: "Message \(i)"))
        }
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: nil,
            preferences: UserPreferences(maxContextMessages: 10)
        )
        XCTAssertEqual(result.messages.count, 11)
        XCTAssertEqual(result.messages[9].content, "Message 28")
        XCTAssertEqual(result.messages[10].content, "Hi")
    }

    func testBuildsForRegeneration() {
        let history = [
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi"),
            ChatMessage(sessionID: UUID(), role: .assistant, content: "Hello")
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
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi", isStreaming: true),
            ChatMessage(sessionID: UUID(), role: .assistant, content: "Hello", isStreaming: false)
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
            ChatMessage(sessionID: UUID(), role: .user, content: ""),
            ChatMessage(sessionID: UUID(), role: .assistant, content: "Hello")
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
            ChatMessage(sessionID: UUID(), role: .user, content: "Hi")
        ]
        let result = ContextBuilder.build(
            history: history,
            input: "Hi",
            systemPrompt: "You are helpful",
            preferences: .default
        )
        XCTAssertEqual(result.messages.count, 2)
        XCTAssertEqual(result.messages[0].role, .system)
    }
}
