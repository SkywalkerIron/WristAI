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
    /// Splits on the first separator only, so a model id that itself contains
    /// `::` (some gateways use namespaced ids) still round-trips.
    public init?(key: String) {
        guard let separator = key.range(of: "::") else { return nil }
        let providerPart = String(key[..<separator.lowerBound])
        let modelPart = String(key[separator.upperBound...])
        guard let providerID = UUID(uuidString: providerPart), !modelPart.isEmpty else {
            return nil
        }
        self.providerID = providerID
        self.modelID = modelPart
    }
}
