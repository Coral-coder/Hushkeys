import FluidAudio
import Foundation

/// How closely a voice must match yours to be typed.
enum VoiceMatch: String, CaseIterable, Identifiable {
    case relaxed, normal, strict
    var id: String { rawValue }

    var title: String {
        switch self {
        case .relaxed: return "Relaxed"
        case .normal: return "Normal"
        case .strict: return "Strict"
        }
    }

    /// Largest cosine distance to your voiceprint that still counts as you. Normal is FluidAudio's own
    /// same-speaker clustering threshold; Relaxed is the distance its speaker tracker accepts.
    var maxDistance: Float {
        switch self {
        case .relaxed: return 0.84
        case .normal: return 0.7
        case .strict: return 0.55
        }
    }
}

/// Learns your voice and keeps only your speech in a take, so other people talking nearby aren't typed.
/// Everything runs on the phone with FluidAudio's speaker models (pyannote segmentation and WeSpeaker
/// embeddings). Your voiceprint is 256 numbers kept in this app's own files, never in the shared App Group
/// and never sent anywhere.
actor VoiceFilter {
    static let shared = VoiceFilter()

    enum Outcome: Sendable {
        /// Use the whole take: it's all you, the filter is off, or it couldn't tell.
        case all
        /// Only your parts of the take, joined with short gaps.
        case mine([Float])
        /// Nobody in the take sounded like you.
        case nobody
    }

    private var diarizer: DiarizerManager?
    private var voiceprint: [Float]?
    private var loadedFromDisk = false

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Hushkeys", isDirectory: true)
            .appendingPathComponent("voiceprint.json")
    }

    var isEnrolled: Bool {
        loadFromDisk()
        return voiceprint != nil
    }

    /// Downloads the speaker models once and loads them.
    func prepare() async throws {
        guard diarizer == nil else { return }
        let models = try await DiarizerModels.downloadIfNeeded()
        // Short replies like "yes" still count as a segment, so they can be checked against your voice.
        let manager = DiarizerManager(config: DiarizerConfig(minSpeechDuration: 0.3))
        manager.initialize(models: models)
        diarizer = manager
    }

    /// Builds your voiceprint from a few recordings of you alone (16 kHz mono).
    func enroll(_ clips: [[Float]]) async throws {
        try await prepare()
        guard let diarizer else { throw Failure.notReady }
        var sum = [Float](repeating: 0, count: 0)
        var used = 0
        for clip in clips where clip.count >= 16_000 * 2 {
            let embedding = try diarizer.extractSpeakerEmbedding(from: clip)
            guard diarizer.validateEmbedding(embedding) else { continue }
            if sum.isEmpty { sum = [Float](repeating: 0, count: embedding.count) }
            guard embedding.count == sum.count else { continue }
            for i in sum.indices { sum[i] += embedding[i] }
            used += 1
        }
        guard used > 0 else { throw Failure.tooQuiet }
        let length = sqrt(sum.reduce(0) { $0 + $1 * $1 })
        guard length > 0 else { throw Failure.tooQuiet }
        let print = sum.map { $0 / length }
        try save(print)
        voiceprint = print
    }

    func forget() {
        try? FileManager.default.removeItem(at: Self.fileURL)
        voiceprint = nil
    }

    /// Keeps only your speech from a take. Anything it can't judge is kept, so it never eats your words
    /// because of a model problem.
    func filter(_ samples: [Float], match: VoiceMatch) async -> Outcome {
        loadFromDisk()
        guard let voiceprint else { return .all }
        // Under about half a second there isn't enough voice to judge.
        guard samples.count >= 8_000 else { return .all }
        do {
            try await prepare()
            guard let diarizer else { return .all }
            // Each take is judged on its own, against your voiceprint only.
            diarizer.speakerManager.reset()
            let segments = try diarizer.performCompleteDiarization(samples).segments
            if segments.isEmpty {
                // Too little speech for the diarizer to split; judge the take as one voice.
                let embedding = try diarizer.extractSpeakerEmbedding(from: samples)
                guard diarizer.validateEmbedding(embedding) else { return .all }
                let distance = SpeakerUtilities.cosineDistance(embedding, voiceprint)
                return distance <= match.maxDistance ? .all : .nobody
            }
            let mine = segments.filter {
                SpeakerUtilities.cosineDistance($0.embedding, voiceprint) <= match.maxDistance
            }
            if mine.isEmpty { return .nobody }
            if mine.count == segments.count { return .all }
            return .mine(Self.join(mine, from: samples))
        } catch {
            return .all
        }
    }

    // MARK: Helpers

    enum Failure: LocalizedError {
        case notReady, tooQuiet
        var errorDescription: String? {
            switch self {
            case .notReady: return "The voice model isn't ready yet."
            case .tooQuiet: return "Couldn't hear enough of your voice. Try again somewhere quieter, a little closer to the phone."
            }
        }
    }

    /// Cuts your segments out of the take, with a little room on each side so word edges aren't clipped,
    /// and joins them with a short silence.
    private static func join(_ segments: [TimedSpeakerSegment], from samples: [Float]) -> [Float] {
        let rate: Float = 16_000
        let pad = Int(0.2 * rate)
        var ranges: [Range<Int>] = segments
            .sorted { $0.startTimeSeconds < $1.startTimeSeconds }
            .map { segment in
                let start = max(0, Int(segment.startTimeSeconds * rate) - pad)
                let end = min(samples.count, Int(segment.endTimeSeconds * rate) + pad)
                return start..<max(start, end)
            }
        var merged: [Range<Int>] = []
        for range in ranges where !range.isEmpty {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        ranges = merged
        let gap = [Float](repeating: 0, count: Int(0.25 * rate))
        var out: [Float] = []
        for (index, range) in ranges.enumerated() {
            if index > 0 { out += gap }
            out += samples[range]
        }
        return out
    }

    private func loadFromDisk() {
        guard !loadedFromDisk else { return }
        loadedFromDisk = true
        guard let data = try? Data(contentsOf: Self.fileURL),
              let print = try? JSONDecoder().decode([Float].self, from: data) else { return }
        voiceprint = print
    }

    private func save(_ print: [Float]) throws {
        let url = Self.fileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(print)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        // Kept out of iCloud and computer backups, so it stays on this phone.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var marked = url
        try marked.setResourceValues(values)
    }
}
