import Foundation
import XCTest

final class ServiceConfigurationTests: XCTestCase {
    @MainActor
    func testSavingWithoutAKeyMakesItsLocalModelAvailable() async throws {
        let store = InMemoryConfigurationStore()
        let secrets = InMemorySecretStore()
        let services = ServiceConfiguration(store: store, secrets: secrets)
        let id = UUID()
        let provider = APIProvider(
            id: id, name: "Local setup", baseURL: try XCTUnwrap(URL(string: "https://example.com")),
            apiKeyReference: SecretStoreKeys.apiKeyReference(for: id)
        )
        let model = AIModel(id: ModelIdentifier(providerID: id, modelID: "chat-model"), isManual: true)
        try await services.save(provider, enteredKey: "", models: [model])

        let models = try await services.availableModels()
        XCTAssertEqual(models.map(\.id), [model.id])
        XCTAssertNil(try secrets.get(provider.apiKeyReference))
        let providers = try await store.fetchProviders()
        XCTAssertEqual(providers.first?.hasAPIKey, false)
    }

    @MainActor
    func testChangedOriginWithBlankInputDoesNotReuseOldCredential() async throws {
        let secrets = InMemorySecretStore()
        let store = InMemoryConfigurationStore()
        let services = ServiceConfiguration(store: store, secrets: secrets)
        let original = try XCTUnwrap(URL(string: "https://original.example/v1"))
        let changed = try XCTUnwrap(URL(string: "https://changed.example/v1"))
        var provider = APIProvider(name: "Provider", baseURL: original, apiKeyReference: "fixture")
        try await services.save(provider, enteredKey: "  old-fixture-key  ")
        XCTAssertEqual(try services.credential(for: provider), "old-fixture-key")

        provider.baseURL = changed
        XCTAssertEqual(try services.credential(for: provider, previousURL: original), "")
        XCTAssertEqual(
            try services.credential(for: provider, entered: "new-fixture-key", previousURL: original),
            "new-fixture-key"
        )
        try await services.save(provider, enteredKey: "", previousURL: original)
        XCTAssertNil(try secrets.get(provider.apiKeyReference))
    }

    @MainActor
    func testBlankEditsKeepTheCredentialUntilExplicitlyCleared() async throws {
        let secrets = InMemorySecretStore()
        let services = ServiceConfiguration(store: InMemoryConfigurationStore(), secrets: secrets)
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        let provider = APIProvider(name: "Provider", baseURL: url, apiKeyReference: "fixture")
        try await services.save(provider, enteredKey: "fixture-key")
        try await services.save(provider, enteredKey: "", previousURL: url)
        XCTAssertEqual(try secrets.get(provider.apiKeyReference), "fixture-key")

        try await services.save(provider, enteredKey: "", clearSavedKey: true)
        XCTAssertNil(try secrets.get(provider.apiKeyReference))
    }

    @MainActor
    func testEditingAServiceBeforeItsKeyArrivesPreservesTheExpectedKey() async throws {
        let store = InMemoryConfigurationStore()
        let secrets = InMemorySecretStore()
        let services = ServiceConfiguration(store: store, secrets: secrets)
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        let id = UUID()
        let provider = APIProvider(
            id: id, name: "Synced provider", baseURL: url,
            apiKeyReference: SecretStoreKeys.apiKeyReference(for: id), hasAPIKey: true
        )

        try await services.save(provider, enteredKey: "", previousURL: url)
        let edited = try await store.fetchProviders()
        XCTAssertEqual(edited.first?.hasAPIKey, true)
        XCTAssertNil(try secrets.get(provider.apiKeyReference))

        try await services.save(provider, enteredKey: "", previousURL: url, clearSavedKey: true)
        let cleared = try await store.fetchProviders()
        XCTAssertEqual(cleared.first?.hasAPIKey, false)
    }

    func testKeychainEntitlementFailureIncludesRepairPath() {
        let error = KeychainError.unhandled(-34018)
        XCTAssertTrue(error.localizedDescription.contains("-34018"))
        XCTAssertTrue(error.localizedDescription.contains("Xcode"))
    }
}
