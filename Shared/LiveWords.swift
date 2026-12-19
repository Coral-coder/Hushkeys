import Foundation

/// Turns a dictation take's running transcript into text that only ever grows.
///
/// Words are typed once and never deleted or retyped. The newest word of a live result can still change,
/// so it waits until the next word (or the end of the take) follows it. When the recognizer starts its
/// transcript over after a pause, what's already typed stays, gets a period, and the new sentence goes
/// after it.
struct LiveWords {
    /// Everything handed out for typing so far, in order.
    private(set) var text = ""
    /// Words of the recognizer's current stretch handed out so far. A stretch is the whole take, or what came
    /// after a pause when the recognizer started over without keeping the earlier words.
    private var stretchTyped: [String] = []
    /// True once the recognizer has started over at least once in this take.
    private var restarted = false
    /// The current stretch as last heard, every word including the newest.
    private var heard: [String] = []

    /// Takes the latest transcript and returns `text`, which starts with what it returned before.
    /// `final`: the take is over, so the newest word is settled too.
    mutating func take(_ transcript: String, final: Bool = false) -> String {
        let words = transcript.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        // A final transcript is the whole take, unless the recognizer has already started over on us.
        if !words.isEmpty, !final || restarted, Self.startedOver(from: heard, to: words) {
            // The last stretch is finished: its newest word, still waiting, is settled now.
            add(heard, upTo: heard.count)
            closeSentence()
            stretchTyped = []
            restarted = true
        }
        if !words.isEmpty { heard = words }
        add(words, upTo: final ? words.count : words.count - 1)
        return text
    }

    /// You've gone quiet: the newest word heard is settled too, so it goes in without waiting for another word.
    /// If the recognizer rewords it afterwards, the version already typed stays (text only grows).
    mutating func settle() -> String {
        add(heard, upTo: heard.count)
        return text
    }

    /// Hands out the stretch's words up to `end` that aren't out yet.
    private mutating func add(_ words: [String], upTo end: Int) {
        let start = alignedStart(words)
        guard end > start else { return }
        let more = Array(words[start..<end])
        stretchTyped += more
        let joined = more.joined(separator: " ")
        text = text.isEmpty ? joined : text + " " + joined
    }

    /// Where the words not handed out yet start in `words`. The recognizer may have reworded what's already
    /// out ("can not" to "cannot"), so it lines up by letters when it can, otherwise by word count.
    private func alignedStart(_ words: [String]) -> Int {
        let out = stretchTyped.map(Self.key).joined()
        guard !out.isEmpty else { return stretchTyped.count }
        var letters = ""
        for (index, word) in words.enumerated() {
            letters += Self.key(word)
            if letters == out { return index + 1 }
            if letters.count >= out.count { break }
        }
        return stretchTyped.count
    }

    /// Ends what's typed with a period before a new stretch goes after it.
    private mutating func closeSentence() {
        guard let last = text.last, !".!?…,;:".contains(last) else { return }
        text += "."
    }

    /// True when `new` is a fresh stretch rather than the recognizer revising `old`: it comes back shorter,
    /// ends on a different word, and starts differently or is much shorter.
    static func startedOver(from old: [String], to new: [String]) -> Bool {
        let before = old.map(key), after = new.map(key)
        guard !before.isEmpty, after.count < before.count, after.last != before.last else { return false }
        return after.first != before.first || after.count * 2 <= before.count
    }

    private static func key(_ word: String) -> String {
        word.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
