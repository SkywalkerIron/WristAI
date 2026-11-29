import Foundation

/// JSON coding configuration shared by every persisted and synchronised model.
/// Dates are encoded as ISO-8601 strings so exported data stays readable.
public enum AppJSON {
    // Computed rather than stored: `JSONEncoder`/`JSONDecoder` are not
    // `Sendable`, and a `static let` of a non-Sendable type is an error under
    // Swift 6 strict concurrency. A fresh coder per call is cheap and safe.
    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ISO8601Coding.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    public static var prettyEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ISO8601Coding.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return encoder
    }

    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        // Accepts both the fractional-second form written by this version and
        // the second-precision form written by older builds (`.iso8601`).
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = ISO8601Coding.date(from: raw) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO-8601 date: \(raw)"
                )
            }
            return date
        }
        return decoder
    }

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder.decode(type, from: data)
    }
}

/// ISO-8601 coding with sub-second precision.
///
/// The previous `.iso8601` strategy truncated to whole seconds. Sync conflict
/// resolution compares `updatedAt` timestamps, so two edits in the same second
/// compared equal and the remote change was discarded. Fractional seconds keep
/// those edits distinguishable; parsing still accepts legacy whole-second
/// strings.
private enum ISO8601Coding {
    // Foundation formatters are immutable once configured and safe to share
    // for formatting/parsing. `nonisolated(unsafe)` is required because
    // `ISO8601DateFormatter` is not `Sendable` and these are static.
    private nonisolated(unsafe) static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    private nonisolated(unsafe) static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    static func string(from date: Date) -> String {
        fractional.string(from: date)
    }

    static func date(from string: String) -> Date? {
        fractional.date(from: string) ?? plain.date(from: string)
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
        guard envelope.kind != .apiKeys, envelope.metadata.excludesSecrets, envelope.payload.apiKeys == nil else {
            throw SyncCodecError.secretInBackgroundPayload
        }
        let dictionary = try messageDictionary(for: envelope)
        let encoded = try PropertyListSerialization.data(
            fromPropertyList: dictionary,
            format: .binary,
            options: 0
        )
        guard encoded.count < 250_000 else {
            throw SyncCodecError.payloadTooLarge
        }
        return dictionary
    }
}

public enum SyncCodecError: Error, Equatable, Sendable, LocalizedError {
    case unsupportedSchema(Int)
    case payloadTooLarge
    case secretInBackgroundPayload

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version):
            return "同步数据版本（\(version)）高于当前 App 支持的版本，请更新 App"
        case .payloadTooLarge:
            return "同步数据过大，无法通过手表连接传输"
        case .secretInBackgroundPayload:
            return "API Key 只可通过实时同步发送。"
        }
    }
}
