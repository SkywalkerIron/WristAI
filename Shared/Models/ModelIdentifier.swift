import Foundation

/// Uniquely identifies a model across every configured provider.
///
/// A bare `String` model id is not enough: `"gpt-4o-mini"` can exist on two
/// different endpoints at the same time. The provider UUID is therefore part of
/// the identity.
public struct ModelIdentifier: Codable, Hashable, Sendable, CustomStringConvertible, Identifiable {
    public let providerID: UUID
    public let modelID: String

    public init(providerID: UUID, modelID: String) {
        self.providerID = providerID
        self.modelID = modelID
    }

    /// Stable string form, e.g. `"<uuid>::gpt-4o-mini"`. Used for logs and prefs.
    public var key: String { "\(providerID.uuidString)::\(modelID)" }

    public var description: String { key }
    public var id: String { key }

    /// Parses the value produced by `key`. Returns `nil` for malformed input.
    public init?(key: String) {
        let parts = key.components(separatedBy: "::")
        guard parts.count == 2,
              let providerID = UUID(uuidString: parts[0]),
              !parts[1].isEmpty
        else { return nil }
        self.providerID = providerID
        self.modelID = parts[1]
    }
}
