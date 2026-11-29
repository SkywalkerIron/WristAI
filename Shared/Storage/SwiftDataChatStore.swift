import Foundation
import SwiftData

/// SwiftData backed implementation of `ChatStore`.
public final class SwiftDataChatStore: ChatStore {
    private let executor: SwiftDataExecutor

    public init(container: ModelContainer) {
        self.executor = SwiftDataExecutor(container: container)
    }

    public func createSession(_ session: ChatSession) async throws {
        try await executor.perform { context in
            guard try Self.sessionRecord(session.id, in: context) == nil else { return }
            context.insert(ChatSessionRecord(session))
        }
    }

    public func updateSession(_ session: ChatSession) async throws {
        try await executor.perform { context in
            if let record = try Self.sessionRecord(session.id, in: context), record.deletedAt == nil {
                record.apply(session)
            }
        }
    }

    public func deleteSession(id: UUID) async throws {
        try await executor.perform { context in
            let record: ChatSessionRecord
            if let existing = try Self.sessionRecord(id, in: context) {
                record = existing
            } else {
                record = ChatSessionRecord(ChatSession(id: id))
                context.insert(record)
            }
            record.title = ""
            record.lastMessagePreview = ""
            record.messageCount = 0
            record.deletedAt = Date()
            for message in try Self.messageRecords(sessionID: id, in: context) {
                context.delete(message)
            }
        }
    }

    public func fetchDeletedSessionIDs() async throws -> Set<UUID> {
        try await executor.perform { context in
            let deleted = try context.fetch(FetchDescriptor<ChatSessionRecord>()).filter { $0.deletedAt != nil }
            return Set(deleted.map(\.id))
        }
    }

    public func fetchSessions() async throws -> [ChatSession] {
        try await executor.perform { context in
            let descriptor = FetchDescriptor<ChatSessionRecord>(
                sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
            )
            return try context.fetch(descriptor)
                .filter { $0.deletedAt == nil }
                .map(\.domain)
        }
    }

    public func fetchSession(id: UUID) async throws -> ChatSession? {
        try await executor.perform { context in
            // Soft deleted rows stay in the store for sync tombstones; they
            // must not resurface through a direct lookup either.
            guard let record = try Self.sessionRecord(id, in: context), record.deletedAt == nil else {
                return nil
            }
            return record.domain
        }
    }

    public func appendMessage(_ message: ChatMessage) async throws {
        try await executor.perform { context in
            let session = try Self.sessionRecord(message.sessionID, in: context)
            guard session?.deletedAt == nil else { return }
            // Re-appending the same id (retry, sync replay) must not insert a
            // second row nor bump `messageCount` twice.
            if let existing = try Self.messageRecord(message.id, in: context) {
                existing.apply(message)
                return
            }
            context.insert(ChatMessageRecord(message))
            if let session {
                session.messageCount += 1
                session.lastMessagePreview = message.preview
                session.updatedAt = message.createdAt
                session.revision += 1
            }
        }
    }

    public func updateMessage(_ message: ChatMessage) async throws {
        try await executor.perform { context in
            if let record = try Self.messageRecord(message.id, in: context) {
                record.apply(message)
            }
            // Only a finished assistant answer becomes the session preview: a
            // failed/empty one would otherwise blank the list subtitle.
            if !message.isStreaming, message.role == .assistant,
               !message.preview.isEmpty,
               let session = try Self.sessionRecord(message.sessionID, in: context) {
                session.lastMessagePreview = message.preview
                session.updatedAt = Date()
            }
        }
    }

    public func deleteMessage(id: UUID) async throws {
        try await executor.perform { context in
            if let record = try Self.messageRecord(id, in: context) {
                let sessionID = record.sessionID
                context.delete(record)
                if let session = try Self.sessionRecord(sessionID, in: context) {
                    session.messageCount = max(0, session.messageCount - 1)
                }
            }
        }
    }

    public func fetchMessages(sessionID: UUID) async throws -> [ChatMessage] {
        try await executor.perform { context in
            MessageOrdering.sorted(try Self.messageRecords(sessionID: sessionID, in: context).map(\.domain))
        }
    }

    public func fetchAllMessages() async throws -> [ChatMessage] {
        try await executor.perform { context in
            try context.fetch(FetchDescriptor<ChatMessageRecord>()).map(\.domain)
        }
    }

    public func deleteAll() async throws {
        try await executor.perform { context in
            for record in try context.fetch(FetchDescriptor<ChatMessageRecord>()) {
                context.delete(record)
            }
            for record in try context.fetch(FetchDescriptor<ChatSessionRecord>()) {
                context.delete(record)
            }
        }
    }

    public func replaceAll(sessions: [ChatSession], messages: [ChatMessage]) async throws {
        try await executor.perform { context in
            let sessionIDs = Set(sessions.map(\.id))
            let messageIDs = Set(messages.map(\.id))
            for record in try context.fetch(FetchDescriptor<ChatSessionRecord>()) where !sessionIDs.contains(record.id) {
                context.delete(record)
            }
            for record in try context.fetch(FetchDescriptor<ChatMessageRecord>())
            where !messageIDs.contains(record.id) || (!sessions.isEmpty && !sessionIDs.contains(record.sessionID)) {
                // Orphans whose session no longer exists would otherwise stay
                // in the store forever and leak into exports. Only applied when
                // the caller sent a full session list.
                context.delete(record)
            }
            for session in sessions {
                if let record = try Self.sessionRecord(session.id, in: context) {
                    record.apply(session)
                } else {
                    context.insert(ChatSessionRecord(session))
                }
            }
            for message in messages {
                if let record = try Self.messageRecord(message.id, in: context) {
                    record.apply(message)
                } else {
                    context.insert(ChatMessageRecord(message))
                }
            }
        }
    }

    public func changes(since date: Date) async throws -> (sessions: [ChatSession], messages: [ChatMessage]) {
        try await executor.perform { context in
            let sessions = try context.fetch(FetchDescriptor<ChatSessionRecord>())
                .filter { $0.deletedAt == nil && $0.updatedAt > date }
                .map(\.domain)
            let messages = try context.fetch(FetchDescriptor<ChatMessageRecord>())
                .filter { $0.updatedAt > date }
                .map(\.domain)
            return (sessions, messages)
        }
    }

    // MARK: - Helpers

    private static func sessionRecord(_ id: UUID, in context: ModelContext) throws -> ChatSessionRecord? {
        var descriptor = FetchDescriptor<ChatSessionRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private static func messageRecord(_ id: UUID, in context: ModelContext) throws -> ChatMessageRecord? {
        var descriptor = FetchDescriptor<ChatMessageRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private static func messageRecords(sessionID: UUID, in context: ModelContext) throws -> [ChatMessageRecord] {
        let descriptor = FetchDescriptor<ChatMessageRecord>(
            predicate: #Predicate { $0.sessionID == sessionID },
            sortBy: [SortDescriptor(\.order)]
        )
        return try context.fetch(descriptor)
    }
}
