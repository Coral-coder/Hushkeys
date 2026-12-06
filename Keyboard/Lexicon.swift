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

    static func load() -> Lexicon? {
        guard let url = Bundle.main.url(forResource: "words_en", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return Lexicon(text: text)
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
        for (index, word) in words.enumerated() {
            let lower = word.lowercased()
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

/// Words and word pairs learned from your own typing, kept on the phone in the App Group.
@MainActor
final class LearnedStore {
    private struct Saved: Codable {
        var counts: [String: Int] = [:]
        var forms: [String: String] = [:]
        var pairs: [String: [String: Int]] = [:]
    }

    private var saved = Saved()
    private var dirty = false

    init() { reload() }

    func reload() {
        if let data = try? Data(contentsOf: Prefs.learnedWordsURL),
           let value = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = value
        } else {
            saved = Saved()
        }
    }

    /// A word you've typed and kept at least twice, or put back after autocorrect changed it.
    func knows(_ word: String) -> Bool { (saved.counts[word.lowercased()] ?? 0) >= 2 }

    func form(of word: String) -> String? { saved.forms[word.lowercased()] }

    /// Learned words treated like dictionary words: each use counts for a little more.
    var knownWords: [(String, Float)] {
        saved.counts.compactMap { key, count in
            guard count >= 2, let form = saved.forms[key] else { return nil }
            return (form, 4.0 + min(2.5, log10(Float(count)) * 1.5))
        }
    }

    func note(_ word: String, after previous: String?) {
        let key = word.lowercased()
        guard key.count < 40, key.rangeOfCharacter(from: .letters) != nil else { return }
        saved.counts[key, default: 0] += 1
        saved.forms[key] = word
        if let previous {
            saved.pairs[previous.lowercased(), default: [:]][key, default: 0] += 1
        }
        trim()
        dirty = true
    }

    /// You undid an autocorrect: keep this word as typed from now on.
    func approve(_ word: String) {
        let key = word.lowercased()
        saved.counts[key] = max(2, saved.counts[key] ?? 0)
        saved.forms[key] = word
        dirty = true
    }

    /// Words you've often typed after `previous`, most often first.
    func predictions(after previous: String, limit: Int) -> [String] {
        guard let next = saved.pairs[previous.lowercased()] else { return [] }
        return next.filter { $0.value >= 2 }
            .sorted { $0.value > $1.value }
            .prefix(limit)
            .compactMap { saved.forms[$0.key] }
    }

    func save() {
        guard dirty, let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: Prefs.learnedWordsURL, options: .atomic)
        dirty = false
    }

    private func trim() {
        if saved.counts.count > 4000 {
            for (key, _) in saved.counts.sorted(by: { $0.value < $1.value }).prefix(500) {
                saved.counts[key] = nil
                saved.forms[key] = nil
            }
        }
        if saved.pairs.count > 3000 {
            let keep = Set(saved.pairs.sorted { $0.value.values.reduce(0, +) > $1.value.values.reduce(0, +) }
                .prefix(2500).map(\.key))
            saved.pairs = saved.pairs.filter { keep.contains($0.key) }
        }
    }
}
