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
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            feeder.feed(buffer)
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
