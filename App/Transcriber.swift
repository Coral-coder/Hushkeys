import FluidAudio
import Foundation

/// On-device speech to text for the app's dictation. Which engine writes the text is your pick on the Speech
/// models screen (SpeechModelPrefs):
/// - NVIDIA Parakeet TDT (Core ML, through FluidAudio), the default. It downloads once, then runs offline.
/// - Apple's SFSpeechRecognizer, on-device only.
/// - A Whisper model you downloaded from Hugging Face (WhisperKit).
/// Only your pick runs. If it can't (its files are gone, say), nothing is written and the reason is saved in
/// SpeechModelPrefs.fallbackNote for the screen and the keyboard to show.
actor Transcriber {
    private var manager: AsrManager?
    private var whisper: WhisperEngine?
    private var whisperID: String?

    /// The engine that wrote, or will write, the last take.
    private(set) var activeEngine: SpeechEngineChoice = .parakeet

    /// Your pick couldn't run. No other model writes the text in its place.
    struct PickProblem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func strict(_ note: String) -> String {
        note.replacingOccurrences(of: "so Parakeet is writing your text", with: "so nothing was written (no other model stands in)")
    }

    private func fail(_ note: String) throws -> Never {
        let message = Self.strict(note)
        SpeechModelPrefs.fallbackNote = message
        throw PickProblem(message: message)
    }

    /// Loads only the model you picked, and drops the others. If your pick can't run, it says why and
    /// nothing else stands in.
    func prepare() async throws {
        let resolved = SpeechModelFiles.resolve()
        if let note = resolved.note { try fail(note) }
        SpeechModelPrefs.fallbackNote = nil
        switch resolved.engine {
        case .parakeet:
            try await prepareParakeet()
        case .apple:
            if !AppleSpeechEngine.isAuthorized {
                try fail("Speech Recognition is off for Hushkeys in Settings, so Parakeet is writing your text.")
            } else if AppleSpeechEngine.runsOnDevice {
                await dropWhisper()
                await dropParakeet()
                activeEngine = .apple
            } else {
                try fail("Apple's on-device speech isn't available for this language on this iPhone, so Parakeet is "
                         + "writing your text.")
            }
        case .downloaded:
            guard let model = resolved.model else { try fail("No downloaded model is picked, so Parakeet is writing your text.") }
            do {
                try await prepareWhisper(model)
            } catch {
                await dropWhisper()
                try fail("\(model.displayName) didn't load (\(error.localizedDescription)), so Parakeet is writing your text.")
            }
        }
    }

    /// `samples` are 16 kHz mono Float32.
    func transcribe(_ samples: [Float]) async throws -> String {
        try await prepare()
        switch activeEngine {
        case .apple:
            return try await AppleSpeechEngine.transcribe(samples)
        case .downloaded:
            guard let whisper else { return "" }
            return try await whisper.transcribe(samples)
        case .parakeet:
            guard let manager else { return "" }
            // Each take is independent, so it starts from a fresh decoder state.
            var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
            let result = try await manager.transcribe(samples, decoderState: &state)
            return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    // MARK: Engines

    private func prepareParakeet() async throws {
        await dropWhisper()
        activeEngine = .parakeet
        guard manager == nil else { return }
        // .v3 is multilingual (25 European languages, so German works); .v2 is English only.
        let models = try await AsrModels.downloadAndLoad(version: .v3)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        self.manager = manager
        Self.keepParakeetOutOfBackups()
    }

    private func prepareWhisper(_ model: DownloadedSpeechModel) async throws {
        if whisperID != model.id || whisper == nil {
            await dropWhisper()
            let engine = WhisperEngine(folder: SpeechModelFiles.folder(for: model.id))
            try await engine.load()
            whisper = engine
            whisperID = model.id
        }
        // Only one big model in memory at a time.
        await dropParakeet()
        activeEngine = .downloaded
    }

    private func dropWhisper() async {
        guard let whisper else { return }
        await whisper.unload()
        self.whisper = nil
        whisperID = nil
    }

    private func dropParakeet() async {
        guard let manager else { return }
        await manager.cleanup()
        self.manager = nil
    }

    /// FluidAudio keeps Parakeet in the app's Library/Application Support/FluidAudio/Models, which app updates
    /// keep. It's big and downloads again on its own, so it stays out of backups.
    private static func keepParakeetOutOfBackups() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let models = base.appendingPathComponent("FluidAudio", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
        guard FileManager.default.fileExists(atPath: models.path) else { return }
        SpeechModelFiles.excludeFromBackup(models)
    }
}
