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
    /// Keeps what was said before a pause when Apple's recognizer starts its transcript over.
    private var segments = SpeechSegments()
    private var finished: CheckedContinuation<Void, Never>?
    /// Bumped at each start and whenever a take ends, so a recognition task's late callbacks (or an old
    /// take's wait timer) never write into, type into or end a later take.
    private var generation = 0

    /// As the app last saw it; the keyboard doesn't ask iOS (see InKeyboardDictation.micGranted).
    static var authorized: Bool { Prefs.appSawSpeechAllowed != false }

    /// Every Speech call goes through `guarded`, so if iOS refuses one inside the keyboard it becomes an
    /// error the keyboard can show, not a crash.
    func start() throws {
        // The keyboard can't show the permission prompt; the app asks for it.
        guard Self.authorized else { throw Failure.notAuthorized }
        let recognizer = try guarded("creating the speech recognizer") {
            SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        }
        guard let recognizer else { throw Failure.unavailable }
        let available = try guarded("checking the speech recognizer") { recognizer.isAvailable }
        guard available else { throw Failure.unavailable }
        // Nothing leaves the phone: no server recognition.
        let onDevice = try guarded("checking on-device speech") { recognizer.supportsOnDeviceRecognition }
        guard onDevice else { throw Failure.notOnDevice }
        try guarded("starting the speech recognizer") { try begin(with: recognizer) }
    }

    private func begin(with recognizer: SFSpeechRecognizer) throws {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        // Your names and words, and the language model built from your typing, when the app has made one.
        request.contextualStrings = PersonalSpeech.listenFor
        let personal = PersonalSpeech.configuration(for: recognizer.locale)
        if let personal { request.customizedLanguageModel = personal }
        let usesPersonal = personal != nil
        self.request = request
        latest = ""
        segments = SpeechSegments()
        generation += 1
        let take = generation
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let done = error != nil || (result?.isFinal ?? false)
            Task { @MainActor in
                guard let self, self.generation == take else { return }
                // Nothing at all with the personal model: stop using it until the app builds a new one.
                if error != nil, usesPersonal, self.latest.isEmpty, text == nil { PersonalSpeech.failed = true }
                if let text {
                    self.latest = self.segments.take(text, now: ProcessInfo.processInfo.systemUptime)
                    self.onText?(self.latest)
                }
                if done, let cont = self.finished { self.finished = nil; cont.resume() }
            }
        }
    }

    /// Called on the main thread with each chunk from the web view.
    func append(_ buffer: AVAudioPCMBuffer) {
        guard let request else { return }
        do { try guarded("feeding the speech recognizer") { request.append(buffer) } } catch { cancel() }
    }

    /// Ends the take, waits briefly for the last words, and returns everything said.
    func finish() async -> String {
        guard request != nil else { return latest }
        if let request { try? guarded("ending speech") { request.endAudio() } }
        let take = generation
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            finished = cont
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let self, self.generation == take else { return }
                if let cont = self.finished { self.finished = nil; cont.resume() }
            }
        }
        // Cancelled while it waited: cancel() already reset, and a newer take may own the state now.
        if generation == take { reset() }
        return latest.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        if let task { try? guarded("cancelling speech") { task.cancel() } }
        if let cont = finished { finished = nil; cont.resume() }
        reset()
    }

    private func reset() {
        task = nil
        request = nil
        generation += 1
    }
}
