import UIKit

/// Keys that warp to how you type, live (asked for Dec 23): a letter you meant but missed grows a little, and
/// the letter you hit instead gives up the same width. A miss is only counted from what you did: a letter
/// typed, deleted straight away and replaced by the key right beside it in the same row. Each step is small
/// and every letter stays within 15% of its normal width, so every key stays easy to hit; each row keeps its
/// width, and a key's touch area is always the key as drawn (KeyGridView lays out both from the same box).
/// The folded and unfolded Duo (and any other phone) learn separately. Kept in the App Group, so updates
/// keep it. A switch in Typing settings turns it off; off, every key is its normal width again.
@MainActor
final class KeyWarp {
    /// How much one miss moves a key, as a share of its normal width.
    static let step: Double = 0.03
    /// The furthest a key grows or shrinks from its normal width.
    static let limit: Double = 0.15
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
        weights[lower] = min(1 + Self.limit, (weights[lower] ?? 1) + Self.step)
        weights[miss.letter] = max(1 - Self.limit, (weights[miss.letter] ?? 1) - Self.step)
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
        keyWarp.load(wide: wideScreen)
        let shown = adaptiveKeys ? keyWarp.gridWeights : [:]
        if keyWeights != shown { keyWeights = shown }
    }

    func noteWarpTyped(_ letter: String) {
        guard adaptiveKeys, layer == .letters, !t9On, !writingOn else { keyWarp.forget(); return }
        if keyWarp.typed(letter, rows: language.keyRows) { keyWeights = keyWarp.gridWeights }
    }
}
