import AVFoundation
import Speech

/// The microphone button: what you say appears here first, and is typed on the Mac when you're done.
/// The phone does the recognising by itself where it can. Nothing is kept.
@MainActor @Observable
final class Dictation {
    private(set) var listening = false
    private(set) var text = ""
    var problem: String?

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var ended: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var turn = 0

    func start() async {
        guard !listening else { return }
        text = ""; problem = nil
        turn += 1
        let mine = turn
        guard await Self.allowed() else { problem = "To speak, allow Promptaway the microphone and speech recognition in Settings, under Apps, Promptaway."; return }
        guard mine == turn else { return }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else { problem = "Speech recognition isn’t available right now. The microphone on the phone’s keyboard may work."; return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .measurement, options: .duckOthers)
            try AVAudioSession.sharedInstance().setActive(true)
            guard engine.inputNode.outputFormat(forBus: 0).sampleRate > 0 else { throw CocoaError(.featureUnsupported) }
            Self.listen(engine.inputNode, into: request)
            engine.prepare()
            try engine.start()
        } catch {
            quiet()
            problem = "The microphone couldn’t be started."
            return
        }
        self.request = request
        listening = true
        task = Self.recognize(recognizer, request) { [weak self] words, over in
            Task { @MainActor in
                guard let self, mine == self.turn else { return }
                if let words { self.text = words }
                if over { self.ended?.resume(); self.ended = nil }
            }
        }
    }

    /// Stops listening and gives what was said. The last words can take a moment.
    func finish() async -> String {
        guard listening else { return "" }
        quiet()
        request?.endAudio()
        listening = false
        let mine = turn
        Task { try? await Task.sleep(for: .seconds(1.5)); if mine == turn { ended?.resume(); ended = nil } }
        await withCheckedContinuation { ended = $0 }
        let said = text
        clear()
        return said
    }

    func cancel() { if listening { quiet() }; clear(); listening = false; problem = nil }

    private func clear() { turn += 1; task?.cancel(); task = nil; request = nil; text = ""; ended?.resume(); ended = nil }
    /// Also gives other apps their full volume back.
    private func quiet() { engine.stop(); engine.inputNode.removeTap(onBus: 0); try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }

    // These are called back on other threads, so they must not belong to the main one.
    private nonisolated static func allowed() async -> Bool {
        let speech = await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) } }
        return speech ? await AVAudioApplication.requestRecordPermission() : false
    }
    private nonisolated static func listen(_ node: AVAudioInputNode, into request: SFSpeechAudioBufferRecognitionRequest) {
        node.installTap(onBus: 0, bufferSize: 1024, format: node.outputFormat(forBus: 0)) { buffer, _ in request.append(buffer) }
    }
    private nonisolated static func recognize(_ recognizer: SFSpeechRecognizer, _ request: SFSpeechAudioBufferRecognitionRequest, _ heard: @escaping @Sendable (String?, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in heard(result?.bestTranscription.formattedString, error != nil || result?.isFinal == true) }
    }
}
