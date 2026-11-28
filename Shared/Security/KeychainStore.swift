import Foundation
import Security

/// Concrete `SecretStore` backed by the device Keychain.
///
/// iPhone and Apple Watch each have their own Keychain; nothing here assumes
/// the entries are shared. Items are `kSecAttrAccessibleAfterFirstUnlock` so a
/// watch can speak a reply shortly after being unlocked.
public final class KeychainStore: SecretStore {
    public static func keychainServiceName() -> String { SecretStoreKeys.service }

    private let service: String

    public init(service: String = SecretStoreKeys.service) {
        self.service = service
    }

    public func set(_ value: String, for key: String) throws {
        let data = Data(value.utf8)
        try remove(key)
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unhandled(status)
        }
    }

    public func get(_ key: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { return nil }
            return String(decoding: data, as: UTF8.self)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unhandled(status)
        }
    }

    public func remove(_ key: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unhandled(status)
        }
    }

    public func removeAll(withPrefix prefix: String) throws {
        for key in try allKeys() where key.hasPrefix(prefix) {
            try remove(key)
        }
    }

    public func allKeys() throws -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let items = result as? [[String: Any]] else { return [] }
            return items.compactMap { $0[kSecAttrAccount as String] as? String }
        case errSecItemNotFound:
            return []
        default:
            throw KeychainError.unhandled(status)
        }
    }
}

public enum KeychainError: Error, Equatable {
    case unhandled(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unhandled(let status):
            return "Keychain 操作失败（code \(status)）"
        }
    }
}

/// In-memory `SecretStore` used by unit tests and SwiftUI previews.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    public static func keychainServiceName() -> String { "inmemory" }

    private let lock = NSLock()
    private var storage: [String: String] = [:]

    public init() {}

    public func set(_ value: String, for key: String) throws {
        lock.lock(); defer { lock.unlock() }
        storage[key] = value
    }

    public func get(_ key: String) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        return storage[key]
    }

    public func remove(_ key: String) throws {
        lock.lock(); defer { lock.unlock() }
        storage[key] = nil
    }

    public func removeAll(withPrefix prefix: String) throws {
        lock.lock(); defer { lock.unlock() }
        storage = storage.filter { !$0.key.hasPrefix(prefix) }
    }

    public func allKeys() throws -> [String] {
        lock.lock(); defer { lock.unlock() }
        return Array(storage.keys)
    }
}
