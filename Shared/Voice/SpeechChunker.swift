import Foundation

/// Splits a growing body of text into speakable chunks so TTS can start before
/// the full reply has arrived.
public struct SpeechChunker: Sendable {
    private let language: String
    private let mode: SpeechChunkMode

    private var buffer = ""
    /// The exact text already handed to the synthesizer. Storing the text
    /// rather than a character count means a stream that rewrites its prefix
    /// cannot silently swallow or duplicate a chunk.
    private var emittedPrefix = ""
    private var emittedCount = 0

    /// Minimum characters before a boundary is worth speaking.
    private static let minLength = 8
    /// Hard cap so a wall of text without any punctuation still starts talking.
    private static let maxLength = 180

    private static let cjkTerminators: Set<Character> = ["。", "！", "？", "；", "…"]
    private static let latinTerminators: Set<Character> = [".", "!", "?", ";"]
    private static let softBreaks: Set<Character> = [",", "，", "、", ":", "：", " "]

    public init(language: String, mode: SpeechChunkMode) {
        self.language = language
        self.mode = mode
    }

    public mutating func reset() {
        buffer = ""
        emittedPrefix = ""
        emittedCount = 0
    }

    /// Total accumulated text seen so far (all chunks joined).
    public var accumulated: String { buffer }

    /// Number of chunks handed to the synthesizer so far.
    public var emittedChunkCount: Int { emittedCount }

    /// Feeds the full text so far and returns any new complete chunk that
    /// became speakable. `isFinal` flushes the remaining buffer.
    public mutating func feed(fullText: String, isFinal: Bool = false) -> String? {
        buffer = fullText
        if !fullText.hasPrefix(emittedPrefix) {
            // A different stream (or a retracted prefix) invalidates the offset.
            emittedPrefix = ""
            emittedCount = 0
        }
        let unprocessed = String(fullText.dropFirst(emittedPrefix.count))

        if isFinal {
            return emit(unprocessed.count, from: unprocessed)
        }
        guard mode != .off else { return nil }
        guard unprocessed.count >= Self.minLength else { return nil }

        // Paragraph mode also breaks on a single newline; sentence mode keeps
        // going until real punctuation arrives.
        if let length = strongBoundary(in: unprocessed, allowNewline: mode == .paragraph) {
            return emit(length, from: unprocessed)
        }
        if unprocessed.count >= Self.maxLength, let length = softBoundary(in: unprocessed) {
            return emit(length, from: unprocessed)
        }
        return nil
    }

    /// Consumes `length` characters and returns them as a trimmed chunk.
    private mutating func emit(_ length: Int, from unprocessed: String) -> String? {
        guard length > 0 else { return nil }
        let consumed = String(unprocessed.prefix(length))
        emittedPrefix += consumed
        let chunk = consumed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chunk.isEmpty else { return nil }
        emittedCount += 1
        return chunk
    }

    /// Character count just past the last sentence terminator, or `nil`.
    private func strongBoundary(in text: String, allowNewline: Bool) -> Int? {
        let characters = Array(text)
        var boundary: Int?
        for index in characters.indices {
            let character = characters[index]
            if Self.cjkTerminators.contains(character) {
                boundary = index + 1
            } else if Self.latinTerminators.contains(character) {
                if isLatinBoundary(at: index, in: characters) {
                    boundary = index + 1
                }
            } else if character == "\n", allowNewline {
                boundary = index + 1
            }
        }
        return boundary
    }

    /// A Latin terminator ends a sentence only when the next character starts a
    /// new one. This keeps decimals (`3.14`), versions (`v1.2`) and dotted
    /// abbreviations (`e.g.`) inside a single chunk instead of speaking
    /// fragments of them.
    private func isLatinBoundary(at index: Int, in characters: [Character]) -> Bool {
        if characters[index] == "." {
            let previousIsDigit = index > 0 && characters[index - 1].isNumber
            let nextIsDigit = index + 1 < characters.count && characters[index + 1].isNumber
            if previousIsDigit && nextIsDigit { return false }
            // `e.g.` / `i.e.` / `U.S.` end with a dot preceded by `x.`.
            if index >= 2, characters[index - 2] == ".", characters[index - 1].isLetter {
                return false
            }
        }
        guard index + 1 < characters.count else { return true }
        let next = characters[index + 1]
        if next.isWhitespace { return true }
        if Self.latinTerminators.contains(next) { return true }
        if "\"'”’)]}」』".contains(next) { return true }
        if isCJK(next) { return true }
        return false
    }

    private func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return scalar.value >= 0x2E80
    }

    /// Last soft break before `maxLength`, used when the text has no sentence
    /// punctuation at all (long CJK run, code, URLs).
    private func softBoundary(in text: String) -> Int? {
        let characters = Array(text.prefix(Self.maxLength))
        guard let index = characters.lastIndex(where: { Self.softBreaks.contains($0) }) else {
            return Self.maxLength
        }
        // Never cut a chunk smaller than the minimum length.
        guard index + 1 >= Self.minLength else { return Self.maxLength }
        return index + 1
    }
}

/// Strips reasoning content and Markdown markup so the spoken text sounds
/// natural.
public enum SpeechCleaner {
    public static func clean(_ text: String) -> String {
        var cleaned = text
        // Code fences.
        if let fence = try? NSRegularExpression(pattern: "```[\\s\\S]*?```") {
            cleaned = fence.stringByReplacingMatches(
                in: cleaned,
                range: NSRange(cleaned.startIndex..., in: cleaned),
                withTemplate: "代码片段"
            )
        }
        // Inline code.
        cleaned = cleaned.replacingOccurrences(of: "`", with: "")
        // Markdown links → their label.
        if let links = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\([^)]+\\)") {
            cleaned = links.stringByReplacingMatches(
                in: cleaned,
                range: NSRange(cleaned.startIndex..., in: cleaned),
                withTemplate: "$1"
            )
        }
        // Headings and list markers: strip the marker only at the start of a
        // line, so `C#`, `#1` and URL fragments are not mangled.
        if let headings = try? NSRegularExpression(pattern: "(?m)^#{1,6}\\s*") {
            cleaned = headings.stringByReplacingMatches(
                in: cleaned,
                range: NSRange(cleaned.startIndex..., in: cleaned),
                withTemplate: ""
            )
        }
        if let bullets = try? NSRegularExpression(pattern: "(?m)^[ \\t]*(?:[-*+]|\\d+[.)])[ \\t]+") {
            cleaned = bullets.stringByReplacingMatches(
                in: cleaned,
                range: NSRange(cleaned.startIndex..., in: cleaned),
                withTemplate: ""
            )
        }
        // Emphasis / strikethrough markers.
        cleaned = cleaned
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
