import AVFoundation
import Speech
import os

/// Listens while you hold Option and Command: how loud you are (for the orbs) and what you say (Apple's speech
/// recognition, on this Mac when it can). The microphone is only on while you hold the keys. Each time, the log
/// gets what arrived: the microphone format, how many chunks of sound, the loudest one, and any speech problem.
final class Listener {
    private let station = MicStation() // the engine lives there, off the main thread
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var text = ""
    private var active = false
    private var finish: ((String) -> Void)?
    private let meter = Meter() // what actually reached the app, for the log

    /// The notch's listener keeps a microphone set up ahead, so it starts sooner (Ben, 26 Nov; VoiceOS resumes a stream
    /// it keeps). Setting up takes no sound in: recording runs only between `start` and `stop`.
    var keepsReady = false

    /// Whether macOS already said yes to both, so starting asks nothing.
    static var alreadyAllowed: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    /// Sets the next microphone up ahead. Setting up takes no sound in.
    func prepare() {
        if keepsReady, !isTestRun || CommandLine.arguments.contains("-micTest"), Self.alreadyAllowed { station.setUp() }
    }

    #if DEBUG
    var chunks: Int { meter.summary().chunks }
    #endif

    /// An earlier recording still waiting for its last words hands them over now.
    func flush() { done() }

    /// Stops at once and throws away what was heard: it was a tap or another shortcut, not talking.
    func discard() {
        active = false
        finish = nil
        cancel()
    }

    /// Starts listening. `level` gets 0 (silence) to 1 (loud talking). Returns why it could not start, or nil.
    func start(level: @escaping @MainActor (Double) -> Void) async -> String? {
        done() // an earlier recording still waiting for its last words hands them over now, before this one begins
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
        // Setting voice mode up takes over a second, so it is done ahead when it can be, and never on the main thread.
        let tap = Self.tap(request, meter: meter, level: level)
        meter.reset()
        let began = ContinuousClock.now
        var result = await station.start(tap: tap)
        notchLog.notice("microphone ready after \(String(describing: ContinuousClock.now - began), privacy: .public), set up ahead: \(result.setUpAhead, privacy: .public)")
        // A microphone can start and stay silent (seen 26 Nov): no sound after a moment, so once more with a new one.
        if result.problem == nil {
            try? await Task.sleep(for: .milliseconds(600))
            if active, self.request === request, meter.summary().chunks < 2 {
                notchLog.error("microphone stayed silent: starting a new one")
                result = await station.start(tap: tap, fresh: true)
            }
        }
        guard self.request === request else { return nil } // already stopped, or another recording has begun
        if let voiceMode = result.voiceModeProblem { notchLog.error("voice mode: \(voiceMode, privacy: .public)") }
        notchLog.notice("microphone: \(result.sampleRate, privacy: .public) Hz, \(result.channels, privacy: .public) channels, on device: \(request.requiresOnDeviceRecognition, privacy: .public)")
        if let problem = result.problem {
            notchLog.error("microphone start: \(problem, privacy: .public)")
            cancel()
            return "The microphone couldn't start."
        }
        return nil
    }

    /// Stops listening and hands over what was said, waiting a moment at most for the last words, and whether the
    /// microphone heard anything at all.
    func stop(_ completion: @escaping (_ said: String, _ heardSound: Bool) -> Void) {
        active = false
        let heard = meter.summary()
        notchLog.notice("microphone sent \(heard.chunks, privacy: .public) chunks, loudest \(heard.loudest, privacy: .public) dB")
        let heardSound = heard.chunks > 0 && heard.loudest > -45 // quieter than this is a silent room
        station.stop(keep: keepsReady) // queued: it runs after a start that is still under way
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
        prepare() // the next one, ahead
    }

    private func cancel() {
        active = false
        station.stop(keep: keepsReady)
        task?.cancel()
        task = nil
        request = nil
        prepare()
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

/// Everything an audio engine does happens here, one thing after another on one background queue, for every listener:
/// two at once froze the app, and doing it on the main thread made the notch stutter (26 Nov).
nonisolated final class MicStation: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "bloub.microphone", qos: .userInitiated)
    private var waiting: Mic? // set up and not recording: the same one is resumed next time (only touched on the queue)
    private var running: Mic?

    func setUp() {
        Self.queue.async { [self] in
            guard waiting == nil, running == nil else { return }
            let mic = Mic()
            mic.setUp()
            waiting = mic
        }
    }

    /// Starts recording into `tap`, resuming the one that waits unless `fresh`. One that can't start is replaced once.
    func start(tap: @escaping AVAudioNodeTapBlock, fresh: Bool = false) async -> Mic.Started {
        nonisolated(unsafe) let tap = tap
        return await withCheckedContinuation { done in
            Self.queue.async { [self] in
                release(keep: !fresh)
                let ahead = fresh ? nil : waiting
                waiting = nil
                var mic = ahead ?? Mic()
                mic.tap = tap
                var result = mic.start()
                if result.problem != nil, ahead != nil {
                    mic.engine.stop()
                    mic = Mic()
                    mic.tap = tap
                    result = mic.start()
                }
                result.setUpAhead = ahead != nil
                running = mic
                if result.problem != nil { release(keep: false) }
                done.resume(returning: result)
            }
        }
    }

    /// Stops recording: the microphone is let go. `keep` holds on to the set-up engine, so the next start is quick
    /// (setting a new one up takes over a second: presses in that time recorded nothing, 26 Nov).
    func stop(keep: Bool) {
        Self.queue.async { [self] in release(keep: keep) }
    }

    private func release(keep: Bool) { // on the queue only
        guard let mic = running else { return }
        mic.engine.inputNode.removeTap(onBus: 0)
        mic.engine.stop()
        if keep, waiting == nil { waiting = mic }
        running = nil
    }
}

/// One microphone engine, used for one recording.
nonisolated final class Mic: @unchecked Sendable {
    let engine = AVAudioEngine()
    var tap: AVAudioNodeTapBlock?
    private var setUpProblem: String?
    private var isSetUp = false

    /// The slow part, without recording: switching Apple's voice mode on.
    func setUp() {
        guard !isSetUp else { return }
        isSetUp = true
        do {
            try engine.inputNode.setVoiceProcessingEnabled(true)
            // keep music and calls at their normal volume while you talk
            engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        } catch {
            setUpProblem = error.localizedDescription
        }
    }

    struct Started: Sendable {
        var setUpAhead = false
        var problem: String?
        var voiceModeProblem: String?
        var sampleRate = 0.0
        var channels: AVAudioChannelCount = 0
    }

    /// The system's microphone. (Forcing the Mac's own microphone, as the earlier notch app did, broke the input on
    /// macOS 27.) Apple's voice mode, as in FaceTime: the MacBook microphone delivers several quiet raw channels
    /// (loudest -51 dB while talking); voice mode merges them, raises the voice and lowers the noise.
    func start() -> Started {
        setUp()
        var result = Started()
        result.voiceModeProblem = setUpProblem
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        result.sampleRate = format.sampleRate
        result.channels = format.channelCount
        // shortcut: installTap is deprecated in macOS 27 but still works; move on when it stops building.
        input.installTap(onBus: 0, bufferSize: 1024, format: nil, block: tap!)
        engine.prepare()
        do { try engine.start() } catch { result.problem = error.localizedDescription }
        return result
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
