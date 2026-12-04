import FluidAudio
import Foundation

/// On-device speech to text with NVIDIA Parakeet TDT (Core ML, through FluidAudio).
/// The model downloads once on first launch, then runs offline.
actor Transcriber {
    private var manager: AsrManager?

    func prepare() async throws {
        guard manager == nil else { return }
        // .v3 is multilingual (25 European languages, so German works); .v2 is English only.
        let models = try await AsrModels.downloadAndLoad(version: .v3)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        self.manager = manager
    }

    /// `samples` are 16 kHz mono Float32.
    func transcribe(_ samples: [Float]) async throws -> String {
        try await prepare()
        guard let manager else { return "" }
        // Each take is independent, so it starts from a fresh decoder state.
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &state)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
