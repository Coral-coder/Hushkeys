import AVFoundation
import Speech

/// Records and transcribes inside the keyboard itself, the way Wispr Flow's keyboard does.
///
/// A keyboard extension only gets a few tens of MB of memory, so Parakeet can't run here (even the 110M
/// model peaks around 0.3 GB). Apple's SpeechTranscriber (iOS 26) runs outside the caller's memory space,
/// per WWDC25, so it fits. The containing app downloads its model and asks for the microphone first.
@MainActor
final class InKeyboardDictation {
    enum Failure: Error { case noMicPermission, modelNotInstalled, noAudioFormat }

    /// Live (not yet final) words, for showing on the Talk button while you speak.
    var onLiveText: ((String) -> Void)?

    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var feeder: AnalyzerFeeder?
    private var resultsTask: Task<Void, Never>?
    private var finalText = AttributedString()

    static var micGranted: Bool { AVAudioApplication.shared.recordPermission == .granted }

    func start() async throws {
        guard Self.micGranted else { throw Failure.noMicPermission }
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
        let installed = await SpeechTranscriber.installedLocales
        guard installed.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) else {
            throw Failure.modelNotInstalled
        }

        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveLiveTranscription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw Failure.noAudioFormat
        }

        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playAndRecord, mode: .spokenAudio, options: [.mixWithOthers, .defaultToSpeaker])
        try audio.setActive(true, options: .notifyOthersOnDeactivation)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let input = engine.inputNode
        let feeder = AnalyzerFeeder(from: input.outputFormat(forBus: 0), to: format, continuation: continuation)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: input.outputFormat(forBus: 0)) { buffer, _ in
            feeder.feed(buffer)
        }

        finalText = AttributedString()
        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { return }
                    if result.isFinal {
                        self.finalText += result.text
                        self.onLiveText?(String(self.finalText.characters))
                    } else {
                        self.onLiveText?(String((self.finalText + result.text).characters))
                    }
                }
            } catch {}
        }

        engine.prepare()
        try engine.start()
        try await analyzer.start(inputSequence: stream)
        self.analyzer = analyzer
        self.feeder = feeder
    }

    /// Stops listening and returns everything said.
    func stop() async -> String {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        feeder?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        analyzer = nil
        feeder = nil
        resultsTask = nil
        return String(finalText.characters).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() async {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        feeder?.finish()
        await analyzer?.cancelAndFinishNow()
        resultsTask?.cancel()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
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
