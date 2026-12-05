import AVFoundation
import UIKit

/// Records and transcribes inside the keyboard itself. The mic is recorded through a hidden web view
/// (`WebMicCapture`), because iOS gives keyboard extensions no microphone of their own.
///
/// A keyboard extension only gets a few tens of MB of memory, so Parakeet can't run here (even the 110M
/// model peaks around 0.3 GB). Apple's SpeechTranscriber (iOS 26) runs outside the caller's memory space,
/// per WWDC25, so it fits. The containing app downloads its model and asks for the microphone first.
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
    private let live = LiveTranscriber()

    /// Asked of the containing app's permission, which WebKit uses here. Undetermined still tries, since
    /// the app asks first; denied falls back to the app.
    static var micGranted: Bool { AVAudioApplication.shared.recordPermission != .denied }

    func start() async throws {
        guard Self.micGranted else { throw Failure.noMicPermission }
        guard let host else { throw Failure.noHostView }
        live.onText = { [weak self] text in self?.onLiveText?(text) }
        let feeder = try await live.start(inputFormat: WebMicCapture.format)
        let meter = LevelMeter { [weak self] value in
            Task { @MainActor in self?.onLevel?(value) }
        }
        capture.onSamples = { buffer in
            feeder.feed(buffer)
            meter.process(buffer)
        }
        do {
            try await capture.start(in: host)
        } catch {
            capture.onSamples = nil
            await live.cancel()
            throw error
        }
    }

    /// Stops listening (the mic goes off at once) and returns everything said.
    func stop() async -> String {
        capture.stop()
        capture.onSamples = nil
        return await live.finish()
    }

    func cancel() async {
        capture.stop()
        capture.onSamples = nil
        await live.cancel()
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
