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

    /// One tap, from the middle of the key you meant, in key units (kept to 3 decimals).
    struct Spot: Codable, Equatable {
        var x: Double
        var y: Double
    }

    /// Everything the app's keyboard maps show. Every field is optional on disk, so files from older
    /// builds load unchanged and nothing is lost on an update.
    private struct Stored: Codable {
        var version = 2
        var keys: [String: Offset] = [:]
        var overall = Offset()
        /// Heat map: how many times each key was pressed ("a", "1", "space", "delete", "return", ...).
        var taps: [String: Int] = [:]
        /// The last `spotsKept` taps on each letter, for the calibration map's dots.
        var spots: [String: [Spot]] = [:]
        /// Letters you meant but missed (a fix you kept shows the slip), and which letter you hit instead.
        var misses: [String: Int] = [:]
        var missedTo: [String: [String: Int]] = [:]

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            keys = try c.decodeIfPresent([String: Offset].self, forKey: .keys) ?? [:]
            overall = try c.decodeIfPresent(Offset.self, forKey: .overall) ?? Offset()
            taps = try c.decodeIfPresent([String: Int].self, forKey: .taps) ?? [:]
            spots = try c.decodeIfPresent([String: [Spot]].self, forKey: .spots) ?? [:]
            misses = try c.decodeIfPresent([String: Int].self, forKey: .misses) ?? [:]
            missedTo = try c.decodeIfPresent([String: [String: Int]].self, forKey: .missedTo) ?? [:]
        }
    }

    /// A copy of everything, for the app's maps and numbers.
    struct Map {
        var keys: [String: Offset]
        var overall: Offset
        var taps: [String: Int]
        var spots: [String: [Spot]]
        var misses: [String: Int]
        var missedTo: [String: [String: Int]]

        var isEmpty: Bool { taps.isEmpty && overall.samples == 0 && misses.isEmpty }
    }

    static let spotsKept = 60

    /// The most a key's border can move, in key units.
    static let limit = 0.33
    /// Samples before a key's own offset is trusted fully (before that, the overall offset fills in).
    private static let trustAfter = 12.0

    private let lock = NSLock()
    /// Saving happens here, never on the main thread, so a save can't hold up a key press.
    private let ioQueue = DispatchQueue(label: "com.lightwave.hush.touch-calibration", qos: .utility)
    private var stored = Stored()
    private var loaded = false
    private var dirty = false
    private var lastSave = Date.distantPast
    /// The file's date when we last read or wrote it, so the keyboard only re-reads it when the app changed it.
    private var knownDate: Date?
    /// Offsets worked out once after each change, so a touch only looks them up.
    private var offsetCache: [Character: (dx: Double, dy: Double)] = [:]
    /// The same for every other key (digits, symbols, space, return, delete, shift, 123), by name.
    private var namedCache: [String: (dx: Double, dy: Double)] = [:]
    private var overallCache: (dx: Double, dy: Double) = (0, 0)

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
        defer { rebuildCache() }
        guard let url = Self.fileURL, let data = try? Data(contentsOf: url) else { return }
        knownDate = Self.modificationDate(url)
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
        return offsetCache[letter] ?? overallFill
    }

    /// Where your taps land on average, across all letters, once there's enough to trust it.
    func overallOffset() -> (dx: Double, dy: Double) {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return overallCache
    }

    /// How far `name`'s key really is from where it's drawn, for keys other than letters ("1", ",", "space",
    /// "return", "delete", "shift", "123", "abc", "#+="). Zero until that key has taps of its own.
    func offset(named name: String) -> (dx: Double, dy: Double) {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return namedCache[name] ?? (0, 0)
    }

    /// The overall offset at the weight a letter with no samples of its own gets.
    private var overallFill: (dx: Double, dy: Double) {
        let overall = stored.overall
        let w = min(1, Double(overall.samples) / (Self.trustAfter * 3))
        return (Self.clamp(w * overall.dx), Self.clamp(w * overall.dy))
    }

    /// Works the offsets out again after calibration changed (26 letters, a few microseconds).
    private func rebuildCache() {
        let overall = stored.overall
        let overallWeight = min(1, Double(overall.samples) / (Self.trustAfter * 3))
        overallCache = (Self.clamp(overallWeight * overall.dx), Self.clamp(overallWeight * overall.dy))
        var cache: [Character: (dx: Double, dy: Double)] = [:]
        var named: [String: (dx: Double, dy: Double)] = [:]
        for (key, own) in stored.keys {
            guard let letter = key.first, key.count == 1, letter.isLetter else {
                // Every other key goes by its own taps only: your aim on letters says little about the space bar.
                let weight = min(1, Double(own.samples) / Self.trustAfter)
                named[key] = (Self.clamp(weight * own.dx), Self.clamp(weight * own.dy))
                continue
            }
            let weight = min(1, Double(own.samples) / Self.trustAfter)
            let dx = weight * own.dx + (1 - weight) * overallWeight * overall.dx
            let dy = weight * own.dy + (1 - weight) * overallWeight * overall.dy
            cache[letter] = (Self.clamp(dx), Self.clamp(dy))
        }
        offsetCache = cache
        namedCache = named
    }

    /// Learns from one finished word: `taps[i]` is where letter `i` was tapped, measured from the middle of
    /// the key that letter belongs to, in key units. Taps far from the letter's key are skipped (those were
    /// real slips, not your aim).
    /// `typed` is what you actually typed, when autocorrect fixed a slip and you kept the fix: each letter
    /// that differs counts as a miss of the letter you meant.
    func learn(word: String, taps: [(dx: Double, dy: Double)?], typed: String? = nil) {
        let letters = Array(word.lowercased())
        guard letters.count == taps.count, letters.count >= 2 else { return }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        for (letter, tap) in zip(letters, taps) {
            guard let tap, letter.isLetter, abs(tap.dx) < 0.75, abs(tap.dy) < 0.75 else { continue }
            let key = String(letter)
            Self.update(&stored.keys[key, default: Offset()], tap)
            Self.update(&stored.overall, tap)
            var list = stored.spots[key] ?? []
            list.append(Spot(x: (tap.dx * 1000).rounded() / 1000, y: (tap.dy * 1000).rounded() / 1000))
            if list.count > Self.spotsKept { list.removeFirst(list.count - Self.spotsKept) }
            stored.spots[key] = list
        }
        if let typed {
            let hit = Array(typed.lowercased())
            if hit.count == letters.count {
                for (meant, got) in zip(letters, hit) where meant != got && meant.isLetter && got.isLetter {
                    stored.misses[String(meant), default: 0] += 1
                    stored.missedTo[String(meant), default: [:]][String(got), default: 0] += 1
                }
            }
        }
        rebuildCache()
        dirty = true
        saveIfDue(force: false)
    }

    /// Learns from one press on a key other than a letter: where it landed, from the key's middle, in key units
    /// (x in letter-key widths, y in rows). Only presses you kept are sent here: one undone by the next press
    /// of delete is dropped by the keyboard. Letters still learn only from words, as before.
    func learnKey(_ name: String, dx: Double, dy: Double) {
        guard !name.isEmpty, name.count <= 8, !(name.count == 1 && name.first?.isLetter == true),
              dx.isFinite, dy.isFinite, abs(dy) < 0.75 else { return }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        Self.update(&stored.keys[name, default: Offset()], (dx, dy))
        var list = stored.spots[name] ?? []
        list.append(Spot(x: (dx * 1000).rounded() / 1000, y: (dy * 1000).rounded() / 1000))
        if list.count > Self.spotsKept { list.removeFirst(list.count - Self.spotsKept) }
        stored.spots[name] = list
        // Only this key's offset changed (other keys never feed letters or the overall offset), so only its
        // cache entry is worked out again, the same way `rebuildCache` does, not every key on each press.
        let own = stored.keys[name] ?? Offset()
        let weight = min(1, Double(own.samples) / Self.trustAfter)
        namedCache[name] = (Self.clamp(weight * own.dx), Self.clamp(weight * own.dy))
        dirty = true
        saveIfDue(force: false)
    }

    /// Counts one key press for the heat map.
    func noteKeyPress(_ key: String) {
        guard !key.isEmpty, key.count <= 8 else { return }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        stored.taps[key, default: 0] += 1
        dirty = true
        saveIfDue(force: false)
    }

    /// Just the press counts, for the live heat map on the keys.
    func tapCounts() -> [String: Int] {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return stored.taps
    }

    func map() -> Map {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return Map(keys: stored.keys, overall: stored.overall, taps: stored.taps, spots: stored.spots,
                   misses: stored.misses, missedTo: stored.missedTo)
    }

    /// Only when you tap "Reset heat map" in the app. Calibration is kept.
    func resetHeatMap() {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        stored.taps = [:]
        dirty = true
        saveIfDue(force: true)
    }

    var totalSamples: Int {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return stored.overall.samples
    }

    /// Saves now and waits for the write. The keyboard calls this when it goes away.
    func flush() {
        lock.lock()
        saveIfDue(force: true)
        lock.unlock()
        ioQueue.sync {}
    }

    /// Only when you tap "Reset calibration" in the app. The heat map is kept.
    func reset() {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        let taps = stored.taps
        stored = Stored()
        stored.taps = taps
        loaded = true
        rebuildCache()
        dirty = true
        saveIfDue(force: true)
    }

    /// Reads the file again if the other side (the app or the keyboard) changed it since we last looked.
    /// Anything not yet saved is written first, so nothing is lost.
    func reload() {
        lock.lock()
        if dirty { saveIfDue(force: true) }
        lock.unlock()
        ioQueue.sync {}
        lock.lock(); defer { lock.unlock() }
        if loaded, let url = Self.fileURL, Self.modificationDate(url) == knownDate { return }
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

    /// Hands a copy to the save queue (call with the lock held). The write itself never runs on the main thread.
    private func saveIfDue(force: Bool) {
        guard dirty, force || Date().timeIntervalSince(lastSave) > 20,
              let folder = Self.folder, let url = Self.fileURL else { return }
        let copy = stored
        dirty = false
        lastSave = Date()
        ioQueue.async { [weak self] in
            guard let data = try? JSONEncoder().encode(copy) else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? data.write(to: url, options: .atomic)) != nil {
                let date = Self.modificationDate(url)
                self?.lock.lock(); self?.knownDate = date; self?.lock.unlock()
            } else {
                // Couldn't write: keep it marked unsaved so the next save tries again.
                self?.lock.lock(); self?.dirty = true; self?.lock.unlock()
            }
        }
    }

    private static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}
