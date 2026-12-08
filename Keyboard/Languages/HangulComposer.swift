import Foundation

/// Korean 2-set (Dubeolsik) typing: jamo combine into a syllable as you type. 한 = ㅎ ㅏ ㄴ; a vowel after a
/// final consonant takes it into a new syllable (한 + ㅏ -> 하나). Backspace takes off one jamo at a time.
/// Only the syllable being built is held here; the text field already shows it.
struct HangulComposer {
    static let initials: [Character] = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")
    static let vowels: [Character] = Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ")
    /// Final consonants, in Unicode order; index + 1 is the final's number in a syllable (0 is none).
    static let finals: [Character] = Array("ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ")

    static let vowelPairs: [String: Character] = [
        "ㅗㅏ": "ㅘ", "ㅗㅐ": "ㅙ", "ㅗㅣ": "ㅚ", "ㅜㅓ": "ㅝ", "ㅜㅔ": "ㅞ", "ㅜㅣ": "ㅟ", "ㅡㅣ": "ㅢ",
    ]
    static let finalPairs: [String: Character] = [
        "ㄱㅅ": "ㄳ", "ㄴㅈ": "ㄵ", "ㄴㅎ": "ㄶ", "ㄹㄱ": "ㄺ", "ㄹㅁ": "ㄻ", "ㄹㅂ": "ㄼ", "ㄹㅅ": "ㄽ",
        "ㄹㅌ": "ㄾ", "ㄹㅍ": "ㄿ", "ㄹㅎ": "ㅀ", "ㅂㅅ": "ㅄ",
    ]

    /// The jamo keys typed for the syllable being built.
    private(set) var keys: [Character] = []

    var isEmpty: Bool { keys.isEmpty }
    /// The syllable (or lone jamo) as it shows in the text.
    var text: String { Self.render(keys) ?? "" }

    static func isJamo(_ c: Character) -> Bool { initials.contains(c) || vowels.contains(c) }
    static func isVowel(_ c: Character) -> Bool { vowels.contains(c) }

    private struct Parts {
        var initial: Character?
        var vowel: Character?
        var coda: Character?
    }

    /// The parts of one syllable typed as `keys`, or nil when they don't make one syllable.
    private static func parts(_ keys: [Character]) -> Parts? {
        guard !keys.isEmpty else { return nil }
        var p = Parts()
        var i = 0
        if !isVowel(keys[0]) {
            guard initials.contains(keys[0]) else { return nil }
            p.initial = keys[0]
            i = 1
        }
        if i < keys.count, isVowel(keys[i]) {
            var vowel = keys[i]
            i += 1
            if i < keys.count, isVowel(keys[i]) {
                guard let pair = vowelPairs[String([vowel, keys[i]])] else { return nil }
                vowel = pair
                i += 1
            }
            p.vowel = vowel
        }
        if i < keys.count {
            // A final needs an initial and a vowel before it.
            guard p.initial != nil, p.vowel != nil, !isVowel(keys[i]), finals.contains(keys[i]) else { return nil }
            var coda = keys[i]
            i += 1
            if i < keys.count {
                guard !isVowel(keys[i]), let pair = finalPairs[String([coda, keys[i]])] else { return nil }
                coda = pair
                i += 1
            }
            p.coda = coda
        }
        return i == keys.count ? p : nil
    }

    private static func render(_ keys: [Character]) -> String? {
        guard let p = parts(keys) else { return nil }
        if let initial = p.initial, let vowel = p.vowel,
           let l = initials.firstIndex(of: initial), let v = vowels.firstIndex(of: vowel) {
            var t = 0
            if let coda = p.coda {
                guard let f = finals.firstIndex(of: coda) else { return nil }
                t = f + 1
            }
            guard let scalar = Unicode.Scalar(UInt32(0xAC00 + (l * 21 + v) * 28 + t)) else { return nil }
            return String(Character(scalar))
        }
        if let initial = p.initial, p.vowel == nil { return String(initial) }
        if let vowel = p.vowel, p.initial == nil { return String(vowel) }
        return nil
    }

    /// Adds a jamo. Returns text that is finished (a syllable the new jamo didn't fit into); `text` is then the
    /// new syllable being built.
    mutating func type(_ jamo: Character) -> String {
        let longer = keys + [jamo]
        if Self.parts(longer) != nil {
            keys = longer
            return ""
        }
        // 한 + ㅏ: the final ㄴ moves to start the next syllable (하 + 나). For a double final (닭 + ㅏ) only
        // its second consonant moves (달 + 가).
        if Self.isVowel(jamo), keys.count >= 3, let p = Self.parts(keys), p.coda != nil, let moved = keys.last {
            let rest = Array(keys.dropLast())
            if let done = Self.render(rest), Self.parts([moved, jamo]) != nil {
                keys = [moved, jamo]
                return done
            }
        }
        let done = text
        keys = Self.isJamo(jamo) ? [jamo] : []
        return done
    }

    /// Takes off the last jamo typed.
    mutating func deleteBackward() {
        if !keys.isEmpty { keys.removeLast() }
    }

    mutating func clear() { keys = [] }
}
