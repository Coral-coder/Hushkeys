import AVFoundation
import Speech

/// Apple's on-device SpeechTranscriber (iOS 26), fed mic buffers as they arrive. It reports the words so far
/// while you speak, so they can be typed into the text field live. The model is installed by the Hushkeys app.
@MainActor
final class LiveTranscriber {
    enum Failure: Error { case modelNotInstalled, noAudioFormat }

    /// Everything said so far in this take: finished phrases plus the phrase still being heard.
    var onText: ((String) -> Void)?

    private var analyzer: SpeechAnalyzer?
    private var feeder: AnalyzerFeeder?
    private var resultsTask: Task<Void, Never>?
    private var finalText = AttributedString()

    /// Starts a take. Feed the returned feeder from the audio thread with buffers in `inputFormat`.
    func start(inputFormat: AVAudioFormat) async throws -> AnalyzerFeeder {
        // The live words follow the keyboard's language. On the iPhone's own language this is as it always was.
        let keyboard = Prefs.currentLanguage
        let locale: Locale
        if DictationLocales.isPhoneLanguage(keyboard) {
            locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
        } else {
            // No live words in the wrong language: the engine that writes the final text still types it all.
            guard let found = await DictationLocales.newer(for: keyboard) else { throw Failure.modelNotInstalled }
            locale = found
        }
        let installed = await SpeechTranscriber.installedLocales
        guard installed.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) else {
            throw Failure.modelNotInstalled
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw Failure.noAudioFormat
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let feeder = AnalyzerFeeder(from: inputFormat, to: format, continuation: continuation)

        finalText = AttributedString()
        let results = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { return }
                    if result.isFinal {
                        self.finalText += result.text
                        self.onText?(String(self.finalText.characters))
                    } else {
                        self.onText?(String((self.finalText + result.text).characters))
                    }
                }
            } catch {}
        }
        resultsTask = results
        do {
            try await analyzer.start(inputSequence: stream)
        } catch {
            // The analyzer never ran, so nothing ends its results: finish() mustn't wait on them.
            continuation.finish()
            results.cancel()
            resultsTask = nil
            throw error
        }
        self.analyzer = analyzer
        self.feeder = feeder
        return feeder
    }

    /// Ends the take after the last audio is processed and returns everything said.
    func finish() async -> String {
        feeder?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        reset()
        return String(finalText.characters).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() async {
        feeder?.finish()
        await analyzer?.cancelAndFinishNow()
        resultsTask?.cancel()
        reset()
    }

    private func reset() {
        analyzer = nil
        feeder = nil
        resultsTask = nil
    }
}

/// Converts mic buffers to the analyzer's format on the audio thread. Unconverted buffers give no text and
/// no error, so this step matters.
final class AnalyzerFeeder: @unchecked Sendable {
    private let converter: AVAudioConverter?
    private let target: AVAudioFormat
    private let continuation: AsyncStream<AnalyzerInput>.Continuation

    init(from source: AVAudioFormat, to target: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation) {
        self.converter = AVAudioConverter(from: source, to: target)
        self.target = target
        self.continuation = continuation
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, out.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: out)) }
    }

    func finish() { continuation.finish() }
}

/// Holds the feeder of the take in progress, if any, so the audio thread can reach it safely.
final class FeederSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var feeder: AnalyzerFeeder?

    func set(_ new: AnalyzerFeeder?) { lock.withLock { feeder = new } }
    func feed(_ buffer: AVAudioPCMBuffer) { lock.withLock { feeder }?.feed(buffer) }
}
