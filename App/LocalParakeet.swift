import FluidAudio
import Foundation

/// A Parakeet TDT model downloaded from Hugging Face, loaded from its own folder with FluidAudio. The
/// built-in Parakeet v3 doesn't go through here: FluidAudio downloads and keeps that one itself.
enum LocalParakeet {
    /// FluidAudio's name for a family member saved in a model's info.json (ParakeetLayout's flavor names).
    static func version(for flavor: String?) -> AsrModelVersion {
        switch flavor ?? "v3" {
        case "ultra": return .ultra
        case "redux": return .redux
        case "phonon2": return .phonon2
        case "bark3": return .bark3
        case "bark3Clean": return .bark3Clean
        case "v2": return .v2
        case "tdtCtc110m": return .tdtCtc110m
        case "tdtJa": return .tdtJa
        default: return .v3
        }
    }

    /// Loads the model in `folder` (a model's own folder under Hushkeys/SpeechModels). Nothing is downloaded:
    /// a missing file is an error.
    static func load(folder: URL, flavor: String?) async throws -> AsrManager {
        let models = try AsrModels.loadLocal(from: SpeechModelFiles.modelFolder(in: folder),
                                             version: version(for: flavor))
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        return manager
    }

    /// `samples` are 16 kHz mono Float32. Each take is independent, so it starts from a fresh decoder state.
    static func transcribe(_ samples: [Float], with manager: AsrManager) async throws -> String {
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &state)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The check after a download: the model loads and gets through two seconds of silence.
    static func check(folder: URL, flavor: String?) async throws {
        let manager = try await load(folder: folder, flavor: flavor)
        do {
            _ = try await transcribe([Float](repeating: 0, count: 32_000), with: manager)
        } catch {
            await manager.cleanup()
            throw error
        }
        await manager.cleanup()
    }
}
