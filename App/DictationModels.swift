import Foundation
import Speech

/// Whether dictation in a keyboard language can run on this iPhone.
enum DictationSupport: Equatable {
    /// Apple's speech for the language is on this iPhone: the mic listens in it.
    case ready
    /// Apple has a model for the language that isn't on this iPhone yet. Hushkeys can download it.
    case needsDownload
    /// Apple has no on-device speech model for the language on this iPhone.
    case none
}

/// Apple's dictation models per keyboard language: which are on this iPhone, and downloading the ones that
/// aren't. The keyboard can't download anything itself, so this lives in the app (Languages screen).
enum DictationModels {
    struct NoModel: LocalizedError {
        var errorDescription: String? { "Apple has no speech model to download for this language." }
    }

    static func support(for keyboardID: String) async -> DictationSupport {
        let newer = await DictationLocales.newer(for: keyboardID)
        if let newer, await DictationLocales.newerInstalled(newer) { return .ready }
        if DictationLocales.onDeviceRecognizer(for: keyboardID) != nil { return .ready }
        if newer != nil { return .needsDownload }
        if await DictationLocales.dictation(for: keyboardID) != nil { return .needsDownload }
        return .none
    }

    /// Downloads Apple's newer speech model and its dictation model for a keyboard language, whichever of the
    /// two Apple has for it. iOS keeps and updates them from then on.
    static func install(for keyboardID: String) async throws {
        var modules: [any SpeechModule] = []
        if let locale = await DictationLocales.newer(for: keyboardID) {
            modules.append(SpeechTranscriber(locale: locale, preset: .progressiveTranscription))
        }
        if let locale = await DictationLocales.dictation(for: keyboardID) {
            modules.append(DictationTranscriber(locale: locale, preset: .progressiveLongDictation))
        }
        guard !modules.isEmpty else { throw NoModel() }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            try await request.downloadAndInstall()
        }
    }
}
