import AVFoundation
import Speech

/// Apple's SFSpeechRecognizer as the engine that writes the final text of a take, on-device only.
/// It gets the whole take at once, the same 16 kHz audio Parakeet would get.
enum AppleSpeechEngine {
    enum Failure: LocalizedError {
        case notAuthorized, unavailable, notOnDevice, noAudioFormat

        var errorDescription: String? {
            switch self {
            case .notAuthorized: return "Speech recognition is off for Hushkeys. Turn it on in Settings > Hushkeys."
            case .unavailable: return "Apple's speech recognizer isn't available right now."
            case .notOnDevice: return "Apple's on-device speech isn't available for this language on this iPhone."
            case .noAudioFormat: return "Couldn't prepare the audio for Apple's speech recognizer."
            }
        }
    }

    /// Apple's recognizer for the keyboard's language when this iPhone can run it, or for the iPhone's own
    /// language (as before) when the keyboard is on that one or its language isn't on this iPhone.
    static func recognizer() -> SFSpeechRecognizer? {
        let keyboard = Prefs.currentLanguage
        if !DictationLocales.isPhoneLanguage(keyboard),
           let recognizer = DictationLocales.onDeviceRecognizer(for: keyboard) {
            return recognizer
        }
        return SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    static var isAuthorized: Bool { SFSpeechRecognizer.authorizationStatus() == .authorized }

    /// True when this iPhone can run Apple's speech recognizer without a server for the current language.
    static var runsOnDevice: Bool {
        recognizer()?.supportsOnDeviceRecognition ?? false
    }

    /// `samples` are 16 kHz mono Float32. Returns "" when nothing was recognized.
    static func transcribe(_ samples: [Float]) async throws -> String {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw Failure.notAuthorized }
        guard let recognizer = recognizer() else { throw Failure.unavailable }
        guard recognizer.isAvailable else { throw Failure.unavailable }
        // Nothing leaves the phone: never Apple's server recognition.
        guard recognizer.supportsOnDeviceRecognition else { throw Failure.notOnDevice }
        guard !samples.isEmpty else { return "" }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1,
                                         interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { throw Failure.noAudioFormat }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.append(buffer)
        request.endAudio()

        let box = RecognitionBox()
        // A take this long should never need more than this; if iOS never says it's done, keep what was heard.
        let limit = max(10, Double(samples.count) / 16_000 * 1.5 + 5)
        let text = await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            box.set(cont)
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result {
                    box.update(result.bestTranscription.formattedString)
                    if result.isFinal { box.finish() }
                }
                // Errors include "no speech"; whatever was heard so far stands, and Parakeet's live words
                // fill in for an empty result.
                if error != nil { box.finish() }
            }
            box.task = task
            Task {
                try? await Task.sleep(for: .seconds(limit))
                box.finish()
            }
        }
        // Speech needs the recognizer and request alive until the task ends.
        withExtendedLifetime(recognizer) {}
        withExtendedLifetime(request) {}
        return text
    }
}

/// Hands the result back exactly once, from whichever of Speech's callback or the time limit comes first.
private final class RecognitionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Never>?
    private var latest = ""
    /// Keeps what was said before a pause when Apple's recognizer starts its transcript over.
    private var segments = SpeechSegments()
    private var storedTask: SFSpeechRecognitionTask?

    var task: SFSpeechRecognitionTask? {
        get { lock.withLock { storedTask } }
        set { lock.withLock { storedTask = newValue } }
    }

    func set(_ cont: CheckedContinuation<String, Never>) { lock.withLock { continuation = cont } }

    func update(_ text: String) { lock.withLock { latest = segments.take(text, now: nil) } }

    func finish() {
        let (cont, text, task): (CheckedContinuation<String, Never>?, String, SFSpeechRecognitionTask?) = lock.withLock {
            let cont = continuation
            continuation = nil
            let task = storedTask
            if cont != nil { storedTask = nil }
            return (cont, latest, task)
        }
        guard let cont else { return }
        if let task, task.state != .completed { task.cancel() }
        cont.resume(returning: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
