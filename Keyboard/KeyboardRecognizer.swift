import AVFoundation
import Speech

/// Apple's SFSpeechRecognizer, on-device only, fed the web view's mic samples.
///
/// This is the recognizer the published, device-tested keyboard dictation builds use (Stephan Cilliers'
/// reproduction and its forks). Apple's newer SpeechAnalyzer isn't known to work inside a keyboard extension.
/// Recognition runs in iOS's speech service, not in the keyboard's small memory budget.
@MainActor
final class KeyboardRecognizer {
    enum Failure: Error { case notAuthorized, unavailable, notOnDevice }

    /// Everything said so far in this take.
    var onText: ((String) -> Void)?

    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var latest = ""
    private var finished: CheckedContinuation<Void, Never>?

    static var authorized: Bool { SFSpeechRecognizer.authorizationStatus() == .authorized }

    func start() throws {
        // The keyboard can't show the permission prompt; the app asks for it.
        guard Self.authorized else { throw Failure.notAuthorized }
        let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let recognizer, recognizer.isAvailable else { throw Failure.unavailable }
        // Nothing leaves the phone: no server recognition.
        guard recognizer.supportsOnDeviceRecognition else { throw Failure.notOnDevice }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        self.request = request
        latest = ""
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let done = error != nil || (result?.isFinal ?? false)
            Task { @MainActor in
                guard let self else { return }
                if let text { self.latest = text; self.onText?(text) }
                if done, let cont = self.finished { self.finished = nil; cont.resume() }
            }
        }
    }

    /// Called on the main thread with each chunk from the web view.
    func append(_ buffer: AVAudioPCMBuffer) { request?.append(buffer) }

    /// Ends the take, waits briefly for the last words, and returns everything said.
    func finish() async -> String {
        guard request != nil else { return latest }
        request?.endAudio()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            finished = cont
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                if let self, let cont = self.finished { self.finished = nil; cont.resume() }
            }
        }
        reset()
        return latest.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        task?.cancel()
        if let cont = finished { finished = nil; cont.resume() }
        reset()
    }

    private func reset() {
        task = nil
        request = nil
    }
}
