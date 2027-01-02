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
    enum Failure: Error {
        /// Apple has the newer model for the language, but its files aren't on this iPhone.
        case notInstalled
        case noAudioFormat
        /// Apple's newer model doesn't cover the keyboard's language.
        case noModel
    }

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
    /// Which model the live words come from for the rest of the take: true for the newer model, false for the
    /// other, nil until one of them has words that may already be typed. Switching mid-take would hand the
    /// keyboard a different transcript, which it takes as a fresh sentence and types again.
    private var liveFromMain: Bool?
    private var favoured: Set<String> = []
    /// Bumped at each start, cancel and end, so a start that was called off while it awaited the models
    /// tears down only its own analyzer, and an old take's results never reach a later one.
    private var generation = 0
    /// Called once, the first time either model reports words.
    var onFirstWords: (() -> Void)?

    /// `single`: the newer model alone, for when the keyboard is short of memory.
    /// `language`: the keyboard's language when it isn't the iPhone's own, so the models listen in that one;
    /// nil listens in the iPhone's language.
    func start(single: Bool = false, language: String? = nil) async throws {
        generation += 1
        let take = generation
        let locale: Locale
        if let language {
            guard let found = await DictationLocales.newer(for: language) else { throw Failure.noModel }
            locale = found
        } else {
            locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
        }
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

        let listenFor = PersonalSpeech.listenFor
        // Bounded, so audio can't pile up in the keyboard's small memory if the models fall behind:
        // about half a minute of 16 kHz chunks.
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(300))
        let analyzer = SpeechAnalyzer(modules: modules)
        if other != nil {
            // Your names and words, for the dictation model (the only one that takes them).
            let context = AnalysisContext()
            context.contextualStrings[.general] = listenFor
            try? await analyzer.setContext(context)
        }
        // Called off (a tap, a sent message, or a newer start) while the models were being set up.
        guard take == generation else { continuation.finish(); throw CancellationError() }
        mainFinal = ""; mainHeard = ""; otherFinal = ""; otherHeard = ""
        liveFromMain = nil
        hasOther = other != nil
        favoured = Set(listenFor.map { VoiceBlend.key($0) })
        var started: [Task<Void, Never>] = []
        if let other {
            started.append(Task { [weak self] in
                do {
                    for try await result in other.results {
                        self?.took(String(result.text.characters), final: result.isFinal, main: false, take: take)
                    }
                } catch {}
            })
        }
        started.append(Task { [weak self] in
            do {
                for try await result in main.results {
                    self?.took(String(result.text.characters), final: result.isFinal, main: true, take: take)
                }
            } catch {}
        })
        do {
            try await analyzer.start(inputSequence: stream)
        } catch {
            continuation.finish()
            for task in started { task.cancel() }
            throw error
        }
        guard take == generation else {
            continuation.finish()
            await analyzer.cancelAndFinishNow()
            for task in started { task.cancel() }
            throw CancellationError()
        }
        self.tasks = started
        self.analyzer = analyzer
        self.continuation = continuation
        self.target = format
        MicTrace.step(hasOther ? "two speech models listening" : "newer speech model listening")
    }

    private func took(_ text: String, final: Bool, main: Bool, take: Int) {
        guard take == generation else { return }
        if let first = onFirstWords, !text.isEmpty { onFirstWords = nil; first() }
        if main {
            if final { mainFinal = Self.append(text, to: mainFinal); mainHeard = "" } else { mainHeard = text }
        } else {
            if final { otherFinal = Self.append(text, to: otherFinal); otherHeard = "" } else { otherHeard = text }
        }
        if liveFromMain == nil {
            if !Self.append(mainHeard, to: mainFinal).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                liveFromMain = true
            } else if Self.append(otherHeard, to: otherFinal).split(whereSeparator: { $0.isWhitespace }).count >= 2 {
                // The keyboard types every word but the newest, so the other model's words are going in now.
                liveFromMain = false
            }
        }
        onText?(live)
    }

    /// While you speak: the newer model's words, or the other's if it got past its first word before the
    /// newer one said anything. Once chosen, the same model gives the live words for the whole take.
    private var live: String {
        let main = Self.append(mainHeard, to: mainFinal).trimmingCharacters(in: .whitespacesAndNewlines)
        let other = Self.append(otherHeard, to: otherFinal).trimmingCharacters(in: .whitespacesAndNewlines)
        if liveFromMain == true { return main }
        if liveFromMain == false { return other }
        return main.isEmpty ? other : main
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

    /// Ends the take, waits for the last words (a few seconds at most) and returns the live model's text.
    func finish() async -> String {
        let take = generation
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
        // The take's words are the live words you watched go in: the same model gives the final text, so the end
        // of a take never swaps in a different version of what you said.
        let text = live
        // Cancelled while it waited: cancel() already reset, and a newer take may own the state now.
        if take == generation { reset() }
        return text
    }

    func cancel() async {
        // All before the wait, so a start still awaiting the models sees it was called off, and a take started
        // during the wait keeps its own analyzer and tasks.
        generation += 1
        let analyzer = self.analyzer
        let tasks = self.tasks
        continuation?.finish()
        reset()
        await analyzer?.cancelAndFinishNow()
        for task in tasks { task.cancel() }
    }

    private func reset() {
        generation += 1
        analyzer = nil
        continuation = nil
        target = nil
        feeder = nil
        tasks = []
        onFirstWords = nil
    }
}
