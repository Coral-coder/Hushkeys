import ActivityKit
import AVFoundation
import SwiftUI

/// Keeps the microphone open in the background so the keyboard can dictate without switching apps.
/// While the session is alive the app writes a heartbeat to the App Group; the keyboard then just
/// sends start/stop signals. After `idleTimeout` with no dictation the session ends and the mic closes.
@MainActor
final class DictationSession: ObservableObject {
    /// One session for the whole app: the SwiftUI screens and the Start/Stop intents share it.
    static let shared = DictationSession()

    @Published private(set) var alive = false
    @Published private(set) var phase: Bridge.Phase = .idle
    @Published private(set) var modelReady = false
    @Published private(set) var lastText = ""
    @Published var errorText: String?

    /// Safety net: with nothing said for this long, the session ends and the mic closes (default 5 minutes).
    /// Normally it ends sooner, when the keyboard closes.
    var idleTimeout: TimeInterval { TimeInterval(Prefs.sessionMinutes) * 60 }

    private let engine = AVAudioEngine()
    private let capture = SampleCapture()
    private let transcriber = Transcriber()
    /// Streaming Parakeet types your words as you speak; the full Parakeet model's transcript replaces
    /// them when you finish. Apple's live transcriber stands in only until the streaming model is ready,
    /// or for a language it doesn't cover.
    private let parakeetLive = ParakeetStream()
    private var parakeetLiveReady = false
    private var parakeetLiveLoading = false
    private var usingParakeetLive = false
    private var streamFeed: AsyncStream<[Float]>.Continuation?
    private var streamTask: Task<Void, Never>?
    private let live = LiveTranscriber()
    private let liveSlot = FeederSlot()
    private var liveStart: Task<Void, Never>?
    private var inputFormat: AVAudioFormat?
    private let listener = SignalListener()
    private var heartbeatTimer: Timer?
    private var lastActivity = Date()
    private var activity: Activity<ListeningAttributes>?
    private var activityEndsAt: Date?
    /// The mic itself is open. With the hidden Picture in Picture window up, the session stays alive with
    /// the mic closed (no orange dot) and opens it again for the next take, without the app coming forward.
    private var micOpen = false
    private let keeper = PiPKeeper.shared

    init() {
        // A Live Activity left over from a run that ended without turning the mic off would claim the
        // mic is still ready. Clear it, but only the ones that exist now, not one this launch starts.
        let stale = Activity<ListeningAttributes>.activities
        if !stale.isEmpty {
            Task { for old in stale { await old.end(nil, dismissalPolicy: .immediate) } }
        }
        listener.on(.keyboardHidden) { [weak self] in self?.keyboardHidden() }
        listener.on(.keyboardShown) { [weak self] in self?.keyboardShown() }
        listener.on(.start) { [weak self] in self?.keyboardShown(); self?.beginTake() }
        listener.on(.stop) { [weak self] in Task { await self?.finishTake() } }
        listener.on(.cancel) { [weak self] in self?.cancelTake() }
        keeper.onStop = { [weak self] in self?.keeperStopped() }
        // A call, Siri or headphones coming and going stops the engine. Mark the mic closed so the next take
        // opens it again, instead of listening to nothing.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                               queue: .main) { [weak self] _ in
            Task { @MainActor in self?.engineStopped() }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            Task { @MainActor in self?.engineStopped() }
        }
    }

    private func engineStopped() {
        guard micOpen, !engine.isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        micOpen = false
        if phase == .listening { cancelTake() }
    }

    func prepareModel() async {
        do { try await transcriber.prepare(); modelReady = true }
        catch { errorText = "Couldn't load the speech model: \(error.localizedDescription)"; return }
        // Only your pick runs: no second model for live words.
        if Prefs.onlyMyVoice { try? await VoiceFilter.shared.prepare() }
    }

    /// The streaming model is English only, so other languages keep Apple's live words.
    private func prepareLiveModel() async {
        guard !parakeetLiveReady, !parakeetLiveLoading,
              Locale.current.language.languageCode?.identifier == "en" else { return }
        parakeetLiveLoading = true
        defer { parakeetLiveLoading = false }
        do {
            // Keeps the order the model produced them in, on the way to the keyboard.
            try await parakeetLive.prepare { text in DispatchQueue.main.async { Bridge.publishPartial(text) } }
            parakeetLiveReady = true
        } catch {
            // Not fatal: Apple's live words stand in, and Parakeet still writes the final text.
        }
    }

    /// The keyboard opened us because no session was alive: open the mic and start listening at once,
    /// put up the hidden window that keeps Hushkeys ready, and send you back to the app you were in.
    /// `host` is that app's bundle ID when the keyboard could tell.
    func startFromKeyboard(host: String?) async {
        let openedAt = Date()
        await startSession()
        beginTake()
        guard alive else { return }
        if Prefs.stayReady { keeper.start() }
        if Prefs.jumpBack { returnToHost(host, since: openedAt) }
    }

    private func returnToHost(_ host: String?, since: Date) {
        let go: (String?) -> Void = { [weak self] bundle in
            guard let bundle else { return }
            Task { @MainActor in
                // Let the hidden window come up first (at most 1.5 s), so Hushkeys keeps running once we leave.
                for _ in 0..<15 where Prefs.stayReady && self?.keeper.isActive == false {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                HostReturn.open(bundleID: bundle)
            }
        }
        if let host, !host.isEmpty {
            go(host)
        } else {
            // iOS 26.4 and later: the keyboard can't tell, but UIKit here sees it shortly after the hop.
            HostAppObserver.shared.waitForHost(since: since.addingTimeInterval(-5), timeout: 2, done: go)
        }
    }

    /// Started from the Control Center button, the Action Button, Siri or Shortcuts, with the app in the
    /// background. iOS wants the Live Activity up when recording starts, so it goes first.
    func startFromIntent() async throws {
        if alive { lastActivity = Date(); updateActivity(); return }
        startActivity()
        await startSession()
        guard alive else {
            endActivity()
            throw StartFailure(message: errorText ?? "Couldn't turn on the Hushkeys microphone.")
        }
        if !modelReady { Task { await prepareModel() } }
    }

    struct MicUnavailable: LocalizedError {
        var errorDescription: String? { "iOS isn't letting Hushkeys use the microphone right now." }
    }

    struct StartFailure: Error, CustomLocalizedStringResourceConvertible {
        let message: String
        var localizedStringResource: LocalizedStringResource { "\(message)" }
    }

    func startSession() async {
        guard !alive else { openMic(); return }
        guard await AVAudioApplication.requestRecordPermission() else {
            errorText = "Microphone access is off. Turn it on in Settings > Hushkeys."
            return
        }
        guard openMic() else { return }
        alive = true
        errorText = nil
        lastActivity = Date()
        startActivity()
        if Prefs.stayReady { keeper.arm() }
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }

    /// Gets Hushkeys ready while it's on screen, with the mic still off: the audio session goes active and
    /// the hidden window is armed, so it comes up by itself the moment you leave the app. From then on the
    /// keyboard's mic starts a take in place, without ever bringing this app forward. Opening Hushkeys once
    /// (after a restart or a force quit) is all it takes.
    func getReady() async {
        guard Prefs.stayReady, PiPKeeper.isSupported else { return }
        if alive { keeper.arm(); return }
        guard await AVAudioApplication.requestRecordPermission() else { return }
        if alive { keeper.arm(); return }
        do {
            try Self.configureAudio()
        } catch {
            return
        }
        alive = true
        lastActivity = Date()
        keeper.arm()
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }

    /// Sets up audio so your music keeps playing exactly as it was: Hushkeys mixes in (no pausing, no ducking),
    /// headphones stay in high-quality music mode, and the iPhone's own mic records unless you turned on the
    /// Bluetooth mic in the app.
    static func configureAudio() throws {
        let audio = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.mixWithOthers, .allowBluetoothA2DP, .defaultToSpeaker]
        if Prefs.bluetoothMic { options.insert(.allowBluetooth) }
        try audio.setCategory(.playAndRecord, mode: .default, options: options)
        try audio.setActive(true)
        useBuiltInMic()
    }

    /// Picks the iPhone's own mic, unless you chose a Bluetooth mic and one is connected.
    static func useBuiltInMic() {
        let audio = AVAudioSession.sharedInstance()
        guard !Prefs.bluetoothMic else { try? audio.setPreferredInput(nil); return }
        if let builtIn = audio.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try? audio.setPreferredInput(builtIn)
        }
    }

    /// Opens the mic. From the background this only works while the hidden window is up.
    @discardableResult
    private func openMic() -> Bool {
        guard !micOpen else { return true }
        do {
            try Self.configureAudio()

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            // iOS reports a 0 Hz, 0-channel mic when it won't let us record right now. Tapping that format
            // throws an Objective-C exception that Swift can't catch, which crashes the app.
            guard format.sampleRate > 0, format.channelCount > 0 else { throw MicUnavailable() }
            capture.configure(inputFormat: format)
            input.removeTap(onBus: 0)
            inputFormat = format
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { [capture, liveSlot] buffer, _ in
                capture.append(buffer)
                liveSlot.feed(buffer)
            }
            engine.prepare()
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            errorText = "Couldn't open the microphone: \(error.localizedDescription)"
            return false
        }
        micOpen = true
        return true
    }

    /// Closes the mic but keeps the session: the audio session stays active, which the hidden window
    /// needs, and without input running iOS shows no orange dot.
    private func closeMic() {
        guard micOpen else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        micOpen = false
    }

    /// iOS took the hidden window away. Without it Hushkeys can't open the mic from the background,
    /// so a session with the mic closed is over.
    private func keeperStopped() {
        if alive && !micOpen && phase == .idle { endSession() }
    }

    func endSession() {
        pendingEnd?.cancel()
        pendingEnd = nil
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        closeMic()
        keeper.disarm()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        capture.stop()
        alive = false
        Bridge.heartbeat = nil
        setPhase(.idle)
        endActivity()
    }

    // MARK: Keyboard closing

    /// How long after the keyboard closes the mic stays on, so moving between text fields
    /// (which closes and reopens the keyboard) doesn't turn it off.
    static let keyboardGrace: TimeInterval = 10
    private var pendingEnd: Task<Void, Never>?

    /// The keyboard closed: turn the mic off shortly, unless it comes back. Ignored while this app is on
    /// screen, because opening the app is itself what closed the keyboard.
    private func keyboardHidden() {
        guard alive, UIApplication.shared.applicationState != .active else { return }
        pendingEnd?.cancel()
        pendingEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.keyboardGrace))
            guard !Task.isCancelled, let self, self.alive else { return }
            if self.phase == .listening { self.cancelTake() }
            // Let a take that's being transcribed finish first, so its words still arrive.
            var waited = 0
            while self.phase == .transcribing, waited < 120, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                waited += 1
            }
            guard !Task.isCancelled else { return }
            // With the hidden window up, only the mic goes off; the next take opens it again in place.
            if self.keeper.isActive { self.closeMic() } else { self.endSession() }
        }
    }

    private func keyboardShown() {
        pendingEnd?.cancel()
        pendingEnd = nil
    }

    // MARK: Live Activity

    /// The mic now turns off when the keyboard closes, so the Live Activity shows no countdown.
    private var endsAt: Date? { nil }

    /// Shellz turned the Live Activity off (Dec 7): Hushkeys never puts one up. Without it, iOS may stop a
    /// recording started from Control Center or the Action Button; the keyboard's own mic doesn't need it.
    /// The rest stays so any card left from an earlier build is cleared.
    private static let showsLiveActivity = false

    private func startActivity() {
        guard Self.showsLiveActivity, activity == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = ListeningAttributes.ContentState(endsAt: endsAt)
        activity = try? Activity.request(attributes: ListeningAttributes(),
                                         content: .init(state: state, staleDate: nil))
        activityEndsAt = state.endsAt
    }

    /// Moves the "turns off in" time when dictation pushes the timeout back.
    private func updateActivity() {
        guard let activity else { return }
        guard let target = endsAt else { return }
        if let shown = activityEndsAt, abs(shown.timeIntervalSince(target)) < 5 { return }
        activityEndsAt = target
        let state = ListeningAttributes.ContentState(endsAt: target)
        Task { await activity.update(.init(state: state, staleDate: nil)) }
    }

    private func endActivity() {
        activityEndsAt = nil
        let ending = activity
        activity = nil
        // Also catches a Live Activity left over from an earlier launch of the app.
        let all = Activity<ListeningAttributes>.activities
        Task {
            await ending?.end(nil, dismissalPolicy: .immediate)
            for leftover in all { await leftover.end(nil, dismissalPolicy: .immediate) }
        }
    }

    // MARK: Takes

    private func beginTake() {
        guard alive else { return }
        guard openMic() else {
            // iOS wouldn't open the mic from the background: ask the keyboard to hop through the app.
            Bridge.hopNeededAt = Date()
            setPhase(.idle)
            return
        }
        lastActivity = Date()
        // Live first, so the streaming model hears the take from its first buffer.
        startLive()
        capture.start()
        setPhase(.listening)
    }

    private func cancelTake() {
        _ = capture.stop()
        Task { await stopLive(cancel: true) }
        setPhase(.idle)
    }

    private func startLive() {
        Bridge.publishPartial("")
        // One model, your pick: no live model runs beside it. With "Only my voice" off, the take is written a
        // sentence at a time, after each pause, by that same model.
        sentenceCut = 0
        sentenceText = ""
        sentenceStop = false
        guard !Prefs.onlyMyVoice else { return }
        sentenceTask = Task { [weak self] in await self?.writeSentences() }
    }

    /// Text of the take written so far, sentence by sentence, and where in the audio it ends.
    private var sentenceText = ""
    private var sentenceCut = 0
    private var sentenceStop = false
    private var sentenceTask: Task<Void, Never>?
    private var sentenceProblem: String?

    /// While a take runs: when you pause after speaking, the words since the last pause are written by your
    /// model and sent to the keyboard, which types them once (nothing is rewritten later).
    private func writeSentences() async {
        let rate = 16_000
        let frame = rate / 10                       // 100 ms
        while !sentenceStop, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            guard !sentenceStop, phase == .listening else { continue }
            let audio = capture.snapshot(from: sentenceCut)
            guard audio.count >= rate else { continue }   // at least a second since the last cut
            guard let end = Self.pauseEnd(audio, frame: frame, quietFrames: 7) else { continue }
            let piece = Array(audio[..<end])
            do {
                let text = try await transcriber.transcribe(piece)
                if sentenceStop { return }
                sentenceCut += end
                if !text.isEmpty {
                    sentenceText = Self.join(sentenceText, text)
                    Bridge.publishPartial(sentenceText)
                }
            } catch {
                sentenceProblem = error.localizedDescription
                return
            }
        }
    }

    /// Where a pause after speech starts settling: the end of the speech plus a short tail, or nil when
    /// there's no speech yet or you're still talking. Quiet is judged against this stretch's own levels.
    nonisolated static func pauseEnd(_ audio: [Float], frame: Int, quietFrames: Int) -> Int? {
        let count = audio.count / frame
        guard count > quietFrames + 2 else { return nil }
        var levels = [Float](repeating: 0, count: count)
        audio.withUnsafeBufferPointer { p in
            for f in 0..<count {
                var sum: Float = 0
                for i in (f * frame)..<((f + 1) * frame) { sum += p[i] * p[i] }
                levels[f] = (sum / Float(frame)).squareRoot()
            }
        }
        let floor = max(levels.min() ?? 0, 0.0005)
        let loud = max(floor * 4, 0.004)
        let quiet = max(floor * 2.5, 0.003)
        guard levels.dropLast(quietFrames).contains(where: { $0 > loud }) else { return nil }
        guard levels.suffix(quietFrames).allSatisfy({ $0 < quiet }) else { return nil }
        // Cut in the middle of the pause, so the next stretch starts in quiet too.
        return (count - quietFrames / 2) * frame
    }

    nonisolated static func join(_ text: String, _ next: String) -> String {
        let next = next.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return next }
        guard !next.isEmpty else { return text }
        return text + " " + next
    }

    /// Returns the live transcript of the take, a fallback if the full Parakeet model gives nothing.
    @discardableResult
    private func stopLive(cancel: Bool) async -> String {
        sentenceStop = true
        if cancel { sentenceTask?.cancel() }
        await sentenceTask?.value
        sentenceTask = nil
        return ""
    }

    private func finishTake() async {
        guard phase == .listening else { return }
        let samples = capture.stop()
        lastActivity = Date()
        setPhase(.transcribing)
        let liveText = await stopLive(cancel: false)

        // With "Only my voice" on, other people's speech is cut out before Parakeet writes the text.
        var heard = samples
        var filtered = false
        var nobody = false
        if Prefs.onlyMyVoice {
            let match = VoiceMatch(rawValue: Prefs.voiceMatchRaw) ?? .normal
            switch await VoiceFilter.shared.filter(samples, match: match) {
            case .all: break
            case .mine(let mine): heard = mine; filtered = true
            case .nobody: nobody = true
            }
        }

        _ = liveText
        var text = ""
        var problem = sentenceProblem
        sentenceProblem = nil
        if !nobody, problem == nil {
            // Sentence by sentence: only the stretch after the last pause is left to write.
            let rest = filtered ? heard : Array(heard.dropFirst(min(sentenceCut, heard.count)))
            let earlier = filtered ? "" : sentenceText
            do {
                let tail = rest.count >= 16_000 / 4 ? try await transcriber.transcribe(rest) : ""
                text = Self.join(earlier, tail)
            } catch {
                problem = error.localizedDescription
                text = earlier
            }
        } else if !nobody {
            text = sentenceText
        }
        if let problem {
            errorText = problem
            Bridge.publishProblem(problem)
        }
        lastText = text
        if !text.isEmpty {
            Bridge.publish(text)
        } else if nobody {
            Bridge.publish("")
        }
        setPhase(.idle)
    }

    // MARK: Learning your voice

    /// Starts recording a clip of you for your voiceprint. Returns false if the mic couldn't open or
    /// a dictation is in progress.
    func startVoiceClip() async -> Bool {
        guard phase == .idle else { return false }
        await startSession()
        guard alive else { return false }
        lastActivity = Date()
        capture.start()
        return true
    }

    /// Ends the clip and returns it as 16 kHz mono samples.
    func stopVoiceClip() -> [Float] {
        lastActivity = Date()
        return capture.stop()
    }

    private func setPhase(_ new: Bridge.Phase) {
        phase = new
        Bridge.phase = new
        Bridge.post(.state)
    }

    private func tick() {
        Bridge.heartbeat = Date()
        updateActivity()
        guard phase == .idle, Date().timeIntervalSince(lastActivity) > idleTimeout else { return }
        // On screen, a ready session stays: leaving the app is what puts up the hidden window.
        if UIApplication.shared.applicationState == .active { closeMic(); return }
        // Quiet for a while: the mic goes off. The session itself stays while the hidden window keeps
        // Hushkeys ready, which costs no mic and little battery.
        if keeper.isActive { closeMic() } else { endSession() }
    }
}

/// Collects mic audio as 16 kHz mono Float32 while a take is running. Called from the audio thread.
final class SampleCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var recording = false
    private var converter: AVAudioConverter?
    private var chunkHandler: (@Sendable ([Float]) -> Void)?

    /// Gets each converted chunk while a take is recording, for the streaming model.
    var onChunk: (@Sendable ([Float]) -> Void)? {
        get { lock.withLock { chunkHandler } }
        set { lock.withLock { chunkHandler = newValue } }
    }
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
                                       channels: 1, interleaved: false)!

    func configure(inputFormat: AVAudioFormat) {
        lock.withLock { converter = AVAudioConverter(from: inputFormat, to: target) }
    }

    func start() { lock.withLock { samples.removeAll(keepingCapacity: true); recording = true } }

    /// The take's audio from `start` on, so far.
    func snapshot(from start: Int) -> [Float] {
        lock.withLock { start < samples.count ? Array(samples[start...]) : [] }
    }

    @discardableResult
    func stop() -> [Float] {
        lock.withLock { recording = false; defer { samples = [] }; return samples }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard lock.withLock({ recording }), let converter = lock.withLock({ converter }) else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = out.floatChannelData?[0] else { return }
        let chunk = Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
        let handler: (@Sendable ([Float]) -> Void)? = lock.withLock {
            guard recording else { return nil }
            samples.append(contentsOf: chunk)
            return chunkHandler
        }
        handler?(chunk)
    }
}
