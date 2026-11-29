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
    /// Only the current utterance can advance the queue. The synthesizer may
    /// report an old cancellation after a replacement has already started.
    private var activeIdentifier: String?
    private let synthesizer: any SpeechSynthesizing

    private var listeners: [UUID: AsyncStream<Bool>.Continuation] = [:]

    public init(synthesizer: any SpeechSynthesizing) {
        self.synthesizer = synthesizer
    }

    public var count: Int { queue.count }

    public func playbackStates() -> AsyncStream<Bool> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
        listeners[id] = continuation
        continuation.yield(!queue.isEmpty)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeListener(id) }
        }
        return stream
    }

    private func removeListener(_ id: UUID) {
        listeners.removeValue(forKey: id)
    }

    private func publishPlaybackState() {
        for listener in listeners.values {
            listener.yield(!queue.isEmpty)
        }
    }

    /// Appends a chunk. Returns the identifier assigned to it.
    @discardableResult
    public func enqueue(_ request: SpeechRequest) -> String {
        counter += 1
        var request = request
        let id = "\(counter)-\(request.identifier)"
        request.identifier = id
        queue.append(QueuedItem(id: id, request: request, order: counter))
        startIfNeeded()
        return id
    }

    /// Replaces everything with a single utterance, atomically. Doing
    /// `clear()` + `enqueue()` from outside the actor leaves a window in which
    /// a delegate callback can start a stale chunk.
    @discardableResult
    public func replace(with request: SpeechRequest) -> String {
        queue.removeAll()
        activeIdentifier = nil
        synthesizer.stop()
        return enqueue(request)
    }

    /// Cancels everything, both queued and playing.
    public func clear() {
        queue.removeAll()
        activeIdentifier = nil
        synthesizer.stop()
        publishPlaybackState()
    }

    /// Marks one item finished and advances the queue.
    public func complete(identifier: String) {
        guard activeIdentifier == identifier, queue.first?.id == identifier else { return }
        queue.removeFirst()
        activeIdentifier = nil
        if queue.isEmpty {
            publishPlaybackState()
        } else {
            startIfNeeded()
        }
    }

    public func started(identifier: String) {
        guard activeIdentifier == identifier else { return }
        publishPlaybackState()
    }

    private func startIfNeeded() {
        guard activeIdentifier == nil, let next = queue.first else { return }
        activeIdentifier = next.id
        publishPlaybackState()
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

    public func speechSynthesizer(_ synthesizer: SpeechSynthesizing, didStart identifier: String) {
        Task { await queue.started(identifier: identifier) }
    }
    public func speechSynthesizer(_ synthesizer: SpeechSynthesizing, didFinish identifier: String) {
        Task { await queue.complete(identifier: identifier) }
    }
    public func speechSynthesizer(_ synthesizer: SpeechSynthesizing, didCancel identifier: String) {
        Task { await queue.complete(identifier: identifier) }
    }
}
