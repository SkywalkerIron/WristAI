import AVFoundation
import Speech

@MainActor
final class SpeechRecognizer: DictationRecognizing {
    private let audioEngine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var hasTap = false
    private var isSessionActive = false

    func authorize() async throws {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard speech else { throw Failure.speechPermission }
        try Task.checkCancellation()
        let microphone = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { @Sendable granted in
                continuation.resume(returning: granted)
            }
        }
        guard microphone else { throw Failure.microphonePermission }
    }

    func start(deliver: @escaping @MainActor (SpeechRecognitionEvent) -> Void) throws {
        guard let recognizer = SFSpeechRecognizer(locale: .current) else { throw Failure.language }
        guard recognizer.isAvailable else { throw Failure.unavailable }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
        } catch {
            throw Failure.audio
        }
        isSessionActive = true

        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.audio }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.recognizer = recognizer
        self.request = request
        let feed = AudioFeed(request: request)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
            feed.request.append(buffer)
        }
        hasTap = true
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            throw Failure.audio
        }

        task = recognizer.recognitionTask(with: request) { @Sendable result, error in
            let event: SpeechRecognitionEvent
            if let result, result.isFinal {
                event = .final(result.bestTranscription.formattedString)
            } else if error != nil {
                event = .failure("语音识别失败。请重试听写，或使用键盘输入。")
            } else if let result {
                event = .partial(result.bestTranscription.formattedString)
            } else {
                return
            }
            Task { @MainActor in deliver(event) }
        }
    }

    func finishAudio() {
        stopCapture()
        request?.endAudio()
    }

    func cancel() {
        finishAudio()
        task?.cancel()
        task = nil
        request = nil
        recognizer = nil
    }

    private func stopCapture() {
        if audioEngine.isRunning { audioEngine.stop() }
        if hasTap {
            audioEngine.inputNode.removeTap(onBus: 0)
            hasTap = false
        }
        if isSessionActive {
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            isSessionActive = false
        }
    }

    /// The audio tap appends buffers on the audio thread. Capture is removed before ending the request.
    private struct AudioFeed: @unchecked Sendable {
        let request: SFSpeechAudioBufferRecognitionRequest
    }

    private enum Failure: LocalizedError {
        case speechPermission, microphonePermission, language, unavailable, audio

        var errorDescription: String? {
            switch self {
            case .speechPermission: return "请在设置 → WristAI 中允许语音识别。"
            case .microphonePermission: return "请在设置 → WristAI 中允许麦克风访问。"
            case .language: return "当前系统语言不支持语音识别。请更改系统语言或使用键盘。"
            case .unavailable: return "语音识别暂时不可用。请检查网络后重试，或使用键盘。"
            case .audio: return "无法开启麦克风。请检查音频设备后重试，或使用键盘。"
            }
        }
    }
}
