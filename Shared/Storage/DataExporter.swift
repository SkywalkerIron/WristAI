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

    /// Header names whose values are stripped from an export. Extends the
    /// logger's list with headers that carry credentials but are not covered
    /// by `SecretRedactor` (which lives in the logging layer).
    static let sensitiveExportHeaders: Set<String> = SecretRedactor.sensitiveHeaderNames.union([
        "cookie", "set-cookie", "proxy-authorization", "x-auth-token", "x-access-token"
    ])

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
        let rawProviders = try await configurationStore.fetchProviders()
        let providers = rawProviders.map { provider in
            var copy = provider
            copy.customHeaders = copy.customHeaders.filter { name, _ in
                !Self.sensitiveExportHeaders.contains(name.lowercased())
            }
            // `https://user:pass@host` would smuggle a credential into a file
            // the user shares. The key itself already lives in the Keychain.
            copy.baseURL = Self.strippingCredentials(from: copy.baseURL)
            return copy
        }
        return Archive(
            schemaVersion: SyncConstants.schemaVersion,
            exportedAt: Date(),
            providers: providers,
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
        Self.removeStaleExports(keeping: url)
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
        // `data(using:)` returning nil used to silently produce a URL that
        // pointed at no file at all.
        guard let data = lines.joined(separator: "\n").data(using: .utf8) else {
            throw DataExporterError.encodingFailed
        }
        let url = Self.exportDirectory()
            .appendingPathComponent("WristAI-transcript-\(Self.timestamp()).txt")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        Self.removeStaleExports(keeping: url)
        return url
    }

    /// Deletes every previously written export except `keep`. Transcripts and
    /// archives contain the whole conversation, so they must not accumulate in
    /// the temporary directory.
    public static func removeStaleExports(keeping keep: URL? = nil) {
        let directory = exportDirectory()
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        for url in contents where url != keep {
            guard url.lastPathComponent.hasPrefix("WristAI-export-")
                || url.lastPathComponent.hasPrefix("WristAI-transcript-") else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Removes every export file (设置 → 清除导出文件).
    public static func removeAllExports() {
        removeStaleExports(keeping: nil)
    }

    public static func exportDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WristAI-Export", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        return directory
    }

    private static func strippingCredentials(from url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.user != nil || components.password != nil else {
            return url
        }
        components.user = nil
        components.password = nil
        return components.url ?? url
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: Date())
    }
}

public enum DataExporterError: Error, LocalizedError {
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "导出内容无法编码为文本"
        }
    }
}
