import Foundation

/// One emoji in the panel, with its skin tone versions when it has them.
struct EmojiItem: Hashable, Sendable {
    let emoji: String
    let name: String
    /// Skin tone versions, without the plain one. Empty when it has none.
    let tones: [String]
}

struct EmojiCategory: Identifiable, Sendable {
    let id: String
    let items: [EmojiItem]
}

/// Every emoji, by category. Read from Keyboard/Resources/emoji.txt (made from Unicode's emoji-test.txt by
/// Design/emoji/make_emoji.py; see EMOJI.md). If that file is missing or unreadable, a plainer list is built
/// from the Unicode data built into iOS: single emoji and flags only, no categories, no ZWJ sequences.
/// Loaded once, the first time the emoji section opens, off the main thread.
enum EmojiCatalog {
    struct Loaded: Sendable {
        var categories: [EmojiCategory]
        /// False when the bundled list was missing and the plainer one was built instead.
        var fromFile: Bool
    }

    static let recentsID = "recents"
    static let recentLimit = 32
    static let order = ["smileys", "people", "animals", "food", "travel", "activities", "objects", "symbols", "flags"]

    /// Swift makes this once, on first use, safely from any thread.
    static let shared: Loaded = load()

    static func title(_ id: String) -> String {
        switch id {
        case recentsID: return "Frequently used"
        case "smileys": return "Smileys and emotion"
        case "people": return "People and body"
        case "animals": return "Animals and nature"
        case "food": return "Food and drink"
        case "travel": return "Travel and places"
        case "activities": return "Activities"
        case "objects": return "Objects"
        case "symbols": return "Symbols"
        case "flags": return "Flags"
        default: return "All emoji"
        }
    }

    static func icon(_ id: String) -> String {
        switch id {
        case recentsID: return "clock"
        case "smileys": return "face.smiling"
        case "people": return "hand.raised"
        case "animals": return "pawprint"
        case "food": return "fork.knife"
        case "travel": return "car"
        case "activities": return "soccerball"
        case "objects": return "lightbulb"
        case "symbols": return "heart"
        case "flags": return "flag"
        default: return "square.grid.2x2"
        }
    }

    // MARK: Search

    /// Emoji matching `query`: curated synonym/slang/phrase hits (`EmojiWords`) first, then Unicode names
    /// starting with the query, then Unicode names containing every query word (or its stem). At most `limit`.
    static func search(_ query: String, in loaded: Loaded, limit: Int = 150) -> [EmojiItem] {
        let words = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return [] }
        let whole = words.joined(separator: " ")

        var seen = Set<String>()
        var curated: [EmojiItem] = []
        let curatedHits = EmojiWords.search(query, limit: min(40, limit))
        if !curatedHits.isEmpty {
            let stripVS: (String) -> String = { $0.replacingOccurrences(of: "\u{FE0F}", with: "") }
            var byGlyph: [String: EmojiItem] = [:]
            for category in loaded.categories {
                for item in category.items {
                    let k = stripVS(item.emoji)
                    if byGlyph[k] == nil { byGlyph[k] = item }
                }
            }
            for glyph in curatedHits {
                if let item = byGlyph[stripVS(glyph)], seen.insert(item.emoji).inserted {
                    curated.append(item)
                    if curated.count >= limit { return curated }
                }
            }
        }

        let wordVariants: [[String]] = words.map { w in
            let norm = EmojiWords.normalize(w)
            return norm.isEmpty ? [w] : ([w, norm] + EmojiWords.stems(of: norm))
        }
        var starts: [EmojiItem] = []
        var others: [EmojiItem] = []
        for category in loaded.categories {
            for item in category.items {
                guard !seen.contains(item.emoji) else { continue }
                let name = item.name
                let matches = wordVariants.allSatisfy { variants in variants.contains(where: { name.contains($0) }) }
                guard matches else { continue }
                if name.hasPrefix(whole) { starts.append(item) } else { others.append(item) }
                if curated.count + starts.count >= limit { return Array((curated + starts).prefix(limit)) }
            }
        }
        return Array((curated + starts + others).prefix(limit))
    }

    // MARK: Loading

    private static func load() -> Loaded {
        if let url = Bundle.main.url(forResource: "emoji", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            let categories = parse(text)
            if !categories.isEmpty { return Loaded(categories: categories, fromFile: true) }
        }
        return Loaded(categories: fromUnicodeData(), fromFile: false)
    }

    /// See Design/emoji/make_emoji.py for the format.
    static func parse(_ text: String) -> [EmojiCategory] {
        var categories: [EmojiCategory] = []
        var id: String?
        var items: [EmojiItem] = []
        func finish() {
            if let id, !items.isEmpty { categories.append(EmojiCategory(id: id, items: items)) }
            items = []
        }
        for line in text.split(whereSeparator: { $0.isNewline }) {
            if line.hasPrefix("#") { continue }
            if line.hasPrefix("@") {
                finish()
                id = String(line.dropFirst())
                continue
            }
            guard id != nil else { continue }
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 2, !parts[0].isEmpty else { continue }
            let tones = parts.count >= 3 ? parts[2].split(separator: " ").map(String.init) : []
            items.append(EmojiItem(emoji: String(parts[0]), name: String(parts[1]), tones: tones))
        }
        finish()
        return categories
    }

    /// The plainer list: every single-character emoji iOS knows, by code point, with names from Unicode,
    /// skin tones for those that take them, and a flag for each country and region code.
    private static func fromUnicodeData() -> [EmojiCategory] {
        let toneValues: [UInt32] = [0x1F3FB, 0x1F3FC, 0x1F3FD, 0x1F3FE, 0x1F3FF]
        let ranges: [ClosedRange<UInt32>] = [0x00A9...0x00AE, 0x203C...0x3299, 0x1F000...0x1FAFF]
        var items: [EmojiItem] = []
        for range in ranges {
            for value in range {
                guard let scalar = Unicode.Scalar(value) else { continue }
                let properties = scalar.properties
                guard properties.isEmoji, !properties.isEmojiModifier else { continue }
                // Regional indicator letters (they make flags) and the hair swatches aren't emoji on their own.
                if (0x1F1E6...0x1F1FF).contains(value) || (0x1F9B0...0x1F9B3).contains(value) { continue }
                guard let name = properties.name?.lowercased(), !name.isEmpty else { continue }
                let plain = String(Character(scalar))
                let emoji = properties.isEmojiPresentation ? plain : plain + "\u{FE0F}"
                var tones: [String] = []
                if properties.isEmojiModifierBase {
                    for tone in toneValues {
                        if let modifier = Unicode.Scalar(tone) { tones.append(plain + String(Character(modifier))) }
                    }
                }
                items.append(EmojiItem(emoji: emoji, name: name, tones: tones))
            }
        }
        var flags: [EmojiItem] = []
        for region in Locale.Region.isoRegions {
            let code = region.identifier.uppercased()
            let letters = Array(code.unicodeScalars)
            guard letters.count == 2, letters.allSatisfy({ $0.value >= 65 && $0.value <= 90 }) else { continue }
            var flag = ""
            for letter in letters {
                if let indicator = Unicode.Scalar(0x1F1E6 + letter.value - 65) { flag.unicodeScalars.append(indicator) }
            }
            guard flag.unicodeScalars.count == 2 else { continue }
            let place = Locale.current.localizedString(forRegionCode: code) ?? code
            flags.append(EmojiItem(emoji: flag, name: "flag: " + place.lowercased(), tones: []))
        }
        flags.sort { $0.name < $1.name }
        var categories: [EmojiCategory] = []
        if !items.isEmpty { categories.append(EmojiCategory(id: "all", items: items)) }
        if !flags.isEmpty { categories.append(EmojiCategory(id: "flags", items: flags)) }
        return categories
    }
}

/// Emoji by the words and 2-word phrases in their Unicode names, for suggestions the curated list (`EmojiWords`)
/// doesn't cover: "pizza" -> 🍕, "giraffe" -> 🦒, "japan" -> 🇯🇵, "polar bear" -> 🐻‍❄️.
/// Built once, off the main thread, from the bundled emoji file, the first time the keyboard shows with emoji
/// suggestions on.
final class EmojiNameIndex: @unchecked Sendable {
    struct Index: Sendable {
        var byWord: [String: [String]] = [:]
        var byPhrase: [String: [String]] = [:]

        func emojis(for word: String, limit: Int = 3) -> [String] {
            let key = EmojiWords.normalize(word)
            guard key.count >= 3 else { return [] }
            if let hit = byWord[key] { return Array(hit.prefix(limit)) }
            for stem in EmojiWords.stems(of: key) where stem.count >= 3 {
                if let hit = byWord[stem] { return Array(hit.prefix(limit)) }
            }
            return []
        }

        func emojis(forPhrase words: [String], limit: Int = 3) -> [String] {
            let clean = words.map(EmojiWords.normalize).filter { !$0.isEmpty }
            guard clean.count >= 2 else { return [] }
            let bi = clean.suffix(2).joined(separator: " ")
            if let hit = byPhrase[bi] { return Array(hit.prefix(limit)) }
            let head = clean[clean.count - 2]
            for tail in EmojiWords.stems(of: clean[clean.count - 1]) {
                if let hit = byPhrase[head + " " + tail] { return Array(hit.prefix(limit)) }
            }
            return []
        }
    }

    static let shared = EmojiNameIndex()

    private let lock = NSLock()
    private var index: Index?
    private var building = false

    /// Words in emoji names too general to stand for one emoji.
    private static let skipped: Set<String> = [
        "with", "without", "and", "the", "for", "from", "face", "sign", "button", "symbol", "mark", "flag",
        "skin", "tone", "light", "medium", "dark", "small", "large", "big", "white", "black", "person", "people",
        "hand", "hands", "open", "closed", "left", "right", "up", "down", "over", "under", "squared", "circled",
        "old", "new", "high", "low", "keycap", "selector", "type", "two", "one", "three", "red", "blue", "green",
        "yellow", "orange", "purple", "brown", "heavy", "double", "single", "japanese", "button:", "mark:",
        "man", "woman", "boy", "girl", "smiling", "grinning", "pointing", "facing"]

    /// The top emoji for a lowercase word, or nil when there's none or the index isn't built yet.
    func emoji(for word: String) -> String? {
        emojis(for: word, limit: 1).first
    }

    /// Up to `limit` emoji matching `word` (or its stem) in Unicode emoji names.
    func emojis(for word: String, limit: Int = 3) -> [String] {
        lock.lock(); let current = index; lock.unlock()
        return current?.emojis(for: word, limit: limit) ?? []
    }

    /// Up to `limit` emoji matching the trailing 2-word Unicode name phrase in `words`.
    func emojis(forPhrase words: [String], limit: Int = 3) -> [String] {
        lock.lock(); let current = index; lock.unlock()
        return current?.emojis(forPhrase: words, limit: limit) ?? []
    }

    /// Starts building the index in the background, once.
    func prepare() {
        lock.lock()
        let start = index == nil && !building
        if start { building = true }
        lock.unlock()
        guard start else { return }
        Task.detached(priority: .utility) { [self] in
            let built = Self.buildFromBundle()
            self.lock.lock()
            self.index = built
            self.building = false
            self.lock.unlock()
        }
    }

    private static func buildFromBundle() -> Index {
        guard let url = Bundle.main.url(forResource: "emoji", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return Index() }
        return build(from: text)
    }

    static func build(from text: String) -> Index {
        // Store (wordCountRank, emoji) so exact 1-word names beat 2-word names which beat longer compounds.
        var wordBuckets: [String: [(rank: Int, emoji: String)]] = [:]
        var phraseBuckets: [String: [String]] = [:]
        for line in text.split(whereSeparator: { $0.isNewline }) where !line.hasPrefix("#") && !line.hasPrefix("@") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 2, !parts[0].isEmpty else { continue }
            let emoji = String(parts[0])
            var name = parts[1].lowercased()
            if name.hasPrefix("flag: ") {
                name = String(name.dropFirst(6))
            } else if name.hasPrefix("flag ") {
                name = String(name.dropFirst(5))
            }
            let words = name.split(whereSeparator: { !$0.isLetter }).map(String.init)
            guard !words.isEmpty else { continue }
            if words.count == 1, let only = words.first, only.count >= 3 {
                var list = wordBuckets[only] ?? []
                if !list.contains(where: { $0.emoji == emoji }) {
                    list.append((0, emoji))
                    wordBuckets[only] = list
                }
            }
            if words.count == 2 {
                let phrase = words[0] + " " + words[1]
                var list = phraseBuckets[phrase] ?? []
                if list.count < 4, !list.contains(emoji) {
                    list.append(emoji)
                    phraseBuckets[phrase] = list
                }
            }
            let rank = words.count
            for word in words where word.count >= 3 && !skipped.contains(word) {
                var list = wordBuckets[word] ?? []
                guard !list.contains(where: { $0.emoji == emoji }) else { continue }
                if list.count < 6 {
                    list.append((rank, emoji))
                    wordBuckets[word] = list
                } else if let worstIdx = list.indices.max(by: { list[$0].rank < list[$1].rank }),
                          rank < list[worstIdx].rank {
                    list[worstIdx] = (rank, emoji)
                    wordBuckets[word] = list
                }
            }
        }
        var byWord: [String: [String]] = [:]
        byWord.reserveCapacity(wordBuckets.count)
        for (word, entries) in wordBuckets {
            byWord[word] = entries.sorted { $0.rank < $1.rank }.prefix(4).map(\.emoji)
        }
        return Index(byWord: byWord, byPhrase: phraseBuckets)
    }
}
