import Foundation
import SwiftUI

/// Minimal, watch-safe Markdown renderer.
///
/// A full Markdown engine is overkill for a wrist device; this renderer
/// understands the constructs that actually appear in chat replies: headings,
/// bold/italic, inline code, fenced code blocks, links, unordered lists and
/// plain paragraphs. Unknown syntax falls back to plain text.
public struct SimpleMarkdown: Sendable {
    public struct Block: Identifiable, Sendable, Hashable {
        public enum Kind: Sendable, Hashable {
            case paragraph
            case heading(Int)
            case code
            case list
            case quote
        }
        public let id = UUID()
        public let kind: Kind
        public let text: String

        public init(kind: Kind, text: String) {
            self.kind = kind
            self.text = text
        }
    }

    /// Compiled once. `renderInline` runs for every block on every streaming
    /// update; recompiling the pattern per call was pure overhead.
    /// `NSRegularExpression` is immutable and thread-safe, so the static is
    /// shared (`nonisolated(unsafe)` satisfies Swift 6's Sendable check).
    private nonisolated(unsafe) static let inlineRegex = try? NSRegularExpression(
        pattern: "(\\*\\*|__)(.*?)\\1|(\\*|_)([^\\*_]+)\\3|`([^`]+)`|\\[([^\\]]+)\\]\\(([^)]+)\\)"
    )

    /// Splits raw Markdown into block-level nodes.
    public static func parse(_ raw: String) -> [Block] {
        var blocks: [Block] = []
        var paragraphBuffer: [String] = []
        var codeBuffer: [String] = []
        var inCodeBlock = false

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let text = paragraphBuffer.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                blocks.append(Block(kind: .paragraph, text: text))
            }
            paragraphBuffer.removeAll()
        }

        for line in raw.components(separatedBy: .newlines) {
            if line.hasPrefix("```") {
                if inCodeBlock {
                    blocks.append(Block(kind: .code, text: codeBuffer.joined(separator: "\n")))
                    codeBuffer.removeAll()
                    inCodeBlock = false
                } else {
                    flushParagraph()
                    inCodeBlock = true
                }
                continue
            }
            if inCodeBlock {
                codeBuffer.append(line)
                continue
            }
            if line.hasPrefix("# ") {
                flushParagraph()
                blocks.append(Block(kind: .heading(1), text: String(line.dropFirst(2))))
            } else if line.hasPrefix("## ") {
                flushParagraph()
                blocks.append(Block(kind: .heading(2), text: String(line.dropFirst(3))))
            } else if line.hasPrefix("### ") {
                flushParagraph()
                blocks.append(Block(kind: .heading(3), text: String(line.dropFirst(4))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flushParagraph()
                blocks.append(Block(kind: .list, text: "• " + String(line.dropFirst(2))))
            } else if line.hasPrefix("> ") {
                flushParagraph()
                blocks.append(Block(kind: .quote, text: String(line.dropFirst(2))))
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flushParagraph()
            } else {
                paragraphBuffer.append(line)
            }
        }
        flushParagraph()
        if inCodeBlock, !codeBuffer.isEmpty {
            blocks.append(Block(kind: .code, text: codeBuffer.joined(separator: "\n")))
        }
        return blocks.isEmpty ? [Block(kind: .paragraph, text: raw)] : blocks
    }

    /// Renders inline styles (bold, italic, inline code) into an `AttributedString`.
    public static func renderInline(_ text: String) -> AttributedString {
        var result = AttributedString()
        guard let regex = inlineRegex else {
            return AttributedString(text)
        }
        let range = NSRange(text.startIndex..., in: text)
        var cursor = 0
        for match in regex.matches(in: text, range: range) {
            if match.range.location > cursor {
                let plain = (text as NSString).substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                result.append(AttributedString(plain))
            }
            let matched = (text as NSString).substring(with: match.range)
            if match.range(at: 6).location != NSNotFound,
               let labelRange = Range(match.range(at: 6), in: text),
               let urlRange = Range(match.range(at: 7), in: text) {
                var link = AttributedString(String(text[labelRange]))
                if let url = URL(string: String(text[urlRange])),
                   let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
                   url.host != nil, url.user == nil, url.password == nil {
                    link.link = url
                }
                result.append(link)
            } else if matched.hasPrefix("`") {
                var code = AttributedString(matched.trimmingCharacters(in: CharacterSet(charactersIn: "`")))
                code.font = .system(.body, design: .monospaced)
                result.append(code)
            } else if matched.hasPrefix("**") || matched.hasPrefix("__") {
                var bold = AttributedString(matched.dropFirst(2).dropLast(2).description)
                bold.font = Font.system(.body).bold()
                result.append(bold)
            } else {
                var italic = AttributedString(matched.dropFirst(1).dropLast(1).description)
                italic.font = Font.system(.body).italic()
                result.append(italic)
            }
            cursor = match.range.location + match.range.length
        }
        let nsText = text as NSString
        if cursor < nsText.length {
            result.append(AttributedString(nsText.substring(from: cursor)))
        }
        return result
    }
}

/// SwiftUI view that renders `SimpleMarkdown` blocks.
public struct SimpleMarkdownView: View {
    let raw: String
    let compact: Bool

    public init(_ raw: String, compact: Bool = false) {
        self.raw = raw
        self.compact = compact
    }

    public var body: some View {
        // `Block.id` is regenerated every time `parse` runs, which happens on
        // every streaming delta. Index-based identity keeps SwiftUI updating
        // the existing rows instead of rebuilding all of them.
        let blocks = SimpleMarkdown.parse(raw)
        return VStack(alignment: .leading, spacing: compact ? 4 : 8) {
            ForEach(blocks.indices, id: \.self) { index in
                render(blocks[index])
            }
        }
    }

    @ViewBuilder
    private func render(_ block: SimpleMarkdown.Block) -> some View {
        switch block.kind {
        case .paragraph:
            Text(SimpleMarkdown.renderInline(block.text))
                .font(.body)
        case .heading(let level):
            Text(SimpleMarkdown.renderInline(block.text))
                .font(level == 1 ? .headline : .subheadline.weight(.semibold))
        case .code:
            ScrollView(.horizontal, showsIndicators: false) {
                Text(block.text)
                    .font(.system(.footnote, design: .monospaced))
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        case .list:
            Text(SimpleMarkdown.renderInline(block.text))
                .font(.body)
        case .quote:
            Text(SimpleMarkdown.renderInline(block.text))
                .font(.body)
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.5))
                        .frame(width: 3)
                }
        }
    }
}
