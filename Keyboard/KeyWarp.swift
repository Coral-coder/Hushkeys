import UIKit

/// Touch areas that warp to how you type, live, like goo (asked for Dec 23, Dec 26 and Dec 27). The keys you see
/// never move unless "Likely next letter swells" is on, and then their glass swells with the touch areas. Each
/// letter's touch area grows or shrinks from the key's middle in every direction, and a bigger letter takes the
/// overlap (KeyGridView.owner). What shapes them:
/// - Misses: a letter you meant but missed grows a little, and the letter you hit instead gives up as much. A
///   miss is only counted from what you did: a letter typed, deleted straight away and replaced by a key beside
///   it. Kept in the App Group, so updates keep it; the folded and unfolded Duo (and any other phone) learn apart.
/// - The next letter: after each key, the letters the pretrained letter model expects next grow and the
///   unlikely ones shrink, from the word typed so far (English letters only; not in passwords or links).
/// - Fixes of a predicted key (Dec 27): when the key you hit had grown because it was predicted, the fix was the
///   prediction's mistake, so no key grows or shrinks for it. Instead it's kept as context: after those same
///   letters, the key you meant is likelier and the one you hit less likely, next time.
/// - Where you land: the likelier a next letter, the further its touch area moves toward where your taps on it
///   usually land (TouchCalibration), up to half that offset and a quarter of the key unless changed.
/// Letters grow up to the limit in Typing settings (50% unless changed) and shrink up to 25% unless changed.
/// A press already down keeps its key.
@MainActor
final class KeyWarp {
    /// How much one miss moves a key, as a share of its normal width.
    static let step: Double = 0.03
    /// The furthest a key grows (Typing settings, 50% unless changed).
    var limit: Double = 0.5
    /// The furthest a letter's touch area shrinks (Typing settings, 25% unless changed).
    var shrinkLimit: Double = 0.25
    /// How much of a likely next letter's usual offset its touch area moves by, and the furthest it moves as a
    /// share of the key (Typing settings: half, and 25%, unless changed).
    var shiftShare: Double = 0.5
    var shiftCap: Double = 0.25
    /// A fix of a key that grew because it was predicted goes to context instead of growing the key you meant
    /// (Typing settings, on unless changed).
    var fixesToContext = true
    /// Which keys count as beside the one you hit: false, only the keys left and right of it in its row; true,
    /// every key touching it, the rows above and below too (Typing settings, touching unless changed).
    var touching = true
    /// How soon the delete has to follow the letter, and the replacing letter the delete.
    private static let deleteWindow: CFTimeInterval = 2
    private static let replaceWindow: CFTimeInterval = 3
    /// The most a context entry counts, either way: each count doubles or halves that letter's odds.
    private static let contextLimit = 4

    private(set) var weights: [String: Double] = [:]
    private var wide = false
    /// The next-letter swell each letter had the last time the touch areas were worked out, and the letters
    /// typed so far they were worked out from.
    var predictedSwell: [String: Double] = [:]
    var predictedAfter = ""
    private var lastTyped: (letter: String, at: CFTimeInterval, swell: Double, after: String)?
    private var deleted: (letter: String, at: CFTimeInterval, swell: Double, after: String)?
    /// Fixes kept as context: "letters typed so far|letter" to how many times that letter was meant (over 0) or
    /// hit by mistake (under 0) right there.
    private(set) var context: [String: Int] = [:]

    func load(wide: Bool) {
        self.wide = wide
        weights = Prefs.keyWeights(wide: wide)
        context = Prefs.keyContext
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
        deleted = (typed.letter, CACurrentMediaTime(), typed.swell, typed.after)
    }

    /// What a tapped letter turned out to be.
    enum Outcome { case letter, predictedFix, miss }

    /// A tapped letter: a plain letter, a fix of a predicted key (kept as context), or a fix of a key that
    /// wasn't predicted (the key you meant grows when `misses`).
    func typed(_ letter: String, rows: [[String]], misses: Bool) -> Outcome {
        let now = CACurrentMediaTime()
        let lower = letter.lowercased()
        defer { lastTyped = (lower, now, predictedSwell[lower] ?? 1, predictedAfter) }
        guard let miss = deleted else { return .letter }
        deleted = nil
        guard now - miss.at < Self.replaceWindow, miss.letter != lower,
              besideEachOther(miss.letter, lower, rows) else { return .letter }
        if fixesToContext, miss.swell > 1 {
            // The key you hit had grown because it was predicted: the prediction was wrong, so remember that
            // after these letters you meant this key, and leave every key's size alone.
            note(lower, after: miss.after, by: 1)
            note(miss.letter, after: miss.after, by: -1)
            Prefs.keyContext = context
            return .predictedFix
        }
        guard misses else { return .miss }
        weights[lower] = min(1 + limit, (weights[lower] ?? 1) + Self.step)
        // Never below the shrink limit, but a size saved before that limit existed isn't pushed back up.
        let was = weights[miss.letter] ?? 1
        weights[miss.letter] = max(min(was, 1 - shrinkLimit), was - Self.step)
        Prefs.setKeyWeights(weights, wide: wide)
        return .miss
    }

    private func note(_ letter: String, after: String, by step: Int) {
        let key = Self.contextKey(after, letter)
        let n = max(-Self.contextLimit, min(Self.contextLimit, (context[key] ?? 0) + step))
        context[key] = n == 0 ? nil : n
        // Kept small: the oldest entries can't be told apart, so past 2000 the ones that count least go.
        if context.count > 2000 {
            for (k, v) in context where abs(v) <= 1 { context[k] = nil }
        }
    }

    /// How much likelier (over 1) or less likely (under 1) fixes made `letter` right after `after`.
    func contextFactor(_ letter: String, after: String) -> Double {
        guard let n = context[Self.contextKey(after, letter)] else { return 1 }
        return pow(2, Double(n))
    }

    var hasContext: Bool { !context.isEmpty }

    private static func contextKey(_ after: String, _ letter: String) -> String {
        String(after.lowercased().suffix(12)) + "|" + letter
    }

    /// Beside each other: next to each other in the same row, or, when `touching`, also in the row above or
    /// below and overlapping it (each letter row sits centred, as Layouts lays it out).
    private func besideEachOther(_ a: String, _ b: String, _ rows: [[String]]) -> Bool {
        var at: [String: (row: Int, x: Double)] = [:]
        for (r, row) in rows.enumerated() {
            let indent = max(0, (10 - Double(row.count)) / 2)
            for (i, key) in row.enumerated() { at[key.lowercased()] = (r, indent + Double(i)) }
        }
        guard let pa = at[a], let pb = at[b] else { return false }
        if pa.row == pb.row { return abs(pa.x - pb.x) == 1 }
        return touching && abs(pa.row - pb.row) == 1 && abs(pa.x - pb.x) < 1
    }
}
extension KeyboardModel {
    /// Loads the sizes for the layout showing now (folded and unfolded learn apart) and shows them.
    func reloadKeyWarp() {
        keyWarp.limit = min(0.9, max(0.05, Prefs.gooLimit))
        keyWarp.shrinkLimit = min(0.9, max(0.05, Prefs.gooShrinkLimit))
        keyWarp.shiftShare = min(1, max(0, Prefs.aimShiftShare))
        keyWarp.shiftCap = min(0.5, max(0, Prefs.aimShiftCap))
        keyWarp.fixesToContext = Prefs.fixesToContext
        keyWarp.touching = Prefs.besideTouching
        keyWarp.load(wide: wideScreen)
        refreshGooKeys()
    }

    func noteWarpTyped(_ letter: String) {
        guard layer == .letters, !t9On, !writingOn else { keyWarp.forget(); return }
        noteTune("letters")
        if adaptiveKeys {
            switch keyWarp.typed(letter, rows: language.keyRows, misses: gooMisses) {
            case .predictedFix: noteTune("predictedFixes")
            case .miss: noteTune("misses")
            case .letter: break
            }
        } else {
            keyWarp.forget()
        }
        tuneAfterLetter()
    }

    /// The touch areas now, in steps of 1% so a change too small to matter doesn't lay the keys out again:
    /// - keyWeights: each letter's learned size from misses times its swell for the next letter, within the
    ///   limits. The touch areas follow the next letter whether or not "Likely next letter swells" is on.
    /// - gooLook: the glass you see; the same as the touch areas with "Likely next letter swells" on, and empty
    ///   (keys as drawn) with it off.
    /// - keyShifts: how far each likely next letter's touch area (and its glass, when the look is on) moves
    ///   toward where you usually land on it, in key sizes.
    func refreshGooKeys() {
        guard adaptiveKeys, layer == .letters, !t9On, !writingOn else {
            if !keyWeights.isEmpty { keyWeights = [:] }
            if !gooLook.isEmpty { gooLook = [:] }
            if !keyShifts.isEmpty { keyShifts = [:] }
            keyWarp.predictedSwell = [:]
            return
        }
        var touch: [String: Double] = [:]
        if gooMisses { for (letter, weight) in keyWarp.weights { touch[letter] = weight } }
        var look = touch
        var shifts: [String: CGVector] = [:]
        var predicted: [String: Double] = [:]
        let after = currentWord.replacingOccurrences(of: "’", with: "'")
        if learning, corrector.isEnglish, !lastInsertWasSwipe,
           let odds = corrector.lexicon?.letters?.nextLetterOdds(after: after) {
            let share = keyWarp.shiftShare, cap = keyWarp.shiftCap
            // Light and strong touch correction already read every letter tap a little toward your overall aim
            // (KeyGridView.keyIndex: half of it, a sixth of a key at most), so that part of the move is done.
            var already = (dx: 0.0, dy: 0.0)
            if touchCorrection > 0 {
                let full = TouchCalibration.shared.overallOffset()
                already = (min(max(full.dx / 2, -1.0 / 6), 1.0 / 6), min(max(full.dy / 2, -1.0 / 6), 1.0 / 6))
            }
            let useContext = keyWarp.hasContext
            for (i, p) in odds.enumerated() {
                let char = Character(UnicodeScalar(UInt8(97 + i)))
                let letter = String(char)
                // Fixes kept as context make a letter likelier or less likely right here.
                let factor = useContext ? keyWarp.contextFactor(letter, after: after) : 1
                // Even odds (1 in 26) leave a key as it is; likelier letters swell, unlikely ones shrink.
                let ratio = Double(max(p, 1e-6)) * 26 * factor
                let swell = pow(ratio, 0.25)
                predicted[letter] = swell
                touch[letter] = (touch[letter] ?? 1) * swell
                if gooNextLetter { look[letter] = (look[letter] ?? 1) * swell }
                guard ratio > 1, share > 0, cap > 0 else { continue }
                // How likely, from 0 at even odds to 1 for a certain letter: the move goes that far of the way,
                // so only likely letters move and the likeliest move the most.
                let t = min(1, log(ratio) / log(26.0))
                let off = TouchCalibration.shared.offset(for: char)
                func move(_ aim: Double, _ done: Double) -> CGFloat {
                    let total = min(cap, max(-cap, done + (aim * share - done) * t))
                    return CGFloat(((total - done) * 100).rounded() / 100)
                }
                let v = CGVector(dx: move(off.dx, already.dx), dy: move(off.dy, already.dy))
                if v.dx != 0 || v.dy != 0 { shifts[letter] = v }
            }
        }
        keyWarp.predictedSwell = predicted
        keyWarp.predictedAfter = after
        func kept(_ sizes: [String: Double]) -> [String: CGFloat] {
            var out: [String: CGFloat] = [:]
            for (letter, weight) in sizes {
                let w = min(1 + keyWarp.limit, max(1 - keyWarp.shrinkLimit, weight))
                let r = CGFloat((w * 100).rounded() / 100)
                if r != 1 { out[letter] = r }
            }
            return out
        }
        // With "Likely next letter swells" off the keys you see never change at all, misses included (Dec 27).
        let shown = kept(touch), seen = gooNextLetter ? kept(look) : [:]
        if keyWeights != shown { keyWeights = shown }
        if gooLook != seen { gooLook = seen }
        if keyShifts != shifts { keyShifts = shifts }
    }
}
