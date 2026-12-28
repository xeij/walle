import AVFoundation
import Speech

/// Turns what is said into text while the hotkey is held, on the Mac itself when it can.
@MainActor
final class Ears {
    enum Problem: Error { case denied, unavailable }

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private(set) var heard = ""
    private(set) var listening = false
    private var ended = false   // the recognizer has given its final result

    static func allowed() async -> Bool {
        let speech = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        log("ears: speech recognition \(speech ? "allowed" : "refused")")
        guard speech else { return false }
        let mic = await AVCaptureDevice.requestAccess(for: .audio)
        log("ears: microphone \(mic ? "allowed" : "refused")")
        return mic
    }

    func start(onPartial: @escaping (String) -> Void) throws {
        guard let recognizer, recognizer.isAvailable else { throw Problem.unavailable }
        stopEngine()
        task?.cancel()
        task = nil
        ended = false
        heard = ""
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw Problem.unavailable }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare()
        try engine.start()
        listening = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let last = error != nil || result?.isFinal == true
            Task { @MainActor in
                guard let self, self.request === request else { return }  // an older session's result
                if let text, !text.isEmpty {
                    self.heard = text
                    if self.listening { onPartial(text) }  // nothing is typed back in after the key is let go
                }
                if last { self.ended = true }
            }
        }
    }

    /// Stops listening and returns what was heard. The microphone runs a moment longer, because
    /// people let go of the key on the last syllable, and then the final result is waited for.
    func finish() async -> String {
        guard listening else { return heard }
        listening = false
        let mine = request
        try? await Task.sleep(nanoseconds: 200_000_000)
        guard request === mine else { return "" }  // a new start() took over
        stopEngine()
        mine?.endAudio()
        var waited = 0
        while !ended && waited < 30 {  // up to 1.5 seconds
            try? await Task.sleep(nanoseconds: 50_000_000)
            waited += 1
        }
        guard request === mine else { return "" }
        task?.cancel()
        task = nil
        request = nil
        return heard.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func stopEngine() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
    }
}
