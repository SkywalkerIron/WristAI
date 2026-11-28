import Foundation

/// JSON coding configuration shared by every persisted and synchronised model.
/// Dates are encoded as ISO-8601 strings so exported data stays readable.
public enum AppJSON {
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    public static let prettyEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder.decode(type, from: data)
    }
}

/// Encoding helpers specific to the sync channel. WatchConnectivity only
/// accepts property list compatible dictionaries, so envelopes travel as
/// `Data` blobs inside a small wrapper dictionary.
public enum SyncCodec {
    public static let envelopeKey = "envelope"
    public static let versionKey = "schemaVersion"

    public static func encode(_ envelope: SyncEnvelope) throws -> Data {
        try AppJSON.encoder.encode(envelope)
    }

    public static func decode(_ data: Data) throws -> SyncEnvelope {
        let envelope = try AppJSON.decoder.decode(SyncEnvelope.self, from: data)
        guard envelope.schemaVersion <= SyncConstants.schemaVersion else {
            throw SyncCodecError.unsupportedSchema(envelope.schemaVersion)
        }
        return envelope
    }

    /// Wraps an envelope into the dictionary shape WatchConnectivity expects.
    public static func messageDictionary(for envelope: SyncEnvelope) throws -> [String: Any] {
        let data = try encode(envelope)
        return [envelopeKey: data, versionKey: SyncConstants.schemaVersion]
    }

    /// Reads an envelope out of a WatchConnectivity dictionary.
    public static func envelope(from dictionary: [String: Any]) -> SyncEnvelope? {
        guard let raw = dictionary[envelopeKey] else { return nil }
        let data: Data
        switch raw {
        case let value as Data:
            data = value
        case let value as String:
            guard let decoded = Data(base64Encoded: value) else { return nil }
            data = decoded
        default:
            return nil
        }
        return try? decode(data)
    }

    /// Converts an envelope into the property-list dictionary used by
    /// `updateApplicationContext`. Large payloads are rejected up-front instead
    /// of being silently dropped by the system.
    public static func applicationContext(for envelope: SyncEnvelope) throws -> [String: Any] {
        let dictionary = try messageDictionary(for: envelope)
        guard PropertyListSerialization.propertyList(
            dictionary,
            for: .binary,
            format: nil
        ).count < 250_000 else {
            throw SyncCodecError.payloadTooLarge
        }
        return dictionary
    }
}

public enum SyncCodecError: Error, Equatable {
    case unsupportedSchema(Int)
    case payloadTooLarge
}
