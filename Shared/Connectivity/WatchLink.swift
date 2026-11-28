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
    private let session: WCSession?
    private let logger = AppLogger(category: "Connectivity")

    /// Unsent envelopes waiting for reachability (no secrets).
    private var outbox: [SyncEnvelope] = []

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
        session.activate()
    }

    public func send(_ envelope: SyncEnvelope) {
        guard let session else { return }
        do {
            // Keys travel through the live channel only; everything else can be
            // queued in the application context so the counterpart picks it up
            // even while its UI is not running.
            if envelope.kind == .apiKeys {
                let dictionary = try SyncCodec.messageDictionary(for: envelope)
                guard session.isReachable else {
                    lastError = "对端不可达，无法同步 API Key"
                    logger.error("API key sync deferred: counterpart unreachable")
                    return
                }
                session.sendMessage(dictionary) { [weak self] reply in
                    guard let self,
                          let ack = SyncCodec.envelope(from: reply),
                          let ackPayload = ack.payload.ack else { return }
                    if let error = ackPayload.error {
                        self.lastError = error
                        self.logger.error("API key sync rejected: \(error)")
                    }
                } errorHandler: { [weak self] error in
                    self?.lastError = error.localizedDescription
                }
                return
            }

            let dictionary = try SyncCodec.applicationContext(for: envelope)
            try session.updateApplicationContext(dictionary)
            lastSyncDate = Date()
        } catch {
            lastError = error.localizedDescription
            logger.error("send failed: \(error.localizedDescription)")
            outbox.append(envelope)
        }
    }

    public func sendInteractive(_ envelope: SyncEnvelope) async throws -> SyncEnvelope {
        guard let session else { throw APIError.relayUnavailable }
        guard session.isReachable else { throw APIError.relayUnavailable }
        let dictionary = try SyncCodec.messageDictionary(for: envelope)
        return try await withCheckedThrowingContinuation { continuation in
            session.sendMessage(dictionary) { reply in
                if let envelope = SyncCodec.envelope(from: reply) {
                    continuation.resume(returning: envelope)
                } else {
                    continuation.resume(throwing: APIError.invalidResponse)
                }
            } errorHandler: { error in
                continuation.resume(throwing: APIError.from(error))
            }
        }
    }

    public func cancelPendingMessages() {
        outbox.removeAll()
    }

    private func publishState() {
        guard let session else {
            state = .notSupported
            return
        }
        state = .activated(
            reachable: session.isReachable,
            counterpartInstalled: session.isCompanionAppInstalled
        )
    }

    private func flushOutbox() {
        guard let session, session.isReachable, !outbox.isEmpty else { return }
        let pending = outbox
        outbox.removeAll()
        for envelope in pending {
            send(envelope)
        }
    }

    // MARK: - WCSessionDelegate

    nonisolated public func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            publishState()
            if let error {
                lastError = error.localizedDescription
            }
        }
    }

    nonisolated public func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in publishState() }
    }

    nonisolated public func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in session.activate() }
    }

    nonisolated public func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            publishState()
            flushOutbox()
        }
    }

    nonisolated public func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            handleIncoming(dictionary: message)
        }
    }

    nonisolated public func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            handleIncoming(dictionary: message, replyHandler: replyHandler)
        }
    }

    nonisolated public func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in
            handleIncoming(dictionary: applicationContext)
        }
    }

    private func handleIncoming(dictionary: [String: Any], replyHandler: (([String: Any]) -> Void)? = nil) {
        guard let envelope = SyncCodec.envelope(from: dictionary) else { return }
        lastSyncDate = Date()
        delegate?.watchLink(self, didReceive: envelope)
        if let replyHandler {
            // Immediate ack so the sender stops retransmitting.
            let ack = SyncEnvelope(
                kind: .ack,
                deviceID: deviceID,
                metadata: SyncMetadata(
                    dataVersion: envelope.metadata.dataVersion,
                    origin: envelope.metadata.origin == .phone ? .watch : .phone,
                    isFullSnapshot: false,
                    excludesSecrets: true
                ),
                payload: SyncPayload(ack: SyncAck(acknowledgedID: envelope.id, dataVersion: envelope.metadata.dataVersion))
            )
            if let dictionary = try? SyncCodec.messageDictionary(for: ack) {
                replyHandler(dictionary)
            }
        }
    }
}

#if os(iOS)
extension WCSession {
    var isCompanionAppInstalled: Bool { isWatchAppInstalled }
}
#elseif os(watchOS)
extension WCSession {
    var isCompanionAppInstalled: Bool { isCompanionAppInstalled }
}
#endif
