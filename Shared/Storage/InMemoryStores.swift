import Foundation

/// Thread safe in-memory `ChatStore` for unit tests and SwiftUI previews.
public actor InMemoryChatStore: ChatStore {
    private var sessions: [UUID: ChatSession] = [:]
    private var messages: [UUID: ChatMessage] = [:]
    /// Mirrors `ChatMessageRecord.updatedAt`: the domain model has no such
    /// field, but incremental sync must report streamed messages that were
    /// created before `date` and edited after it.
    private var messageUpdatedAt: [UUID: Date] = [:]
    private var deletedSessionIDs: Set<UUID> = []

    public init() {}

    public func createSession(_ session: ChatSession) async throws {
        guard !deletedSessionIDs.contains(session.id), sessions[session.id] == nil else { return }
        sessions[session.id] = session
    }

    public func updateSession(_ session: ChatSession) async throws {
        sessions[session.id] = session
    }

    public func deleteSession(id: UUID) async throws {
        sessions[id] = nil
        deletedSessionIDs.insert(id)
        let removed = messages.filter { $0.value.sessionID == id }.map(\.key)
        for messageID in removed {
            messages[messageID] = nil
            messageUpdatedAt[messageID] = nil
        }
    }

    public func fetchDeletedSessionIDs() async throws -> Set<UUID> {
        deletedSessionIDs
    }

    public func fetchSessions() async throws -> [ChatSession] {
        MessageOrdering.sorted(Array(sessions.values))
    }

    public func fetchSession(id: UUID) async throws -> ChatSession? {
        sessions[id]
    }

    public func appendMessage(_ message: ChatMessage) async throws {
        guard !deletedSessionIDs.contains(message.sessionID) else { return }
        if messages[message.id] != nil {
            // Re-appending an existing id is an update, not a new message.
            messages[message.id] = message
            messageUpdatedAt[message.id] = Date()
            return
        }
        messages[message.id] = message
        messageUpdatedAt[message.id] = message.createdAt
        if var session = sessions[message.sessionID] {
            session.messageCount += 1
            session.lastMessagePreview = message.preview
            session.updatedAt = message.createdAt
            session.revision += 1
            sessions[message.sessionID] = session
        }
    }

    public func updateMessage(_ message: ChatMessage) async throws {
        guard !deletedSessionIDs.contains(message.sessionID) else { return }
        messages[message.id] = message
        messageUpdatedAt[message.id] = Date()
        if !message.isStreaming, message.role == .assistant, !message.preview.isEmpty,
           var session = sessions[message.sessionID] {
            session.lastMessagePreview = message.preview
            session.updatedAt = Date()
            sessions[message.sessionID] = session
        }
    }

    public func deleteMessage(id: UUID) async throws {
        guard let message = messages.removeValue(forKey: id) else { return }
        messageUpdatedAt[id] = nil
        if var session = sessions[message.sessionID] {
            session.messageCount = max(0, session.messageCount - 1)
            sessions[message.sessionID] = session
        }
    }

    public func fetchMessages(sessionID: UUID) async throws -> [ChatMessage] {
        MessageOrdering.sorted(messages.values.filter { $0.sessionID == sessionID })
    }

    public func fetchAllMessages() async throws -> [ChatMessage] {
        MessageOrdering.sorted(Array(messages.values))
    }

    public func deleteAll() async throws {
        sessions.removeAll()
        messages.removeAll()
        messageUpdatedAt.removeAll()
        deletedSessionIDs.removeAll()
    }

    public func replaceAll(sessions newSessions: [ChatSession], messages newMessages: [ChatMessage]) async throws {
        // `uniqueKeysWithValues` traps on a duplicate id — a duplicated sync
        // payload must not crash the app.
        sessions = Dictionary(newSessions.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        messages = Dictionary(newMessages.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        messageUpdatedAt = Dictionary(
            newMessages.map { ($0.id, $0.createdAt) },
            uniquingKeysWith: { first, _ in first }
        )
        deletedSessionIDs.removeAll()
    }

    public func changes(since date: Date) async throws -> (sessions: [ChatSession], messages: [ChatMessage]) {
        let changedSessions = sessions.values.filter { $0.updatedAt > date }
        let changedMessages = messages.values.filter { (messageUpdatedAt[$0.id] ?? $0.createdAt) > date }
        return (Array(changedSessions), Array(changedMessages))
    }
}

/// Thread safe in-memory `ConfigurationStore` for unit tests and previews.
public actor InMemoryConfigurationStore: ConfigurationStore {
    private var providers: [UUID: APIProvider] = [:]
    private var models: [String: AIModel] = [:]
    private var assistants: [UUID: AssistantProfile] = [
        AssistantProfile.builtInDefault.id: AssistantProfile.builtInDefault
    ]

    public init() {}

    public func fetchProviders() async throws -> [APIProvider] {
        providers.values.sorted { $0.sortOrder < $1.sortOrder }
    }

    public func saveProvider(_ provider: APIProvider) async throws {
        providers[provider.id] = provider
    }

    public func saveService(_ provider: APIProvider, models newModels: [AIModel]) async throws {
        providers[provider.id] = provider
        for model in newModels {
            models[model.id.key] = model
        }
    }

    public func deleteProvider(id: UUID) async throws {
        providers[id] = nil
        models = models.filter { $0.value.providerID != id }
    }

    public func fetchModels() async throws -> [AIModel] {
        models.values.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.displayName < rhs.displayName
        }
    }

    public func saveModels(_ newModels: [AIModel]) async throws {
        for model in newModels {
            models[model.id.key] = model
        }
    }

    public func deleteModels(providerID: UUID) async throws {
        models = models.filter { $0.value.providerID != providerID }
    }

    public func deleteModel(_ id: ModelIdentifier) async throws {
        models[id.key] = nil
    }

    public func fetchAssistants() async throws -> [AssistantProfile] {
        assistants.values.sorted { $0.sortOrder < $1.sortOrder }
    }

    public func saveAssistant(_ assistant: AssistantProfile) async throws {
        assistants[assistant.id] = assistant
        if assistant.isDefault {
            for (id, var other) in assistants where id != assistant.id {
                other.isDefault = false
                assistants[id] = other
            }
        }
    }

    public func deleteAssistant(id: UUID) async throws {
        assistants[id] = nil
    }

    public func replaceAll(
        providers newProviders: [APIProvider],
        models newModels: [AIModel],
        assistants newAssistants: [AssistantProfile]
    ) async throws {
        // Duplicated ids in a sync payload used to trap inside
        // `Dictionary(uniqueKeysWithValues:)`.
        providers = Dictionary(newProviders.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        models = Dictionary(newModels.map { ($0.id.key, $0) }, uniquingKeysWith: { _, new in new })
        assistants = Dictionary(newAssistants.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
    }

    public func deleteAll() async throws {
        providers.removeAll()
        models.removeAll()
        assistants.removeAll()
    }
}
