import Foundation
import SwiftData

// SwiftData entities. They mirror the Codable domain models but flatten
// composite values (JSON payloads, split identifiers) because SwiftData can
// only persist simple attribute types.

@Model
final class ChatSessionRecord {
    @Attribute(.unique) var id: UUID
    var title: String
    var modelProviderID: UUID?
    var modelID: String?
    var assistantID: UUID?
    var createdAt: Date
    var updatedAt: Date
    var isPinned: Bool
    var lastMessagePreview: String
    var messageCount: Int
    var revision: Int
    var deletedAt: Date?

    init(id: UUID, title: String, modelProviderID: UUID?, modelID: String?, assistantID: UUID?,
         createdAt: Date, updatedAt: Date, isPinned: Bool, lastMessagePreview: String,
         messageCount: Int, revision: Int, deletedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.modelProviderID = modelProviderID
        self.modelID = modelID
        self.assistantID = assistantID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.lastMessagePreview = lastMessagePreview
        self.messageCount = messageCount
        self.revision = revision
        self.deletedAt = deletedAt
    }
}

@Model
final class ChatMessageRecord {
    @Attribute(.unique) var id: UUID
    var sessionID: UUID
    var role: String
    var content: String
    var reasoningContent: String?
    var createdAt: Date
    var updatedAt: Date
    var errorText: String?
    var modelProviderID: UUID?
    var modelID: String?
    var tokenCount: Int?
    var order: Double
    var isStreaming: Bool

    init(id: UUID, sessionID: UUID, role: String, content: String, reasoningContent: String?,
         createdAt: Date, updatedAt: Date, errorText: String?, modelProviderID: UUID?,
         modelID: String?, tokenCount: Int?, order: Double, isStreaming: Bool) {
        self.id = id
        self.sessionID = sessionID
        self.role = role
        self.content = content
        self.reasoningContent = reasoningContent
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.errorText = errorText
        self.modelProviderID = modelProviderID
        self.modelID = modelID
        self.tokenCount = tokenCount
        self.order = order
        self.isStreaming = isStreaming
    }
}

@Model
final class ProviderRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var baseURLString: String
    var apiKeyReference: String
    var hasAPIKey: Bool?
    var customHeadersJSON: Data
    var timeoutSeconds: Double
    var defaultModelID: String?
    var parametersJSON: Data
    var supportsStreaming: Bool
    var isReasoningCapable: Bool
    var modelsEndpointAvailable: Bool
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date
    var isArchived: Bool

    init(id: UUID, name: String, baseURLString: String, apiKeyReference: String, hasAPIKey: Bool?,
         customHeadersJSON: Data, timeoutSeconds: Double, defaultModelID: String?,
         parametersJSON: Data, supportsStreaming: Bool, isReasoningCapable: Bool,
         modelsEndpointAvailable: Bool, sortOrder: Int, createdAt: Date, updatedAt: Date,
         isArchived: Bool) {
        self.id = id
        self.name = name
        self.baseURLString = baseURLString
        self.apiKeyReference = apiKeyReference
        self.hasAPIKey = hasAPIKey
        self.customHeadersJSON = customHeadersJSON
        self.timeoutSeconds = timeoutSeconds
        self.defaultModelID = defaultModelID
        self.parametersJSON = parametersJSON
        self.supportsStreaming = supportsStreaming
        self.isReasoningCapable = isReasoningCapable
        self.modelsEndpointAvailable = modelsEndpointAvailable
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isArchived = isArchived
    }
}

@Model
final class ModelRecord {
    @Attribute(.unique) var key: String
    var providerID: UUID
    var modelID: String
    var displayName: String
    var isFavorite: Bool
    var isHidden: Bool
    var sortOrder: Int
    var overridesJSON: Data
    var contextWindow: Int?
    var capabilitiesJSON: Data
    var isManual: Bool
    var addedAt: Date
    var lastSeenAt: Date?
    var modifiedAt: Date?

    init(key: String, providerID: UUID, modelID: String, displayName: String, isFavorite: Bool,
         isHidden: Bool, sortOrder: Int, overridesJSON: Data, contextWindow: Int?,
         capabilitiesJSON: Data, isManual: Bool, addedAt: Date, lastSeenAt: Date?, modifiedAt: Date? = nil) {
        self.key = key
        self.providerID = providerID
        self.modelID = modelID
        self.displayName = displayName
        self.isFavorite = isFavorite
        self.isHidden = isHidden
        self.sortOrder = sortOrder
        self.overridesJSON = overridesJSON
        self.contextWindow = contextWindow
        self.capabilitiesJSON = capabilitiesJSON
        self.isManual = isManual
        self.addedAt = addedAt
        self.lastSeenAt = lastSeenAt
        self.modifiedAt = modifiedAt
    }
}

@Model
final class AssistantRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var systemPrompt: String
    var icon: String
    var isDefault: Bool
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date
    var revision: Int

    init(id: UUID, name: String, systemPrompt: String, icon: String, isDefault: Bool,
         sortOrder: Int, createdAt: Date, updatedAt: Date, revision: Int) {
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
}

// MARK: - Mapping

extension ChatSessionRecord {
    convenience init(_ session: ChatSession) {
        self.init(
            id: session.id,
            title: session.title,
            modelProviderID: session.modelID?.providerID,
            modelID: session.modelID?.modelID,
            assistantID: session.assistantID,
            createdAt: session.createdAt,
            updatedAt: session.updatedAt,
            isPinned: session.isPinned,
            lastMessagePreview: session.lastMessagePreview,
            messageCount: session.messageCount,
            revision: session.revision
        )
    }

    func apply(_ session: ChatSession) {
        title = session.title
        modelProviderID = session.modelID?.providerID
        modelID = session.modelID?.modelID
        assistantID = session.assistantID
        createdAt = session.createdAt
        updatedAt = session.updatedAt
        isPinned = session.isPinned
        lastMessagePreview = session.lastMessagePreview
        messageCount = session.messageCount
        revision = session.revision
    }

    var domain: ChatSession {
        var model: ModelIdentifier?
        if let providerID = modelProviderID, let modelID {
            model = ModelIdentifier(providerID: providerID, modelID: modelID)
        }
        return ChatSession(
            id: id,
            title: title,
            modelID: model,
            assistantID: assistantID,
            createdAt: createdAt,
            updatedAt: updatedAt,
            isPinned: isPinned,
            lastMessagePreview: lastMessagePreview,
            messageCount: messageCount,
            revision: revision
        )
    }
}

extension ChatMessageRecord {
    convenience init(_ message: ChatMessage) {
        self.init(
            id: message.id,
            sessionID: message.sessionID,
            role: message.role.rawValue,
            content: message.content,
            reasoningContent: message.reasoningContent,
            createdAt: message.createdAt,
            updatedAt: message.createdAt,
            errorText: message.errorText,
            modelProviderID: message.modelID?.providerID,
            modelID: message.modelID?.modelID,
            tokenCount: message.tokenCount,
            order: message.order,
            isStreaming: message.isStreaming
        )
    }

    func apply(_ message: ChatMessage) {
        role = message.role.rawValue
        content = message.content
        reasoningContent = message.reasoningContent
        updatedAt = Date()
        errorText = message.errorText
        modelProviderID = message.modelID?.providerID
        modelID = message.modelID?.modelID
        tokenCount = message.tokenCount
        isStreaming = message.isStreaming
        order = message.order
    }

    var domain: ChatMessage {
        var model: ModelIdentifier?
        if let providerID = modelProviderID, let modelID {
            model = ModelIdentifier(providerID: providerID, modelID: modelID)
        }
        return ChatMessage(
            id: id,
            sessionID: sessionID,
            role: MessageRole(rawValue: role) ?? .user,
            content: content,
            reasoningContent: reasoningContent,
            createdAt: createdAt,
            isStreaming: isStreaming,
            errorText: errorText,
            modelID: model,
            tokenCount: tokenCount,
            order: order
        )
    }
}

extension ProviderRecord {
    convenience init(_ provider: APIProvider) {
        self.init(
            id: provider.id,
            name: provider.name,
            baseURLString: provider.baseURL.absoluteString,
            apiKeyReference: provider.apiKeyReference,
            hasAPIKey: provider.hasAPIKey,
            customHeadersJSON: (try? AppJSON.encode(provider.customHeaders)) ?? Data("{}".utf8),
            timeoutSeconds: provider.timeoutSeconds,
            defaultModelID: provider.defaultModelID,
            parametersJSON: (try? AppJSON.encode(provider.defaultParameters)) ?? Data("{}".utf8),
            supportsStreaming: provider.supportsStreaming,
            isReasoningCapable: provider.isReasoningCapable,
            modelsEndpointAvailable: provider.modelsEndpointAvailable,
            sortOrder: provider.sortOrder,
            createdAt: provider.createdAt,
            updatedAt: provider.updatedAt,
            isArchived: provider.isArchived
        )
    }

    func apply(_ provider: APIProvider) {
        name = provider.name
        baseURLString = provider.baseURL.absoluteString
        apiKeyReference = provider.apiKeyReference
        hasAPIKey = provider.hasAPIKey
        customHeadersJSON = (try? AppJSON.encode(provider.customHeaders)) ?? Data("{}".utf8)
        timeoutSeconds = provider.timeoutSeconds
        defaultModelID = provider.defaultModelID
        parametersJSON = (try? AppJSON.encode(provider.defaultParameters)) ?? Data("{}".utf8)
        supportsStreaming = provider.supportsStreaming
        isReasoningCapable = provider.isReasoningCapable
        modelsEndpointAvailable = provider.modelsEndpointAvailable
        sortOrder = provider.sortOrder
        updatedAt = provider.updatedAt
        isArchived = provider.isArchived
    }

    var domain: APIProvider {
        let headers = (try? AppJSON.decode([String: String].self, from: customHeadersJSON)) ?? [:]
        let parameters = (try? AppJSON.decode(ModelParameters.self, from: parametersJSON)) ?? .default
        let url = URL(string: baseURLString) ?? URL(string: "https://invalid.local")!
        return APIProvider(
            id: id,
            name: name,
            baseURL: url,
            apiKeyReference: apiKeyReference,
            hasAPIKey: hasAPIKey,
            customHeaders: headers,
            timeoutSeconds: timeoutSeconds,
            defaultModelID: defaultModelID,
            defaultParameters: parameters,
            supportsStreaming: supportsStreaming,
            isReasoningCapable: isReasoningCapable,
            modelsEndpointAvailable: modelsEndpointAvailable,
            sortOrder: sortOrder,
            createdAt: createdAt,
            updatedAt: updatedAt,
            isArchived: isArchived
        )
    }
}

extension ModelRecord {
    static func key(providerID: UUID, modelID: String) -> String {
        ModelIdentifier(providerID: providerID, modelID: modelID).key
    }

    convenience init(_ model: AIModel) {
        self.init(
            key: model.id.key,
            providerID: model.providerID,
            modelID: model.modelID,
            displayName: model.displayName,
            isFavorite: model.isFavorite,
            isHidden: model.isHidden,
            sortOrder: model.sortOrder,
            overridesJSON: (try? AppJSON.encode(model.parameterOverrides)) ?? Data("{}".utf8),
            contextWindow: model.contextWindow,
            capabilitiesJSON: (try? AppJSON.encode(model.capabilities)) ?? Data("[]".utf8),
            isManual: model.isManual,
            addedAt: model.addedAt,
            lastSeenAt: model.lastSeenAt,
            modifiedAt: model.modifiedAt
        )
    }

    func apply(_ model: AIModel) {
        displayName = model.displayName
        isFavorite = model.isFavorite
        isHidden = model.isHidden
        sortOrder = model.sortOrder
        overridesJSON = (try? AppJSON.encode(model.parameterOverrides)) ?? Data("{}".utf8)
        contextWindow = model.contextWindow
        capabilitiesJSON = (try? AppJSON.encode(model.capabilities)) ?? Data("[]".utf8)
        isManual = model.isManual
        lastSeenAt = model.lastSeenAt
        modifiedAt = model.modifiedAt
    }

    var domain: AIModel {
        let overrides = (try? AppJSON.decode(ModelParameters.self, from: overridesJSON)) ?? .default
        let capabilities = (try? AppJSON.decode([String].self, from: capabilitiesJSON)) ?? []
        return AIModel(
            id: ModelIdentifier(providerID: providerID, modelID: modelID),
            displayName: displayName,
            isFavorite: isFavorite,
            isHidden: isHidden,
            sortOrder: sortOrder,
            parameterOverrides: overrides,
            contextWindow: contextWindow,
            capabilities: capabilities,
            isManual: isManual,
            addedAt: addedAt,
            lastSeenAt: lastSeenAt,
            modifiedAt: modifiedAt
        )
    }
}

extension AssistantRecord {
    convenience init(_ assistant: AssistantProfile) {
        self.init(
            id: assistant.id,
            name: assistant.name,
            systemPrompt: assistant.systemPrompt,
            icon: assistant.icon,
            isDefault: assistant.isDefault,
            sortOrder: assistant.sortOrder,
            createdAt: assistant.createdAt,
            updatedAt: assistant.updatedAt,
            revision: assistant.revision
        )
    }

    func apply(_ assistant: AssistantProfile) {
        name = assistant.name
        systemPrompt = assistant.systemPrompt
        icon = assistant.icon
        isDefault = assistant.isDefault
        sortOrder = assistant.sortOrder
        updatedAt = assistant.updatedAt
        revision = assistant.revision
    }

    var domain: AssistantProfile {
        AssistantProfile(
            id: id,
            name: name,
            systemPrompt: systemPrompt,
            icon: icon,
            isDefault: isDefault,
            sortOrder: sortOrder,
            createdAt: createdAt,
            updatedAt: updatedAt,
            revision: revision
        )
    }
}
