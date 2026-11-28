import Foundation

/// Queued speech playback built on top of `SpeechSynthesizing`.
///
/// Only one utterance plays at a time; new items are queued. Speech is
/// interruptible — the UI calls `stop()` when the user taps 停止播报 or
/// interrupts playback to ask a new question.
public actor SpeechQueue {
    public struct QueuedItem: Identifiable, Hashable, Sendable {
        public let id: String
        public let request: SpeechRequest
        public let order: Int

        public init(id: String, request: SpeechRequest, order: Int) {
            self.id = id
            self.request = request
            self.order = order
        }
    }

    private var queue: [QueuedItem] = []
    private var counter = 0
    private let synthesizer: any SpeechSynthesizing

    /// Called on every queue state change. `nil` means nothing is playing.
    public var onStateChange: (@Sendable (String?) -> Void)?

    public init(synthesizer: any SpeechSynthesizing) {
        self.synthesizer = synthesizer
    }

    public var count: Int { queue.count }
    public var isSpeaking: Bool { synthesizer.isSpeaking }
    public var currentIdentifier: String? { queue.first?.id }

    /// Appends a chunk. Returns the identifier assigned to it.
    @discardableResult
    public func enqueue(_ request: SpeechRequest) -> String {
        counter += 1
        let id = "\(counter)-\(request.identifier)"
        queue.append(QueuedItem(id: id, request: request, order: counter))
        startIfNeeded()
        return id
    }

    /// Cancels everything, both queued and playing.
    public func clear() {
        queue.removeAll()
        synthesizer.stop()
        onStateChange?(nil)
    }

    /// Marks one item finished and advances the queue.
    public func complete(identifier: String) {
        if let first = queue.first, first.id == identifier {
            queue.removeFirst()
        } else if let index = queue.firstIndex(where: { $0.id == identifier }) {
            queue.remove(at: index)
        }
        startIfNeeded()
    }

    private func startIfNeeded() {
        guard !synthesizer.isSpeaking, !synthesizer.isPaused, let next = queue.first else { return }
        onStateChange?(next.id)
        synthesizer.speak(next.request)
    }
}

/// Bridges the synthesizer's delegate callbacks into the `SpeechQueue` actor.
public final class SpeechQueueDriver: SpeechSynthesizerDelegate, @unchecked Sendable {
    private let queue: SpeechQueue

    public init(queue: SpeechQueue, synthesizer: any SpeechSynthesizing) {
        self.queue = queue
        synthesizer.delegate = self
    }

    public func speechSynthesizer(_ synthesizer: SpeechSynthesizing, didStart identifier: String) {}
    public func speechSynthesizer(_ synthesizer: SpeechSynthesizing, didFinish identifier: String) {
        Task { await queue.complete(identifier: identifier) }
    }
    public func speechSynthesizer(_ synthesizer: SpeechSynthesizing, didCancel identifier: String) {
        Task { await queue.complete(identifier: identifier) }
    }
}
