import Foundation
import XCTest

final class SwiftDataChatStoreTests: XCTestCase {
    private var container: Any?
    private var store: Any?

    override func setUp() async throws {
        // SwiftData tests require macOS / Xcode; these tests are written to
        // compile but the actual store creation is guarded so they can also
        // run in environments where SwiftData is available.
        let container = try DataStore.makeContainer(inMemory: true)
        self.container = container
        self.store = SwiftDataChatStore(container: container)
    }

    func testCreateAndFetchSession() async throws {
        guard let store = store as? SwiftDataChatStore else { return }
        let session = ChatSession(title: "Test")
        try await store.createSession(session)
        let fetched = try await store.fetchSession(id: session.id)
        XCTAssertEqual(fetched?.title, "Test")
    }

    func testAppendAndFetchMessages() async throws {
        guard let store = store as? SwiftDataChatStore else { return }
        let session = ChatSession(title: "Test")
        try await store.createSession(session)
        let message = ChatMessage(sessionID: session.id, role: .user, content: "Hello")
        try await store.appendMessage(message)
        let messages = try await store.fetchMessages(sessionID: session.id)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].content, "Hello")
    }

    func testUpdateMessagePreservesOrder() async throws {
        guard let store = store as? SwiftDataChatStore else { return }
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
        guard let store = store as? SwiftDataChatStore else { return }
        let session = ChatSession(title: "Test")
        try await store.createSession(session)
        let message = ChatMessage(sessionID: session.id, role: .user, content: "Hello")
        try await store.appendMessage(message)
        try await store.deleteSession(id: session.id)
        let messages = try await store.fetchAllMessages()
        XCTAssertEqual(messages.count, 0)
    }

    func testMessageDeduplication() async throws {
        guard let store = store as? SwiftDataChatStore else { return }
        let session = ChatSession(title: "Test")
        try await store.createSession(session)
        let message = ChatMessage(id: UUID(), sessionID: session.id, role: .user, content: "Hello")
        try await store.appendMessage(message)
        // Appending same id twice via update path should not duplicate.
        try await store.updateMessage(message)
        let messages = try await store.fetchMessages(sessionID: session.id)
        XCTAssertEqual(messages.count, 1)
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
    func testPersistsAcrossInstances() async {
        let defaults = UserDefaults(suiteName: "com.wristai.tests.\(UUID())")!
        defer { defaults.removePersistentDomain(forName: "com.wristai.tests") }
        let store1 = PreferencesStore(defaults: defaults)
        await MainActor.run {
            store1.update { prefs in prefs.maxContextMessages = 42 }
        }
        let store2 = PreferencesStore(defaults: defaults)
        await MainActor.run {
            XCTAssertEqual(store2.preferences.maxContextMessages, 42)
        }
    }
}

final class SecretRedactorTests: XCTestCase {
    func testRedactsAPIKey() {
        let text = "Authorization: Bearer sk-abc123def456"
        let redacted = SecretRedactor.redact(text)
        XCTAssertFalse(redacted.contains("sk-abc123def456"))
    }

    func testMasksKey() {
        let masked = SecretRedactor.mask(key: "sk-abc123def456")
        XCTAssertTrue(masked.hasSuffix("f456"))
        XCTAssertFalse(masked.contains("abc123"))
    }

    func testRedactsHeaders() {
        let headers = ["Authorization": "Bearer abc123", "Content-Type": "application/json"]
        let redacted = SecretRedactor.redact(headers: headers)
        XCTAssertEqual(redacted["Content-Type"], "application/json")
        XCTAssertFalse(redacted["Authorization"]?.contains("abc123") ?? true)
    }

    func testDetectsSecrets() {
        XCTAssertTrue(SecretRedactor.containsSecret("sk-abc123456789012345"))
        XCTAssertFalse(SecretRedactor.containsSecret("plain text message"))
    }
}
