import Foundation

/// Apple's on-device SFSpeechRecognizer can start its transcript over after a pause: the next result holds
/// only the words said after the gap (Apple developer forums threads 731761, 765609 and 770278). Hushkeys
/// treated every result as the whole take, so the keyboard deleted everything said before the pause and
/// typed the new sentence in its place. This keeps each finished stretch, closes it with a full stop if it
/// has no ending mark, and adds the new stretch after it.
struct SpeechSegments {
    private(set) var committed = ""
    private(set) var current = ""
    private var lastAt: TimeInterval?

    /// Everything said so far in the take.
    var text: String { Self.join(committed, current) }

    /// Takes the recognizer's latest result and returns everything said so far.
    /// `now`: seconds since any fixed point while results arrive live; nil for a recorded take.
    mutating func take(_ raw: String, now: TimeInterval?) -> String {
        let new = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let gap: TimeInterval? = {
            guard let now else { return nil }
            defer { lastAt = now }
            guard let lastAt else { return 0 }
            return now - lastAt
        }()
        // An empty result never takes words away.
        guard !new.isEmpty else { return text }
        if Self.startedOver(from: current, to: new, gap: gap) {
            committed = Self.join(committed, Self.closed(current))
        }
        current = new
        return text
    }

    /// True when `new` is a fresh stretch rather than the recognizer revising `old`. A revision keeps the
    /// same start and about the same length; a fresh stretch after a pause comes back with a word or two.
    private static func startedOver(from old: String, to new: String, gap: TimeInterval?) -> Bool {
        let before = words(old), after = words(new)
        guard !before.isEmpty, after.count < before.count else { return false }
        // A revision ends on the same word; a fresh stretch almost never does.
        guard after.last != before.last else { return false }
        let fresh = after.first != before.first || after.count * 2 <= before.count
        // Live: only after a pause, since revisions while you speak arrive close together.
        if let gap { return gap >= 0.6 && fresh }
        return fresh
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map { $0.filter { $0.isLetter || $0.isNumber } }
            .filter { !$0.isEmpty }
    }

    private static func closed(_ text: String) -> String {
        guard let last = text.last, !".!?…".contains(last) else { return text }
        return text + "."
    }

    private static func join(_ a: String, _ b: String) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }
}
