import Foundation

/// Blends two transcripts of the same take, word by word. Where the two models agree the words stand. Where
/// they differ, each version of that stretch is read against how you type (your words, your word pairs and
/// the bundled ones), and the other model wins only when it reads clearly more like you; the main model keeps
/// close calls, so a rarer word it heard (a name, slang) isn't swapped for a commoner one.
enum VoiceBlend {
    /// `score(word, previous)`: how likely lowercase `word` is after lowercase `previous` (nil at the start),
    /// on a 0...9 log scale where higher is likelier. `favoured` are your own names and words (lowercase).
    static func merge(main: String, other: String, favoured: Set<String>,
                      score: (String, String?) -> Float) -> String {
        let a = main.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let b = other.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if b.isEmpty { return main }
        if a.isEmpty { return other }
        let n = a.count, m = b.count
        // A very long take: aligning would cost too much on the main thread, keep the main model's words.
        guard n * m <= 160_000 else { return main }
        let ka = a.map(key), kb = b.map(key)

        // Edit-distance alignment of the two word lists.
        var d = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { d[i][0] = i }
        for j in 0...m { d[0][j] = j }
        for i in 1...n {
            for j in 1...m {
                let change = ka[i - 1] == kb[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + change)
            }
        }
        var steps: [(Int?, Int?)] = []
        var i = n, j = m
        while i > 0 || j > 0 {
            if i > 0, j > 0, d[i][j] == d[i - 1][j - 1] + (ka[i - 1] == kb[j - 1] ? 0 : 1) {
                steps.append((i - 1, j - 1)); i -= 1; j -= 1
            } else if i > 0, d[i][j] == d[i - 1][j] + 1 {
                steps.append((i - 1, nil)); i -= 1
            } else {
                steps.append((nil, j - 1)); j -= 1
            }
        }
        steps.reverse()

        var out: [String] = []
        var spanA: [String] = [], spanB: [String] = []
        func settle(next: String?) {
            if !spanA.isEmpty || !spanB.isEmpty {
                out += choose(spanA, spanB, previous: out.last.map(key), next: next, favoured: favoured, score: score)
            }
            spanA = []
            spanB = []
        }
        for (x, y) in steps {
            if let x, let y, ka[x] == kb[y] {
                settle(next: ka[x])
                out.append(a[x])
            } else {
                if let x { spanA.append(a[x]) }
                if let y { spanB.append(b[y]) }
            }
        }
        settle(next: nil)
        return out.joined(separator: " ")
    }

    /// Lowercase letters, digits and apostrophes: "Don't," and "don’t" match.
    static func key(_ word: String) -> String {
        let kept = word.lowercased().replacingOccurrences(of: "’", with: "'")
            .filter { $0.isLetter || $0.isNumber || $0 == "'" }
        return kept.isEmpty ? word : String(kept)
    }

    private static func choose(_ a: [String], _ b: [String], previous: String?, next: String?,
                               favoured: Set<String>, score: (String, String?) -> Float) -> [String] {
        // Only the main model heard these: keep them.
        if b.isEmpty { return a }
        // Only the other model heard these: keep them when they read as likely words here and aren't a
        // repeat of the word on either side ("to to").
        if a.isEmpty {
            let keys = b.map(key)
            if keys.first == previous || keys.last == next { return [] }
            return reading(b, previous: previous, next: next, favoured: favoured, score: score) >= 5.0 ? b : []
        }
        let mainReads = reading(a, previous: previous, next: next, favoured: favoured, score: score) + 1.0
        let otherReads = reading(b, previous: previous, next: next, favoured: favoured, score: score)
        return otherReads > mainReads ? dressed(b, like: a) : a
    }

    /// The other model's words with the main model's sentence capital and closing punctuation, so swapping a
    /// word never drops a full stop or a capital.
    private static func dressed(_ words: [String], like main: [String]) -> [String] {
        var words = words
        if let first = main.first?.first, first.isUppercase, let own = words.first, let letter = own.first,
           letter.isLowercase {
            words[0] = letter.uppercased() + own.dropFirst()
        }
        let closing: Set<Character> = [".", ",", "!", "?", ";", ":"]
        if let end = main.last?.last, closing.contains(end), let last = words.last, let own = last.last,
           !closing.contains(own) {
            words[words.count - 1] = last + String(end)
        }
        return words
    }

    /// Average likelihood per word, the word after the stretch included, with a lift for your own words.
    private static func reading(_ words: [String], previous: String?, next: String?, favoured: Set<String>,
                                score: (String, String?) -> Float) -> Float {
        var total: Float = 0, count: Float = 0
        var before = previous
        for word in words {
            let k = key(word)
            guard k.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            total += score(k, before) + (favoured.contains(k) ? 1.5 : 0)
            count += 1
            before = k
        }
        if let next, next.contains(where: { $0.isLetter || $0.isNumber }) {
            total += score(next, before)
            count += 1
        }
        return count > 0 ? total / count : 0
    }
}
