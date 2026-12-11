import AudioToolbox
import Foundation
import UIKit

/// How a key tap feels.
enum HapticFeel: String, CaseIterable, Identifiable {
    case soft, light, medium, firm
    var id: String { rawValue }
    var title: String {
        switch self {
        case .soft: return "Soft"
        case .light: return "Light"
        case .medium: return "Medium"
        case .firm: return "Firm"
        }
    }

    var style: UIImpactFeedbackGenerator.FeedbackStyle {
        switch self {
        case .soft: return .soft
        case .light: return .light
        case .medium: return .medium
        case .firm: return .rigid
        }
    }
}

/// The click a key makes. Classic is Apple's own keyboard click; the rest are made on the phone.
enum KeySound: String, CaseIterable, Identifiable {
    case classic, softTap, typewriter, bubble, blip, laser
    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: return "Classic (Apple's click)"
        case .softTap: return "Soft tap"
        case .typewriter: return "Typewriter"
        case .bubble: return "Bubble"
        case .blip: return "Blip"
        case .laser: return "Laser"
        }
    }
}

/// Key click sounds. They play as system sounds, the same way Apple's keyboard click does: they never take
/// the audio session, so music keeps playing, and they follow the phone's volume and silent switch.
/// The made-up sounds are short tones written as tiny WAV files in this app's caches, rebuilt whenever
/// the sound, loudness or pitch changes.
@MainActor
final class KeySounds {
    enum Kind: CaseIterable { case letter, delete, other }

    private var ids: [Kind: SystemSoundID] = [:]
    private var builtFor: String?

    /// Builds the sounds for the current settings, if they changed.
    func reload() {
        let sound = Prefs.keySound, volume = Prefs.keySoundVolume, pitch = Prefs.keySoundPitch
        let key = "\(sound.rawValue)-\(volume)-\(pitch)"
        guard key != builtFor else { return }
        dispose()
        builtFor = key
        guard sound != .classic else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KeySounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for kind in Kind.allCases {
            let samples = Self.synthesize(sound, kind: kind, volume: volume, pitch: pitch)
            let url = folder.appendingPathComponent("\(key)-\(kind).wav")
            guard (try? Self.wav(samples).write(to: url, options: .atomic)) != nil else { continue }
            var id: SystemSoundID = 0
            if AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError { ids[kind] = id }
        }
    }

    func play(_ kind: Kind) {
        // No settings read here: this runs on every key press. reload() built the sounds (none for Classic).
        if ids[kind] == nil {
            // Apple's keyboard sounds: click, delete and modifier.
            switch kind {
            case .letter: AudioServicesPlaySystemSound(1104)
            case .delete: AudioServicesPlaySystemSound(1155)
            case .other: AudioServicesPlaySystemSound(1156)
            }
        } else if let id = ids[kind] {
            AudioServicesPlaySystemSound(id)
        }
    }

    private func dispose() {
        for id in ids.values { AudioServicesDisposeSystemSoundID(id) }
        ids = [:]
    }

    // MARK: Making the sounds

    private static let rate = 44_100.0

    /// A few dozen milliseconds of sound, as samples from -1 to 1.
    static func synthesize(_ sound: KeySound, kind: Kind, volume: Double, pitch: Double) -> [Double] {
        // Delete sounds a little lower, other keys a little higher, like Apple's.
        let shift = kind == .delete ? 0.8 : kind == .other ? 1.2 : 1
        let p = pitch * shift
        var noise = SplitMix(seed: 7)
        func samples(_ seconds: Double, _ body: (Double, Double) -> Double) -> [Double] {
            let count = Int(seconds * rate)
            return (0..<count).map { i in
                let t = Double(i) / rate
                return body(t, Double(i) / Double(count))
            }
        }
        var out: [Double]
        switch sound {
        case .classic:
            out = []
        case .softTap:
            // A muffled knock: low-passed noise with a quick fade.
            var low = 0.0
            out = samples(0.03) { _, f in
                low += (noise.next() - low) * min(1, 0.18 * p)
                return low * 2.2 * pow(1 - f, 3)
            }
        case .typewriter:
            // A sharp strike: bright noise plus a short metallic ring.
            var last = 0.0
            out = samples(0.04) { t, f in
                let n = noise.next(), bright = n - last
                last = n
                let ring = sin(2 * .pi * 2_400 * p * t) * 0.35
                return (bright * 0.7 + ring) * pow(1 - f, 4)
            }
        case .bubble:
            // A rising pop.
            var phase = 0.0
            out = samples(0.045) { _, f in
                phase += 2 * .pi * (500 + 900 * f) * p / rate
                return sin(phase) * sin(.pi * f) * 0.9
            }
        case .blip:
            // A clean digital beep, a touch of the Matrix.
            out = samples(0.028) { t, f in
                let tone = sin(2 * .pi * 1_200 * p * t) + 0.3 * sin(2 * .pi * 3_600 * p * t)
                return tone * 0.6 * min(1, f * 20) * (1 - f)
            }
        case .laser:
            // A falling zap, for the space themes.
            var phase = 0.0
            out = samples(0.06) { _, f in
                phase += 2 * .pi * (2_200 - 1_700 * f) * p / rate
                return sin(phase) * 0.7 * pow(1 - f, 2)
            }
        }
        return out.map { max(-1, min(1, $0 * volume)) }
    }

    /// 16-bit mono PCM WAV.
    static func wav(_ samples: [Double]) -> Data {
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36) + bytes)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(bytes)
        for s in samples { put(Int16(s * Double(Int16.max))) }
        return data
    }
}

/// A tiny repeatable random source for the noise in the clicks.
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53) * 2 - 1
    }
}
