import Foundation

/// Romaji to hiragana as you type: "kyou" -> きょう, "kka" -> っか, "nn" or "n" before a consonant -> ん.
/// Letters that can't become kana yet wait in `pending` ("k", "ky").
struct RomajiComposer {
    private(set) var kana = ""
    private(set) var pending = ""

    var isEmpty: Bool { kana.isEmpty && pending.isEmpty }
    /// What the text field shows while composing.
    var display: String { kana + pending }
    /// The kana to look up: a final lone n counts as ん.
    var reading: String { pending == "n" || pending == "nn" ? kana + "ん" : kana }
    /// What goes in the text when the composition is kept as it is (return): kana, with letters that never
    /// became kana left as typed.
    var finished: String { pending == "n" || pending == "nn" ? kana + "ん" : kana + pending }

    mutating func clear() {
        kana = ""
        pending = ""
    }

    mutating func type(_ key: String) {
        for c in key.lowercased() {
            if c == "'" {
                // n' is ん; any other ' just ends what was waiting.
                flushN()
                kana += pending
                pending = ""
                continue
            }
            if c == "-" || c == "ー" {
                flushN()
                kana += "ー"
                pending = ""
                continue
            }
            guard c.isASCII, c.isLetter else {
                flushN()
                kana += pending + String(c)
                pending = ""
                continue
            }
            pending.append(c)
            resolve()
        }
    }

    mutating func deleteBackward() {
        if !pending.isEmpty { pending.removeLast() } else if !kana.isEmpty { kana.removeLast() }
    }

    /// Takes the first `count` kana of the reading out (they were turned into a word).
    mutating func consume(_ count: Int) {
        if count >= kana.count {
            // Past the kana: a waiting n that counted as ん goes too; other waiting letters ("k") stay.
            if count > kana.count, pending == "n" || pending == "nn" { pending = "" }
            kana = ""
        } else {
            kana = String(kana.dropFirst(count))
        }
    }

    private mutating func flushN() {
        if pending == "n" || pending == "nn" { kana += "ん"; pending = "" }
    }

    private mutating func resolve() {
        while !pending.isEmpty {
            if let mapped = Self.table[pending] {
                kana += mapped
                pending = ""
                return
            }
            let letters = Array(pending)
            if letters.count >= 2 {
                let a = letters[0], b = letters[1]
                // n before a consonant (not y): ん. "nn" waits for the next letter: before a vowel it's ん and
                // the n starts the next kana (konnichiha), otherwise both n make one ん.
                if a == "n", !"aiueoy".contains(b) {
                    if b == "n" {
                        if letters.count == 2 { return }
                        kana += "ん"
                        if "aiueoy".contains(letters[2]) { pending.removeFirst() } else { pending.removeFirst(2) }
                        continue
                    }
                    kana += "ん"
                    pending.removeFirst()
                    continue
                }
                // A doubled consonant: っ.
                if a == b, !"aiueon".contains(a) {
                    kana += "っ"
                    pending.removeFirst()
                    continue
                }
            }
            if Self.prefixes.contains(pending) { return }
            // Can't become kana: keep the first letter as typed and try the rest.
            kana += String(pending.removeFirst())
        }
    }

    static let table: [String: String] = {
        var t: [String: String] = [
            "a": "あ", "i": "い", "u": "う", "e": "え", "o": "お",
            "ka": "か", "ki": "き", "ku": "く", "ke": "け", "ko": "こ",
            "ga": "が", "gi": "ぎ", "gu": "ぐ", "ge": "げ", "go": "ご",
            "sa": "さ", "si": "し", "shi": "し", "su": "す", "se": "せ", "so": "そ",
            "za": "ざ", "zi": "じ", "ji": "じ", "zu": "ず", "ze": "ぜ", "zo": "ぞ",
            "ta": "た", "ti": "ち", "chi": "ち", "tu": "つ", "tsu": "つ", "te": "て", "to": "と",
            "da": "だ", "di": "ぢ", "du": "づ", "de": "で", "do": "ど",
            "na": "な", "ni": "に", "nu": "ぬ", "ne": "ね", "no": "の",
            "ha": "は", "hi": "ひ", "hu": "ふ", "fu": "ふ", "he": "へ", "ho": "ほ",
            "ba": "ば", "bi": "び", "bu": "ぶ", "be": "べ", "bo": "ぼ",
            "pa": "ぱ", "pi": "ぴ", "pu": "ぷ", "pe": "ぺ", "po": "ぽ",
            "ma": "ま", "mi": "み", "mu": "む", "me": "め", "mo": "も",
            "ya": "や", "yu": "ゆ", "yo": "よ", "ye": "いぇ",
            "ra": "ら", "ri": "り", "ru": "る", "re": "れ", "ro": "ろ",
            "wa": "わ", "wi": "うぃ", "we": "うぇ", "wo": "を",
            "xn": "ん",
            "va": "ゔぁ", "vi": "ゔぃ", "vu": "ゔ", "ve": "ゔぇ", "vo": "ゔぉ",
            "fa": "ふぁ", "fi": "ふぃ", "fe": "ふぇ", "fo": "ふぉ",
            "ja": "じゃ", "ju": "じゅ", "je": "じぇ", "jo": "じょ",
            "sha": "しゃ", "shu": "しゅ", "she": "しぇ", "sho": "しょ",
            "cha": "ちゃ", "chu": "ちゅ", "che": "ちぇ", "cho": "ちょ",
            "tsa": "つぁ", "tsi": "つぃ", "tse": "つぇ", "tso": "つぉ",
            "thi": "てぃ", "dhi": "でぃ", "twu": "とぅ", "dwu": "どぅ",
            "xa": "ぁ", "xi": "ぃ", "xu": "ぅ", "xe": "ぇ", "xo": "ぉ",
            "xya": "ゃ", "xyu": "ゅ", "xyo": "ょ", "xtu": "っ", "xtsu": "っ", "xwa": "ゎ",
            "xka": "ゕ", "xke": "ゖ",
        ]
        // Small vowels and small ya/yu/yo can also start with l.
        for (key, value) in t where key.hasPrefix("x") && key != "xn" {
            t["l" + key.dropFirst()] = value
        }
        // Consonant + y + vowel: きゃ, みゅ, りょ...
        let ya: [(String, String)] = [
            ("k", "き"), ("g", "ぎ"), ("s", "し"), ("z", "じ"), ("t", "ち"), ("c", "ち"), ("d", "ぢ"), ("n", "に"),
            ("h", "ひ"), ("b", "び"), ("p", "ぴ"), ("m", "み"), ("r", "り"), ("j", "じ"), ("f", "ふ"),
        ]
        let small: [(String, String)] = [("a", "ゃ"), ("i", "ぃ"), ("u", "ゅ"), ("e", "ぇ"), ("o", "ょ")]
        for (consonant, base) in ya {
            for (vowel, tail) in small where t[consonant + "y" + vowel] == nil {
                t[consonant + "y" + vowel] = base + tail
            }
        }
        return t
    }()

    /// Everything that is the start of some romaji, so typing waits for more.
    static let prefixes: Set<String> = {
        var result = Set<String>()
        for key in table.keys {
            let letters = Array(key)
            for n in 1..<max(1, letters.count) { result.insert(String(letters[0..<n])) }
        }
        return result
    }()
}

/// Kana to words, from the bundled dictionary (built from Mozc's open dictionary): whole-reading matches,
/// a best guess for a longer phrase, the kana themselves in hiragana and katakana, then words for the first
/// part of the reading so a long phrase can be turned into words a piece at a time.
final class KanaEngine {
    private let dictionary: CandidateDictionary?

    init(dictionary: CandidateDictionary?) { self.dictionary = dictionary }

    static func katakana(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x3041, scalar.value <= 0x3096, let shifted = Unicode.Scalar(scalar.value + 0x60) {
                scalars.append(shifted)
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    private var cache: [String: [CandidateDictionary.Entry]] = [:]

    private func lookup(_ reading: String) -> [CandidateDictionary.Entry] {
        if let hit = cache[reading] { return hit }
        let found = dictionary?.words(for: reading) ?? []
        cache[reading] = found
        return found
    }

    /// The phrase read as a run of dictionary words, cheapest first. Scores are 20000 minus Mozc's cost;
    /// each word costs extra so fewer, longer words win, and a kana left as is costs more than a word.
    private func sentence(_ kana: [Character]) -> String? {
        let n = kana.count
        guard n >= 2, n <= 40 else { return nil }
        var best = [Int](repeating: Int.max, count: n + 1)
        var back = [(from: Int, word: String)?](repeating: nil, count: n + 1)
        best[0] = 0
        for i in 1...n {
            for j in max(0, i - 10)..<i where best[j] != Int.max {
                let piece = String(kana[j..<i])
                var cost: Int
                let word: String
                if let top = lookup(piece).first {
                    word = top.word
                    cost = 20000 - top.score + 5000
                    // One kana as a kanji is rarely right in a phrase.
                    if i - j == 1, word != piece { cost += 3000 }
                } else if i - j == 1 {
                    word = piece
                    cost = 10000
                } else {
                    continue
                }
                if best[j] + cost < best[i] {
                    best[i] = best[j] + cost
                    back[i] = (j, word)
                }
            }
        }
        var words: [String] = []
        var i = n
        while i > 0, let step = back[i] {
            words.append(step.word)
            i = step.from
        }
        guard i == 0 else { return nil }
        return words.reversed().joined()
    }

    func candidates(for reading: String, limit: Int = 60) -> [CompositionCandidate] {
        cache.removeAll(keepingCapacity: true)
        let kana = Array(reading)
        let n = kana.count
        guard n > 0 else { return [] }
        var result: [CompositionCandidate] = []
        var seen = Set<String>()
        func add(_ text: String, _ consumed: Int) {
            guard !text.isEmpty, result.count < limit, seen.insert(text).inserted else { return }
            result.append(CompositionCandidate(text: text, consumed: consumed))
        }
        let whole = lookup(reading).filter { $0.word != reading }
        if whole.isEmpty, let guess = sentence(kana), guess != reading { add(guess, n) }
        for entry in whole { add(entry.word, n) }
        add(reading, n)
        add(Self.katakana(reading), n)
        if n > 1 {
            for k in stride(from: n - 1, through: 1, by: -1) {
                let piece = String(kana[0..<k])
                for entry in lookup(piece).prefix(10) where entry.word != piece { add(entry.word, k) }
            }
        }
        return result
    }
}
