import UIKit

/// Spelling checks, autocorrect picks and word suggestions.
/// Uses the bundled word list for how common words are, Apple's spell checker (UITextChecker) for guesses,
/// your own learned words, and the system lexicon (your text replacements and contact names).
@MainActor
final class Corrector {
    var lexicon: Lexicon?
    let learned = LearnedStore()
    private let checker = UITextChecker()
    private let language: String
    /// Text replacements from Settings > General > Keyboard > Text Replacement: shortcut -> phrase.
    private var replacements: [String: String] = [:]
    /// Contact names and other words iOS knows for you.
    private var systemWords = Set<String>()

    init() {
        let preferred = Locale.preferredLanguages.first?.replacingOccurrences(of: "-", with: "_") ?? "en_US"
        let available = UITextChecker.availableLanguages
        if available.contains(preferred) {
            language = preferred
        } else {
            language = available.first { $0.hasPrefix("en") } ?? "en_US"
        }
    }

    func useSystemLexicon(_ lexicon: UILexicon) {
        var replacements: [String: String] = [:]
        var words = Set<String>()
        for entry in lexicon.entries {
            if entry.userInput.caseInsensitiveCompare(entry.documentText) == .orderedSame {
                words.insert(entry.documentText.lowercased())
            } else {
                replacements[entry.userInput.lowercased()] = entry.documentText
            }
        }
        self.replacements = replacements
        self.systemWords = words
    }

    func replacement(for word: String) -> String? { replacements[word.lowercased()] }

    /// True when the word needs no fixing.
    func isKnown(_ word: String) -> Bool {
        if word.rangeOfCharacter(from: .decimalDigits) != nil { return true }
        let lower = word.lowercased()
        if lexicon?.contains(lower) == true || learned.knows(lower) || systemWords.contains(lower) { return true }
        // Proper names and acronyms the list doesn't have: trust capitalised words the checker accepts.
        let range = NSRange(location: 0, length: (word as NSString).length)
        let miss = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: language)
        return miss.location == NSNotFound
    }

    /// The fix autocorrect would make on the next space or punctuation, or nil to leave the word alone.
    func autocorrection(for word: String) -> String? {
        guard word.count >= 1 else { return nil }
        if let phrase = replacement(for: word) { return phrase }
        if word == "i" { return "I" }
        guard word.count >= 2 else { return nil }
        if word.lowercased() == "i'm" || word.lowercased() == "im" { return matchCase("I'm", like: word) }
        if isKnown(word) { return nil }
        guard let best = ranked(for: word).first, best.score >= 2.6 else { return nil }
        return matchCase(best.word, like: word)
    }

    /// Up to `limit` fixes for a misspelled word, best first.
    func corrections(for word: String, limit: Int) -> [String] {
        ranked(for: word).prefix(limit).map { matchCase($0.word, like: word) }
    }

    /// Completions of a word you're partway through.
    func completions(for prefix: String, limit: Int) -> [String] {
        guard let lexicon else { return [] }
        var result = lexicon.completions(of: prefix, limit: limit)
        let lower = prefix.lowercased()
        for (word, _) in learned.knownWords where word.lowercased().hasPrefix(lower) && word.count > prefix.count {
            if !result.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) { result.insert(word, at: 0) }
        }
        return result.prefix(limit).map { matchCase($0, like: prefix) }
    }

    private struct Candidate { let word: String; let score: Float }

    private func ranked(for word: String) -> [Candidate] {
        guard let lexicon else { return [] }
        let lower = word.lowercased()
        var best: [String: Float] = [:]
        func offer(_ candidate: String, penalty: Float) {
            let key = candidate.lowercased()
            guard key != lower else { return }
            let frequency = lexicon.frequency(of: key) ?? (learned.knows(key) ? 4.5 : nil)
            guard let frequency else { return }
            let display = lexicon.index(of: key).map { lexicon.words[$0] } ?? learned.form(of: key) ?? candidate
            best[display] = max(best[display] ?? -.infinity, frequency - penalty)
        }

        if let fixed = lexicon.withApostrophe(lower) { offer(fixed, penalty: 0.1) }

        let letters = Array(lower)
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz")
        for i in 0..<letters.count {
            // Wrong key: a neighbour on the keyboard is the likeliest slip.
            for c in alphabet where c != letters[i] {
                var copy = letters
                copy[i] = c
                offer(String(copy), penalty: Self.neighbours(letters[i]).contains(c) ? 0.9 : 2.2)
            }
            // Extra letter.
            var dropped = letters
            dropped.remove(at: i)
            if !dropped.isEmpty { offer(String(dropped), penalty: 1.3) }
            // Swapped letters.
            if i + 1 < letters.count, letters[i] != letters[i + 1] {
                var swapped = letters
                swapped.swapAt(i, i + 1)
                offer(String(swapped), penalty: 1.0)
            }
        }
        // Missing letter.
        for i in 0...letters.count {
            for c in alphabet {
                var copy = letters
                copy.insert(c, at: i)
                offer(String(copy), penalty: 1.4)
            }
        }
        let range = NSRange(location: 0, length: (lower as NSString).length)
        for guess in (checker.guesses(forWordRange: range, in: lower, language: language) ?? []).prefix(6) {
            offer(guess, penalty: guess.contains(" ") ? 3.0 : 1.5)
        }
        return best.map { Candidate(word: $0.key, score: $0.value) }.sorted { $0.score > $1.score }
    }

    /// Gives `word` the capitals of what you typed: "Teh" -> "The", "TEH" -> "THE". Words with their own
    /// capitals (I'm, Florida, NASA) keep them.
    func matchCase(_ word: String, like typed: String) -> String {
        guard let first = typed.first else { return word }
        if typed.count > 1, typed == typed.uppercased(), typed != typed.lowercased() { return word.uppercased() }
        if first.isUppercase, let head = word.first { return head.uppercased() + word.dropFirst() }
        return word
    }

    private static let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map(Array.init)

    /// Keys touching `c` on a QWERTY layout.
    static func neighbours(_ c: Character) -> Set<Character> {
        guard let r = rows.firstIndex(where: { $0.contains(c) }), let i = rows[r].firstIndex(of: c) else { return [] }
        var result = Set<Character>()
        for dr in -1...1 {
            let row = r + dr
            guard rows.indices.contains(row) else { continue }
            // The rows are offset by about half a key, so the neighbours above/below shift a little.
            let offset = dr == 0 ? 0 : (dr < 0 ? (r == 1 ? 0 : 1) : (r == 0 ? -1 : 0))
            for di in -1...1 {
                let j = i + di + offset
                if rows[row].indices.contains(j), rows[row][j] != c { result.insert(rows[row][j]) }
            }
        }
        return result
    }
}
