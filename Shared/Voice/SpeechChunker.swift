import Foundation

/// Splits a growing body of text into speakable chunks so TTS can start before
/// the full reply has arrived.
public struct SpeechChunker: Sendable {
    private let language: String
    private let mode: SpeechChunkMode

    private var buffer = ""
    private var emittedCount = 0
    private var lastEmittedPrefixLength = 0

    public init(language: String, mode: SpeechChunkMode) {
        self.language = language
        self.mode = mode
    }

    /// Sentence terminators, covering CJK and Latin punctuation.
    private static let terminators: Set<Character> = ["。", "！", "？", ".", "!", "?", "；", ";", "…"]
    private static let minLength = 8

    public mutating func reset() {
        buffer = ""
        emittedCount = 0
        lastEmittedPrefixLength = 0
    }

    /// Total accumulated text seen so far (all chunks joined).
    public var accumulated: String { buffer }

    /// Feeds the full text so far and returns any new complete chunk that
    /// became speakable. `isFinal` flushes the remaining buffer.
    public mutating func feed(fullText: String, isFinal: Bool = false) -> String? {
        buffer = fullText
        if isFinal {
            let remaining = String(buffer.dropFirst(lastEmittedPrefixLength))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !remaining.isEmpty else { return nil }
            lastEmittedPrefixLength = buffer.count
            emittedCount += 1
            return remaining
        }

        guard mode != .off else { return nil }

        let unprocessed = String(buffer.dropFirst(lastEmittedPrefixLength))
        guard unprocessed.count >= Self.minLength else { return nil }

        // Find the last strong terminator in the unprocessed region.
        if let index = lastTerminatorIndex(in: unprocessed) {
            let cut = unprocessed[...index]
            let chunk = cut.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !chunk.isEmpty else { return nil }
            lastEmittedPrefixLength += unprocessed.distance(
                from: unprocessed.startIndex, to: unprocessed.index(after: index)
            )
            emittedCount += 1
            return chunk
        }

        // Paragraph mode also accepts double newlines as boundaries.
        if mode == .paragraph, let range = unprocessed.range(of: "\n\n") {
            let cut = unprocessed[unprocessed.startIndex..<range.lowerBound]
            let chunk = cut.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !chunk.isEmpty else { return nil }
            lastEmittedPrefixLength += unprocessed.distance(from: unprocessed.startIndex, to: range.upperBound)
            emittedCount += 1
            return chunk
        }
        return nil
    }

    private func lastTerminatorIndex(in text: String) -> String.Index? {
        var result: String.Index?
        for (index, character) in zip(text.indices, text) where Self.terminators.contains(character) {
            result = index
        }
        return result
    }
}

/// Strips reasoning content and Markdown markup so the spoken text sounds
/// natural.
public enum SpeechCleaner {
    public static func clean(_ text: String) -> String {
        var cleaned = text
        // Code fences.
        if let fence = try? NSRegularExpression(pattern: "```[\\s\\S]*?```|\\n\\n") {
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
        // Heading markers / emphasis / bullet markers.
        cleaned = cleaned
            .replacingOccurrences(of: "###", with: " ")
            .replacingOccurrences(of: "##", with: " ")
            .replacingOccurrences(of: "#", with: " ")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
