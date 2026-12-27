import Foundation

/// The English word list the keyboard ranks with: about 50,000 words with how common each is.
/// Built from wordfreq's usage data and checked against SCOWL's dictionary (see Design/wordlist).
final class Lexicon: @unchecked Sendable {
    /// Display forms ("I'm", "Florida", "NASA"), most common first.
    let words: [String]
    /// How common each word is, on the Zipf scale (7 is "the"-common, 3 is rare).
    let zipf: [Float]
    private let indexByLower: [String: Int]
    /// "dont" -> "don't", "im" -> "I'm".
    private let indexByBare: [String: Int]
    /// Lowercase forms sorted alphabetically, for prefix completion.
    private let sortedLower: [(String, Int)]
    /// Word indices by first and last letter, for swipe decoding.
    private let byEnds: [Int: [Int32]]
    /// Which words tend to follow which. Set once, by load().
    private(set) var bigrams: Bigrams?
    /// The pretrained letter model, for spotting typos. Set once, by load().
    private(set) var letters: CharModel?
    /// How common each first letter is across the list (log10 of summed word use, a to z), worked out once.
    private let firstLetterOdds: [Float]

    /// One word list per process. iOS can keep two keyboards alive at once, and each built its own copy.
    nonisolated(unsafe) private static var loaded: Lexicon?
    private static let loadLock = NSLock()

    static func load() -> Lexicon? {
        loadLock.lock()
        defer { loadLock.unlock() }
        if let loaded { return loaded }
        guard let url = Bundle.main.url(forResource: "words_en", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let lexicon = Lexicon(text: text)
        lexicon.bigrams = Bigrams.load()
        lexicon.letters = CharModel.load()
        loaded = lexicon
        return lexicon
    }

    init(text: String) {
        var words: [String] = []
        var zipf: [Float] = []
        words.reserveCapacity(50_000)
        zipf.reserveCapacity(50_000)
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count == 2, let value = Float(parts[1]) else { continue }
            words.append(String(parts[0]))
            zipf.append(value / 100)
        }
        var byLower: [String: Int] = [:]
        var byBare: [String: Int] = [:]
        var byEnds: [Int: [Int32]] = [:]
        byLower.reserveCapacity(words.count)
        var sorted: [(String, Int)] = []
        sorted.reserveCapacity(words.count)
        var first = [Float](repeating: 0, count: 26)
        for (index, word) in words.enumerated() {
            let lower = word.lowercased()
            if let b = lower.utf8.first, b >= 97, b <= 122 { first[Int(b) - 97] += pow(10, zipf[index]) }
            if byLower[lower] == nil { byLower[lower] = index }
            sorted.append((lower, index))
            if lower.contains("'") {
                let bare = lower.replacingOccurrences(of: "'", with: "")
                if byBare[bare] == nil { byBare[bare] = index }
            }
            if let key = Lexicon.endsKey(lower) { byEnds[key, default: []].append(Int32(index)) }
        }
        sorted.sort { $0.0 < $1.0 }
        self.words = words
        self.zipf = zipf
        self.indexByLower = byLower
        self.indexByBare = byBare
        self.sortedLower = sorted
        self.byEnds = byEnds
        self.firstLetterOdds = first.map { log10(max($0, 1)) }
    }

    /// How likely each letter a to z is to come next after `prefix` (lowercase), as log10 of the summed use of
    /// the words that continue that way, or nil when no word in the list starts with `prefix`. For growing the
    /// likely keys' touch areas a little. A binary search, then one pass over the words with that prefix
    /// (after one letter a few thousand, after two or three a few hundred), reading bytes, nothing stored.
    func nextLetterOdds(after prefix: String) -> [Float]? {
        if prefix.isEmpty { return firstLetterOdds }
        let n = prefix.utf8.count
        var low = 0, high = sortedLower.count
        while low < high {
            let mid = (low + high) / 2
            if sortedLower[mid].0 < prefix { low = mid + 1 } else { high = mid }
        }
        var weight = [Float](repeating: 0, count: 26)
        var found = false
        var i = low
        while i < sortedLower.count, i - low < 20_000 {
            let entry = sortedLower[i]
            guard entry.0.hasPrefix(prefix) else { break }
            let bytes = entry.0.utf8
            if bytes.count > n {
                let b = bytes[bytes.index(bytes.startIndex, offsetBy: n)]
                if b >= 97, b <= 122 { weight[Int(b) - 97] += pow(10, zipf[entry.1]); found = true }
            }
            i += 1
        }
        return found ? weight.map { log10(max($0, 1)) } : nil
    }

    static func endsKey(_ lower: String) -> Int? {
        let letters = lower.unicodeScalars.filter { $0.value >= 97 && $0.value <= 122 }
        guard let first = letters.first, let last = letters.last, letters.count >= 2 else { return nil }
        return Int(first.value) * 128 + Int(last.value)
    }

    func index(of word: String) -> Int? { indexByLower[word.lowercased()] }
    func contains(_ word: String) -> Bool { indexByLower[word.lowercased()] != nil }
    func frequency(of word: String) -> Float? { index(of: word).map { zipf[$0] } }

    /// The word with its apostrophe put back, if that's a known word: "dont" -> "don't".
    func withApostrophe(_ word: String) -> String? {
        indexByBare[word.lowercased()].map { words[$0] }
    }

    func words(first: Character, last: Character) -> [Int32] {
        guard let f = first.asciiValue, let l = last.asciiValue else { return [] }
        return byEnds[Int(f) * 128 + Int(l)] ?? []
    }

    /// The most common words that start with `prefix`, not counting the prefix itself, as word numbers.
    func completionIndices(of prefix: String, limit: Int) -> [Int] {
        let lower = prefix.lowercased()
        guard !lower.isEmpty else { return [] }
        var low = 0, high = sortedLower.count
        while low < high {
            let mid = (low + high) / 2
            if sortedLower[mid].0 < lower { low = mid + 1 } else { high = mid }
        }
        var found: [Int] = []
        var i = low
        while i < sortedLower.count, sortedLower[i].0.hasPrefix(lower), found.count < 8000 {
            if sortedLower[i].0 != lower { found.append(sortedLower[i].1) }
            i += 1
        }
        return Array(found.sorted().prefix(limit))
    }

    /// The most common words that start with `prefix`, not counting the prefix itself.
    func completions(of prefix: String, limit: Int) -> [String] {
        let lower = prefix.lowercased()
        guard !lower.isEmpty else { return [] }
        var low = 0, high = sortedLower.count
        while low < high {
            let mid = (low + high) / 2
            if sortedLower[mid].0 < lower { low = mid + 1 } else { high = mid }
        }
        var found: [Int] = []
        var i = low
        while i < sortedLower.count, sortedLower[i].0.hasPrefix(lower), found.count < 8000 {
            if sortedLower[i].0 != lower { found.append(sortedLower[i].1) }
            i += 1
        }
        // Lower index means more common.
        return found.sorted().prefix(limit).map { words[$0] }
    }
}

/// Words, word pairs and word triples learned from your own typing, kept on the phone in the App Group.
@MainActor
final class LearnedStore {
    /// Stands for "start of a sentence" in pairs, so sentence openers can be predicted.
    static let start = "^"

    private struct Saved: Codable {
        var counts: [String: Int] = [:]
        var forms: [String: String] = [:]
        var pairs: [String: [String: Int]] = [:]
        /// "previous before" -> next word -> count.
        var triples: [String: [String: Int]] = [:]
        /// Words you put back after autocorrect changed them, or picked as typed from the suggestions: always yours.
        var kept: [String] = []

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            counts = try c.decodeIfPresent([String: Int].self, forKey: .counts) ?? [:]
            forms = try c.decodeIfPresent([String: String].self, forKey: .forms) ?? [:]
            pairs = try c.decodeIfPresent([String: [String: Int]].self, forKey: .pairs) ?? [:]
            triples = try c.decodeIfPresent([String: [String: Int]].self, forKey: .triples) ?? [:]
            kept = try c.decodeIfPresent([String].self, forKey: .kept) ?? []
        }
    }

    private var saved = Saved()
    private var dirty = false
    private var totalCount = 0
    private var pairTotals: [String: Int] = [:]
    private var tripleTotals: [String: Int] = [:]
    private var keptSet = Set<String>()
    /// Typing settings: how many times a word the list doesn't have has to be typed and left as typed before
    /// autocorrect treats it as yours. A slip typed fast and never fixed gets counted too, so two wasn't enough.
    var ownAfter = 5
    /// Goes up whenever the learned words change, so lists built from them know to rebuild.
    private(set) var revision = 0

    init() { reload() }

    /// When the saved file was last written, so opening the keyboard reads it again only if it changed.
    private var loadedDate: Date?

    func reload() {
        let date = (try? FileManager.default.attributesOfItem(atPath: Prefs.learnedWordsURL.path))?[.modificationDate] as? Date
        if let loadedDate, loadedDate == date { return }
        loadedDate = date
        if let data = try? Data(contentsOf: Prefs.learnedWordsURL),
           let value = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = value
        } else {
            saved = Saved()
        }
        recount()
    }

    private func recount() {
        totalCount = saved.counts.values.reduce(0, +)
        pairTotals = saved.pairs.mapValues { $0.values.reduce(0, +) }
        tripleTotals = saved.triples.mapValues { $0.values.reduce(0, +) }
        keptSet = Set(saved.kept)
        revision += 1
    }

    /// A word you've typed and kept at least twice, or put back after autocorrect changed it.
    func knows(_ word: String) -> Bool { (saved.counts[word.lowercased()] ?? 0) >= 2 }

    /// A word you put back after a fix or picked as typed: always left alone.
    func isKept(_ word: String) -> Bool { keptSet.contains(word.lowercased()) }

    /// A word autocorrect treats as yours: one you kept, or one typed and left as typed `ownAfter` times.
    func owns(_ word: String) -> Bool {
        let key = word.lowercased()
        return keptSet.contains(key) || (saved.counts[key] ?? 0) >= max(2, ownAfter)
    }

    /// Every word you own (see `owns`), lowercase.
    var ownWords: [String] {
        let uses = max(2, ownAfter)
        return saved.counts.compactMap { key, count in count >= uses || keptSet.contains(key) ? key : nil }
    }

    func form(of word: String) -> String? { saved.forms[word.lowercased()] }

    /// How often you've used `word`, as a share of everything you've typed.
    func share(of word: String) -> Float {
        guard totalCount > 0, let count = saved.counts[word.lowercased()] else { return 0 }
        return Float(count) / Float(totalCount)
    }

    /// Learned words treated like dictionary words: each use counts for a little more.
    var knownWords: [(String, Float)] {
        saved.counts.compactMap { key, count in
            guard count >= 2, let form = saved.forms[key] else { return nil }
            return (form, 4.0 + min(2.5, log10(Float(count)) * 1.5))
        }
    }

    /// Learned words starting with `prefix` (lowercase keys).
    func words(startingWith prefix: String) -> [String] {
        let lower = prefix.lowercased()
        return saved.counts.keys.filter { $0.hasPrefix(lower) && $0 != lower }
    }

    /// How often you've followed `previous` with `word`, and how often you've typed anything after it.
    func pair(_ previous: String, _ word: String) -> (count: Int, total: Int) {
        let key = previous.lowercased()
        return (saved.pairs[key]?[word.lowercased()] ?? 0, pairTotals[key] ?? 0)
    }

    /// The same for the two words before.
    func triple(_ previous2: String, _ previous: String, _ word: String) -> (count: Int, total: Int) {
        let key = previous2.lowercased() + " " + previous.lowercased()
        return (saved.triples[key]?[word.lowercased()] ?? 0, tripleTotals[key] ?? 0)
    }

    /// Words you've typed after `previous` (and after `previous2 previous`), lowercase keys.
    func followers(of previous: String, before previous2: String?) -> [String] {
        var result = Array((saved.pairs[previous.lowercased()] ?? [:]).keys)
        if let previous2, let more = saved.triples[previous2.lowercased() + " " + previous.lowercased()] {
            result += more.keys.filter { !result.contains($0) }
        }
        return result
    }

    func note(_ word: String, after previous: String?, before previous2: String? = nil) {
        let key = word.lowercased()
        guard key.count < 40, key.rangeOfCharacter(from: .letters) != nil else { return }
        saved.counts[key, default: 0] += 1
        totalCount += 1
        // Keep the capitals you use mid-sentence; a capital at a sentence start doesn't count.
        if previous != nil || saved.forms[key] == nil { saved.forms[key] = word }
        let before = (previous ?? Self.start).lowercased()
        saved.pairs[before, default: [:]][key, default: 0] += 1
        pairTotals[before, default: 0] += 1
        if let previous, let previous2 {
            let tripleKey = previous2.lowercased() + " " + previous.lowercased()
            saved.triples[tripleKey, default: [:]][key, default: 0] += 1
            tripleTotals[tripleKey, default: 0] += 1
        }
        trim()
        dirty = true
        revision += 1
    }

    /// Takes back one `note`, for a word the word after it then fixed: the slip isn't counted as a word of yours.
    func unnote(_ word: String, after previous: String?, before previous2: String? = nil) {
        let key = word.lowercased()
        func lower(_ value: inout [String: Int], _ k: String) -> Bool {
            guard let count = value[k], count > 0 else { return false }
            if count == 1 { value[k] = nil } else { value[k] = count - 1 }
            return true
        }
        guard lower(&saved.counts, key) else { return }
        totalCount = max(0, totalCount - 1)
        if saved.counts[key] == nil { saved.forms[key] = nil }
        let before = (previous ?? Self.start).lowercased()
        if lower(&saved.pairs[before, default: [:]], key) { pairTotals[before] = max(0, (pairTotals[before] ?? 1) - 1) }
        if saved.pairs[before]?.isEmpty == true { saved.pairs[before] = nil }
        if let previous, let previous2 {
            let tripleKey = previous2.lowercased() + " " + previous.lowercased()
            if lower(&saved.triples[tripleKey, default: [:]], key) {
                tripleTotals[tripleKey] = max(0, (tripleTotals[tripleKey] ?? 1) - 1)
            }
            if saved.triples[tripleKey]?.isEmpty == true { saved.triples[tripleKey] = nil }
        }
        dirty = true
        revision += 1
    }

    /// You undid an autocorrect: keep this word as typed from now on.
    func approve(_ word: String) {
        let key = word.lowercased()
        let old = saved.counts[key] ?? 0
        let count = max(2, old)
        saved.counts[key] = count
        saved.forms[key] = word
        if keptSet.insert(key).inserted { saved.kept.append(key) }
        // Only this word's count changed: adjust the total instead of adding up every word, pair and triple
        // again (this runs on the backspace that undoes an autocorrect).
        totalCount += count - old
        dirty = true
        revision += 1
    }

    func save() {
        guard dirty, let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: Prefs.learnedWordsURL, options: .atomic)
        loadedDate = (try? FileManager.default.attributesOfItem(atPath: Prefs.learnedWordsURL.path))?[.modificationDate] as? Date
        dirty = false
    }

    private func trim() {
        var changed = false
        if saved.counts.count > 6000 {
            for (key, _) in saved.counts.sorted(by: { $0.value < $1.value }).prefix(700) {
                saved.counts[key] = nil
                saved.forms[key] = nil
            }
            changed = true
        }
        if saved.pairs.count > 4000 {
            // Ranked by the totals already kept for each word, not by adding them up again in every comparison.
            let keep = Set(saved.pairs.keys.sorted { (pairTotals[$0] ?? 0) > (pairTotals[$1] ?? 0) }
                .prefix(3400))
            saved.pairs = saved.pairs.filter { keep.contains($0.key) }
            changed = true
        }
        if saved.triples.count > 6000 {
            let keep = Set(saved.triples.keys.sorted { (tripleTotals[$0] ?? 0) > (tripleTotals[$1] ?? 0) }
                .prefix(5000))
            saved.triples = saved.triples.filter { keep.contains($0.key) }
            changed = true
        }
        if changed { recount() }
    }
}
