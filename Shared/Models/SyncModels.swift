import Foundation

/// Bumped whenever the wire format changes in a backwards incompatible way.
public enum SyncConstants {
    public static let schemaVersion = 1
}

/// Which side produced an envelope.
public enum SyncOrigin: String, Codable, Hashable, Sendable {
    case phone
    case watch
}

public enum SyncKind: String, Codable, Hashable, Sendable {
    /// Full configuration snapshot (providers, models, assistants, prefs).
    case configuration
    /// Full chat history snapshot.
    case chatHistory
    /// Incremental chat changes since a known version.
    case incremental
    /// Carries API keys. Never persisted in the outgoing queue.
    case apiKeys
    /// Acknowledgement of a received envelope.
    case ack
    /// Request for a full resync.
    case resyncRequest
}

public struct SyncMetadata: Codable, Hashable, Sendable {
    /// Monotonic data version of the sending side.
    public var dataVersion: Int
    public var origin: SyncOrigin
    public var isFullSnapshot: Bool
    public var excludesSecrets: Bool
    /// Versions already known by the sender, used to compute deltas.
    public var knownPeerVersion: Int?

    public init(
        dataVersion: Int,
        origin: SyncOrigin,
        isFullSnapshot: Bool,
        excludesSecrets: Bool,
        knownPeerVersion: Int? = nil
    ) {
        self.dataVersion = dataVersion
        self.origin = origin
        self.isFullSnapshot = isFullSnapshot
        self.excludesSecrets = excludesSecrets
        self.knownPeerVersion = knownPeerVersion
    }
}

/// Everything that can travel between iPhone and Watch. Only the fields
/// relevant for a given `SyncKind` are populated, which keeps the enum-free
/// payload trivially Codable and forwards compatible.
public struct SyncPayload: Codable, Hashable, Sendable {
    public var configuration: ConfigurationSnapshot?
    public var sessions: [ChatSession]?
    public var messages: [ChatMessage]?
    public var deletedSessionIDs: [UUID]?
    public var apiKeys: [APIKeyPayload]?
    public var ack: SyncAck?

    public init(
        configuration: ConfigurationSnapshot? = nil,
        sessions: [ChatSession]? = nil,
        messages: [ChatMessage]? = nil,
        deletedSessionIDs: [UUID]? = nil,
        apiKeys: [APIKeyPayload]? = nil,
        ack: SyncAck? = nil
    ) {
        self.configuration = configuration
        self.sessions = sessions
        self.messages = messages
        self.deletedSessionIDs = deletedSessionIDs
        self.apiKeys = apiKeys
        self.ack = ack
    }

    public static func empty() -> SyncPayload { SyncPayload() }
}

public struct SyncAck: Codable, Hashable, Sendable {
    public var acknowledgedID: UUID
    public var dataVersion: Int
    public var error: String?

    public init(acknowledgedID: UUID, dataVersion: Int, error: String? = nil) {
        self.acknowledgedID = acknowledgedID
        self.dataVersion = dataVersion
        self.error = error
    }
}

/// The unit of communication between devices.
public struct SyncEnvelope: Codable, Hashable, Sendable, Identifiable {
    public var schemaVersion: Int
    public var id: UUID
    public var kind: SyncKind
    /// Stable per-install identifier, e.g. `UIDevice.identifierForVendor`.
    public var deviceID: String
    public var sentAt: Date
    public var metadata: SyncMetadata
    public var payload: SyncPayload

    public init(
        id: UUID = UUID(),
        kind: SyncKind,
        deviceID: String,
        sentAt: Date = Date(),
        metadata: SyncMetadata,
        payload: SyncPayload
    ) {
        self.schemaVersion = SyncConstants.schemaVersion
        self.id = id
        self.kind = kind
        self.deviceID = deviceID
        self.sentAt = sentAt
        self.metadata = metadata
        self.payload = payload
    }

    /// Payload size guard, WatchConnectivity rejects very large dictionaries.
    public func encodedSize() -> Int {
        guard let data = try? SyncCodec.encode(self) else { return .max }
        return data.count
    }
}

/// Full configuration snapshot. Contains no secrets.
public struct ConfigurationSnapshot: Codable, Hashable, Sendable {
    public var providers: [APIProvider]
    public var models: [AIModel]
    public var assistants: [AssistantProfile]
    public var preferences: UserPreferences
    public var voice: VoiceSettings
    public var version: Int
    public var generatedAt: Date
    public var preferencesUpdatedAt: Date?

    public init(
        providers: [APIProvider],
        models: [AIModel],
        assistants: [AssistantProfile],
        preferences: UserPreferences,
        voice: VoiceSettings,
        version: Int,
        generatedAt: Date = Date(),
        preferencesUpdatedAt: Date? = nil
    ) {
        self.providers = providers
        self.models = models
        self.assistants = assistants
        self.preferences = preferences
        self.voice = voice
        self.version = version
        self.generatedAt = generatedAt
        self.preferencesUpdatedAt = preferencesUpdatedAt
    }
}

/// A single API key in transit. Keys travel only through the live channel and
/// are moved into the Keychain immediately on receipt.
public struct APIKeyPayload: Codable, Hashable, Sendable {
    public var providerID: UUID
    public var reference: String
    public var apiKey: String
    public var providerUpdatedAt: Date?

    public init(providerID: UUID, reference: String, apiKey: String, providerUpdatedAt: Date? = nil) {
        self.providerID = providerID
        self.reference = reference
        self.apiKey = apiKey
        self.providerUpdatedAt = providerUpdatedAt
    }
}
