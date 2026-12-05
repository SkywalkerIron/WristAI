import Foundation

// MARK: - Secrets

/// Abstraction over the Keychain so the storage layer can be tested with an
/// in-memory implementation while production code always hits the real Keychain.
public protocol SecretStore: Sendable {
    func set(_ value: String, for key: String) throws
    func get(_ key: String) throws -> String?
    func remove(_ key: String) throws
    func removeAll(withPrefix prefix: String) throws
    func allKeys() throws -> [String]
}

public enum SecretStoreKeys {
    public static let service = "com.skywalkeriron.wristai.secrets"
    public static let apiKeyPrefix = "provider.apikey."

    /// Keychain identifier for a provider's API key.
    public static func apiKeyReference(for providerID: UUID) -> String {
        apiKeyPrefix + providerID.uuidString
    }
}

// MARK: - Chat persistence

public protocol ChatStore: Sendable {
    func createSession(_ session: ChatSession) async throws
    func updateSession(_ session: ChatSession) async throws
    func deleteSession(id: UUID) async throws
    func fetchDeletedSessionIDs() async throws -> Set<UUID>
    func fetchSessions() async throws -> [ChatSession]
    func fetchSession(id: UUID) async throws -> ChatSession?
    func appendMessage(_ message: ChatMessage) async throws
    func updateMessage(_ message: ChatMessage) async throws
    func deleteMessage(id: UUID) async throws
    func fetchMessages(sessionID: UUID) async throws -> [ChatMessage]
    func fetchAllMessages() async throws -> [ChatMessage]
    func deleteAll() async throws
    func replaceAll(sessions: [ChatSession], messages: [ChatMessage]) async throws
    /// Sessions and messages touched after `date`, used by incremental sync.
    func changes(since date: Date) async throws -> (sessions: [ChatSession], messages: [ChatMessage])
}

// MARK: - Configuration persistence

public protocol ConfigurationStore: Sendable {
    func fetchProviders() async throws -> [APIProvider]
    func saveProvider(_ provider: APIProvider) async throws
    func saveService(_ provider: APIProvider, models: [AIModel]) async throws
    func deleteProvider(id: UUID) async throws
    func fetchModels() async throws -> [AIModel]
    func saveModels(_ models: [AIModel]) async throws
    func deleteModels(providerID: UUID) async throws
    func deleteModel(_ id: ModelIdentifier) async throws
    func fetchAssistants() async throws -> [AssistantProfile]
    func saveAssistant(_ assistant: AssistantProfile) async throws
    func deleteAssistant(id: UUID) async throws
    func replaceAll(
        providers: [APIProvider],
        models: [AIModel],
        assistants: [AssistantProfile]
    ) async throws
    func deleteAll() async throws
}

// MARK: - AI transport

/// A fully prepared chat request, independent of any UI state.
public struct ChatRequest: Sendable, Hashable {
    public var provider: APIProvider
    public var apiKey: String
    public var model: ModelIdentifier
    public var messages: [ConversationMessage]
    public var parameters: ModelParameters
    public var stream: Bool

    public init(
        provider: APIProvider,
        apiKey: String,
        model: ModelIdentifier,
        messages: [ConversationMessage],
        parameters: ModelParameters,
        stream: Bool
    ) {
        self.provider = provider
        self.apiKey = apiKey
        self.model = model
        self.messages = messages
        self.parameters = parameters
        self.stream = stream
    }
}

/// A message as sent on the wire.
public struct ConversationMessage: Codable, Hashable, Sendable {
    public var role: MessageRole
    public var content: String

    public init(role: MessageRole, content: String) {
        self.role = role
        self.content = content
    }
}

public protocol AIChatProviding: Sendable {
    func fetchModels(provider: APIProvider, apiKey: String) async throws -> [AIModel]
    func stream(request: ChatRequest) -> AsyncThrowingStream<StreamingEvent, Error>
    func complete(request: ChatRequest) async throws -> ChatCompletionResult
    func test(provider: APIProvider, apiKey: String) async throws -> ConnectivityTestResult
}

// MARK: - Speech synthesis

@MainActor
public protocol SpeechSynthesizing: AnyObject {
    var delegate: SpeechSynthesizerDelegate? { get set }
    var isSpeaking: Bool { get }
    var isPaused: Bool { get }
    func speak(_ utterance: SpeechRequest)
    func pause()
    func resume()
    func stop()
    func refreshAvailableVoices() -> [SpeechVoice]
}

public struct SpeechRequest: Hashable, Sendable {
    public var text: String
    public var language: String
    public var rate: Double
    public var pitch: Double
    public var volume: Double
    public var voiceIdentifier: String?
    /// Opaque token echoed back by the delegate so callers can track chunks.
    public var identifier: String

    public init(
        text: String,
        language: String,
        rate: Double,
        pitch: Double,
        volume: Double,
        voiceIdentifier: String?,
        identifier: String = UUID().uuidString
    ) {
        self.text = text
        self.language = language
        self.rate = rate
        self.pitch = pitch
        self.volume = volume
        self.voiceIdentifier = voiceIdentifier
        self.identifier = identifier
    }
}

public struct SpeechVoice: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var language: String
    public var quality: String

    public init(id: String, name: String, language: String, quality: String) {
        self.id = id
        self.name = name
        self.language = language
        self.quality = quality
    }
}

@MainActor
public protocol SpeechSynthesizerDelegate: AnyObject {
    func speechSynthesizer(_ synthesizer: SpeechSynthesizing, didStart identifier: String)
    func speechSynthesizer(_ synthesizer: SpeechSynthesizing, didFinish identifier: String)
    func speechSynthesizer(_ synthesizer: SpeechSynthesizing, didCancel identifier: String)
}

// MARK: - Speech recognition

/// Abstraction over speech-to-text so a cloud STT service can replace the
/// system recogniser later without touching the UI.
public protocol SpeechRecognizing: AnyObject {
    var isAvailable: Bool { get }
    var authorizationStatus: SpeechAuthorizationStatus { get }
    func requestAuthorization() async -> SpeechAuthorizationStatus
    func start(localeIdentifier: String) throws
    func stop()
    var onPartialResult: ((String) -> Void)? { get set }
    var onFinalResult: ((String) -> Void)? { get set }
    var onError: ((Error) -> Void)? { get set }
}

public enum SpeechAuthorizationStatus: String, Sendable {
    case notDetermined
    case denied
    case restricted
    case authorized

    public var isAuthorized: Bool { self == .authorized }
}

// MARK: - Connectivity

public enum WatchLinkState: Equatable, Sendable {
    case notSupported
    case inactive
    case activated(reachable: Bool, counterpartInstalled: Bool)

    public var isReachable: Bool {
        if case .activated(let reachable, _) = self { return reachable }
        return false
    }

    public var isCounterpartInstalled: Bool {
        if case .activated(_, let installed) = self { return installed }
        return false
    }
}

@MainActor
public protocol WatchLinking: AnyObject {
    var delegate: WatchLinkDelegate? { get set }
    var state: WatchLinkState { get }
    var deviceID: String { get }
    func activate()
    /// Fire and forget. Delivered as soon as the counterpart is reachable.
    func send(_ envelope: SyncEnvelope)
    /// Awaited round trip, only works while the counterpart is reachable.
    func sendInteractive(_ envelope: SyncEnvelope) async throws -> SyncEnvelope
    func cancelPendingMessages()
}

@MainActor
public protocol WatchLinkDelegate: AnyObject {
    func watchLink(_ link: WatchLinking, didReceive envelope: SyncEnvelope)
    func watchLink(_ link: WatchLinking, didChangeState state: WatchLinkState)
}

// MARK: - Networking status

public protocol NetworkMonitoring: AnyObject {
    var isConnected: Bool { get }
    var onChange: ((Bool) -> Void)? { get set }
    func start()
    func stop()
}

// MARK: - Device metadata

public protocol DeviceIdentity: Sendable {
    var deviceID: String { get }
    var origin: SyncOrigin { get }
    var displayName: String { get }
}
