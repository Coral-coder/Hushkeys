import CoreGraphics
import Foundation

/// Learns where your fingers really land on each letter key, so a fast tap a little off a key still
/// types the letter you meant. Built from words you finished and kept: each letter's tap is compared with
/// the middle of that letter's key. Everything stays on the iPhone, in the App Group, and survives updates.
///
/// Offsets are in key units: x in letter-key widths, y in row heights. They're capped at a third of a key,
/// so calibration can only nudge the borders between keys, never move a key somewhere else.
final class TouchCalibration: @unchecked Sendable {
    static let shared = TouchCalibration()

    struct Offset: Codable, Equatable {
        var dx: Double = 0
        var dy: Double = 0
        var samples: Int = 0
    }

    private struct Stored: Codable {
        var version = 1
        var keys: [String: Offset] = [:]
        var overall = Offset()

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            keys = try c.decodeIfPresent([String: Offset].self, forKey: .keys) ?? [:]
            overall = try c.decodeIfPresent(Offset.self, forKey: .overall) ?? Offset()
        }
    }

    /// The most a key's border can move, in key units.
    static let limit = 0.33
    /// Samples before a key's own offset is trusted fully (before that, the overall offset fills in).
    private static let trustAfter = 12.0

    private let lock = NSLock()
    private var stored = Stored()
    private var loaded = false
    private var dirty = false
    private var lastSave = Date.distantPast

    private static var folder: URL? {
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup) else {
            return nil
        }
        return base.appendingPathComponent("Library/Application Support/Hushkeys", isDirectory: true)
    }

    private static var fileURL: URL? { folder?.appendingPathComponent("touch-calibration.json") }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let url = Self.fileURL, let data = try? Data(contentsOf: url) else { return }
        if let decoded = try? JSONDecoder().decode(Stored.self, from: data) {
            stored = decoded
        } else {
            // Never throw calibration away: keep the unreadable file beside the new one.
            let aside = url.deletingLastPathComponent()
                .appendingPathComponent("touch-calibration.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
        }
    }

    /// How far the middle of `letter`'s key really is from where it's drawn, as you type it.
    func offset(for letter: Character) -> (dx: Double, dy: Double) {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        let overall = stored.overall
        let own = stored.keys[String(letter)] ?? Offset()
        let weight = min(1, Double(own.samples) / Self.trustAfter)
        let overallWeight = min(1, Double(overall.samples) / (Self.trustAfter * 3))
        let dx = weight * own.dx + (1 - weight) * overallWeight * overall.dx
        let dy = weight * own.dy + (1 - weight) * overallWeight * overall.dy
        return (Self.clamp(dx), Self.clamp(dy))
    }

    /// Where your taps land on average, across all letters, once there's enough to trust it.
    func overallOffset() -> (dx: Double, dy: Double) {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        let overall = stored.overall
        let weight = min(1, Double(overall.samples) / (Self.trustAfter * 3))
        return (Self.clamp(weight * overall.dx), Self.clamp(weight * overall.dy))
    }

    /// Learns from one finished word: `taps[i]` is where letter `i` was tapped, measured from the middle of
    /// the key that letter belongs to, in key units. Taps far from the letter's key are skipped (those were
    /// real slips, not your aim).
    func learn(word: String, taps: [(dx: Double, dy: Double)?]) {
        let letters = Array(word.lowercased())
        guard letters.count == taps.count, letters.count >= 2 else { return }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        for (letter, tap) in zip(letters, taps) {
            guard let tap, letter.isLetter, abs(tap.dx) < 0.75, abs(tap.dy) < 0.75 else { continue }
            Self.update(&stored.keys[String(letter), default: Offset()], tap)
            Self.update(&stored.overall, tap)
        }
        dirty = true
        saveIfDue(force: false)
    }

    var totalSamples: Int {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return stored.overall.samples
    }

    func flush() {
        lock.lock(); defer { lock.unlock() }
        saveIfDue(force: true)
    }

    /// Only when you tap "Reset calibration" in the app.
    func reset() {
        lock.lock(); defer { lock.unlock() }
        stored = Stored()
        loaded = true
        dirty = true
        saveIfDue(force: true)
    }

    /// The app reads the keyboard's latest file.
    func reload() {
        lock.lock(); defer { lock.unlock() }
        loaded = false
        stored = Stored()
        loadIfNeeded()
    }

    private static func update(_ offset: inout Offset, _ tap: (dx: Double, dy: Double)) {
        // A running average that settles over about 40 taps and then keeps following slow changes.
        let rate = max(1.0 / Double(offset.samples + 1), 1.0 / 40)
        offset.dx += (tap.dx - offset.dx) * rate
        offset.dy += (tap.dy - offset.dy) * rate
        offset.samples += 1
    }

    private static func clamp(_ value: Double) -> Double { min(max(value, -limit), limit) }

    private func saveIfDue(force: Bool) {
        guard dirty, force || Date().timeIntervalSince(lastSave) > 20,
              let folder = Self.folder, let url = Self.fileURL,
              let data = try? JSONEncoder().encode(stored) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if (try? data.write(to: url, options: .atomic)) != nil {
            dirty = false
            lastSave = Date()
        }
    }
}
