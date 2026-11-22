import AVFoundation
import Speech
import os

/// Listens while you hold Option and Command: how loud you are (for the orbs) and what you say (Apple's speech
/// recognition, on this Mac when it can). The microphone is only on while you hold the keys. Each time, the log
/// gets what arrived: the microphone format, how many chunks of sound, the loudest one, and any speech problem.
final class Listener {
    private var engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var text = ""
    private var active = false
    private var finish: ((String) -> Void)?
    private let meter = Meter() // what actually reached the app, for the log

    /// Starts listening. `level` gets 0 (silence) to 1 (loud talking). Returns why it could not start, or nil.
    func start(level: @escaping @MainActor (Double) -> Void) async -> String? {
        active = true
        guard await Self.allowed() else {
            return "Allow the microphone and speech recognition in System Settings > Privacy & Security to talk to Bloub."
        }
        guard active else { return nil } // you let go while macOS was still asking
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            return "Speech recognition isn't available right now."
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request
        text = ""
        task = recognizer.recognitionTask(with: request, resultHandler: Self.results { [weak self] said, problem, final in
            guard let self else { return }
            if let said { text = said }
            if let problem { notchLog.error("speech recognition: \(problem, privacy: .public)") }
            if final { done() }
        })
        // The system's microphone. (Forcing the Mac's own microphone, as the earlier notch app did, broke the
        // input on macOS 27.) Apple's voice mode, as in FaceTime: the MacBook microphone delivers three quiet raw
        // channels (loudest -51 dB while talking); voice mode merges them, raises the voice and lowers the noise.
        engine = AVAudioEngine() // a fresh one each time, so the microphone is fully let go
        do {
            try engine.inputNode.setVoiceProcessingEnabled(true)
            // keep music and calls at their normal volume while you talk
            engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        } catch {
            notchLog.error("voice mode: \(error.localizedDescription, privacy: .public)")
        }
        let input = engine.inputNode.outputFormat(forBus: 0)
        notchLog.notice("microphone: \(input.sampleRate, privacy: .public) Hz, \(input.channelCount, privacy: .public) channels, on device: \(request.requiresOnDeviceRecognition, privacy: .public)")
        meter.reset()
        // shortcut: installTap is deprecated in macOS 27 but still works; move on when it stops building.
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil, block: Self.tap(request, meter: meter, level: level))
        engine.prepare()
        do {
            try engine.start()
            return nil
        } catch {
            notchLog.error("microphone start: \(error.localizedDescription, privacy: .public)")
            cancel()
            return "The microphone couldn't start."
        }
    }

    /// Stops listening and hands over what was said, waiting a moment at most for the last words, and whether the
    /// microphone heard anything at all.
    func stop(_ completion: @escaping (_ said: String, _ heardSound: Bool) -> Void) {
        active = false
        let heard = meter.summary()
        notchLog.notice("microphone sent \(heard.chunks, privacy: .public) chunks, loudest \(heard.loudest, privacy: .public) dB")
        let heardSound = heard.chunks > 0 && heard.loudest > -45 // quieter than this is a silent room
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        request?.endAudio()
        finish = { completion($0, heardSound) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.done() }
    }

    private func done() {
        guard let finish else { return }
        self.finish = nil
        task?.cancel()
        task = nil
        request = nil
        finish(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func cancel() {
        active = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        task?.cancel()
        task = nil
        request = nil
    }

    nonisolated private static func allowed() async -> Bool {
        let speech = await withCheckedContinuation { done in
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) }
        }
        let microphone = await AVCaptureDevice.requestAccess(for: .audio)
        return speech && microphone
    }

    /// Runs on the speech queue; hands the words (or the problem) to the main thread.
    nonisolated private static func results(_ update: @escaping @MainActor (String?, String?, Bool) -> Void)
        -> @Sendable (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            let said = result?.bestTranscription.formattedString
            let problem = error?.localizedDescription
            let final = (result?.isFinal ?? false) || error != nil
            DispatchQueue.main.async { MainActor.assumeIsolated { update(said, problem, final) } }
        }
    }

    /// Runs on the audio thread for every bit of sound: feeds the speech recognition and measures the loudness.
    nonisolated private static func tap(_ request: SFSpeechAudioBufferRecognitionRequest, meter: Meter,
                                        level: @escaping @MainActor (Double) -> Void) -> AVAudioNodeTapBlock {
        nonisolated(unsafe) let request = request
        return { buffer, _ in
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            // Voice mode delivers several channels with your voice on the first; speech recognition wants one.
            if let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false),
               let voice = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength) {
                voice.frameLength = buffer.frameLength
                voice.floatChannelData![0].update(from: samples, count: Int(buffer.frameLength))
                request.append(voice)
            }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
            let decibels = 20 * log10(max((sum / Float(buffer.frameLength)).squareRoot(), 1e-7))
            meter.add(decibels)
            let loudness = Double(min(1, max(0, (decibels + 50) / 38))) // same scale as the earlier notch app
            DispatchQueue.main.async { MainActor.assumeIsolated { level(loudness) } }
        }
    }
}

/// Counts what the microphone delivers, from the audio thread, so the log can say whether sound arrived.
nonisolated final class Meter: @unchecked Sendable {
    private let lock = NSLock()
    private var chunks = 0
    private var loudest: Float = -140

    func reset() { lock.withLock { chunks = 0; loudest = -140 } }
    func add(_ decibels: Float) { lock.withLock { chunks += 1; loudest = max(loudest, decibels) } }
    func summary() -> (chunks: Int, loudest: Int) { lock.withLock { (chunks, Int(loudest)) } }
}
