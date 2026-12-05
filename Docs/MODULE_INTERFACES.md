# WristAI 模块接口

## 共享模型 (Shared/Models)

### APIProvider
```swift
public struct APIProvider: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var baseURL: URL
    public var apiKeyReference: String  // Keychain 标识，非密钥本身
    public var customHeaders: [String: String]
    public var timeoutSeconds: Double
    public var defaultModelID: String?
    public var defaultParameters: ModelParameters
    public var supportsStreaming: Bool
    public var isReasoningCapable: Bool
    public var modelsEndpointAvailable: Bool
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var isArchived: Bool
}
```

### ModelIdentifier
```swift
public struct ModelIdentifier: Codable, Hashable, Sendable, CustomStringConvertible, Identifiable {
    public let providerID: UUID
    public let modelID: String
    public var key: String  // "<uuid>::<model>"
}
```

### AIModel
```swift
public struct AIModel: Identifiable, Codable, Hashable, Sendable {
    public var id: ModelIdentifier
    public var displayName: String
    public var isFavorite: Bool
    public var isHidden: Bool
    public var sortOrder: Int
    public var parameterOverrides: ModelParameters
    public var contextWindow: Int?
    public var capabilities: [String]
    public var isManual: Bool
    public var addedAt: Date
    public var lastSeenAt: Date?
    public var modifiedAt: Date?
}
```

### ModelParameters
```swift
public struct ModelParameters: Codable, Hashable, Sendable {
    public var temperature: Double?
    public var topP: Double?
    public var maxTokens: Int?
    public var presencePenalty: Double?
    public var frequencyPenalty: Double?
    public var seed: Int?
    public var stop: [String]?
    public var reasoningEffort: String?
    public var enableThinking: Bool?
    public var extraBody: [String: JSONValue]
    public func merged(over base: ModelParameters) -> ModelParameters
}
```

### ChatMessage
```swift
public struct ChatMessage: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var sessionID: UUID
    public var role: MessageRole
    public var content: String
    public var reasoningContent: String?
    public var createdAt: Date
    public var isStreaming: Bool
    public var errorText: String?
    public var modelID: ModelIdentifier?
    public var tokenCount: Int?
    public var order: Double
}
```

### ChatSession
```swift
public struct ChatSession: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var modelID: ModelIdentifier?
    public var assistantID: UUID?
    public var createdAt: Date
    public var updatedAt: Date
    public var isPinned: Bool
    public var lastMessagePreview: String
    public var messageCount: Int
    public var revision: Int
}
```

### AssistantProfile
```swift
public struct AssistantProfile: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var systemPrompt: String
    public var icon: String
    public var isDefault: Bool
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var revision: Int
}
```

### VoiceSettings
```swift
public struct VoiceSettings: Codable, Hashable, Sendable {
    public var autoSpeak: Bool
    public var language: String
    public var voiceIdentifier: String?
    public var rate: Double
    public var pitch: Double
    public var volume: Double
    public var chunking: SpeechChunkMode
    public var speakReasoning: Bool
    public var prefersExternalAudio: Bool
}
```

### UserPreferences
```swift
public struct UserPreferences: Codable, Hashable, Sendable {
    public var defaultModelID: ModelIdentifier?
    public var watchDefaultModelID: ModelIdentifier?
    public var defaultAssistantID: UUID?
    public var appearance: AppearanceMode
    public var maxContextMessages: Int
    public var maxContextTokens: Int
    public var historyRetentionDays: Int?
    public var sendOnDictationComplete: Bool
    public var confirmBeforeSend: Bool
    public var syncChatHistory: Bool
    public var streamByDefault: Bool
    public var showTimestamps: Bool
    public var hapticsEnabled: Bool
    public var reduceMotion: Bool
    public var voiceEnabled: Bool
    public var voiceSettings: VoiceSettings
}
```

## 协议接口 (Shared/Protocols)

### SecretStore
```swift
public protocol SecretStore: Sendable {
    func set(_ value: String, for key: String) throws
    func get(_ key: String) throws -> String?
    func remove(_ key: String) throws
    func removeAll(withPrefix prefix: String) throws
    func allKeys() throws -> [String]
}
```

### ChatStore
```swift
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
    func changes(since date: Date) async throws -> (sessions: [ChatSession], messages: [ChatMessage])
}
```

### ConfigurationStore
```swift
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
    func replaceAll(providers: [APIProvider], models: [AIModel], assistants: [AssistantProfile]) async throws
    func deleteAll() async throws
}
```

### AIChatProviding
```swift
public protocol AIChatProviding: Sendable {
    func fetchModels(provider: APIProvider, apiKey: String) async throws -> [AIModel]
    func stream(request: ChatRequest) -> AsyncThrowingStream<StreamingEvent, Error>
    func complete(request: ChatRequest) async throws -> ChatCompletionResult
    func test(provider: APIProvider, apiKey: String) async throws -> ConnectivityTestResult
}
```

### SpeechSynthesizing
```swift
public protocol SpeechSynthesizing: AnyObject, Sendable {
    var delegate: SpeechSynthesizerDelegate? { get set }
    var isSpeaking: Bool { get }
    var isPaused: Bool { get }
    func speak(_ utterance: SpeechRequest)
    func pause()
    func resume()
    func stop()
    func refreshAvailableVoices() -> [SpeechVoice]
}
```

### SpeechRecognizing

为将来的独立语音服务保留。当前输入由 iOS 键盘和 watchOS 系统文本输入负责。

```swift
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
```

### WatchLinking
```swift
@MainActor
public protocol WatchLinking: AnyObject {
    var delegate: WatchLinkDelegate? { get set }
    var state: WatchLinkState { get }
    var deviceID: String { get }
    func activate()
    func send(_ envelope: SyncEnvelope)
    func sendInteractive(_ envelope: SyncEnvelope) async throws -> SyncEnvelope
    func cancelPendingMessages()
}
```

### 实现适配器与工具

```swift
/// OpenAI 兼容实现通过 extension 满足 AIChatProviding 与 ProviderAdapter。
public protocol ProviderAdapter: AIChatProviding {
    var name: String { get }
}
extension OpenAIClient: ProviderAdapter {
    public var name: String { "openai-compatible" }
}

/// 稳定 per-install 设备标识；iOS 18 / watchOS 11 的 current 属性是
/// MainActor 隔离的，因此整个类型标 @MainActor。
@MainActor
public enum DeviceID {
    public static var current: String { get }
}

/// 共享 JSON 编解码：日期用带小数秒的 ISO-8601，解码兼容旧秒级字符串。
public enum AppJSON {
    public static var encoder: JSONEncoder { get }
    public static var decoder: JSONDecoder { get }
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T
}

/// WatchConnectivity payload 的 plist/JSON 编解码与分块。
public enum SyncCodec {
    public static func applicationContext(for envelope: SyncEnvelope) throws -> [String: Any]
    public static func messageDictionary(for envelope: SyncEnvelope) throws -> [String: Any]
    public static func decode(_ data: Data) throws -> SyncEnvelope
}
```

## 核心服务 (Shared/Conversation)

### ChatService
```swift
public final class ChatService: Sendable {
    public func turn(_ request: TurnRequest) -> AsyncThrowingStream<ChatEvent, Error>
    public func beginTurn(_ request: TurnRequest) -> ChatTurn
}

public struct ChatTurn: Sendable {
    public let events: AsyncThrowingStream<ChatEvent, Error>
    public func stop()
}

public struct TurnRequest: Sendable {
    public var session: ChatSession
    public var history: [ChatMessage]
    public var input: String?
    public var model: AIModel
    public var assistant: AssistantProfile?
    public var preferences: UserPreferences
}

public enum ChatEvent: Sendable {
    case userAppended(ChatMessage)
    case assistantCreated(ChatMessage)
    case reasoningDelta(String)
    case contentDelta(String)
    case completed(ChatMessage)
    case failed(ChatMessage, APIError)
}
```

### ContextBuilder
```swift
public enum ContextBuilder {
    public struct Result: Equatable, Sendable {
        public let messages: [ConversationMessage]
        public let droppedMessageCount: Int
        public let estimatedTokens: Int
    }
    public static func build(
        history: [ChatMessage],
        input: String?,
        systemPrompt: String?,
        preferences: UserPreferences,
        contextWindow: Int? = nil
    ) -> Result
}
```

## 同步 (Shared/Connectivity)

### SyncCoordinator
```swift
@MainActor
public final class SyncCoordinator: NSObject, WatchLinkDelegate, ObservableObject {
    @Published public private(set) var dataVersion: Int = 0
    @Published public private(set) var lastSyncAt: Date?
    @Published public private(set) var pendingSync: Bool = false
    @Published public private(set) var lastConfigurationConfirmedAt: Date?
    @Published public private(set) var lastConfigurationError: String?

    public func pushConfiguration()
    public func pushChatHistory()
    public func pushChatChanges(sessionID: UUID, since date: Date)
    public func pushUpdatedSession(_ session: ChatSession)
    public func pushDeletedSession(id: UUID)
    public func watchLink(_ link: any WatchLinking, didReceive envelope: SyncEnvelope)
}
```

### SyncEnvelope
```swift
public struct SyncEnvelope: Codable, Hashable, Sendable, Identifiable {
    public var schemaVersion: Int
    public var id: UUID
    public var kind: SyncKind
    public var deviceID: String
    public var sentAt: Date
    public var metadata: SyncMetadata
    public var payload: SyncPayload
}

public enum SyncKind: String, Codable, Hashable, Sendable {
    case configuration
    case chatHistory
    case incremental
    case apiKeys
    case ack
    case resyncRequest
}

public struct SyncPayload: Codable, Hashable, Sendable {
    public var configuration: ConfigurationSnapshot?
    public var sessions: [ChatSession]?
    public var messages: [ChatMessage]?
    public var deletedSessionIDs: [UUID]?
    public var apiKeys: [APIKeyPayload]?
    public var ack: SyncAck?
}
```

## 语音 (Shared/Voice)

### SpeechCoordinator
```swift
@MainActor
public final class SpeechCoordinator {
    public let queue: SpeechQueue
    public func speak(_ text: String, settings: VoiceSettings)
    public func streamChunker(settings: VoiceSettings) -> SpeechChunker
    public func enqueue(_ chunk: String, settings: VoiceSettings)
    public func stop()
    public func pause()
    public func resume()
}
```

### SpeechQueue
```swift
@MainActor
public final class SpeechQueue: SpeechSynthesizerDelegate {
    public var count: Int
    public func playbackStates() -> AsyncStream<Bool>
    public func enqueue(_ request: SpeechRequest) -> String
    public func clear()
    public func complete(identifier: String)
}
```

### SpeechChunker
```swift
public struct SpeechChunker: Sendable {
    public init(language: String, mode: SpeechChunkMode)
    public mutating func feed(fullText: String, isFinal: Bool = false) -> String?
}
```

## 设计系统 (Shared/DesignSystem)

### Tokens
```swift
public enum AppColors {
    public static let accent: Color
    public static let userBubble: Color
    public static let assistantBubble: Color
    public static let errorBubble: Color
    public static let secondaryText: Color
    public static let cardBackground: Color
}

public enum AppSpacing {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 16
    public static let xl: CGFloat = 24
}

public enum AppRadius {
    public static let small: CGFloat = 8
    public static let medium: CGFloat = 14
    public static let large: CGFloat = 20
}
```

### MessageBubble
```swift
public struct MessageBubble: View {
    public init(
        message: ChatMessage,
        isStreaming: Bool = false,
        voiceEnabled: Bool = false,
        onCopy: @escaping () -> Void = {},
        onSpeak: @escaping () -> Void = {},
        onStopSpeak: @escaping () -> Void = {},
        onRetry: (() -> Void)? = nil
    )
}
```

### EmptyStateView
```swift
public struct EmptyStateView: View {
    public init(title: String, subtitle: String, icon: String, actionTitle: String? = nil, action: (() -> Void)? = nil)
}
```
