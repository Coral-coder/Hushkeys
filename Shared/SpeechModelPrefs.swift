import Foundation

/// Which speech engine writes the final text when you dictate through the Hushkeys app.
/// The raw values are stored in the App Group, so they must never change.
enum SpeechEngineChoice: String, CaseIterable, Identifiable {
    /// NVIDIA Parakeet TDT through FluidAudio. The default.
    case parakeet
    /// Apple's SFSpeechRecognizer, on-device only.
    case apple
    /// A model downloaded from Hugging Face: Whisper in WhisperKit's Core ML format, or a Parakeet in
    /// FluidAudio's. Which one is in the model's own info.json (DownloadedSpeechModel.kind).
    case downloaded

    var id: String { rawValue }
}

/// The speech model settings, kept in the App Group so they survive app updates.
/// Separate from Prefs (which keeps its UserDefaults private). The keys below are permanent: renaming one
/// would lose the setting on the next update.
enum SpeechModelPrefs {
    private static let defaults: UserDefaults = UserDefaults(suiteName: Bridge.appGroup) ?? .standard

    private enum Key {
        static let engine = "speechModels.engine"
        static let downloadedModelID = "speechModels.downloadedModelID"
        static let fallbackNote = "speechModels.fallbackNote"
    }

    /// The engine you picked. Parakeet when nothing was picked yet or the stored value is unknown.
    static var engine: SpeechEngineChoice {
        get { SpeechEngineChoice(rawValue: defaults.string(forKey: Key.engine) ?? "") ?? .parakeet }
        set { defaults.set(newValue.rawValue, forKey: Key.engine) }
    }

    /// With `engine == .downloaded`, which downloaded model: "owner/repo/variant-folder".
    static var downloadedModelID: String? {
        get { defaults.string(forKey: Key.downloadedModelID) }
        set { defaults.set(newValue, forKey: Key.downloadedModelID) }
    }

    /// Why dictation last used Parakeet instead of the engine you picked, or nil when it used your pick.
    static var fallbackNote: String? {
        get { defaults.string(forKey: Key.fallbackNote) }
        set { defaults.set(newValue, forKey: Key.fallbackNote) }
    }
}
