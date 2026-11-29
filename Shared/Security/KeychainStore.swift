import Foundation
import Security

/// Concrete `SecretStore` backed by the device Keychain.
///
/// iPhone and Apple Watch each have their own Keychain; nothing here assumes
/// the entries are shared. Items are `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`:
/// a watch can speak a reply shortly after being unlocked, but the key is not
/// carried to a restored backup on another device.
public final class KeychainStore: SecretStore {
    /// Kept in one place so an update can never downgrade an existing item's
    /// protection class.
    private static var accessibility: CFString { kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly }

    private let service: String

    public init(service: String = SecretStoreKeys.service) {
        self.service = service
    }

    public func set(_ value: String, for key: String) throws {
        let data = Data(value.utf8)
        let query = Self.baseQuery(service: service, key: key)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: Self.accessibility
        ]

        // Update in place instead of delete-then-add: the old implementation
        // left a window where a crash (or a failed add) lost the key entirely.
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var addAttributes = query
            addAttributes[kSecValueData as String] = data
            addAttributes[kSecAttrAccessible as String] = Self.accessibility
            let addStatus = SecItemAdd(addAttributes as CFDictionary, nil)
            if addStatus == errSecDuplicateItem {
                // Lost a race with another writer: fall back to an update.
                let retryStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
                guard retryStatus == errSecSuccess else {
                    throw KeychainError.unhandled(retryStatus)
                }
                return
            }
            guard addStatus == errSecSuccess else {
                throw KeychainError.unhandled(addStatus)
            }
        default:
            throw KeychainError.unhandled(updateStatus)
        }
    }

    public func get(_ key: String) throws -> String? {
        var query = Self.baseQuery(service: service, key: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { return nil }
            return String(decoding: data, as: UTF8.self)
        case errSecItemNotFound:
            return nil
        default:
            // A locked device or a missing entitlement is not "no key"; the
            // caller has to be able to tell those apart.
            throw KeychainError.unhandled(status)
        }
    }

    public func remove(_ key: String) throws {
        let status = SecItemDelete(Self.baseQuery(service: service, key: key) as CFDictionary)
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
        var query = Self.baseQuery(service: service, key: nil)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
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

    private static func baseQuery(service: String, key: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        if let key {
            query[kSecAttrAccount as String] = key
        }
        return query
    }
}

public enum KeychainError: Error, Equatable, LocalizedError {
    case unhandled(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unhandled(let status):
            if status == errSecMissingEntitlement {
                return "钥匙串不可用（-34018）。请用 Xcode 为该设备重新签名安装，或使用具备正确签名的版本，然后重新添加 API Key。"
            }
            if status == errSecInteractionNotAllowed {
                return "钥匙串当前不可访问。请解锁设备、打开 WristAI 后重试（\(status)）。"
            }
            let detail = SecCopyErrorMessageString(status, nil) as String?
            if let detail {
                return "Keychain 操作失败（code \(status)：\(detail)）"
            }
            return "Keychain 操作失败（code \(status)）"
        }
    }
}

/// In-memory `SecretStore` used by unit tests and SwiftUI previews.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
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
