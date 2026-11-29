import Combine
import Foundation

enum SpeechRecognitionEvent: Sendable {
    case partial(String)
    case final(String)
    case failure(String)
}

@MainActor
protocol DictationRecognizing {
    func authorize() async throws
    func start(deliver: @escaping @MainActor (SpeechRecognitionEvent) -> Void) throws
    func finishAudio()
    func cancel()
}

@MainActor
final class SpeechRecognitionController: ObservableObject {
    enum Phase: Equatable {
        case idle, authorizing, recording, finishing
    }

    @Published private(set) var phase: Phase = .idle
    @Published var error: String?

    private let recognizer: any DictationRecognizing
    private var attempt: UUID?
    private var pending: Task<Void, Never>?
    private var onText: ((String, Bool) -> Void)?

    init(recognizer: any DictationRecognizing) {
        self.recognizer = recognizer
    }

    func start(onText: @escaping (String, Bool) -> Void) {
        guard phase == .idle else { return }
        let id = UUID()
        attempt = id
        self.onText = onText
        error = nil
        phase = .authorizing
        pending = Task { [weak self] in
            guard let self else { return }
            do {
                try await recognizer.authorize()
                guard attempt == id else { return }
                pending = nil
                phase = .recording
                try recognizer.start { [weak self] event in
                    self?.receive(event, attempt: id)
                }
            } catch {
                receive(.failure(error.localizedDescription), attempt: id)
            }
        }
    }

    func stop() {
        guard phase == .recording, let id = attempt else {
            if phase == .authorizing { cancel() }
            return
        }
        phase = .finishing
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, attempt == id, !Task.isCancelled else { return }
            cancel()
        }
        recognizer.finishAudio()
    }

    func interrupt() {
        guard phase != .idle else { return }
        cancel()
        error = "语音输入已中断。请再次点按麦克风继续。"
    }

    func cancel() {
        guard attempt != nil else { return }
        attempt = nil
        pending?.cancel()
        pending = nil
        onText = nil
        recognizer.cancel()
        phase = .idle
    }

    private func receive(_ event: SpeechRecognitionEvent, attempt id: UUID) {
        guard attempt == id else { return }
        switch event {
        case .partial(let text):
            onText?(text, false)
        case .final(let text):
            let deliver = onText
            cancel()
            deliver?(text, true)
        case .failure(let message):
            cancel()
            error = message
        }
    }
}
