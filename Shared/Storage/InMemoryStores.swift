import Foundation

/// Thread safe in-memory `ChatStore` for unit tests and SwiftUI previews.
public actor InMemoryChatStore: ChatStore {
    private var sessions: [UUID: ChatSession] = [:]
    private var messages: [UUID: ChatMessage] = [:]
    private var deletedSessionIDs: Set<UUID> = []

    public init() {}

    public func createSession(_ session: ChatSession) async throws {
        sessions[session.id] = session
    }

    public func updateSession(_ session: ChatSession) async throws {
        sessions[session.id] = session
    }

    public func deleteSession(id: UUID) async throws {
        sessions[id] = nil
        deletedSessionIDs.insert(id)
        messages = messages.filter { $0.value.sessionID != id }
    }

    public func fetchSessions() async throws -> [ChatSession] {
        MessageOrdering.sorted(Array(sessions.values))
    }

    public func fetchSession(id: UUID) async throws -> ChatSession? {
        sessions[id]
    }

    public func appendMessage(_ message: ChatMessage) async throws {
        messages[message.id] = message
        if var session = sessions[message.sessionID] {
            session.messageCount += 1
            session.lastMessagePreview = message.preview
            session.updatedAt = message.createdAt
            session.revision += 1
            sessions[message.sessionID] = session
        }
    }

    public func updateMessage(_ message: ChatMessage) async throws {
        messages[message.id] = message
    }

    public func deleteMessage(id: UUID) async throws {
        guard let message = messages.removeValue(forKey: id) else { return }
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
    }

    public func replaceAll(sessions newSessions: [ChatSession], messages newMessages: [ChatMessage]) async throws {
        sessions = Dictionary(uniqueKeysWithValues: newSessions.map { ($0.id, $0) })
        messages = Dictionary(uniqueKeysWithValues: newMessages.map { ($0.id, $0) })
        deletedSessionIDs.removeAll()
    }

    public func changes(since date: Date) async throws -> (sessions: [ChatSession], messages: [ChatMessage]) {
        let changedSessions = sessions.values.filter { $0.updatedAt > date }
        let changedMessages = messages.values.filter { $0.createdAt > date }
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
        providers = Dictionary(uniqueKeysWithValues: newProviders.map { ($0.id, $0) })
        models = Dictionary(uniqueKeysWithValues: newModels.map { ($0.id.key, $0) })
        assistants = Dictionary(uniqueKeysWithValues: newAssistants.map { ($0.id, $0) })
    }

    public func deleteAll() async throws {
        providers.removeAll()
        models.removeAll()
        assistants.removeAll()
    }
}
