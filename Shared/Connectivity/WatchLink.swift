import Foundation
import Combine
import WatchConnectivity

/// WatchConnectivity wrapper. `WatchLinkState` maps onto the session's three
/// independent facts (activation, reachability, counterpart installed) so the
/// UI never conflates "temporarily unreachable" with "not paired".
@MainActor
public final class WatchLink: NSObject, ObservableObject, WatchLinking, WCSessionDelegate {
    @Published public private(set) var state: WatchLinkState = .inactive
    @Published public private(set) var lastError: String?
    @Published public private(set) var lastSyncDate: Date?

    public weak var delegate: WatchLinkDelegate?
    public let deviceID: String

    /// Async apply hook installed by `SyncCoordinator`. When present the
    /// envelope is awaited before the ack is built, so the reply only reports
    /// success once the data has actually been written. The return value is an
    /// error message and ends up in `SyncAck.error`.
    var envelopeHandler: (@MainActor (SyncEnvelope) async -> String?)?

    private let session: WCSession?
    private let logger = AppLogger(category: "Connectivity")

    /// Unsent envelopes waiting for reachability. API-key envelopes may be
    /// here briefly; the queue is memory-only and cleared on delivery.
    private var outbox: [SyncEnvelope] = []

    private static let defaultInteractiveTimeout: TimeInterval = 15
    /// Hard cap on the memory-only outbox; a peer that stays unreachable for a
    /// long time must not grow it without bound.
    private static let maxOutboxCount = 32

    public init(deviceID: String) {
        self.deviceID = deviceID
        self.session = WCSession.isSupported() ? WCSession.default : nil
        super.init()
        if self.session == nil {
            state = .notSupported
        }
    }

    public func activate() {
        guard let session else {
            state = .notSupported
            return
        }
        session.delegate = self
        guard session.activationState != .activated else {
            // Re-activating an already active session is pointless; just make
            // sure the UI and the outbox reflect the current state.
            publishState()
            flushOutbox()
            return
        }
        session.activate()
    }

    public func send(_ envelope: SyncEnvelope) {
        guard let session else { return }
        guard session.activationState == .activated else {
            // `updateApplicationContext` throws before activation completes;
            // queue instead of logging an error we are going to retry anyway.
            enqueueOutbox(envelope)
            return
        }
        do {
            // Keys travel through the live channel only; everything else can be
            // queued in the application context so the counterpart picks it up
            // even while its UI is not running.
            if envelope.kind == .apiKeys {
                let dictionary = try SyncCodec.messageDictionary(for: envelope)
                guard session.isReachable else {
                    lastError = "对端不可达，稍后重试同步 API Key"
                    logger.error("API key sync deferred: counterpart unreachable")
                    // Keep it in memory only; never persist secret material.
                    enqueueOutbox(envelope)
                    return
                }
                session.sendMessage(dictionary) { [weak self] reply in
                    guard let ack = SyncCodec.envelope(from: reply),
                          let ackPayload = ack.payload.ack,
                          let error = ackPayload.error else { return }
                    // The reply handler runs on a WatchConnectivity queue, not
                    // necessarily the main actor.
                    Task { @MainActor in
                        self?.lastError = error
                        self?.logger.error("API key sync rejected: \(error)")
                    }
                } errorHandler: { [weak self] error in
                    Task { @MainActor in
                        self?.lastError = error.localizedDescription
                        // Delivery failed (peer gone mid-flight): keep the key
                        // for the next reachability change, but never let an
                        // older key displace a newer one already queued.
                        self?.enqueueOutbox(envelope, replacingExisting: false)
                    }
                }
                lastSyncDate = Date()
                return
            }

            switch envelope.kind {
            case .chatHistory, .incremental, .resyncRequest:
                // `updateApplicationContext` keeps only the newest dictionary;
                // a multi-chunk history would lose every chunk but the last,
                // and a resync request would evict a pending configuration
                // snapshot. `transferUserInfo` queues every dictionary and also
                // accepts payloads above the application-context size limit.
                let dictionary = try SyncCodec.messageDictionary(for: envelope)
                session.transferUserInfo(dictionary)
            default:
                let dictionary = try SyncCodec.applicationContext(for: envelope)
                try session.updateApplicationContext(dictionary)
            }
            lastError = nil
            lastSyncDate = Date()
        } catch SyncCodecError.payloadTooLarge {
            // Retrying cannot shrink the payload; report it instead of looping
            // through the outbox on every reachability change.
            lastError = "配置数据超过同步上限，已跳过本次同步"
            logger.error("envelope exceeds application context limit; dropped")
        } catch {
            lastError = error.localizedDescription
            logger.error("send failed: \(error.localizedDescription)")
            enqueueOutbox(envelope)
        }
    }

    public func sendInteractive(_ envelope: SyncEnvelope) async throws -> SyncEnvelope {
        try await sendInteractive(envelope, timeout: Self.defaultInteractiveTimeout)
    }

    /// Awaited round trip with a hard timeout. WatchConnectivity does not
    /// guarantee that either completion handler runs (the peer can disappear
    /// mid-flight), and a checked continuation must be resumed exactly once —
    /// both are handled by `ReplyGate`.
    public func sendInteractive(_ envelope: SyncEnvelope, timeout: TimeInterval) async throws -> SyncEnvelope {
        guard let session, session.activationState == .activated, session.isReachable else {
            throw APIError.relayUnavailable
        }
        let dictionary = try SyncCodec.messageDictionary(for: envelope)
        let gate = ReplyGate()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<SyncEnvelope, Error>) in
                gate.install(continuation, timeout: timeout)
                session.sendMessage(dictionary) { reply in
                    guard let envelope = SyncCodec.envelope(from: reply) else {
                        gate.finish(.failure(APIError.invalidResponse))
                        return
                    }
                    gate.finish(.success(envelope))
                } errorHandler: { error in
                    gate.finish(.failure(APIError.from(error)))
                }
            }
        } onCancel: {
            gate.finish(.failure(APIError.cancelled))
        }
    }

    public func cancelPendingMessages() {
        outbox.removeAll()
    }

    // MARK: - State

    private func publishState() {
        guard let session else {
            state = .notSupported
            return
        }
        let next: WatchLinkState
        switch session.activationState {
        case .activated:
            next = .activated(
                reachable: session.isReachable,
                counterpartInstalled: session.isCompanionAppInstalled
            )
        case .inactive, .notActivated:
            next = .inactive
        @unknown default:
            next = .inactive
        }
        guard next != state else { return }
        state = next
        // The coordinator relies on this callback to push configuration and
        // API keys the moment the counterpart becomes reachable.
        delegate?.watchLink(self, didChangeState: next)
    }

    private func enqueueOutbox(_ envelope: SyncEnvelope, replacingExisting: Bool = true) {
        if envelope.kind == .apiKeys,
           let reference = envelope.payload.apiKeys?.first?.reference {
            // A newer key for the same provider supersedes the queued one, but
            // an older retry must never displace it.
            if let index = outbox.firstIndex(where: {
                $0.kind == .apiKeys && $0.payload.apiKeys?.first?.reference == reference
            }) {
                guard replacingExisting else { return }
                outbox.remove(at: index)
            }
        }
        outbox.append(envelope)
        if outbox.count > Self.maxOutboxCount {
            outbox.removeFirst(outbox.count - Self.maxOutboxCount)
        }
    }

    private func flushOutbox() {
        guard let session,
              session.activationState == .activated,
              session.isReachable,
              !outbox.isEmpty else { return }
        let pending = outbox
        outbox.removeAll()
        for envelope in pending {
            send(envelope)
        }
    }

    // MARK: - WCSessionDelegate

    nonisolated public func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            if let error {
                lastError = error.localizedDescription
                logger.error("activation failed: \(error.localizedDescription)")
            }
            publishState()
            flushOutbox()
        }
    }

    // `sessionDidBecomeInactive` / `sessionDidDeactivate` exist only on iOS —
    // watchOS marks both unavailable, so the watch build fails without the guard.
    #if os(iOS)
    nonisolated public func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in
            state = .inactive
            delegate?.watchLink(self, didChangeState: .inactive)
        }
    }

    nonisolated public func sessionDidDeactivate(_ session: WCSession) {
        // `WCSession` is not Sendable, so it must not be captured by the
        // @MainActor task below ("sending 'session' risks causing data races").
        // Re-activate here: a deactivated session never comes back on its own,
        // and without this the watch stops syncing after a pairing change.
        session.activate()
        Task { @MainActor in
            state = .inactive
            delegate?.watchLink(self, didChangeState: .inactive)
        }
    }
    #endif

    nonisolated public func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            publishState()
            flushOutbox()
        }
    }

    nonisolated public func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        // Decode before hopping: `[String: Any]` is not Sendable, the envelope is.
        guard let envelope = SyncCodec.envelope(from: message) else { return }
        Task { @MainActor in
            await handle(envelope: envelope)
        }
    }

    nonisolated public func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let envelope = SyncCodec.envelope(from: message) else { return }
        let reply = ReplyBox(replyHandler)
        Task { @MainActor in
            await handle(envelope: envelope, reply: reply)
        }
    }

    nonisolated public func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let envelope = SyncCodec.envelope(from: applicationContext) else { return }
        Task { @MainActor in
            await handle(envelope: envelope)
        }
    }

    nonisolated public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let envelope = SyncCodec.envelope(from: userInfo) else { return }
        Task { @MainActor in
            await handle(envelope: envelope)
        }
    }

    /// Applies the envelope first and only then answers the sender, so an ack
    /// can no longer claim success for data the coordinator failed to write.
    private func handle(envelope: SyncEnvelope, reply: ReplyBox? = nil) async {
        lastSyncDate = Date()

        var failure: String?
        if let envelopeHandler {
            failure = await envelopeHandler(envelope)
        } else {
            delegate?.watchLink(self, didReceive: envelope)
        }

        // Never ack an ack: that would let two devices ping-pong replies.
        guard let reply, envelope.kind != .ack else { return }
        let ack = SyncEnvelope(
            kind: .ack,
            deviceID: deviceID,
            metadata: SyncMetadata(
                dataVersion: envelope.metadata.dataVersion,
                origin: envelope.metadata.origin == .phone ? .watch : .phone,
                isFullSnapshot: false,
                excludesSecrets: true
            ),
            payload: SyncPayload(ack: SyncAck(
                acknowledgedID: envelope.id,
                dataVersion: envelope.metadata.dataVersion,
                error: failure
            ))
        )
        if let dictionary = try? SyncCodec.messageDictionary(for: ack) {
            reply.handler(dictionary)
        }
    }
}

/// Carries WatchConnectivity's reply block across an actor hop. The block is
/// immutable and only invoked from the main actor, so the unchecked
/// conformance is sound.
private final class ReplyBox: @unchecked Sendable {
    let handler: ([String: Any]) -> Void

    init(_ handler: @escaping ([String: Any]) -> Void) {
        self.handler = handler
    }
}

/// Guards the single continuation resume of an interactive round trip.
/// WatchConnectivity may deliver both a reply and an error, the timeout fires
/// concurrently, and cancellation can arrive before the continuation is even
/// installed — all three must collapse into exactly one resume.
private final class ReplyGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<SyncEnvelope, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var pendingResult: Result<SyncEnvelope, Error>?

    func install(_ continuation: CheckedContinuation<SyncEnvelope, Error>, timeout: TimeInterval) {
        lock.lock()
        if let result = pendingResult {
            pendingResult = nil
            lock.unlock()
            continuation.resume(with: result)
            return
        }
        self.continuation = continuation
        timeoutTask = Task { [weak self] in
            let nanoseconds = UInt64(max(timeout, 0.1) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            self?.finish(.failure(APIError.timeout))
        }
        lock.unlock()
    }

    func finish(_ result: Result<SyncEnvelope, Error>) {
        lock.lock()
        guard let continuation else {
            // Cancelled before `install` ran; remember the outcome.
            if pendingResult == nil { pendingResult = result }
            lock.unlock()
            return
        }
        self.continuation = nil
        let timer = timeoutTask
        timeoutTask = nil
        lock.unlock()
        timer?.cancel()
        continuation.resume(with: result)
    }
}

#if os(iOS)
extension WCSession {
    /// iOS-only alias; watchOS has `isCompanionAppInstalled` natively.
    var isCompanionAppInstalled: Bool { isWatchAppInstalled }
}
#endif
