import UIKit

/// Keys that warp to how you type, live, like goo (asked for Dec 23 and Dec 26). Two things move them:
/// - Misses: a letter you meant but missed grows a little, and the letter you hit instead gives up the same
///   width. A miss is only counted from what you did: a letter typed, deleted straight away and replaced by the
///   key right beside it in the same row. Kept in the App Group, so updates keep it; the folded and unfolded
///   Duo (and any other phone) learn separately.
/// - The next letter: after each key, the letters the pretrained letter model expects next swell and the
///   unlikely ones shrink, from the word typed so far (English letters only; not in passwords or links).
/// Every letter stays within the limit set in Typing settings (50% unless changed). The keys you see never move:
/// each letter's touch area grows or shrinks from the key's middle in every direction, and a bigger letter takes
/// the overlap (KeyGridView.owner). A press already down keeps its key. Switches in Typing settings turn either part, or both, off.
@MainActor
final class KeyWarp {
    /// How much one miss moves a key, as a share of its normal width.
    static let step: Double = 0.03
    /// The furthest a key grows or shrinks from its normal width (Typing settings, 50% unless changed).
    var limit: Double = 0.5
    /// How soon the delete has to follow the letter, and the replacing letter the delete.
    private static let deleteWindow: CFTimeInterval = 2
    private static let replaceWindow: CFTimeInterval = 3

    private(set) var weights: [String: Double] = [:]
    private var wide = false
    private var lastTyped: (letter: String, at: CFTimeInterval)?
    private var deleted: (letter: String, at: CFTimeInterval)?

    var gridWeights: [String: CGFloat] { weights.mapValues { CGFloat($0) } }

    func load(wide: Bool) {
        self.wide = wide
        weights = Prefs.keyWeights(wide: wide)
        forget()
    }

    func forget() {
        lastTyped = nil
        deleted = nil
    }

    /// A backspace that takes off one character, which is `last` (the character before the cursor).
    func deleting(_ last: Character?) {
        defer { lastTyped = nil }
        deleted = nil
        guard let typed = lastTyped, let last, String(last).lowercased() == typed.letter,
              CACurrentMediaTime() - typed.at < Self.deleteWindow else { return }
        deleted = (typed.letter, CACurrentMediaTime())
    }

    /// A tapped letter. Returns true when it replaced a deleted neighbour, so the widths changed.
    func typed(_ letter: String, rows: [[String]]) -> Bool {
        let now = CACurrentMediaTime()
        let lower = letter.lowercased()
        defer { lastTyped = (lower, now) }
        guard let miss = deleted else { return false }
        deleted = nil
        guard now - miss.at < Self.replaceWindow, miss.letter != lower,
              Self.besideEachOther(miss.letter, lower, rows) else { return false }
        weights[lower] = min(1 + limit, (weights[lower] ?? 1) + Self.step)
        weights[miss.letter] = max(1 - limit, (weights[miss.letter] ?? 1) - Self.step)
        Prefs.setKeyWeights(weights, wide: wide)
        return true
    }

    /// Next to each other in the same row: only then does a wider key catch the press that went astray.
    private static func besideEachOther(_ a: String, _ b: String, _ rows: [[String]]) -> Bool {
        for row in rows {
            let keys = row.map { $0.lowercased() }
            guard let i = keys.firstIndex(of: a), let j = keys.firstIndex(of: b) else { continue }
            return abs(i - j) == 1
        }
        return false
    }
}

extension KeyboardModel {
    /// Loads the widths for the layout showing now (folded and unfolded learn apart) and shows them.
    func reloadKeyWarp() {
        keyWarp.limit = min(0.9, max(0.05, Prefs.gooLimit))
        keyWarp.load(wide: wideScreen)
        refreshGooKeys()
    }

    func noteWarpTyped(_ letter: String) {
        guard adaptiveKeys, gooMisses, layer == .letters, !t9On, !writingOn else { keyWarp.forget(); return }
        _ = keyWarp.typed(letter, rows: language.keyRows)
    }

    /// The touch areas now: each letter's learned size from misses times its swell for the next letter, kept
    /// within the limit, in steps of 1% so a change too small to matter doesn't lay the keys out again. The
    /// touch areas follow the next letter whether or not "Likely next letter swells" is on; that switch only
    /// decides whether the glass you see (gooLook) swells with it.
    func refreshGooKeys() {
        guard adaptiveKeys, layer == .letters, !t9On, !writingOn else {
            if !keyWeights.isEmpty { keyWeights = [:] }
            if !gooLook.isEmpty { gooLook = [:] }
            return
        }
        let limit = keyWarp.limit
        var shown: [String: CGFloat] = [:]
        if gooMisses { for (letter, weight) in keyWarp.weights { shown[letter] = CGFloat(weight) } }
        var look = shown
        if learning, corrector.isEnglish, !lastInsertWasSwipe,
           let odds = corrector.lexicon?.letters?.nextLetterOdds(after: currentWord.replacingOccurrences(of: "’", with: "'")) {
            for (i, p) in odds.enumerated() {
                let letter = String(Character(UnicodeScalar(UInt8(97 + i))))
                // Even odds (1 in 26) leave a key as it is; likelier letters swell, unlikely ones shrink.
                let swell = Double(pow(max(p, 1e-6) * 26, 0.25))
                shown[letter] = CGFloat(Double(shown[letter] ?? 1) * swell)
                if gooNextLetter { look[letter] = CGFloat(Double(look[letter] ?? 1) * swell) }
            }
        }
        func kept(_ sizes: [String: CGFloat]) -> [String: CGFloat] {
            var out: [String: CGFloat] = [:]
            for (letter, weight) in sizes {
                let w = min(1 + limit, max(1 - limit, Double(weight)))
                let r = CGFloat((w * 100).rounded() / 100)
                if r != 1 { out[letter] = r }
            }
            return out
        }
        shown = kept(shown)
        look = kept(look)
        if keyWeights != shown { keyWeights = shown }
        if gooLook != look { gooLook = look }
    }
}
