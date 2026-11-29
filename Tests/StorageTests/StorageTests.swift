import Foundation
import SwiftData
import XCTest

final class SwiftDataChatStoreTests: XCTestCase {
    /// A missing store is a hard failure, not a silent skip: `setUp` throws if
    /// the in-memory container cannot be created, and every test uses the store
    /// unconditionally.
    private var store: SwiftDataChatStore!

    override func setUp() async throws {
        let container = try DataStore.makeContainer(inMemory: true)
        store = SwiftDataChatStore(container: container)
    }

    override func tearDown() async throws {
        store = nil
    }

    func testCreateAndFetchSession() async throws {
        let session = ChatSession(title: "Test")
        try await store.createSession(session)
        let fetched = try await store.fetchSession(id: session.id)
        XCTAssertEqual(fetched?.title, "Test")
    }

    func testAppendAndFetchMessages() async throws {
        let session = ChatSession(title: "Test")
        try await store.createSession(session)
        let message = ChatMessage(sessionID: session.id, role: .user, content: "Hello")
        try await store.appendMessage(message)
        let messages = try await store.fetchMessages(sessionID: session.id)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].content, "Hello")
    }

    func testChatSurvivesReopeningTheSQLiteStore() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("chat.store")
        let session = ChatSession(title: "Persisted")
        let prompt = ChatMessage(sessionID: session.id, role: .user, content: "你好")

        do {
            let store = try makeDiskStore(at: url)
            try await store.createSession(session)
            try await store.appendMessage(prompt)
        }
        let reopened = try makeDiskStore(at: url)
        let storedSession = try await reopened.fetchSession(id: session.id)
        let storedMessages = try await reopened.fetchMessages(sessionID: session.id)
        XCTAssertEqual(storedSession?.title, "Persisted")
        XCTAssertEqual(storedMessages.map(\.id), [prompt.id])
        XCTAssertEqual(storedMessages.map(\.content), ["你好"])
    }

    private func makeDiskStore(at url: URL) throws -> SwiftDataChatStore {
        let schema = DataStore.schema
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return SwiftDataChatStore(container: container)
    }

    func testUpdateMessagePreservesOrder() async throws {
        let session = ChatSession(title: "Test")
        try await store.createSession(session)
        let m1 = ChatMessage(sessionID: session.id, role: .user, content: "First", order: 1)
        let m2 = ChatMessage(sessionID: session.id, role: .assistant, content: "Second", order: 2)
        try await store.appendMessage(m1)
        try await store.appendMessage(m2)
        let messages = try await store.fetchMessages(sessionID: session.id)
        XCTAssertEqual(messages[0].content, "First")
        XCTAssertEqual(messages[1].content, "Second")
    }

    func testDeleteSessionCascades() async throws {
        let session = ChatSession(title: "Test")
        try await store.createSession(session)
        let message = ChatMessage(sessionID: session.id, role: .user, content: "Hello")
        try await store.appendMessage(message)
        try await store.deleteSession(id: session.id)
        let messages = try await store.fetchAllMessages()
        XCTAssertEqual(messages.count, 0)
    }

    func testDeletedSessionRejectsReplayedHistory() async throws {
        let session = ChatSession(title: "Delete me")
        try await store.createSession(session)
        try await store.deleteSession(id: session.id)
        try await store.createSession(session)
        try await store.appendMessage(ChatMessage(sessionID: session.id, role: .user, content: "Delayed message"))

        let fetched = try await store.fetchSession(id: session.id)
        let messages = try await store.fetchMessages(sessionID: session.id)
        let deleted = try await store.fetchDeletedSessionIDs()
        XCTAssertNil(fetched)
        XCTAssertTrue(messages.isEmpty)
        XCTAssertTrue(deleted.contains(session.id))
    }

    func testMessageDeduplication() async throws {
        let session = ChatSession(title: "Test")
        try await store.createSession(session)
        let message = ChatMessage(id: UUID(), sessionID: session.id, role: .user, content: "Hello")
        try await store.appendMessage(message)
        // Appending same id twice via update path should not duplicate.
        try await store.updateMessage(message)
        let messages = try await store.fetchMessages(sessionID: session.id)
        XCTAssertEqual(messages.count, 1)
    }

    func testFetchMessagesAreOrderedByOrder() async throws {
        let session = ChatSession(title: "Test")
        try await store.createSession(session)
        // Insert out of order on purpose.
        try await store.appendMessage(ChatMessage(sessionID: session.id, role: .assistant, content: "second", order: 20))
        try await store.appendMessage(ChatMessage(sessionID: session.id, role: .user, content: "first", order: 10))
        let messages = try await store.fetchMessages(sessionID: session.id)
        XCTAssertEqual(messages.map(\.content), ["first", "second"])
    }
}

final class SwiftDataConfigurationStoreTests: XCTestCase {
    func testSaveAndFetchProviders() async throws {
        let container = try DataStore.makeContainer(inMemory: true)
        let store = SwiftDataConfigurationStore(container: container)
        let provider = APIProvider(name: "Test", baseURL: URL(string: "https://example.com")!)
        try await store.saveProvider(provider)
        let providers = try await store.fetchProviders()
        XCTAssertEqual(providers.count, 1)
        XCTAssertEqual(providers[0].name, "Test")
    }

    func testDeleteProviderCascadesModels() async throws {
        let container = try DataStore.makeContainer(inMemory: true)
        let store = SwiftDataConfigurationStore(container: container)
        let provider = APIProvider(name: "Test", baseURL: URL(string: "https://example.com")!)
        try await store.saveProvider(provider)
        let model = AIModel(id: ModelIdentifier(providerID: provider.id, modelID: "gpt-4o"))
        try await store.saveModels([model])
        try await store.deleteProvider(id: provider.id)
        let models = try await store.fetchModels()
        XCTAssertEqual(models.count, 0)
    }

    func testSaveAndFetchAssistants() async throws {
        let container = try DataStore.makeContainer(inMemory: true)
        let store = SwiftDataConfigurationStore(container: container)
        let assistant = AssistantProfile(name: "Helper", systemPrompt: "You help.")
        try await store.saveAssistant(assistant)
        let assistants = try await store.fetchAssistants()
        XCTAssertTrue(assistants.contains(where: { $0.id == assistant.id }))
    }

    func testDefaultAssistantOnlyOne() async throws {
        let container = try DataStore.makeContainer(inMemory: true)
        let store = SwiftDataConfigurationStore(container: container)
        let a1 = AssistantProfile(name: "A1", systemPrompt: "P1", isDefault: true)
        let a2 = AssistantProfile(name: "A2", systemPrompt: "P2", isDefault: true)
        try await store.saveAssistant(a1)
        try await store.saveAssistant(a2)
        let assistants = try await store.fetchAssistants()
        let defaults = assistants.filter(\.isDefault)
        XCTAssertEqual(defaults.count, 1)
        XCTAssertEqual(defaults[0].id, a2.id)
    }

    func testModelKeyUniqueness() async throws {
        let container = try DataStore.makeContainer(inMemory: true)
        let store = SwiftDataConfigurationStore(container: container)
        let provider1 = APIProvider(name: "P1", baseURL: URL(string: "https://a.com")!)
        let provider2 = APIProvider(name: "P2", baseURL: URL(string: "https://b.com")!)
        try await store.saveProvider(provider1)
        try await store.saveProvider(provider2)
        // Same model ID, different providers — both must be kept.
        let m1 = AIModel(id: ModelIdentifier(providerID: provider1.id, modelID: "gpt-4o"))
        let m2 = AIModel(id: ModelIdentifier(providerID: provider2.id, modelID: "gpt-4o"))
        try await store.saveModels([m1, m2])
        let models = try await store.fetchModels()
        XCTAssertEqual(models.count, 2)
    }
}

final class PreferencesStoreTests: XCTestCase {
    // `PreferencesStore` is `@MainActor`, so the test method hops onto the main
    // actor instead of building it inside `MainActor.run` (which would require
    // every captured value to be `Sendable`).
    @MainActor
    func testPersistsAcrossInstances() async {
        let suiteName = "com.wristai.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("无法创建 UserDefaults suite \(suiteName)")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store1 = PreferencesStore(defaults: defaults)
        store1.update { prefs in prefs.maxContextMessages = 42 }

        let store2 = PreferencesStore(defaults: defaults)
        XCTAssertEqual(store2.preferences.maxContextMessages, 42)
    }

    @MainActor
    func testFreshSuiteUsesDefaults() async {
        let suiteName = "com.wristai.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("无法创建 UserDefaults suite \(suiteName)")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = PreferencesStore(defaults: defaults)
        XCTAssertEqual(store.preferences.maxContextMessages, UserPreferences.default.maxContextMessages)
        XCTAssertEqual(store.preferences.voiceSettings, UserPreferences.default.voiceSettings)
    }
}

final class SecretRedactorTests: XCTestCase {
    // Values are intentionally fake but shaped like real credentials so the
    // redaction patterns actually match: "sk-" + 12 characters.
    private let fakeKey = "sk-abc123def456"

    func testRedactsBearerToken() {
        let text = "Authorization: Bearer \(fakeKey)"
        let redacted = SecretRedactor.redact(text)
        XCTAssertFalse(redacted.contains("abc123def456"))
        XCTAssertTrue(redacted.contains("••••"))
    }

    func testMasksKey() {
        let masked = SecretRedactor.mask(key: fakeKey)
        XCTAssertTrue(masked.hasSuffix("f456"))
        XCTAssertFalse(masked.contains("abc123"))
        XCTAssertEqual(masked.count, 12) // 8 bullets + last 4 characters
    }

    func testMasksShortKeyWithoutLeakingIt() {
        let masked = SecretRedactor.mask(key: "abc")
        XCTAssertEqual(masked, "••••")
        XCTAssertFalse(masked.contains("abc"))
    }

    func testRedactsHeaders() {
        let headers = ["Authorization": "Bearer abc123", "Content-Type": "application/json"]
        let redacted = SecretRedactor.redact(headers: headers)
        XCTAssertEqual(redacted["Content-Type"], "application/json")
        XCTAssertFalse(redacted["Authorization"]?.contains("abc123") ?? true)
    }

    func testDetectsSecrets() {
        XCTAssertTrue(SecretRedactor.containsSecret("sk-abc123456789012345"))
        XCTAssertTrue(SecretRedactor.containsSecret(String(repeating: "a", count: 40)))
        XCTAssertFalse(SecretRedactor.containsSecret("plain text message"))
    }

    func testRedactedTextIsStable() {
        // Redacting an already redacted string must not grow it further.
        let once = SecretRedactor.redact("Bearer \(fakeKey)")
        let twice = SecretRedactor.redact(once)
        XCTAssertEqual(once, twice)
    }
}
