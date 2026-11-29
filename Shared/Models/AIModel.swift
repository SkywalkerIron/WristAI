import Foundation

/// A chat model as exposed by one provider.
public struct AIModel: Identifiable, Codable, Hashable, Sendable {
    public var id: ModelIdentifier
    public var displayName: String
    public var isFavorite: Bool
    public var isHidden: Bool
    public var sortOrder: Int
    /// Per-model overrides applied on top of the provider defaults.
    public var parameterOverrides: ModelParameters
    /// Optional context window hint in tokens, used to trim history.
    public var contextWindow: Int?
    /// Raw capability strings reported by `/models`, e.g. `"chat"`.
    public var capabilities: [String]
    public var isManual: Bool
    public var addedAt: Date
    public var lastSeenAt: Date?
    public var modifiedAt: Date?

    public init(
        id: ModelIdentifier,
        displayName: String? = nil,
        isFavorite: Bool = false,
        isHidden: Bool = false,
        sortOrder: Int = 0,
        parameterOverrides: ModelParameters = .default,
        contextWindow: Int? = nil,
        capabilities: [String] = [],
        isManual: Bool = false,
        addedAt: Date = Date(),
        lastSeenAt: Date? = nil,
        modifiedAt: Date? = nil
    ) {
        self.id = id
        self.displayName = displayName ?? id.modelID
        self.isFavorite = isFavorite
        self.isHidden = isHidden
        self.sortOrder = sortOrder
        self.parameterOverrides = parameterOverrides
        self.contextWindow = contextWindow
        self.capabilities = capabilities
        self.isManual = isManual
        self.addedAt = addedAt
        self.lastSeenAt = lastSeenAt
        self.modifiedAt = modifiedAt
    }

    public var providerID: UUID { id.providerID }
    public var modelID: String { id.modelID }
}
