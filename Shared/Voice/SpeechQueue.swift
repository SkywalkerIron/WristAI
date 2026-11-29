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
    /// Set between `speak()` and the synthesizer's `didStart`, so a second
    /// `enqueue` cannot start a second utterance while `isSpeaking` still
    /// reports false.
    private var isStarting = false
    private let synthesizer: any SpeechSynthesizing

    private var listeners: [UUID: AsyncStream<Bool>.Continuation] = [:]

    public init(synthesizer: any SpeechSynthesizing) {
        self.synthesizer = synthesizer
    }

    public var count: Int { queue.count }
    public var isSpeaking: Bool { synthesizer.isSpeaking }
    /// The item that is playing (or about to play). `nil` while idle, even if
    /// items are still queued behind a paused synthesizer.
    public var currentIdentifier: String? {
        guard isStarting || synthesizer.isSpeaking || synthesizer.isPaused else { return nil }
        return queue.first?.id
    }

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
        isStarting = false
        synthesizer.stop()
        return enqueue(request)
    }

    /// Cancels everything, both queued and playing.
    public func clear() {
        queue.removeAll()
        isStarting = false
        synthesizer.stop()
        publishPlaybackState()
    }

    /// Marks one item finished and advances the queue.
    public func complete(identifier: String) {
        var removed = false
        if let first = queue.first, first.id == identifier {
            queue.removeFirst()
            removed = true
        } else if let index = queue.firstIndex(where: { $0.id == identifier }) {
            queue.remove(at: index)
            removed = true
        }
        if queue.isEmpty {
            isStarting = false
            // A late `didCancel` for an item that was already replaced must not
            // re-announce "idle" over the new utterance.
            if removed { publishPlaybackState() }
            return
        }
        startIfNeeded()
    }

    /// The synthesizer accepted the current utterance. Only used to release
    /// the re-entrancy guard; a late `didStart` for an already replaced item
    /// must not clear it.
    public func started(identifier: String) {
        guard queue.first?.id == identifier else { return }
        isStarting = false
    }

    private func startIfNeeded() {
        guard !isStarting,
              !synthesizer.isSpeaking,
              !synthesizer.isPaused,
              let next = queue.first else { return }
        isStarting = true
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
