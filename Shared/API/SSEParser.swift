import Foundation

/// Byte-level SSE decoder.
///
/// `URLSession.bytes(for:)` hands out individual bytes, so the parser has to
/// survive arbitrary packet boundaries: a multi-byte UTF-8 character split
/// across two reads, a CRLF pair split across reads, or a whole event arriving
/// in one read. The decoder therefore buffers raw bytes and only converts a
/// line to `String` once the newline has been seen.
public struct SSELineDecoder: Sendable {
    private var buffer: [UInt8] = []

    public init() {}

    /// Feeds raw bytes and returns every complete line that became available.
    public mutating func feed(_ bytes: [UInt8]) -> [String] {
        buffer.append(contentsOf: bytes)
        var lines: [String] = []
        while let index = buffer.firstIndex(of: 0x0A) {
            var line = Array(buffer[0..<index])
            buffer.removeSubrange(0...index)
            if line.last == 0x0D { line.removeLast() }
            // Decoding a complete line is always valid UTF-8 unless the server
            // sent malformed data; repair with `?` instead of crashing.
            lines.append(String(decoding: line, as: UTF8.self))
        }
        return lines
    }

    /// Flushes a trailing line that was not newline terminated.
    public mutating func flush() -> String? {
        guard !buffer.isEmpty else { return nil }
        var line = buffer
        buffer.removeAll()
        if line.last == 0x0D { line.removeLast() }
        return String(decoding: line, as: UTF8.self)
    }

    public mutating func reset() { buffer.removeAll() }

    public var pendingByteCount: Int { buffer.count }
}

/// A single parsed server-sent event.
public struct ServerSentEvent: Equatable, Sendable {
    public var data: String
    public var event: String?
    public var id: String?

    public init(data: String, event: String? = nil, id: String? = nil) {
        self.data = data
        self.event = event
        self.id = id
    }
}

/// Converts SSE text lines into events according to the WHATWG spec, including
/// multi-line `data:` fields, comment lines and blank line dispatch.
public struct SSEParser: Sendable {
    private var dataLines: [String] = []
    private var eventName: String?
    private var eventID: String?

    public init() {}

    public var isDone: Bool { doneSeen }
    private var doneSeen = false

    /// Feeds one line. Returns the event to dispatch, if the line completed one.
    public mutating func feed(line rawLine: String) -> ServerSentEvent? {
        // A stray BOM is only an encoding artefact: strip it and keep parsing
        // the line, otherwise the first event of the stream is lost.
        var line = rawLine
        if line.hasPrefix("\u{FEFF}") {
            line.removeFirst()
        }
        if line.isEmpty {
            return dispatch()
        }
        if line.hasPrefix(":") { return nil } // comment / keep-alive

        let (field, value, hadSpace) = Self.split(line: line)
        switch field {
        case "data":
            dataLines.append(value)
        case "event":
            eventName = value.isEmpty ? nil : value
        case "id":
            if !value.contains("\0") { eventID = value }
        case "retry":
            break // handled by URLSession, ignored on purpose
        default:
            break // unknown fields must be ignored per spec
        }
        _ = hadSpace
        return nil
    }

    /// Feeds many lines at once.
    public mutating func feed(lines: [String]) -> [ServerSentEvent] {
        lines.compactMap { feed(line: $0) }
    }

    /// Flushes an unterminated event at end of stream.
    public mutating func flush() -> ServerSentEvent? {
        guard !dataLines.isEmpty else { return nil }
        return dispatch()
    }

    private mutating func dispatch() -> ServerSentEvent? {
        defer {
            dataLines.removeAll()
            eventName = nil
        }
        guard !dataLines.isEmpty else { return nil }
        let data = dataLines.joined(separator: "\n")
        if data.trimmingCharacters(in: .whitespaces) == "[DONE]" {
            doneSeen = true
            return ServerSentEvent(data: "[DONE]")
        }
        return ServerSentEvent(data: data, event: eventName, id: eventID)
    }

    private static func split(line: String) -> (field: String, value: String, hadSpace: Bool) {
        guard let colon = line.firstIndex(of: ":") else {
            return (line, "", false)
        }
        let field = String(line[..<colon])
        var value = String(line[line.index(after: colon)...])
        var hadSpace = false
        if value.hasPrefix(" ") {
            value.removeFirst()
            hadSpace = true
        }
        return (field, value, hadSpace)
    }
}
