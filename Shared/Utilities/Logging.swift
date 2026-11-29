import Foundation
import os

/// Redacting logger. API keys, bearer tokens and `sk-` style secrets are masked
/// before anything reaches the unified logging system or the in-app log viewer.
public struct AppLogger: Sendable {
    public let subsystem: String
    public let category: String
    private let logger: os.Logger

    public init(subsystem: String = "com.skywalkeriron.wristai", category: String) {
        self.subsystem = subsystem
        self.category = category
        self.logger = os.Logger(subsystem: subsystem, category: category)
    }

    public func debug(_ message: String) {
        logger.debug("\(record(level: "debug", message: message), privacy: .public)")
    }

    public func info(_ message: String) {
        logger.info("\(record(level: "info", message: message), privacy: .public)")
    }

    public func notice(_ message: String) {
        logger.notice("\(record(level: "notice", message: message), privacy: .public)")
    }

    public func error(_ message: String) {
        logger.error("\(record(level: "error", message: message), privacy: .public)")
    }

    public func error(_ error: Error) {
        self.error(String(describing: error))
    }

    /// Redacts once, feeds the in-app ring buffer (Settings → 错误日志) and
    /// returns the safe text for the unified log.
    private func record(level: String, message: String) -> String {
        let redacted = SecretRedactor.redact(message)
        InMemoryLogStore.shared.append(level: level, category: category, message: redacted)
        return redacted
    }
}

/// Removes secrets from arbitrary strings before they are logged or exported.
public enum SecretRedactor {
    /// Patterns that look like provider API keys.
    private struct Rule {
        let regex: NSRegularExpression
        let replacement: String
    }

    // Compiled once. `NSRegularExpression` is immutable and thread-safe;
    // `nonisolated(unsafe)` opts out of the Sendable check for the static.
    private nonisolated(unsafe) static let rules: [Rule] = {
        let patterns: [(String, String)] = [
            ("sk-[A-Za-z0-9_\\-]{8,}", "sk-••••••••"),
            ("Bearer\\s+[A-Za-z0-9._\\-]{8,}", "Bearer ••••••••"),
            ("[A-Za-z0-9_\\-]{32,}", "••••••••")
        ]
        return patterns.compactMap { pattern, replacement in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return Rule(regex: regex, replacement: replacement)
        }
    }()

    /// Known header names whose values must never appear in logs.
    public static let sensitiveHeaderNames: Set<String> = [
        "authorization", "proxy-authorization", "api-key", "x-api-key",
        "x-goog-api-key", "x-auth-token", "x-api-token", "openai-api-key",
        "cookie", "set-cookie", "anthropic-dangerous-direct-browser-access"
    ]

    static func allowsCustomHeader(_ name: String) -> Bool {
        let folded = name.lowercased()
        let reserved: Set<String> = ["host", "content-length", "content-type", "accept", "connection", "transfer-encoding"]
        let credentialMarkers = ["authorization", "cookie", "token", "secret", "password", "api-key", "apikey"]
        return name.range(of: #"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$"#, options: .regularExpression) != nil
            && !reserved.contains(folded) && !sensitiveHeaderNames.contains(folded)
            && !credentialMarkers.contains(where: { folded.contains($0) })
    }

    static func safeMetadataHeaders(_ headers: [String: String]) -> [String: String] {
        headers.filter { name, value in
            allowsCustomHeader(name) && !value.contains(where: \.isNewline) && !containsSecret(value)
        }
    }

    public static func redact(_ text: String, credential: String = "") -> String {
        var result = credential.isEmpty ? text : text.replacingOccurrences(of: credential, with: "••••••••")
        for rule in rules {
            let range = NSRange(result.startIndex..., in: result)
            result = rule.regex.stringByReplacingMatches(
                in: result,
                range: range,
                withTemplate: rule.replacement
            )
        }
        return result
    }

    /// Masks everything except the last four characters of a key.
    public static func mask(key: String) -> String {
        guard key.count > 4 else { return String(repeating: "•", count: max(key.count, 4)) }
        return String(repeating: "•", count: 8) + key.suffix(4)
    }

    /// Returns `true` when the text contains something that looks like a secret.
    public static func containsSecret(_ text: String) -> Bool {
        redact(text) != text
    }

    /// Redacts the values of sensitive headers in a header dictionary.
    public static func redact(headers: [String: String]) -> [String: String] {
        headers.reduce(into: [:]) { partial, entry in
            let name = entry.key
            if sensitiveHeaderNames.contains(name.lowercased()) {
                partial[name] = mask(key: entry.value)
            } else {
                partial[name] = entry.value
            }
        }
    }
}

/// Ring buffer of recent, redacted log lines shown in Settings → 错误日志.
public final class InMemoryLogStore: @unchecked Sendable {
    public struct Entry: Identifiable, Sendable {
        public let id: UUID
        public let date: Date
        public let level: String
        public let category: String
        public let message: String

        public init(id: UUID = UUID(), date: Date = Date(), level: String, category: String, message: String) {
            self.id = id
            self.date = date
            self.level = level
            self.category = category
            self.message = message
        }
    }

    public static let shared = InMemoryLogStore()
    private let lock = NSLock()
    private var entries: [Entry] = []
    /// Immutable so it can be read under the lock without a second lock.
    public let capacity: Int

    public init(capacity: Int = 300) {
        // A non-positive capacity would make `removeFirst` over-remove.
        self.capacity = max(capacity, 1)
    }

    public func append(level: String, category: String, message: String) {
        let entry = Entry(
            level: level,
            category: category,
            message: SecretRedactor.redact(message)
        )
        lock.lock()
        entries.append(entry)
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
        lock.unlock()
    }

    public func all() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    public func clear() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    public func exportText() -> String {
        let formatter = ISO8601DateFormatter()
        return all()
            .map { "\(formatter.string(from: $0.date)) [\($0.level)] \($0.category): \($0.message)" }
            .joined(separator: "\n")
    }
}
