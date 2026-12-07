import AVFoundation
import UIKit

/// Records and transcribes inside the keyboard itself. The mic is recorded through a hidden web view
/// (`WebMicCapture`), because iOS gives keyboard extensions no microphone of their own.
///
/// Words come from Apple's SFSpeechRecognizer, on-device only (see KeyboardRecognizer). The containing app
/// asks for the microphone and speech recognition first, because a keyboard can't show those prompts.
/// Each step is written to MicTrace, so if iOS kills the keyboard the app can show where it stopped.
@MainActor
final class InKeyboardDictation {
    enum Failure: Error { case noMicPermission, noHostView }

    /// Everything said so far, updated while you speak.
    var onLiveText: ((String) -> Void)?
    /// How loud the mic is, 0...1, about 10 times a second.
    var onLevel: ((Float) -> Void)?
    /// The keyboard's own view. The hidden web view that records sits inside it.
    weak var host: UIView?

    private let capture = WebMicCapture()
    private let words = KeyboardRecognizer()

    /// The containing app's mic permission, as the app last saw it. The keyboard never asks iOS itself:
    /// iOS raises "Feature not available in extensions of type com.apple.keyboard-service" for some audio
    /// calls made inside a keyboard, which closed it in builds 14 to 17. Not checked yet still tries.
    static var micGranted: Bool { Prefs.appSawMicAllowed != false }

    func start() async throws {
        MicTrace.step("checking permissions")
        guard Self.micGranted else { throw Failure.noMicPermission }
        guard let host else { throw Failure.noHostView }
        MicTrace.step("starting speech recognition")
        words.onText = { [weak self] text in self?.onLiveText?(text) }
        try words.start()
        MicTrace.step("speech recognition ready")
        let meter = LevelMeter { [weak self] value in
            Task { @MainActor in self?.onLevel?(value) }
        }
        capture.onSamples = { [weak self] buffer in
            self?.words.append(buffer)
            meter.process(buffer)
        }
        do {
            MicTrace.step("opening the web view mic")
            try await capture.start(in: host)
        } catch {
            capture.onSamples = nil
            words.cancel()
            throw error
        }
    }

    /// Stops listening (the mic goes off at once) and returns everything said.
    func stop() async -> String {
        capture.stop()
        capture.onSamples = nil
        return await words.finish()
    }

    func cancel() async {
        capture.stop()
        capture.onSamples = nil
        words.cancel()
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
