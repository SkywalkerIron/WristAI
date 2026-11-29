import Foundation

/// Keychain and the configuration store have separate transactions. Keep the
/// previous credential so a failed configuration write can be rolled back.
@MainActor
public struct ServiceConfiguration {
    private let store: any ConfigurationStore
    private let secrets: any SecretStore

    public init(store: any ConfigurationStore, secrets: any SecretStore) {
        self.store = store
        self.secrets = secrets
    }

    public func credential(for provider: APIProvider, entered: String = "", previousURL: URL? = nil) throws -> String {
        let key = entered.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { return key }
        if let previousURL, !Self.sameOrigin(previousURL, provider.baseURL) {
            throw SetupError.keyRequiredForNewOrigin
        }
        guard let saved = try secrets.get(provider.apiKeyReference), !saved.isEmpty else {
            throw APIError.missingAPIKey
        }
        return saved
    }

    public func save(
        _ provider: APIProvider,
        enteredKey: String,
        previousURL: URL? = nil,
        models: [AIModel] = []
    ) async throws {
        _ = try BaseURLNormalizer.validate(provider.baseURL.absoluteString).get()
        let key = try credential(for: provider, entered: enteredKey, previousURL: previousURL)
        let oldKey = try secrets.get(provider.apiKeyReference)
        let changedKey = oldKey != key
        if changedKey {
            try secrets.set(key, for: provider.apiKeyReference)
        }

        do {
            try await store.saveService(provider, models: models)
        } catch {
            if changedKey {
                do {
                    if let oldKey {
                        try secrets.set(oldKey, for: provider.apiKeyReference)
                    } else {
                        try secrets.remove(provider.apiKeyReference)
                    }
                } catch {
                    throw SetupError.credentialRollbackFailed
                }
            }
            throw error
        }
    }

    public func availableModels() async throws -> [AIModel] {
        let models = try await store.fetchModels().filter { !$0.isHidden }
        let providerIDs = Set(models.map(\.providerID))
        var ready: Set<UUID> = []
        var providerDefaults: Set<ModelIdentifier> = []
        var keychainError: Error?
        for provider in try await store.fetchProviders()
        where providerIDs.contains(provider.id) && !provider.isArchived {
            guard case .success = BaseURLNormalizer.validate(provider.baseURL.absoluteString) else { continue }
            do {
                if let key = try secrets.get(provider.apiKeyReference), !key.isEmpty {
                    ready.insert(provider.id)
                    if let modelID = provider.defaultModelID {
                        providerDefaults.insert(ModelIdentifier(providerID: provider.id, modelID: modelID))
                    }
                }
            } catch {
                keychainError = error
            }
        }
        if ready.isEmpty, let keychainError { throw keychainError }
        let available = models.filter { ready.contains($0.providerID) }
        return available.filter { providerDefaults.contains($0.id) }
            + available.filter { !providerDefaults.contains($0.id) }
    }

    static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.scheme?.lowercased() == rhs.scheme?.lowercased()
            && lhs.host?.lowercased() == rhs.host?.lowercased()
            && (lhs.port ?? 443) == (rhs.port ?? 443)
    }

    private enum SetupError: LocalizedError {
        case keyRequiredForNewOrigin
        case credentialRollbackFailed

        var errorDescription: String? {
            switch self {
            case .keyRequiredForNewOrigin:
                return "服务域名、协议或端口已变更。请填写适用于该地址的 API Key。"
            case .credentialRollbackFailed:
                return "保存配置失败，且钥匙串恢复失败。请重新打开该服务并检查 API Key。"
            }
        }
    }
}
