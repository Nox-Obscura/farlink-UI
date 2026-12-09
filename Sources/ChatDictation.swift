import AVFoundation
import Observation
@preconcurrency import Speech

@MainActor
@Observable
final class ChatDictation {
    private(set) var listening = false
    private var authorizing = false
    private var generation = 0
    private let engine = AVAudioEngine()
    private var tapInstalled = false
    private var audioActive = false
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func start(onText: @escaping @MainActor @Sendable (String) -> Void,
               onError: @escaping @MainActor (String) -> Void) async {
        guard !listening, !authorizing else { return }
        authorizing = true
        defer { authorizing = false }
        let attempt = generation
        let speechAllowed = await Self.authorizeSpeech()
        let microphoneAllowed = speechAllowed ? await AVAudioApplication.requestRecordPermission() : false
        guard attempt == generation else { return }
        guard microphoneAllowed else { onError("请在 iOS 设置中允许 Farlink 使用麦克风与语音识别。"); return }
        let recognizer = SFSpeechRecognizer(locale: .current)
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            onError("当前设备语言暂不支持本地听写，可使用系统键盘听写。"); return
        }
        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.record, mode: .measurement)
            try audioSession.setActive(true)
            audioActive = true
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            self.request = request
            let input = engine.inputNode
            guard input.numberOfOutputs > 0 else { throw CocoaError(.fileReadUnknown) }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.fileReadUnknown) }
            input.installTap(onBus: 0, bufferSize: 1024, format: nil, block: Self.audioTap(request))
            tapInstalled = true
            engine.prepare()
            try engine.start()
            self.recognizer = recognizer
            listening = true
            task = Self.recognize(recognizer, request: request) { [weak self] transcript, done in
                guard let self, self.generation == attempt else { return }
                if let transcript { onText(transcript) }
                if done { self.stop() }
            }
        } catch {
            stop()
            onError("暂时无法启动听写，可使用系统键盘听写。")
        }
    }

    func stop() {
        generation += 1
        guard request != nil || audioActive else { return }
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        engine.stop()
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        recognizer = nil
        listening = false
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioActive = false
        }
    }

    private nonisolated static func authorizeSpeech() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    private nonisolated static func audioTap(_ request: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buffer, _ in request.append(buffer) }
    }

    private nonisolated static func recognize(_ recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        result: @escaping @MainActor @Sendable (String?, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { transcription, error in
            let text = transcription?.bestTranscription.formattedString
            let done = transcription?.isFinal == true || error != nil
            Task { @MainActor in result(text, done) }
        }
    }
}
