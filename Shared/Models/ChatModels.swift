import Foundation

public enum MessageRole: String, Codable, Hashable, Sendable, CaseIterable {
    case system
    case user
    case assistant
    case tool

    public var isAssistant: Bool { self == .assistant }
}

/// A single chat turn. This is the domain model; the SwiftData entity lives in
/// `ChatMessageRecord` and the wire DTO lives in `OpenAIChatMessage`.
public struct ChatMessage: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var sessionID: UUID
    public var role: MessageRole
    public var content: String
    /// Chain-of-thought produced by reasoner models. Never spoken aloud.
    public var reasoningContent: String?
    public var createdAt: Date
    public var isStreaming: Bool
    /// Populated when generation failed for this message.
    public var errorText: String?
    public var modelID: ModelIdentifier?
    public var tokenCount: Int?
    /// Monotonic ordering key inside a session (seconds since reference date).
    public var order: Double

    public init(
        id: UUID = UUID(),
        sessionID: UUID,
        role: MessageRole,
        content: String,
        reasoningContent: String? = nil,
        createdAt: Date = Date(),
        isStreaming: Bool = false,
        errorText: String? = nil,
        modelID: ModelIdentifier? = nil,
        tokenCount: Int? = nil,
        order: Double = Date().timeIntervalSinceReferenceDate
    ) {
        self.id = id
        self.sessionID = sessionID
        self.role = role
        self.content = content
        self.reasoningContent = reasoningContent
        self.createdAt = createdAt
        self.isStreaming = isStreaming
        self.errorText = errorText
        self.modelID = modelID
        self.tokenCount = tokenCount
        self.order = order
    }

    public var displayContent: String {
        if content.isEmpty, let errorText { return errorText }
        return content
    }

    public var preview: String {
        let source = content.isEmpty ? (reasoningContent ?? "") : content
        let flattened = source
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(flattened.prefix(120))
    }
}

/// A conversation. Messages are stored separately (see `ChatMessageRecord`).
public struct ChatSession: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var modelID: ModelIdentifier?
    public var assistantID: UUID?
    public var createdAt: Date
    public var updatedAt: Date
    public var isPinned: Bool
    public var lastMessagePreview: String
    public var messageCount: Int
    /// Bumped on every local mutation, used for sync conflict resolution.
    public var revision: Int

    public init(
        id: UUID = UUID(),
        title: String = "新对话",
        modelID: ModelIdentifier? = nil,
        assistantID: UUID? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        lastMessagePreview: String = "",
        messageCount: Int = 0,
        revision: Int = 0
    ) {
        self.id = id
        self.title = title
        self.modelID = modelID
        self.assistantID = assistantID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.lastMessagePreview = lastMessagePreview
        self.messageCount = messageCount
        self.revision = revision
    }
}

/// A conversation with its messages, as loaded for the chat screen.
public struct ChatThread: Identifiable, Hashable, Sendable {
    public var session: ChatSession
    public var messages: [ChatMessage]

    public init(session: ChatSession, messages: [ChatMessage]) {
        self.session = session
        self.messages = messages
    }

    public var id: UUID { session.id }
}

/// Ordering helper shared by repositories and sync so both platforms agree on
/// message order even when wall clock timestamps collide.
public enum MessageOrdering {
    public static func sorted(_ messages: [ChatMessage]) -> [ChatMessage] {
        messages.sorted { lhs, rhs in
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    public static func sorted(_ sessions: [ChatSession]) -> [ChatSession] {
        sessions.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }
}
