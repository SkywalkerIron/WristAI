import Foundation

/// Builds export files for 设置 → 数据导出.
///
/// Two formats are produced:
/// * `.json` — a complete, re-importable archive without any secrets.
/// * `.txt`  — a human readable transcript for sharing or archiving.
public struct DataExporter: Sendable {
    public struct Archive: Codable, Sendable {
        public var schemaVersion: Int
        public var exportedAt: Date
        public var providers: [APIProvider]
        public var models: [AIModel]
        public var assistants: [AssistantProfile]
        public var preferences: UserPreferences
        public var voice: VoiceSettings
        public var sessions: [ChatSession]
        public var messages: [ChatMessage]
    }

    private let chatStore: any ChatStore
    private let configurationStore: any ConfigurationStore

    public init(chatStore: any ChatStore, configurationStore: any ConfigurationStore) {
        self.chatStore = chatStore
        self.configurationStore = configurationStore
    }

    public func buildArchive(
        preferences: UserPreferences,
        voice: VoiceSettings
    ) async throws -> Archive {
        let sessions = try await chatStore.fetchSessions()
        let messages = try await chatStore.fetchAllMessages()
        return Archive(
            schemaVersion: SyncConstants.schemaVersion,
            exportedAt: Date(),
            providers: try await configurationStore.fetchProviders(),
            models: try await configurationStore.fetchModels(),
            assistants: try await configurationStore.fetchAssistants(),
            preferences: preferences,
            voice: voice,
            sessions: sessions,
            messages: messages
        )
    }

    /// Writes the archive to a temporary file and returns its URL.
    public func exportJSON(
        preferences: UserPreferences,
        voice: VoiceSettings
    ) async throws -> URL {
        let archive = try await buildArchive(preferences: preferences, voice: voice)
        let data = try AppJSON.prettyEncoder.encode(archive)
        let url = Self.exportDirectory()
            .appendingPathComponent("WristAI-export-\(Self.timestamp()).json")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// Writes a readable transcript to a temporary file and returns its URL.
    public func exportTranscript() async throws -> URL {
        let sessions = try await chatStore.fetchSessions()
        let messages = try await chatStore.fetchAllMessages()
        var lines: [String] = ["WristAI 聊天记录导出", ""]
        let formatter = ISO8601DateFormatter()
        for session in MessageOrdering.sorted(sessions) {
            lines.append("## \(session.title)")
            lines.append("创建于 \(formatter.string(from: session.createdAt))")
            for message in messages.filter({ $0.sessionID == session.id }) {
                let role: String
                switch message.role {
                case .user: role = "用户"
                case .assistant: role = "AI"
                case .system: role = "系统"
                case .tool: role = "工具"
                }
                lines.append("[\(role)] \(message.content)")
                if let reasoning = message.reasoningContent, !reasoning.isEmpty {
                    lines.append("[思考] \(reasoning)")
                }
            }
            lines.append("")
        }
        let url = Self.exportDirectory()
            .appendingPathComponent("WristAI-transcript-\(Self.timestamp()).txt")
        try lines.joined(separator: "\n").data(using: .utf8)?.write(to: url, options: [.atomic])
        return url
    }

    public static func exportDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WristAI-Export", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: Date())
    }
}
