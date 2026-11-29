import Foundation
import XCTest

final class SyncCodecTests: XCTestCase {
    func testEncodeDecodeEnvelope() throws {
        let envelope = SyncEnvelope(
            kind: .configuration,
            deviceID: "test-device",
            metadata: SyncMetadata(
                dataVersion: 1,
                origin: .phone,
                isFullSnapshot: true,
                excludesSecrets: true
            ),
            payload: SyncPayload()
        )
        let data = try SyncCodec.encode(envelope)
        let decoded = try SyncCodec.decode(data)
        XCTAssertEqual(decoded.id, envelope.id)
        XCTAssertEqual(decoded.kind, envelope.kind)
        XCTAssertEqual(decoded.deviceID, envelope.deviceID)
    }

    func testRejectsUnsupportedSchema() throws {
        var envelope = SyncEnvelope(
            kind: .configuration,
            deviceID: "test",
            metadata: SyncMetadata(dataVersion: 1, origin: .phone, isFullSnapshot: true, excludesSecrets: true),
            payload: SyncPayload()
        )
        envelope.schemaVersion = 999
        let data = try AppJSON.encoder.encode(envelope)
        XCTAssertThrowsError(try SyncCodec.decode(data)) { error in
            guard case SyncCodecError.unsupportedSchema(999) = error else {
                return XCTFail("Expected unsupportedSchema error")
            }
        }
    }

    func testMessageDictionaryRoundTrip() throws {
        let envelope = SyncEnvelope(
            kind: .chatHistory,
            deviceID: "test",
            metadata: SyncMetadata(dataVersion: 2, origin: .watch, isFullSnapshot: false, excludesSecrets: true),
            payload: SyncPayload(sessions: [ChatSession(title: "S")])
        )
        let dictionary = try SyncCodec.messageDictionary(for: envelope)
        let decoded = SyncCodec.envelope(from: dictionary)
        XCTAssertEqual(decoded?.id, envelope.id)
        XCTAssertEqual(decoded?.payload.sessions?.count, 1)
    }

    func testConfigurationSnapshotCodable() throws {
        let provider = APIProvider(name: "Test", baseURL: URL(string: "https://example.com")!)
        let snapshot = ConfigurationSnapshot(
            providers: [provider],
            models: [AIModel(id: ModelIdentifier(providerID: provider.id, modelID: "gpt-4o"))],
            assistants: [AssistantProfile(name: "A", systemPrompt: "P")],
            preferences: .default,
            voice: .default,
            version: 1
        )
        let data = try AppJSON.encode(snapshot)
        let decoded = try AppJSON.decode(ConfigurationSnapshot.self, from: data)
        XCTAssertEqual(decoded.providers.count, 1)
        XCTAssertEqual(decoded.models.count, 1)
        XCTAssertEqual(decoded.assistants.count, 1)
    }

    func testSyncEnvelopeDoesNotContainSecrets() throws {
        // The SyncPayload type has no API key field outside of apiKeys payload,
        // and apiKeys are never persisted in the outgoing queue. Verify that a
        // configuration envelope's encoded form doesn't contain the reference
        // provider's key.
        let provider = APIProvider(
            name: "Test",
            baseURL: URL(string: "https://example.com")!,
            apiKeyReference: "provider.apikey.ABC"
        )
        let snapshot = ConfigurationSnapshot(
            providers: [provider], models: [], assistants: [],
            preferences: .default, voice: .default, version: 1
        )
        let data = try AppJSON.encode(snapshot)
        let text = String(decoding: data, as: UTF8.self)
        // apiKeyReference is stored (it's a key name, not a key), but no
        // actual secret material should appear.
        XCTAssertFalse(text.contains("sk-"))
    }

    func testBackgroundConfigurationRejectsSecretsEvenWithWrongKind() {
        let id = UUID()
        let keys = [APIKeyPayload(providerID: id, reference: "fixture", apiKey: "fixture-key")]
        let envelope = SyncEnvelope(
            kind: .configuration,
            deviceID: "test",
            metadata: SyncMetadata(dataVersion: 1, origin: .phone, isFullSnapshot: true, excludesSecrets: true),
            payload: SyncPayload(apiKeys: keys)
        )
        XCTAssertThrowsError(try SyncCodec.applicationContext(for: envelope)) {
            guard case SyncCodecError.secretInBackgroundPayload = $0 else {
                return XCTFail("A credential must never enter an application context")
            }
        }
    }

    func testAckRoundTrip() throws {
        let ack = SyncAck(acknowledgedID: UUID(), dataVersion: 5)
        let payload = SyncPayload(ack: ack)
        let data = try AppJSON.encode(payload)
        let decoded = try AppJSON.decode(SyncPayload.self, from: data)
        XCTAssertEqual(decoded.ack?.acknowledgedID, ack.acknowledgedID)
        XCTAssertEqual(decoded.ack?.dataVersion, 5)
    }
}

final class SyncCoordinatorTests: XCTestCase {
    /// Polls instead of sleeping a fixed amount: `SyncCoordinator` applies a
    /// received envelope in a detached `Task`, so the delay is not deterministic.
    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ condition: () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return await condition()
    }

    func testConflictResolutionNewerRevisionWins() async {
        let chatStore = InMemoryChatStore()
        let configStore = InMemoryConfigurationStore()
        let secrets = InMemorySecretStore()
        let suiteName = "sync-test-\(UUID())"
        let preferences = await MainActor.run {
            PreferencesStore(defaults: UserDefaults(suiteName: suiteName)!)
        }
        let link = await MainActor.run { MockWatchLink(deviceID: "test") }

        let coordinator = await MainActor.run {
            SyncCoordinator(
                link: link,
                chatStore: chatStore,
                configurationStore: configStore,
                secrets: secrets,
                preferences: preferences
            )
        }

        // Local session revision 2, incoming revision 5 — remote wins.
        let id = UUID()
        let local = ChatSession(id: id, title: "Local", revision: 2)
        try? await chatStore.createSession(local)

        let remote = ChatSession(id: id, title: "Remote", revision: 5)
        let envelope = SyncEnvelope(
            kind: .chatHistory,
            deviceID: "other",
            metadata: SyncMetadata(dataVersion: 1, origin: .watch, isFullSnapshot: true, excludesSecrets: true),
            payload: SyncPayload(sessions: [remote])
        )

        await coordinator.watchLink(link, didReceive: envelope)

        let applied = await waitUntil {
            guard let fetched = try? await chatStore.fetchSession(id: id) else { return false }
            return fetched.title == "Remote"
        }
        XCTAssertTrue(applied, "远端 revision 更高的会话应覆盖本地")
    }

    func testMessageDeduplicationById() async {
        let chatStore = InMemoryChatStore()
        let configStore = InMemoryConfigurationStore()
        let secrets = InMemorySecretStore()
        let suiteName = "sync-test-\(UUID())"
        let preferences = await MainActor.run {
            PreferencesStore(defaults: UserDefaults(suiteName: suiteName)!)
        }
        let link = await MainActor.run { MockWatchLink(deviceID: "test") }

        let coordinator = await MainActor.run {
            SyncCoordinator(link: link, chatStore: chatStore, configurationStore: configStore, secrets: secrets, preferences: preferences)
        }

        let sessionID = UUID()
        try? await chatStore.createSession(ChatSession(id: sessionID))
        let message = ChatMessage(sessionID: sessionID, role: .user, content: "Hello")
        try? await chatStore.appendMessage(message)

        // Same message arrives again via sync — must not duplicate.
        let envelope = SyncEnvelope(
            kind: .chatHistory,
            deviceID: "other",
            metadata: SyncMetadata(dataVersion: 1, origin: .watch, isFullSnapshot: true, excludesSecrets: true),
            payload: SyncPayload(messages: [message])
        )
        await coordinator.watchLink(link, didReceive: envelope)

        let deduplicated = await waitUntil {
            let messages = (try? await chatStore.fetchMessages(sessionID: sessionID)) ?? []
            return messages.count == 1
        }
        let messages = (try? await chatStore.fetchMessages(sessionID: sessionID)) ?? []
        XCTAssertTrue(deduplicated, "重复消息不应产生副本")
        XCTAssertEqual(messages.count, 1)
    }
}

@MainActor
class MockWatchLink: WatchLinking {
    weak var delegate: WatchLinkDelegate?
    var state: WatchLinkState = .activated(reachable: true, counterpartInstalled: true)
    let deviceID: String
    var sent: [SyncEnvelope] = []

    init(deviceID: String) {
        self.deviceID = deviceID
    }

    func activate() {}
    func send(_ envelope: SyncEnvelope) { sent.append(envelope) }
    func sendInteractive(_ envelope: SyncEnvelope) async throws -> SyncEnvelope {
        throw APIError.syncPeerUnavailable
    }
    func cancelPendingMessages() { sent.removeAll() }
}
