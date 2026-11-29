import Foundation

/// A user configured OpenAI compatible endpoint.
///
/// The API key is *never* stored in this struct. `apiKeyReference` names the
/// Keychain entry that holds the secret (see `SecretStore`), so this model is
/// safe to persist with SwiftData, export, or sync between devices without the
/// secret leaving the Keychain.
public struct APIProvider: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var baseURL: URL
    /// Keychain identifier, usually `SecretStore.apiKeyReference(for:)`.
    public var apiKeyReference: String
    /// nil indicates a configuration written before credential status was persisted.
    public var hasAPIKey: Bool?
    public var customHeaders: [String: String]
    public var timeoutSeconds: Double
    public var defaultModelID: String?
    public var defaultParameters: ModelParameters
    public var supportsStreaming: Bool
    /// Whether the endpoint is known to emit `reasoning_content` deltas.
    public var isReasoningCapable: Bool
    /// Set when `GET /models` is unavailable and models are added by hand.
    public var modelsEndpointAvailable: Bool
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var isArchived: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        baseURL: URL,
        apiKeyReference: String = "",
        hasAPIKey: Bool? = nil,
        customHeaders: [String: String] = [:],
        timeoutSeconds: Double = 60,
        defaultModelID: String? = nil,
        defaultParameters: ModelParameters = .default,
        supportsStreaming: Bool = true,
        isReasoningCapable: Bool = false,
        modelsEndpointAvailable: Bool = true,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isArchived: Bool = false
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.apiKeyReference = apiKeyReference
        self.hasAPIKey = hasAPIKey
        self.customHeaders = customHeaders
        self.timeoutSeconds = timeoutSeconds
        self.defaultModelID = defaultModelID
        self.defaultParameters = defaultParameters
        self.supportsStreaming = supportsStreaming
        self.isReasoningCapable = isReasoningCapable
        self.modelsEndpointAvailable = modelsEndpointAvailable
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isArchived = isArchived
    }

    /// Normalised endpoint root (trailing slashes removed), see
    /// `BaseURLNormalizer`.
    public var normalizedBaseURL: URL { BaseURLNormalizer(url: baseURL).url }
}
