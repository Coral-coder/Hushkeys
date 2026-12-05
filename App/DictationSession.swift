import AVFoundation
import SwiftUI

/// Keeps the microphone open in the background so the keyboard can dictate without switching apps.
/// While the session is alive the app writes a heartbeat to the App Group; the keyboard then just
/// sends start/stop signals. After `idleTimeout` with no dictation the session ends and the mic closes.
@MainActor
final class DictationSession: ObservableObject {
    @Published private(set) var alive = false
    @Published private(set) var phase: Bridge.Phase = .idle
    @Published private(set) var modelReady = false
    @Published private(set) var lastText = ""
    @Published var errorText: String?

    /// With nothing said for this long, the session ends and the mic closes. Set in the app (default 30 minutes).
    var idleTimeout: TimeInterval { TimeInterval(Prefs.sessionMinutes) * 60 }

    private let engine = AVAudioEngine()
    private let capture = SampleCapture()
    private let transcriber = Transcriber()
    /// Apple's live transcriber runs beside Parakeet so the keyboard can type your words as you speak;
    /// Parakeet's transcript replaces them when you finish.
    private let live = LiveTranscriber()
    private let liveSlot = FeederSlot()
    private var liveStart: Task<Void, Never>?
    private var inputFormat: AVAudioFormat?
    private let listener = SignalListener()
    private var heartbeatTimer: Timer?
    private var lastActivity = Date()

    init() {
        listener.on(.start) { [weak self] in self?.beginTake() }
        listener.on(.stop) { [weak self] in Task { await self?.finishTake() } }
        listener.on(.cancel) { [weak self] in self?.cancelTake() }
    }

    func prepareModel() async {
        do { try await transcriber.prepare(); modelReady = true }
        catch { errorText = "Couldn't load the speech model: \(error.localizedDescription)" }
    }

    /// The keyboard opened us because no session was alive: open the mic and start listening at once.
    func startFromKeyboard() async {
        await startSession()
        beginTake()
    }

    func startSession() async {
        guard !alive else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            errorText = "Microphone access is off. Turn it on in Settings > Hushkeys."
            return
        }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: .measurement,
                                  options: [.mixWithOthers, .allowBluetooth, .defaultToSpeaker])
            try audio.setActive(true)

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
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
            errorText = "Couldn't open the microphone: \(error.localizedDescription)"
            return
        }
        alive = true
        lastActivity = Date()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }

    func endSession() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        capture.stop()
        alive = false
        Bridge.heartbeat = nil
        setPhase(.idle)
    }

    // MARK: Takes

    private func beginTake() {
        guard alive else { return }
        lastActivity = Date()
        capture.start()
        startLive()
        setPhase(.listening)
    }

    private func cancelTake() {
        _ = capture.stop()
        Task { await stopLive(cancel: true) }
        setPhase(.idle)
    }

    private func startLive() {
        guard let format = inputFormat else { return }
        Bridge.publishPartial("")
        live.onText = { text in Bridge.publishPartial(text) }
        liveStart = Task { [live, liveSlot] in
            // No live words if Apple's speech model isn't installed; Parakeet still types it all at the end.
            if let feeder = try? await live.start(inputFormat: format) { liveSlot.set(feeder) }
        }
    }

    /// Returns Apple's transcript of the take, a fallback if Parakeet gives nothing.
    @discardableResult
    private func stopLive(cancel: Bool) async -> String {
        await liveStart?.value
        liveStart = nil
        liveSlot.set(nil)
        if cancel { await live.cancel(); return "" }
        return await live.finish()
    }

    private func finishTake() async {
        guard phase == .listening else { return }
        let samples = capture.stop()
        lastActivity = Date()
        setPhase(.transcribing)
        let liveText = await stopLive(cancel: false)
        var text = ""
        do {
            text = try await transcriber.transcribe(samples)
        } catch {
            errorText = "Transcription failed: \(error.localizedDescription)"
        }
        if text.isEmpty { text = liveText }
        lastText = text
        if !text.isEmpty { Bridge.publish(text) }
        setPhase(.idle)
    }

    private func setPhase(_ new: Bridge.Phase) {
        phase = new
        Bridge.phase = new
        Bridge.post(.state)
    }

    private func tick() {
        Bridge.heartbeat = Date()
        if phase == .idle, Date().timeIntervalSince(lastActivity) > idleTimeout { endSession() }
    }
}

/// Collects mic audio as 16 kHz mono Float32 while a take is running. Called from the audio thread.
final class SampleCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var recording = false
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
                                       channels: 1, interleaved: false)!

    func configure(inputFormat: AVAudioFormat) {
        lock.withLock { converter = AVAudioConverter(from: inputFormat, to: target) }
    }

    func start() { lock.withLock { samples.removeAll(keepingCapacity: true); recording = true } }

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
        lock.withLock { if recording { samples.append(contentsOf: chunk) } }
    }
}
