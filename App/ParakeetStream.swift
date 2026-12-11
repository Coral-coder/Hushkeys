import AVFoundation
import FluidAudio

/// Live words from Parakeet while you speak (FluidAudio's streaming Parakeet EOU model, 320 ms chunks,
/// English only). It hears the same 16 kHz audio as the final transcription and reports everything said
/// so far after each chunk, so the keyboard can type it as it comes. The bigger Parakeet model still
/// writes the final text when you finish.
actor ParakeetStream {
    private var manager: StreamingEouAsrManager?
    private var confirmedEnds = 0
    private var handledEnds = 0
    private var latest = ""
    private var running = false
    private var newestSeen = 0
    private let order = PartialOrder()
    private var onText: (@Sendable (String) -> Void)?

    var isReady: Bool { manager != nil }

    /// Downloads the model once (to Application Support) and loads it. `onText` gets the words so far,
    /// on the actor, each time they change.
    func prepare(onText: @escaping @Sendable (String) -> Void) async throws {
        self.onText = onText
        guard manager == nil else { return }
        let manager = StreamingEouAsrManager(chunkSize: .ms320)
        try await manager.loadModels()
        // The callback runs on the model's actor in order; the hop here may not, so each partial carries
        // its place in line and older ones are dropped.
        await manager.setPartialCallback { [weak self, order] text in
            let place = order.next()
            Task { await self?.update(text, place: place) }
        }
        // A pause ends an utterance. Rearming afterwards keeps the words after the pause, which the
        // model would otherwise drop.
        await manager.setEouCallback { [weak self] _ in
            Task { await self?.endConfirmed() }
        }
        self.manager = manager
    }

    func start() async {
        guard let manager else { return }
        await manager.reset()
        confirmedEnds = 0
        handledEnds = 0
        latest = ""
        // Partials from an earlier take that are still on their way are ignored.
        newestSeen = order.current
        running = true
    }

    /// `samples` are 16 kHz mono Float32, in order.
    func feed(_ samples: [Float]) async {
        guard running, let manager, !samples.isEmpty,
              let buffer = Self.buffer(samples) else { return }
        do {
            try await manager.appendAudio(buffer)
            try await manager.processBufferedAudio()
            if confirmedEnds > handledEnds {
                handledEnds = confirmedEnds
                try await manager.rearm(keepTranscript: true)
            }
        } catch {
            // A failed chunk only costs live words; the final transcription still runs on the whole take.
        }
    }

    /// Ends the take and returns the streaming model's own transcript.
    func finish() async -> String {
        guard running, let manager else { return latest }
        running = false
        let text = (try? await manager.finish()) ?? latest
        await manager.reset()
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() async {
        running = false
        await manager?.reset()
    }

    private func update(_ text: String, place: Int) {
        guard running, place > newestSeen else { return }
        newestSeen = place
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != latest else { return }
        latest = trimmed
        onText?(trimmed)
    }

    private func endConfirmed() { confirmedEnds += 1 }

    private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
                                              channels: 1, interleaved: false)!

    private static func buffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }
}

/// Numbers partial results in the order the model produced them.
final class PartialOrder: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.withLock { count += 1; return count } }
    var current: Int { lock.withLock { count } }
}
