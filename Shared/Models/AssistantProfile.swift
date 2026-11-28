import Foundation

/// A reusable system prompt ("AI 助手") that can be attached to a session.
public struct AssistantProfile: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var systemPrompt: String
    /// SF Symbol name used as the avatar.
    public var icon: String
    public var isDefault: Bool
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var revision: Int

    public init(
        id: UUID = UUID(),
        name: String,
        systemPrompt: String,
        icon: String = "sparkles",
        isDefault: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        revision: Int = 0
    ) {
        self.id = id
        self.name = name
        self.systemPrompt = systemPrompt
        self.icon = icon
        self.isDefault = isDefault
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.revision = revision
    }

    public static let builtInDefault = AssistantProfile(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: "默认助手",
        systemPrompt: "你是一个乐于助人的 AI 助手。回答要准确、简洁，使用用户的语言。",
        icon: "sparkles",
        isDefault: true
    )
}
