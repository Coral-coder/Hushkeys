import Foundation

/// Typing stats for the Stats screen: word counts for the word cloud, when you type, daily totals, words per
/// minute and streaks. Everything stays on this iPhone, in one JSON file in the App Group container. Nothing is
/// sent anywhere, and nothing typed in a password field is ever counted.
///
/// The keyboard records (cheap in-memory counters, saved at most every 15 seconds and on `flush()`), the app
/// reads. The app only writes when you press Reset. Safe to call from any thread; the keyboard calls it on main.
///
/// The file format is versioned and decoded leniently, so files from older (or newer) builds keep working.
/// A file that can't be decoded is renamed aside, never deleted.
final class TypingStats: @unchecked Sendable {
    static let shared = TypingStats()

    /// Pauses longer than this end a typing burst and don't count toward active typing time.
    static let idleGap: TimeInterval = 5
    /// Saves happen at most this often while typing.
    static let saveDelay: TimeInterval = 15
    /// The word table keeps this many words (the most used) once it grows past `wordPruneAt`.
    static let wordLimit = 5_000
    static let wordPruneAt = 6_000
    /// Daily totals kept.
    static let dayLimit = 400
    /// A burst needs this many words before it counts for best WPM.
    static let bestBurstWords = 10

    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "com.lightwave.hush.typing-stats", qos: .utility)

    private var store: Store
    private var dirty = false
    private var saveScheduled = false
    /// Modification date of the file when we last read or wrote it, to notice the app's Reset.
    private var knownFileDate: Date?
    /// The file exists but couldn't be read (for example before first unlock). Never overwrite it then.
    private var diskBlocked = false
    /// Version of the file we loaded; a newer build's file is backed up once before we write over it.
    private var loadedVersion = Store.currentVersion
    private var backedUpNewer = false

    private var lastActivity: Date?
    private var burstSeconds: TimeInterval = 0
    private var burstWords = 0
    private var cachedDay: (key: String, start: Date, end: Date)?

    private init() {
        store = Store()
        switch Self.readStore() {
        case .loaded(let disk, let date):
            store = disk
            knownFileDate = date
            loadedVersion = disk.version
        case .missing, .corrupt, .noContainer:
            break
        case .unreadable:
            diskBlocked = true
        }
    }

    // MARK: Recording (keyboard)

    /// Any key that types a character (letters, numbers, punctuation, space, return).
    func keystroke(secure: Bool) {
        if secure { return }
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        let key = today(now)
        tick(now, key: key)
        store.totals.characters += 1
        store.days[key, default: StoredDay()].characters += 1
        noteActive(key, now)
        markDirty()
    }

    func backspace(secure: Bool) {
        if secure { return }
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        let key = today(now)
        tick(now, key: key)
        store.totals.backspaces += 1
        store.days[key, default: StoredDay()].backspaces += 1
        noteActive(key, now)
        markDirty()
    }

    /// A finished word (after space or punctuation, a tapped suggestion, or a swipe). Counts as one typed word.
    func wordCommitted(_ word: String, secure: Bool, swiped: Bool) {
        if secure { return }
        guard word.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else { return }
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        let key = today(now)
        if swiped { tick(now, key: key) }   // a swipe has no keystrokes, so it marks the activity itself
        store.totals.typed += 1
        store.days[key, default: StoredDay()].typed += 1
        if swiped {
            store.totals.swiped += 1
            store.days[key, default: StoredDay()].swiped += 1
        }
        burstWords += 1
        countWhen(words: 1, now)
        if let w = Self.cloudWord(word) { addWord(w) }
        noteActive(key, now)
        markDirty()
    }

    /// Dictated text that was inserted.
    func dictated(_ text: String, secure: Bool) {
        if secure { return }
        let tokens = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .filter { $0.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) }
        guard !tokens.isEmpty else { return }
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        let key = today(now)
        store.totals.dictated += tokens.count
        store.days[key, default: StoredDay()].dictated += tokens.count
        countWhen(words: tokens.count, now)
        for token in tokens {
            if let w = Self.cloudWord(String(token)) { addWord(w) }
        }
        noteActive(key, now)
        markDirty()
    }

    func autocorrected(secure: Bool) {
        if secure { return }
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        let key = today(now)
        store.totals.fixes += 1
        store.days[key, default: StoredDay()].fixes += 1
        markDirty()
    }

    func autocorrectUndone(secure: Bool) {
        if secure { return }
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        let key = today(now)
        store.totals.undos += 1
        store.days[key, default: StoredDay()].undos += 1
        markDirty()
    }

    /// Saves now. The keyboard calls this when it disappears.
    func flush() {
        lock.lock()
        closeBurst()
        lastActivity = nil
        lock.unlock()
        ioQueue.sync { writeIfNeeded(afterReset: false) }
    }

    // MARK: Reading (app)

    /// A read-only copy for the app's UI. Picks up what the keyboard saved since the last call.
    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        if !dirty, let url = Self.fileURL, diskBlocked || Self.modificationDate(url) != knownFileDate {
            if case .loaded(let disk, let date) = Self.readStore() {
                store = disk
                knownFileDate = date
                loadedVersion = disk.version
                diskBlocked = false
            }
        }
        return Snapshot(store: store, now: Date())
    }

    /// Clears every stat. Only the app's Reset button (after a confirmation) calls this.
    func reset() {
        ioQueue.sync {
            lock.lock()
            store = Store()
            lastActivity = nil
            burstSeconds = 0
            burstWords = 0
            cachedDay = nil
            diskBlocked = false
            loadedVersion = Store.currentVersion
            dirty = true
            lock.unlock()
            writeIfNeeded(afterReset: true)
        }
    }

    // MARK: Counting (call with the lock held)

    private func today(_ now: Date) -> String {
        if let c = cachedDay, now >= c.start, now < c.end { return c.key }
        let cal = Self.calendar()
        let key = Self.dayKey(now)
        if let interval = cal.dateInterval(of: .day, for: now) {
            cachedDay = (key, interval.start, interval.end)
        } else {
            cachedDay = (key, now, now.addingTimeInterval(60))
        }
        return key
    }

    /// Adds the time since the last key to active typing time, or ends the burst after a long pause.
    private func tick(_ now: Date, key: String) {
        if let last = lastActivity {
            let gap = now.timeIntervalSince(last)
            if gap >= 0, gap < Self.idleGap {
                store.totals.activeSeconds += gap
                store.days[key, default: StoredDay()].activeSeconds += gap
                burstSeconds += gap
            } else {
                closeBurst()
            }
        }
        lastActivity = now
    }

    private func closeBurst() {
        if burstWords >= Self.bestBurstWords, burstSeconds >= 3 {
            let wpm = Double(burstWords) / (burstSeconds / 60)
            // Above this it's almost certainly pasted or predicted text, not typing.
            if wpm.isFinite, wpm <= 250, wpm > store.bestWPM { store.bestWPM = wpm }
        }
        burstWords = 0
        burstSeconds = 0
    }

    private func countWhen(words: Int, _ now: Date) {
        let cal = Self.calendar()
        let hour = cal.component(.hour, from: now)
        let weekday = cal.component(.weekday, from: now)   // 1 = Sunday
        if store.hours.indices.contains(hour) { store.hours[hour] += words }
        if store.weekdays.indices.contains(weekday - 1) { store.weekdays[weekday - 1] += words }
    }

    private func addWord(_ word: String) {
        store.words[word, default: 0] += 1
        if store.words.count > Self.wordPruneAt {
            let keep = store.words.sorted { $0.value > $1.value }.prefix(Self.wordLimit)
            var pruned: [String: Int] = [:]
            pruned.reserveCapacity(keep.count)
            for (w, n) in keep { pruned[w] = n }
            store.words = pruned
        }
    }

    /// Streak bookkeeping and old-day pruning, once per day.
    private func noteActive(_ key: String, _ now: Date) {
        if store.streakLastDay == key { return }
        let cal = Self.calendar()
        let yesterday = cal.date(byAdding: .day, value: -1, to: now).map(Self.dayKey)
        if let last = store.streakLastDay, last == yesterday {
            store.streakCurrent += 1
        } else {
            store.streakCurrent = 1
        }
        store.streakLongest = max(store.streakLongest, store.streakCurrent)
        store.streakLastDay = key

        if store.days.count > Self.dayLimit {
            let drop = store.days.keys.sorted().prefix(store.days.count - Self.dayLimit)
            for k in drop { store.days.removeValue(forKey: k) }
        }
    }

    private func markDirty() {
        dirty = true
        guard !saveScheduled else { return }
        saveScheduled = true
        ioQueue.asyncAfter(deadline: .now() + Self.saveDelay) { [weak self] in
            self?.writeIfNeeded(afterReset: false)
        }
    }

    // MARK: Saving (runs on ioQueue)

    private func writeIfNeeded(afterReset: Bool) {
        guard let url = Self.fileURL else {
            lock.lock(); saveScheduled = false; lock.unlock()
            return
        }

        lock.lock()
        saveScheduled = false
        guard dirty else { lock.unlock(); return }

        if !afterReset, diskBlocked || Self.modificationDate(url) != knownFileDate {
            // The file changed under us (the app's Reset) or couldn't be read before. Look again.
            switch Self.readStore() {
            case .loaded(var disk, let date):
                if diskBlocked {
                    // We couldn't read it earlier: add what we counted meanwhile on top of what's saved.
                    disk.absorb(store)
                    store = disk
                    loadedVersion = disk.version
                    diskBlocked = false
                } else if disk.epoch != store.epoch {
                    // Reset in the app: start from the fresh file.
                    store = disk
                    knownFileDate = date
                    loadedVersion = disk.version
                    lastActivity = nil
                    burstSeconds = 0
                    burstWords = 0
                    dirty = false
                    lock.unlock()
                    return
                }
            case .unreadable:
                // Still can't read it (locked?). Keep counting in memory and try again later.
                diskBlocked = true
                lock.unlock()
                return
            case .missing, .corrupt, .noContainer:
                diskBlocked = false
            }
        }

        if loadedVersion > Store.currentVersion, !backedUpNewer {
            Self.backUpNewerFile(url, version: loadedVersion)
            backedUpNewer = true
        }

        var copy = store
        copy.version = Store.currentVersion
        dirty = false
        lock.unlock()

        do {
            let encoder = JSONEncoder()
            let data = try encoder.encode(copy)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let date = Self.modificationDate(url)
            lock.lock()
            knownFileDate = date
            loadedVersion = Store.currentVersion
            lock.unlock()
        } catch {
            lock.lock()
            dirty = true
            lock.unlock()
        }
    }

    // MARK: Files

    private static let fileURL: URL? = {
        guard let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup) else { return nil }
        return container
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("Hushkeys", isDirectory: true)
            .appendingPathComponent("typing-stats.json", isDirectory: false)
    }()

    private enum LoadResult {
        case loaded(Store, Date?)
        case missing
        case unreadable
        case corrupt
        case noContainer
    }

    private static func readStore() -> LoadResult {
        guard let url = fileURL else { return .noContainer }
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return .missing }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return .unreadable
        }
        let date = modificationDate(url)
        do {
            let store = try JSONDecoder().decode(Store.self, from: data)
            return .loaded(store, date)
        } catch {
            // Keep the bad file next to the new one instead of deleting it.
            return moveAside(url) ? .corrupt : .unreadable
        }
    }

    private static func moveAside(_ url: URL) -> Bool {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        var name = "typing-stats.unreadable-\(stamp(Date())).json"
        if fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            name = "typing-stats.unreadable-\(stamp(Date()))-\(UUID().uuidString.prefix(8)).json"
        }
        let dest = dir.appendingPathComponent(name)
        if (try? fm.moveItem(at: url, to: dest)) != nil { return true }
        return false
    }

    private static func backUpNewerFile(_ url: URL, version: Int) {
        let fm = FileManager.default
        let dest = url.deletingLastPathComponent()
            .appendingPathComponent("typing-stats.v\(version)-backup-\(stamp(Date())).json")
        if !fm.fileExists(atPath: dest.path) {
            try? fm.copyItem(at: url, to: dest)
        }
    }

    private static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    // MARK: Words and days

    /// The word as stored for the cloud, or nil to leave it out: numbers, emails, URLs, codes, one-letter words.
    static func cloudWord(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.count > 40 { return nil }
        let lower = trimmed.lowercased()
        if lower.contains("@") || lower.contains("://") || lower.hasPrefix("www.") { return nil }
        if lower.rangeOfCharacter(from: .decimalDigits) != nil { return nil }
        let core = lower
            .trimmingCharacters(in: CharacterSet.letters.inverted)
            .replacingOccurrences(of: "\u{2019}", with: "'")
        if core.contains(".") { return nil }   // example.com and the like
        var letters = 0
        for scalar in core.unicodeScalars {
            if CharacterSet.letters.contains(scalar) {
                letters += 1
            } else if scalar != "'" && scalar != "-" {
                return nil
            }
        }
        return letters >= 2 ? core : nil
    }

    /// Gregorian calendar in the phone's time zone, so day keys don't change with the calendar setting.
    static func calendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        return cal
    }

    /// "yyyy-MM-dd" in local time.
    static func dayKey(_ date: Date) -> String {
        let c = calendar().dateComponents([.year, .month, .day], from: date)
        return pad(c.year ?? 0, 4) + "-" + pad(c.month ?? 0, 2) + "-" + pad(c.day ?? 0, 2)
    }

    private static func stamp(_ date: Date) -> String {
        let c = calendar().dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return pad(c.year ?? 0, 4) + pad(c.month ?? 0, 2) + pad(c.day ?? 0, 2) + "-"
            + pad(c.hour ?? 0, 2) + pad(c.minute ?? 0, 2) + pad(c.second ?? 0, 2)
    }

    private static func pad(_ n: Int, _ width: Int) -> String {
        let s = String(n)
        return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
    }
}

// MARK: - Snapshot

extension TypingStats {
    /// A read-only copy of the stats for the app's UI.
    struct Snapshot {
        struct Word: Identifiable, Hashable {
            let word: String
            let count: Int
            var id: String { word }
        }

        struct Day: Identifiable {
            let key: String
            let date: Date
            let typed: Int
            let dictated: Int
            let swiped: Int
            let characters: Int
            let fixes: Int
            let undos: Int
            let backspaces: Int
            let activeSeconds: Double
            var id: String { key }
            var words: Int { typed + dictated }
        }

        /// Every stored word, most used first.
        let words: [Word]
        /// Words (typed and dictated) by hour of day, index 0 = midnight.
        let hours: [Int]
        /// Words (typed and dictated) by weekday, index 0 = Sunday ... 6 = Saturday.
        let weekdays: [Int]
        let totalTyped: Int
        let totalDictated: Int
        let totalSwiped: Int
        let totalCharacters: Int
        let totalFixes: Int
        let totalUndos: Int
        let totalBackspaces: Int
        let activeSeconds: Double
        /// Typed words per minute of active typing, once there's enough to go on.
        let averageWPM: Double?
        /// Fastest burst of at least 10 words.
        let bestWPM: Double?
        let currentStreak: Int
        let longestStreak: Int
        let trackingSince: Date
        let today: Day

        private let dayTable: [String: Day]

        var totalWords: Int { totalTyped + totalDictated }
        var isEmpty: Bool { totalWords == 0 && totalCharacters == 0 }
        /// Share of all words that were dictated, 0...1.
        var dictatedShare: Double { totalWords == 0 ? 0 : Double(totalDictated) / Double(totalWords) }

        fileprivate init(store: Store, now: Date) {
            let cal = TypingStats.calendar()
            let todayKey = TypingStats.dayKey(now)
            let yesterdayKey = cal.date(byAdding: .day, value: -1, to: now).map(TypingStats.dayKey)

            words = store.words
                .map { Word(word: $0.key, count: $0.value) }
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0.word < $1.word }
            hours = store.hours
            weekdays = store.weekdays
            totalTyped = store.totals.typed
            totalDictated = store.totals.dictated
            totalSwiped = store.totals.swiped
            totalCharacters = store.totals.characters
            totalFixes = store.totals.fixes
            totalUndos = store.totals.undos
            totalBackspaces = store.totals.backspaces
            activeSeconds = store.totals.activeSeconds
            averageWPM = store.totals.activeSeconds >= 30 && store.totals.typed > 0
                ? Double(store.totals.typed) / (store.totals.activeSeconds / 60) : nil
            bestWPM = store.bestWPM > 0 ? store.bestWPM : nil
            if let last = store.streakLastDay, last == todayKey || last == yesterdayKey {
                currentStreak = store.streakCurrent
            } else {
                currentStreak = 0
            }
            longestStreak = store.streakLongest
            trackingSince = Date(timeIntervalSince1970: store.createdAt)

            var table: [String: Day] = [:]
            for (key, d) in store.days {
                table[key] = Day(key: key, date: now, typed: d.typed, dictated: d.dictated, swiped: d.swiped,
                                 characters: d.characters, fixes: d.fixes, undos: d.undos,
                                 backspaces: d.backspaces, activeSeconds: d.activeSeconds)
            }
            dayTable = table
            let start = cal.startOfDay(for: now)
            today = Snapshot.day(in: table, key: todayKey, date: start)
        }

        /// Totals for the day that contains `date` (zeros if nothing was typed).
        func day(on date: Date) -> Day {
            let start = TypingStats.calendar().startOfDay(for: date)
            return Snapshot.day(in: dayTable, key: TypingStats.dayKey(date), date: start)
        }

        /// The last `count` days, oldest first, ending today, with zeros for quiet days.
        func lastDays(_ count: Int, endingAt now: Date = Date()) -> [Day] {
            let cal = TypingStats.calendar()
            let today = cal.startOfDay(for: now)
            var result: [Day] = []
            for back in stride(from: count - 1, through: 0, by: -1) {
                if let date = cal.date(byAdding: .day, value: -back, to: today) {
                    result.append(day(on: date))
                }
            }
            return result
        }

        /// The most used words, optionally leaving out common filler words.
        func topWords(_ limit: Int, hidingFiller: Bool) -> [Word] {
            var result: [Word] = []
            for w in words {
                if hidingFiller && Snapshot.fillerWords.contains(w.word) { continue }
                result.append(w)
                if result.count >= limit { break }
            }
            return result
        }

        static let fillerWords: Set<String> = [
            "the", "a", "an", "and", "to", "of", "i", "it", "is", "you", "that", "in", "for", "on", "my", "me",
            "be", "was", "are", "at", "as", "so", "but", "or", "if", "we", "do", "not", "this", "with", "have",
            "just", "it's", "i'm", "im", "its", "he", "she", "they", "them", "her", "his", "your", "our", "us",
            "from", "by", "up", "out", "no", "yes", "can", "will", "what", "all", "about", "there", "then",
            "than", "too", "am", "been", "had", "has", "did", "don't", "dont", "get", "got", "like", "oh", "ok",
            "okay", "um", "uh", "yeah", "also", "would", "could", "should", "into", "when", "how", "which",
        ]

        private static func day(in table: [String: Day], key: String, date: Date) -> Day {
            if let d = table[key] {
                return Day(key: key, date: date, typed: d.typed, dictated: d.dictated, swiped: d.swiped,
                           characters: d.characters, fixes: d.fixes, undos: d.undos,
                           backspaces: d.backspaces, activeSeconds: d.activeSeconds)
            }
            return Day(key: key, date: date, typed: 0, dictated: 0, swiped: 0, characters: 0, fixes: 0,
                       undos: 0, backspaces: 0, activeSeconds: 0)
        }
    }
}

// MARK: - File format

/// On-disk format. Every field decodes with a default, so missing or new fields never make a file unreadable.
/// Bump `currentVersion` when the meaning of a field changes, and keep reading the old ones.
private struct Store: Codable {
    static let currentVersion = 1

    var version: Int = Store.currentVersion
    /// Changes on Reset, so a keyboard holding old counts knows to drop them.
    var epoch: String = UUID().uuidString
    var createdAt: Double = Date().timeIntervalSince1970
    var words: [String: Int] = [:]
    var hours: [Int] = Array(repeating: 0, count: 24)
    var weekdays: [Int] = Array(repeating: 0, count: 7)
    var days: [String: StoredDay] = [:]
    var totals = StoredTotals()
    var bestWPM: Double = 0
    var streakCurrent: Int = 0
    var streakLongest: Int = 0
    var streakLastDay: String?

    enum CodingKeys: String, CodingKey {
        case version, epoch, createdAt, words, hours, weekdays, days, totals, bestWPM
        case streakCurrent, streakLongest, streakLastDay
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        epoch = (try? c.decodeIfPresent(String.self, forKey: .epoch)) ?? UUID().uuidString
        createdAt = (try? c.decodeIfPresent(Double.self, forKey: .createdAt)) ?? Date().timeIntervalSince1970
        words = (try? c.decodeIfPresent([String: Int].self, forKey: .words)) ?? [:]
        hours = Store.fixed((try? c.decodeIfPresent([Int].self, forKey: .hours)) ?? [], count: 24)
        weekdays = Store.fixed((try? c.decodeIfPresent([Int].self, forKey: .weekdays)) ?? [], count: 7)
        days = (try? c.decodeIfPresent([String: StoredDay].self, forKey: .days)) ?? [:]
        totals = (try? c.decodeIfPresent(StoredTotals.self, forKey: .totals)) ?? StoredTotals()
        bestWPM = (try? c.decodeIfPresent(Double.self, forKey: .bestWPM)) ?? 0
        streakCurrent = (try? c.decodeIfPresent(Int.self, forKey: .streakCurrent)) ?? 0
        streakLongest = (try? c.decodeIfPresent(Int.self, forKey: .streakLongest)) ?? 0
        streakLastDay = (try? c.decodeIfPresent(String.self, forKey: .streakLastDay)) ?? nil
    }

    private static func fixed(_ values: [Int], count: Int) -> [Int] {
        if values.count == count { return values }
        if values.count > count { return Array(values.prefix(count)) }
        return values + Array(repeating: 0, count: count - values.count)
    }

    /// Adds counts made while the file couldn't be read.
    mutating func absorb(_ other: Store) {
        for (w, n) in other.words { words[w, default: 0] += n }
        for i in hours.indices where other.hours.indices.contains(i) { hours[i] += other.hours[i] }
        for i in weekdays.indices where other.weekdays.indices.contains(i) { weekdays[i] += other.weekdays[i] }
        for (key, d) in other.days { days[key, default: StoredDay()].add(d) }
        totals.add(other.totals)
        bestWPM = max(bestWPM, other.bestWPM)
        streakLongest = max(streakLongest, other.streakLongest)
        if let theirs = other.streakLastDay, theirs > (streakLastDay ?? "") {
            // Continue the saved streak if the new activity follows it; otherwise take the new one.
            let cal = TypingStats.calendar()
            var continued = false
            if let mine = streakLastDay, let mineDate = Store.date(fromKey: mine, cal),
               let next = cal.date(byAdding: .day, value: 1, to: mineDate) {
                continued = TypingStats.dayKey(next) == theirs
            }
            streakCurrent = continued ? streakCurrent + other.streakCurrent : other.streakCurrent
            streakLastDay = theirs
            streakLongest = max(streakLongest, streakCurrent)
        }
    }

    private static func date(fromKey key: String, _ cal: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var comps = DateComponents()
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        comps.hour = 12
        return cal.date(from: comps)
    }
}

private struct StoredTotals: Codable {
    var typed = 0
    var dictated = 0
    var swiped = 0
    var characters = 0
    var fixes = 0
    var undos = 0
    var backspaces = 0
    var activeSeconds: Double = 0

    enum CodingKeys: String, CodingKey {
        case typed, dictated, swiped, characters, fixes, undos, backspaces, activeSeconds
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        typed = (try? c.decodeIfPresent(Int.self, forKey: .typed)) ?? 0
        dictated = (try? c.decodeIfPresent(Int.self, forKey: .dictated)) ?? 0
        swiped = (try? c.decodeIfPresent(Int.self, forKey: .swiped)) ?? 0
        characters = (try? c.decodeIfPresent(Int.self, forKey: .characters)) ?? 0
        fixes = (try? c.decodeIfPresent(Int.self, forKey: .fixes)) ?? 0
        undos = (try? c.decodeIfPresent(Int.self, forKey: .undos)) ?? 0
        backspaces = (try? c.decodeIfPresent(Int.self, forKey: .backspaces)) ?? 0
        activeSeconds = (try? c.decodeIfPresent(Double.self, forKey: .activeSeconds)) ?? 0
    }

    mutating func add(_ o: StoredTotals) {
        typed += o.typed
        dictated += o.dictated
        swiped += o.swiped
        characters += o.characters
        fixes += o.fixes
        undos += o.undos
        backspaces += o.backspaces
        activeSeconds += o.activeSeconds
    }
}

private struct StoredDay: Codable {
    var typed = 0
    var dictated = 0
    var swiped = 0
    var characters = 0
    var fixes = 0
    var undos = 0
    var backspaces = 0
    var activeSeconds: Double = 0

    enum CodingKeys: String, CodingKey {
        case typed, dictated, swiped, characters, fixes, undos, backspaces, activeSeconds
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        typed = (try? c.decodeIfPresent(Int.self, forKey: .typed)) ?? 0
        dictated = (try? c.decodeIfPresent(Int.self, forKey: .dictated)) ?? 0
        swiped = (try? c.decodeIfPresent(Int.self, forKey: .swiped)) ?? 0
        characters = (try? c.decodeIfPresent(Int.self, forKey: .characters)) ?? 0
        fixes = (try? c.decodeIfPresent(Int.self, forKey: .fixes)) ?? 0
        undos = (try? c.decodeIfPresent(Int.self, forKey: .undos)) ?? 0
        backspaces = (try? c.decodeIfPresent(Int.self, forKey: .backspaces)) ?? 0
        activeSeconds = (try? c.decodeIfPresent(Double.self, forKey: .activeSeconds)) ?? 0
    }

    mutating func add(_ o: StoredDay) {
        typed += o.typed
        dictated += o.dictated
        swiped += o.swiped
        characters += o.characters
        fixes += o.fixes
        undos += o.undos
        backspaces += o.backspaces
        activeSeconds += o.activeSeconds
    }
}
