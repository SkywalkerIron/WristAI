import Foundation
import os

/// Redacting logger. API keys, bearer tokens and `sk-` style secrets are masked
/// before anything reaches the unified logging system or the in-app log viewer.
public struct AppLogger: Sendable {
    public let subsystem: String
    public let category: String
    private let logger: os.Logger

    public init(subsystem: String = "com.wristai.app", category: String) {
        self.subsystem = subsystem
        self.category = category
        self.logger = os.Logger(subsystem: subsystem, category: category)
    }

    public func debug(_ message: String) {
        logger.debug("\(SecretRedactor.redact(message), privacy: .public)")
    }

    public func info(_ message: String) {
        logger.info("\(SecretRedactor.redact(message), privacy: .public)")
    }

    public func notice(_ message: String) {
        logger.notice("\(SecretRedactor.redact(message), privacy: .public)")
    }

    public func error(_ message: String) {
        logger.error("\(SecretRedactor.redact(message), privacy: .public)")
    }

    public func error(_ error: Error) {
        self.error(String(describing: error))
    }
}

/// Removes secrets from arbitrary strings before they are logged or exported.
public enum SecretRedactor {
    /// Patterns that look like provider API keys.
    private static let tokenPatterns: [(String, String)] = [
        ("sk-[A-Za-z0-9_\\-]{8,}", "sk-••••••••"),
        ("Bearer\\s+[A-Za-z0-9._\\-]{8,}", "Bearer ••••••••"),
        ("[A-Za-z0-9_\\-]{32,}", "••••••••")
    ]

    /// Known header names whose values must never appear in logs.
    public static let sensitiveHeaderNames: Set<String> = [
        "authorization", "api-key", "x-api-key", "x-goog-api-key",
        "anthropic-dangerous-direct-browser-access"
    ]

    public static func redact(_ text: String) -> String {
        var result = text
        for (pattern, replacement) in tokenPatterns {
            result = replace(pattern: pattern, in: result, with: replacement)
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

    private static func replace(pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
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
    public var capacity: Int

    public init(capacity: Int = 300) {
        self.capacity = capacity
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
