import FluidAudio
import Foundation

/// On-device speech to text for the app's dictation. Which engine writes the text is your pick on the Speech
/// models screen (SpeechModelPrefs):
/// - NVIDIA Parakeet TDT (Core ML, through FluidAudio), the default. It downloads once, then runs offline.
/// - Apple's SFSpeechRecognizer, on-device only.
/// - A model you downloaded from Hugging Face: Whisper (WhisperKit) or another Parakeet (FluidAudio).
/// If your pick can't run (its files are gone, say), Parakeet writes the text and the reason is saved in
/// SpeechModelPrefs.fallbackNote for the screen to show.
actor Transcriber {
    private var manager: AsrManager?
    private var whisper: WhisperEngine?
    private var whisperID: String?
    /// A downloaded Parakeet, loaded from its own folder.
    private var localParakeet: AsrManager?
    private var localParakeetID: String?

    /// The engine that wrote, or will write, the last take.
    private(set) var activeEngine: SpeechEngineChoice = .parakeet
    /// The prepare in progress. The actor lets a second call in at the first await (a take ending while the
    /// launch is still loading Parakeet), and that call would load a second copy of the model beside the first.
    private var preparing: Task<Void, Error>?

    func prepare() async throws {
        if let running = preparing {
            try await running.value
            return
        }
        let task = Task { try await self.prepareNow() }
        preparing = task
        defer { preparing = nil }
        try await task.value
    }

    private func prepareNow() async throws {
        let resolved = SpeechModelFiles.resolve()
        SpeechModelPrefs.fallbackNote = resolved.note
        switch resolved.engine {
        case .parakeet:
            try await prepareParakeet()
        case .apple:
            if !AppleSpeechEngine.isAuthorized {
                SpeechModelPrefs.fallbackNote = "Speech Recognition is off for Hushkeys in Settings, so Parakeet is "
                    + "writing your text."
                try await prepareParakeet()
            } else if AppleSpeechEngine.runsOnDevice {
                await dropWhisper()
                await dropLocalParakeet()
                await dropParakeet()
                activeEngine = .apple
            } else {
                SpeechModelPrefs.fallbackNote = "Apple's on-device speech isn't available for this language on this "
                    + "iPhone, so Parakeet is writing your text."
                try await prepareParakeet()
            }
        case .downloaded:
            guard let model = resolved.model else { try await prepareParakeet(); return }
            do {
                switch model.kind {
                case .whisper: try await prepareWhisper(model)
                case .parakeet: try await prepareLocalParakeet(model)
                }
            } catch {
                SpeechModelPrefs.fallbackNote = "\(model.displayName) didn't load (\(error.localizedDescription)), "
                    + "so Parakeet is writing your text."
                await dropWhisper()
                await dropLocalParakeet()
                try await prepareParakeet()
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
            if let whisper { return try await whisper.transcribe(samples) }
            if let localParakeet { return try await LocalParakeet.transcribe(samples, with: localParakeet) }
            return ""
        case .parakeet:
            guard let manager else { return "" }
            return try await LocalParakeet.transcribe(samples, with: manager)
        }
    }

    // MARK: Engines

    private func prepareParakeet() async throws {
        await dropWhisper()
        await dropLocalParakeet()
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
        await dropLocalParakeet()
        await dropParakeet()
        activeEngine = .downloaded
    }

    private func prepareLocalParakeet(_ model: DownloadedSpeechModel) async throws {
        if localParakeetID != model.id || localParakeet == nil {
            await dropLocalParakeet()
            localParakeet = try await LocalParakeet.load(folder: SpeechModelFiles.folder(for: model.id),
                                                         flavor: model.flavor)
            localParakeetID = model.id
        }
        // Only one big model in memory at a time.
        await dropWhisper()
        await dropParakeet()
        activeEngine = .downloaded
    }

    private func dropWhisper() async {
        guard let whisper else { return }
        await whisper.unload()
        self.whisper = nil
        whisperID = nil
    }

    private func dropLocalParakeet() async {
        guard let localParakeet else { return }
        await localParakeet.cleanup()
        self.localParakeet = nil
        localParakeetID = nil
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
