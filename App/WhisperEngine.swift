import CoreML
import Foundation
import WhisperKit

/// Runs a downloaded Whisper model (WhisperKit's Core ML format) on this iPhone. Audio never leaves the phone.
///
/// Loading never touches the network for dictation: WhisperKit is told not to download, and a model whose
/// tokenizer isn't on disk is refused before WhisperKit sees it. The only time a tokenizer may be fetched is
/// the check right after you tap Download (`allowTokenizerDownload`), from the matching openai/whisper repo
/// on Hugging Face, into the model's own folder.
actor WhisperEngine {
    enum Failure: LocalizedError {
        case missingFiles, missingTokenizer, notLoaded

        var errorDescription: String? {
            switch self {
            case .missingFiles: return "The model's files aren't all on this iPhone."
            case .missingTokenizer: return "The model's tokenizer isn't on this iPhone."
            case .notLoaded: return "The model isn't loaded."
            }
        }
    }

    let folder: URL
    private var kit: WhisperKit?

    init(folder: URL) {
        self.folder = folder
    }

    var isLoaded: Bool { kit != nil }

    func load(prewarm: Bool = false, allowTokenizerDownload: Bool = false) async throws {
        guard kit == nil else { return }
        guard SpeechModelFiles.hasModelFiles(in: folder) else { throw Failure.missingFiles }
        if !allowTokenizerDownload, !SpeechModelFiles.hasTokenizer(in: folder) { throw Failure.missingTokenizer }
        let tokenizer = SpeechModelFiles.tokenizerFolder(in: folder)
        try? FileManager.default.createDirectory(at: tokenizer, withIntermediateDirectories: true)
        // No GPU: dictation usually runs with Hushkeys in the background, where iOS refuses GPU work.
        let compute = ModelComputeOptions(melCompute: .cpuOnly,
                                          audioEncoderCompute: .cpuAndNeuralEngine,
                                          textDecoderCompute: .cpuAndNeuralEngine)
        let config = WhisperKitConfig(modelFolder: SpeechModelFiles.modelFolder(in: folder).path,
                                      tokenizerFolder: tokenizer,
                                      computeOptions: compute,
                                      verbose: false,
                                      logLevel: .none,
                                      prewarm: prewarm,
                                      load: true,
                                      download: false)
        kit = try await WhisperKit(config)
    }

    /// `samples` are 16 kHz mono Float32.
    func transcribe(_ samples: [Float]) async throws -> String {
        try await load()
        guard let kit else { throw Failure.notLoaded }
        guard !samples.isEmpty else { return "" }
        // English-only models ignore the language; multilingual ones write in the keyboard's language.
        let options = DecodingOptions(task: .transcribe,
                                      language: DictationLanguage.whisperCode(of: Prefs.currentLanguage),
                                      temperatureFallbackCount: 3,
                                      usePrefillPrompt: true,
                                      skipSpecialTokens: true,
                                      withoutTimestamps: true)
        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        let text = results.map { $0.text }.joined(separator: " ")
            .replacingOccurrences(of: "[BLANK_AUDIO]", with: "")
        return text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    func unload() async {
        guard let kit else { return }
        await kit.unloadModels()
        self.kit = nil
    }

    // MARK: Which variants fit this iPhone

    /// Variant folder names a repo's maker lists for this iPhone, and the ones they list as too big for it.
    struct DeviceFit {
        let supported: Set<String>
        let disabled: Set<String>
        /// True when the lists came from the repo's own config.json; false when they're WhisperKit's built-in
        /// lists, which only name the argmaxinc models.
        let fromRepo: Bool
    }

    /// `repoConfig` is the repo's top-level config.json, if it has one in WhisperKit's device-support format.
    static func deviceFit(repoConfig: Data?) -> DeviceFit {
        if let repoConfig, let config = try? JSONDecoder().decode(ModelSupportConfig.self, from: repoConfig) {
            let support = config.modelSupport()
            return DeviceFit(supported: Set(support.supported), disabled: Set(support.disabled), fromRepo: true)
        }
        let support = WhisperKit.recommendedModels()
        return DeviceFit(supported: Set(support.supported), disabled: Set(support.disabled), fromRepo: false)
    }
}
