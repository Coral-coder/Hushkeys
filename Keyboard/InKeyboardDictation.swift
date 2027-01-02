import AVFoundation
import UIKit

/// Records and transcribes inside the keyboard itself. The mic is recorded through a hidden web view
/// (`WebMicCapture`), because iOS gives keyboard extensions no microphone of their own.
///
/// Words come from two of Apple's on-device speech models blended with how you type (BlendedRecognizer), or
/// from Apple's SFSpeechRecognizer alone when the newer model isn't installed (KeyboardRecognizer). The containing app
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
    private let blended = BlendedRecognizer()
    /// True when this take listens with the two blended models, false for the older recognizer alone.
    private var usingBlend = false
    /// Bumped at each start and cancel, so a start that was called off while it awaited the speech models or
    /// the web view never goes on to open the mic, and leaves the cleanup to `cancel`.
    private var startID = 0
    /// Listen with the newer speech model alone instead of two, when the keyboard is short of memory.
    var singleModel = false

    /// Why a take is listening in the iPhone's language when the keyboard is on another one.
    enum LanguageFallback {
        /// Apple has dictation for the keyboard's language, but its files aren't on this iPhone yet.
        case needsDownload
        /// Apple has no on-device dictation for the keyboard's language.
        case noModel
    }
    /// Set by `start` when the keyboard's language has no dictation on this iPhone, so the iPhone's own
    /// language is listening in its place; nil when the take listens in the language it was asked for.
    private(set) var languageFallback: LanguageFallback?
    private struct LanguageMissing: Error { let fallback: LanguageFallback }
    /// How likely a lowercase word is after the one before (from the keyboard's corrector), for the blend.
    var score: ((String, String?) -> Float)? {
        get { blended.score }
        set { blended.score = newValue }
    }

    /// The containing app's mic permission, as the app last saw it. The keyboard never asks iOS itself:
    /// iOS raises "Feature not available in extensions of type com.apple.keyboard-service" for some audio
    /// calls made inside a keyboard, which closed it in builds 14 to 17. Not checked yet still tries.
    static var micGranted: Bool { Prefs.appSawMicAllowed != false }

    /// `language`: the keyboard's language when it isn't the iPhone's own (see KeyboardModel.dictationLanguage),
    /// so dictation listens in that one. When this iPhone has no dictation for it, the iPhone's own language
    /// stands in and `languageFallback` says why.
    func start(language: String? = nil) async throws {
        startID += 1
        let id = startID
        MicTrace.step("checking permissions")
        guard Self.micGranted else { throw Failure.noMicPermission }
        guard let host else { throw Failure.noHostView }
        usingBlend = false
        languageFallback = nil
        if Prefs.blendStarting {
            // The last blended take never heard a word: the keyboard closed while it started. Step aside.
            Prefs.blendStarting = false
            Prefs.blendStoodDown = true
            KeyboardHealth.appendNow("Blended dictation turned itself off: the keyboard closed while it was starting")
        }
        if let language {
            do {
                try await startEngines(language: language, id: id)
            } catch let missing as LanguageMissing {
                // Called off meanwhile: cancel() already cleaned up, and nothing else may start.
                guard id == startID else { throw CancellationError() }
                MicTrace.step("no dictation for \(language) on this iPhone (\(missing.fallback)), listening in the iPhone's language")
                try await startEngines(language: nil, id: id)
                languageFallback = missing.fallback
            }
        } else {
            try await startEngines(language: nil, id: id)
        }
        MicTrace.step("speech recognition ready")
        let meter = LevelMeter { [weak self] value in
            Task { @MainActor in self?.onLevel?(value) }
        }
        let blend = usingBlend
        capture.onSamples = { [weak self] buffer in
            if blend { self?.blended.append(buffer) } else { self?.words.append(buffer) }
            meter.process(buffer)
        }
        do {
            MicTrace.step("opening the web view mic")
            try await capture.start(in: host)
        } catch {
            // Called off while the mic opened: cancel() already cleaned up, maybe before a newer start began.
            guard id == startID else { throw error }
            capture.onSamples = nil
            await stopEngines()
            throw error
        }
    }

    /// Starts the blended models, or Apple's older recognizer when they can't start. With a `language`,
    /// throws LanguageMissing when neither has that language on this iPhone.
    private func startEngines(language: String?, id: Int) async throws {
        usingBlend = false
        var blendSaid: BlendedRecognizer.Failure?
        if Prefs.blendSpeechModels, !Prefs.blendStoodDown {
            MicTrace.step(singleModel ? "starting the newer speech model alone (memory is tight)" : "starting the blended speech models")
            Prefs.blendStarting = true
            blended.onText = { [weak self] text in self?.onLiveText?(text) }
            blended.onFirstWords = { Prefs.blendStarting = false }
            do {
                try await blended.start(single: singleModel, language: language)
                usingBlend = true
            } catch {
                // Called off while the models started: cancel() already cleaned up, and nothing else may start.
                guard id == startID else { throw CancellationError() }
                Prefs.blendStarting = false
                blendSaid = error as? BlendedRecognizer.Failure
                MicTrace.step("blended speech unavailable (\(error)), using Apple's dictation model")
            }
        }
        guard !usingBlend else { return }
        MicTrace.step("starting speech recognition")
        words.onText = { [weak self] text in self?.onLiveText?(text) }
        do {
            try words.start(language: language)
        } catch let failure as KeyboardRecognizer.Failure
                    where language != nil && (failure == .noLanguage || failure == .notOnDevice) {
            // Apple has a model for the language that isn't on this iPhone, or has none for it at all.
            let downloadable = blendSaid == .notInstalled || failure == .notOnDevice
            throw LanguageMissing(fallback: downloadable ? .needsDownload : .noModel)
        }
    }

    private func stopEngines() async {
        // The blend too even when this take didn't get to use it: a take called off while the models were
        // still starting has usingBlend false, and its start must see that it was cancelled.
        words.cancel()
        // Before the wait, so it can't clear the marker of a take that starts meanwhile.
        Prefs.blendStarting = false
        await blended.cancel()
    }

    /// Stops listening (the mic goes off at once) and returns everything said.
    func stop() async -> String {
        // The page hands audio over a tenth of a second at a time, and closing the mic throws away the piece
        // still being filled and any on its way: listen a moment longer so the end of the last word gets in.
        let id = startID
        try? await Task.sleep(for: .milliseconds(300))
        // Called off meanwhile (a second tap, a sent message, the keyboard closing): cancel() already ended it.
        guard id == startID else { return "" }
        capture.stop(keepWarm: true)
        capture.onSamples = nil
        guard usingBlend else { return await words.finish() }
        // Before the wait, so it can't clear the marker of a take that starts meanwhile.
        Prefs.blendStarting = false
        return await blended.finish()
    }

    func cancel() async {
        startID += 1
        capture.teardown()
        capture.onSamples = nil
        await stopEngines()
    }

    /// Drops any warm idle web view when the keyboard disappears so no extra WebContent memory lingers.
    func teardown() {
        capture.teardown()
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
