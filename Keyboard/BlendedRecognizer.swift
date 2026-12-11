import AVFoundation
import Speech

/// Two of Apple's on-device speech models listening to the same take, blended with how you type.
///
/// SpeechTranscriber is Apple's newer model, the one Notes and Voice Memos use, and the strongest general
/// listener. DictationTranscriber is the system dictation model: it can take your names and words, a language
/// model built from your typing (PersonalSpeech) and a hint to expect an accent. Apple says these models run
/// outside the app's memory (WWDC25 session 277), so the keyboard's small memory isn't the limit. Where the
/// two disagree on a stretch of words, the version that reads more like you wins (VoiceBlend).
@MainActor
final class BlendedRecognizer {
    enum Failure: Error { case notInstalled, noAudioFormat }

    /// Everything said so far in this take.
    var onText: ((String) -> Void)?
    /// How likely a lowercase word is after the one before, from the keyboard's corrector.
    var score: ((String, String?) -> Float)?

    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var target: AVAudioFormat?
    private var feeder: AnalyzerFeeder?
    private var tasks: [Task<Void, Never>] = []
    private var mainFinal = "", mainHeard = ""
    private var otherFinal = "", otherHeard = ""
    private var hasOther = false
    private var favoured: Set<String> = []
    /// Called once, the first time either model reports words.
    var onFirstWords: (() -> Void)?

    /// `single`: the newer model alone, for when the keyboard is short of memory.
    func start(single: Bool = false) async throws {
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
        let installed = await SpeechTranscriber.installedLocales
        guard installed.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) else {
            throw Failure.notInstalled
        }
        let main = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        var other: DictationTranscriber?
        if !single, let dictationLocale = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            let preset = DictationTranscriber.Preset.progressiveLongDictation
            var hints = preset.contentHints
            if Prefs.accentHint { hints.insert(.atypicalSpeech) }
            if let model = PersonalSpeech.configuration(for: dictationLocale) {
                hints.insert(.customizedLanguage(modelConfiguration: model))
            }
            other = DictationTranscriber(locale: dictationLocale, contentHints: hints,
                                         transcriptionOptions: preset.transcriptionOptions,
                                         reportingOptions: preset.reportingOptions,
                                         attributeOptions: preset.attributeOptions)
        }
        var modules: [any SpeechModule] = [main]
        var format: AVAudioFormat?
        if let other {
            format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [main, other])
            if format != nil { modules.append(other) }
        }
        if format == nil {
            // The dictation model's files aren't there: listen with the newer model alone.
            other = nil
            format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [main])
        }
        guard let format else { throw Failure.noAudioFormat }

        mainFinal = ""; mainHeard = ""; otherFinal = ""; otherHeard = ""
        hasOther = other != nil
        favoured = Set(PersonalSpeech.listenFor.map { VoiceBlend.key($0) })
        // Bounded, so audio can't pile up in the keyboard's small memory if the models fall behind:
        // about half a minute of 16 kHz chunks.
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(300))
        let analyzer = SpeechAnalyzer(modules: modules)
        if let other {
            // Your names and words, for the dictation model (the only one that takes them).
            let context = AnalysisContext()
            context.contextualStrings[.general] = PersonalSpeech.listenFor
            try? await analyzer.setContext(context)
            tasks.append(Task { [weak self] in
                do {
                    for try await result in other.results {
                        self?.took(String(result.text.characters), final: result.isFinal, main: false)
                    }
                } catch {}
            })
        }
        tasks.append(Task { [weak self] in
            do {
                for try await result in main.results {
                    self?.took(String(result.text.characters), final: result.isFinal, main: true)
                }
            } catch {}
        })
        try await analyzer.start(inputSequence: stream)
        self.analyzer = analyzer
        self.continuation = continuation
        self.target = format
        MicTrace.step(hasOther ? "two speech models listening" : "newer speech model listening")
    }

    private func took(_ text: String, final: Bool, main: Bool) {
        if let first = onFirstWords, !text.isEmpty { onFirstWords = nil; first() }
        if main {
            if final { mainFinal = Self.append(text, to: mainFinal); mainHeard = "" } else { mainHeard = text }
        } else {
            if final { otherFinal = Self.append(text, to: otherFinal); otherHeard = "" } else { otherHeard = text }
        }
        onText?(live)
    }

    /// While you speak: the newer model's words, or the other's if it hasn't said anything yet.
    private var live: String {
        let main = Self.append(mainHeard, to: mainFinal).trimmingCharacters(in: .whitespacesAndNewlines)
        return main.isEmpty ? Self.append(otherHeard, to: otherFinal).trimmingCharacters(in: .whitespacesAndNewlines) : main
    }

    /// Adds a finished or live stretch after the earlier ones with one space between, so sentences said after
    /// a pause don't run into the one before.
    private static func append(_ next: String, to text: String) -> String {
        guard let end = text.last, let start = next.first, !end.isWhitespace, !start.isWhitespace,
              !",.!?;:".contains(start) else { return text + next }
        return text + " " + next
    }

    /// Called on the main thread with each chunk from the web view.
    func append(_ buffer: AVAudioPCMBuffer) {
        guard let continuation, let target else { return }
        if feeder == nil { feeder = AnalyzerFeeder(from: buffer.format, to: target, continuation: continuation) }
        feeder?.feed(buffer)
    }

    /// Ends the take, waits for the last words (a few seconds at most) and returns the blended text.
    func finish() async -> String {
        continuation?.finish()
        let analyzer = self.analyzer
        let tasks = self.tasks
        let done = Task { @MainActor in
            try? await analyzer?.finalizeAndFinishThroughEndOfInput()
            for task in tasks { await task.value }
        }
        let limit = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            await analyzer?.cancelAndFinishNow()
            for task in tasks { task.cancel() }
        }
        await done.value
        limit.cancel()
        let main = Self.append(mainHeard, to: mainFinal).trimmingCharacters(in: .whitespacesAndNewlines)
        let other = Self.append(otherHeard, to: otherFinal).trimmingCharacters(in: .whitespacesAndNewlines)
        var text = main
        if hasOther, let score {
            text = VoiceBlend.merge(main: main, other: other, favoured: favoured, score: score)
        } else if main.isEmpty {
            text = other
        }
        reset()
        return text
    }

    func cancel() async {
        continuation?.finish()
        await analyzer?.cancelAndFinishNow()
        for task in tasks { task.cancel() }
        reset()
    }

    private func reset() {
        analyzer = nil
        continuation = nil
        target = nil
        feeder = nil
        tasks = []
        onFirstWords = nil
    }
}
