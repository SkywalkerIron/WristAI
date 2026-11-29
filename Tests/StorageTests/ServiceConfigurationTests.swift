import Foundation
import XCTest

final class ServiceConfigurationTests: XCTestCase {
    @MainActor
    func testSavingAServiceMakesItsLocalModelAvailable() async throws {
        let store = InMemoryConfigurationStore()
        let secrets = InMemorySecretStore()
        let services = ServiceConfiguration(store: store, secrets: secrets)
        let id = UUID()
        let provider = APIProvider(
            id: id, name: "Local setup", baseURL: try XCTUnwrap(URL(string: "https://example.com")),
            apiKeyReference: SecretStoreKeys.apiKeyReference(for: id)
        )
        let model = AIModel(id: ModelIdentifier(providerID: id, modelID: "chat-model"), isManual: true)
        try await services.save(provider, enteredKey: "  fixture-key  ", models: [model])

        let models = try await services.availableModels()
        XCTAssertEqual(models.map(\.id), [model.id])
        XCTAssertEqual(try secrets.get(provider.apiKeyReference), "fixture-key")

        try secrets.remove(provider.apiKeyReference)
        let modelsWithoutKey = try await services.availableModels()
        XCTAssertTrue(modelsWithoutKey.isEmpty)
    }

    @MainActor
    func testChangedOriginRequiresNewCredential() throws {
        let secrets = InMemorySecretStore()
        let services = ServiceConfiguration(store: InMemoryConfigurationStore(), secrets: secrets)
        let original = try XCTUnwrap(URL(string: "https://original.example/v1"))
        let changed = try XCTUnwrap(URL(string: "https://changed.example/v1"))
        let provider = APIProvider(name: "Provider", baseURL: changed, apiKeyReference: "fixture")
        try secrets.set("old-fixture-key", for: provider.apiKeyReference)
        XCTAssertThrowsError(try services.credential(for: provider, previousURL: original))
        XCTAssertEqual(
            try services.credential(for: provider, entered: "new-fixture-key", previousURL: original),
            "new-fixture-key"
        )
    }

    func testKeychainEntitlementFailureIncludesRepairPath() {
        let error = KeychainError.unhandled(-34018)
        XCTAssertTrue(error.localizedDescription.contains("-34018"))
        XCTAssertTrue(error.localizedDescription.contains("Xcode"))
    }
}
