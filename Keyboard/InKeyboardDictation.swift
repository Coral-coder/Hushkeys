import AVFoundation

/// Records and transcribes inside the keyboard itself, the way Wispr Flow's keyboard does.
///
/// A keyboard extension only gets a few tens of MB of memory, so Parakeet can't run here (even the 110M
/// model peaks around 0.3 GB). Apple's SpeechTranscriber (iOS 26) runs outside the caller's memory space,
/// per WWDC25, so it fits. The containing app downloads its model and asks for the microphone first.
@MainActor
final class InKeyboardDictation {
    enum Failure: Error { case noMicPermission }

    /// Everything said so far, updated while you speak.
    var onLiveText: ((String) -> Void)?
    /// How loud the mic is, 0...1, about 15 times a second.
    var onLevel: ((Float) -> Void)?

    private let engine = AVAudioEngine()
    private let live = LiveTranscriber()

    static var micGranted: Bool { AVAudioApplication.shared.recordPermission == .granted }

    func start() async throws {
        guard Self.micGranted else { throw Failure.noMicPermission }
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playAndRecord, mode: .spokenAudio, options: [.mixWithOthers, .defaultToSpeaker])
        try audio.setActive(true, options: .notifyOthersOnDeactivation)

        live.onText = { [weak self] text in self?.onLiveText?(text) }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let feeder = try await live.start(inputFormat: format)
        let meter = LevelMeter { [weak self] value in
            Task { @MainActor in self?.onLevel?(value) }
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            feeder.feed(buffer)
            meter.process(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    /// Stops listening and returns everything said.
    func stop() async -> String {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        let text = await live.finish()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return text
    }

    func cancel() async {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        await live.cancel()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Turns mic buffers into a 0...1 loudness for the mic button. Called on the audio thread.
final class LevelMeter: @unchecked Sendable {
    private let report: @Sendable (Float) -> Void
    private let lock = NSLock()
    private var lastReport = Date.distantPast

    init(report: @escaping @Sendable (Float) -> Void) { self.report = report }

    func process(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let due: Bool = lock.withLock {
            guard Date().timeIntervalSince(lastReport) > 0.066 else { return false }
            lastReport = Date()
            return true
        }
        guard due else { return }
        var sum: Float = 0
        let count = Int(buffer.frameLength)
        for i in 0..<count { sum += channel[i] * channel[i] }
        let rms = (sum / Float(count)).squareRoot()
        // About -50 dB is silence, -10 dB is loud speech.
        let decibels = 20 * log10(max(rms, 0.000_01))
        report(min(1, max(0, (decibels + 50) / 40)))
    }
}
