import UIKit

/// Spelling checks, autocorrect picks and word suggestions.
/// Uses the bundled word list for how common words are, Apple's spell checker (UITextChecker) for guesses,
/// your own learned words, and the system lexicon (your text replacements and contact names).
@MainActor
final class Corrector {
    /// Rankings made before the word list loaded found nothing, so they don't carry over.
    var lexicon: Lexicon? { didSet { rankCache = [] } }
    let learned = LearnedStore()
    /// Words in what you're writing right now, so suggestions lean towards your subject.
    let topic = TopicCache()
    private let checker = UITextChecker()
    /// The spell checker's language (see `use(_:)`).
    private var language: String
    /// English typing: the bundled word list, pairs and spatial fixes. Other languages lean on Apple's checker.
    private(set) var isEnglish = true
    /// False for a language the phone has no spell checker for: no autocorrect then.
    private(set) var correctsSpelling = true
    /// Text replacements from Settings > General > Keyboard > Text Replacement: shortcut -> phrase.
    private var replacements: [String: String] = [:]
    /// Contact names and other words iOS knows for you.
    private var systemWords = Set<String>()

    init() {
        language = Self.englishChecker()
    }

    /// The checker English typing has always used: your phone's first language if it has one, else English.
    private static func englishChecker() -> String {
        let preferred = Locale.preferredLanguages.first?.replacingOccurrences(of: "-", with: "_") ?? "en_US"
        let available = UITextChecker.availableLanguages
        if available.contains(preferred) { return preferred }
        return available.first { $0.hasPrefix("en") } ?? "en_US"
    }

    /// The phone's spell checker for `code` ("de_DE"), or one for the same language ("de"), or nil.
    static func checkerLanguage(for code: String) -> String? {
        let available = UITextChecker.availableLanguages
        if available.contains(code) { return code }
        let base = code.split(separator: "_").first.map(String.init) ?? code
        return available.first { $0 == base }
            ?? available.first { $0.hasPrefix(base + "_") || $0.hasPrefix(base + "-") }
    }

    /// Spelling follows the typing language. English is exactly as before; another language uses Apple's
    /// checker for it when the phone has one (German: de_DE), and no autocorrect when it doesn't.
    func use(_ typing: KeyboardLanguage) {
        rankCache = []
        if typing.isEnglish {
            isEnglish = true
            correctsSpelling = true
            language = Self.englishChecker()
            return
        }
        isEnglish = false
        if let code = typing.spellCheck, let match = Self.checkerLanguage(for: code) {
            language = match
            correctsSpelling = true
        } else {
            correctsSpelling = false
        }
    }

    private func checkerAccepts(_ word: String) -> Bool {
        let range = NSRange(location: 0, length: (word as NSString).length)
        let miss = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: language)
        return miss.location == NSNotFound
    }

    private func checkerGuesses(_ word: String) -> [String] {
        let range = NSRange(location: 0, length: (word as NSString).length)
        return (checker.guesses(forWordRange: range, in: word, language: language) ?? []).filter { !$0.contains(" ") }
    }

    /// Letters to change, add or remove to get from one word to the other (capitals ignored).
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a.lowercased()), y = Array(b.lowercased())
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var row = [i] + [Int](repeating: 0, count: y.count)
            for j in 1...y.count {
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = row
        }
        return previous[y.count]
    }

    /// Another language's fix keeps the capitals you typed: nouns aren't capitalised for you.
    private func keepCase(_ word: String, like typed: String) -> String {
        guard let first = typed.first, first.isLowercase, let head = word.first, head.isUppercase,
              typed.count < 2 || typed != typed.uppercased() else { return matchCase(word, like: typed) }
        return head.lowercased() + word.dropFirst()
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

    /// The quick check: in the word list, your words, or your contacts and text replacements. No spell checker,
    /// so it's cheap enough to call many times on a key press.
    func isListed(_ lower: String) -> Bool {
        lexicon?.contains(lower) == true || isOwn(lower) || systemWords.contains(lower)
    }

    /// A word autocorrect leaves alone as yours: one you put back after a fix or picked as typed, or one you've
    /// typed and left as typed often enough (Typing settings). A word that's a listed word missing its apostrophe
    /// ("dont") is yours only when you put it back: typed fast, it's nearly always the slip.
    func isOwn(_ lower: String) -> Bool {
        if learned.isKept(lower) { return true }
        return learned.owns(lower) && lexicon?.withApostrophe(lower)?.contains("'") != true
    }

    /// A letter whose tap landed at least this far from where you usually hit its key, in key widths, reads as
    /// a likely slip, so a real word with one is looked at again once the word after it is in. Square hits Off
    /// (Typing settings) turns this off too.
    static let offCentre: Float = 0.35

    /// Whether any letter's tap landed off its key's middle (where you usually hit that key) by `offCentre` or more.
    private func landedOffCentre(_ lower: String, _ taps: [[Character: Float]]?) -> Bool {
        guard squareWeight > 0, let taps, taps.count == lower.count else { return false }
        return zip(Array(lower), taps).contains { letter, near in (near[letter] ?? 0) >= Self.offCentre }
    }

    /// True when the word needs no fixing.
    func isKnown(_ word: String) -> Bool {
        if word.rangeOfCharacter(from: .decimalDigits) != nil { return true }
        let lower = word.lowercased()
        if !isEnglish {
            if isOwn(lower) || systemWords.contains(lower) { return true }
            guard correctsSpelling else { return true }
            if checkerAccepts(word) { return true }
            // A German noun typed without its capital (and the like) is a word: left alone, never capitalised.
            if let first = word.first, first.isLowercase { return checkerAccepts(first.uppercased() + word.dropFirst()) }
            return false
        }
        if lexicon?.contains(lower) == true || isOwn(lower) || systemWords.contains(lower) { return true }
        // Proper names and acronyms the list doesn't have: trust capitalised words the checker accepts.
        let range = NSRange(location: 0, length: (word as NSString).length)
        let miss = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: language)
        return miss.location == NSNotFound
    }

    // MARK: How likely a word is here

    /// How likely `lower` is as the next word, on the same scale as word frequency (Zipf: 7 is "the"-common,
    /// 3 is rare), mixing how common the word is, which words usually follow the one before (bundled pairs),
    /// what you yourself usually type after it, and the words already in what you're writing.
    func score(_ lower: String, _ context: TypingContext) -> Float {
        var common: Float = 0
        let index = lexicon?.index(of: lower)
        if let index, let lexicon { common = pow(10, lexicon.zipf[index] - 9) }
        let share = learned.share(of: lower)
        if share > 0 {
            // Your own words count even when the list doesn't have them.
            common = max(common, Float(3.2e-6)) + 0.004 * share
        }
        var p = common
        let previous = context.previous ?? LearnedStore.start
        if let before = context.previous, let lexicon, let bigrams = lexicon.bigrams,
           let first = lexicon.index(of: before), bigrams.knows(first) {
            let pair = index.flatMap { bigrams.logProbability(of: $0, after: first) }.map { pow(10, $0) } ?? 0
            p = 0.75 * pair + 0.25 * common
        }
        let mine = learned.pair(previous, lower)
        if mine.total > 0 {
            let weight = Float(mine.total) / Float(mine.total + 4) * 0.6
            p = (1 - weight) * p + weight * Float(mine.count) / Float(mine.total)
        }
        if let before = context.previous, let before2 = context.previous2 {
            let three = learned.triple(before2, before, lower)
            if three.total > 0 {
                let weight = Float(three.total) / Float(three.total + 3) * 0.6
                p = (1 - weight) * p + weight * Float(three.count) / Float(three.total)
            }
        }
        let topical = topic.share(of: lower)
        if topical > 0 { p = 0.9 * p + 0.1 * topical }
        return 9 + log10(max(p, 1e-12))
    }

    /// The display form of a lowercase word: "i'm" -> "I'm", "nasa" -> "NASA", or how you've typed it.
    private func display(_ lower: String) -> String {
        if let lexicon, let index = lexicon.index(of: lower) { return lexicon.words[index] }
        return learned.form(of: lower) ?? lower
    }

    // MARK: Fixes

    /// How likely a fix has to read (Zipf scale, after its slip penalty) before autocorrect makes it on its own.
    static let autocorrectFloor: Float = 3.0
    /// How far the best fix has to be ahead of the next one before autocorrect makes it on its own.
    static let autocorrectMargin: Float = 0.35
    /// Light autocorrect: added to the floor, and the lead the best fix needs over the next one.
    static let lightExtraFloor: Float = 0.5
    static let lightMargin: Float = 0.7
    /// Typing settings: where the letter model calls a word unusual, in bits per letter from the median real word.
    var typoCutoff: Float = 0
    /// Typing settings: how much likelier, as a power of ten, a fix has to be before the word after it changes a
    /// real word you typed.
    var realWordBar: Float = 2
    /// Typing settings: how much a letter your finger hit squarely counts against changing it (0 off). A square
    /// hit is most likely the letter you meant; a tap off its key's middle is more likely a slip.
    var squareWeight: Float = 1.5
    /// Typing settings: how much where your finger landed, measured from each key's usual spot (touch
    /// calibration), counts against how likely the words are when reading what you meant. 1 is how it was
    /// before Dec 27; 1.5 (heavy) unless changed.
    var aimWeight: Float = 1.5
    /// What a tap costs per squared key width away from a letter's usual spot.
    private var tapCost: Float { 1.1 * aimWeight }
    /// Fixes you backed out of this session (what you typed -> the fix, lowercase): never made again until the
    /// keyboard closes.
    private var undone: [String: Set<String>] = [:]

    func rejectFix(typed: String, fix: String) {
        let t = typed.lowercased(), f = fix.lowercased()
        guard t != f else { return }
        undone[t, default: []].insert(f)
    }

    func clearUndone() { undone = [:] }

    private func wasUndone(_ typed: String, _ fix: String) -> Bool {
        undone[typed.lowercased()]?.contains(fix.lowercased()) == true
    }

    /// How much each typed letter's own tap counts against changing it: the weight in full for a tap on its
    /// key's middle (where you usually hit that key, from calibration), nothing from about half a key off.
    private func squareCosts(_ letters: [Character], _ taps: [[Character: Float]]?) -> [Float] {
        guard let taps, squareWeight > 0, taps.count == letters.count else { return [Float](repeating: 0, count: letters.count) }
        return letters.indices.map { i in
            let hit = taps[i][letters[i]] ?? 1
            return squareWeight * max(0, 1 - hit / 0.45)
        }
    }

    /// The fix autocorrect would make on the next space or punctuation, or nil to leave the word alone. A fix you
    /// backed out of this session isn't made again.
    func autocorrection(for word: String, _ context: TypingContext = TypingContext()) -> String? {
        guard let fix = autocorrectionCandidate(for: word, context) else { return nil }
        return wasUndone(word, fix) ? nil : fix
    }

    private func autocorrectionCandidate(for word: String, _ context: TypingContext) -> String? {
        lastFixFromTouches = false
        guard word.count >= 1 else { return nil }
        if let phrase = replacement(for: word) { return phrase }
        // A word with a digit in it (PC4, DDR4) is a code or a model name: always as typed. A digit typed inside
        // a word for the letter under it ("b3cause") is fixed on its own (digitSlip, from Typing).
        if word.contains(where: { $0.isNumber }) { return nil }
        if !isEnglish {
            guard correctsSpelling, word.count >= 2, !isKnown(word) else { return nil }
            let reach = word.count <= 4 ? 1 : 2
            guard let guess = checkerGuesses(word).first(where: { Self.distance($0, word) <= reach }) else { return nil }
            let fixed = keepCase(guess, like: word)
            return fixed == word ? nil : fixed
        }
        if word == "i" { return "I" }
        if word.count == 1 {
            // A lone letter that isn't a word is a word with a letter lost ("y" for "my").
            if context.previous != nil, let first = word.first, first.isUppercase { return nil }
            if let fix = droppedLetterFix(word, context) { return matchCase(fix, like: word) }
            return loneSlip(word, context)
        }
        if word.lowercased() == "i'm" || word.lowercased() == "im" { return matchCase("I'm", like: word) }
        // A capitalised word in the middle of a sentence is most likely a name: leave it as typed.
        if context.previous != nil, let first = word.first, first.isUppercase { return nil }
        // Light: a word that's already a word (in the list, yours, a contact, or one Apple's checker takes) is
        // never swapped for another, whether it's rare and short or the fingers landed off-centre.
        if context.light {
            if isKnown(word) { return nil }
        } else if let fix = rareShortSlip(word, context) { return matchCase(fix, like: word) }
        if isKnown(word) {
            guard let fix = touchFix(word, context) else { return nil }
            lastFixFromTouches = true
            return matchCase(fix, like: word)
        }
        let options = ranked(for: word, context)
        // A long word with a letter or two missing is rarely anything but the word you meant, so it needs
        // less to go on than a short one ("delibrately", "keybord", "diagnostc" were left alone before).
        // Light asks for half a step more on the floor and twice the lead over the next fix (about five times
        // as likely), so only a clear fix is made on its own; anything closer stays as typed, with the fixes
        // in the suggestions.
        let floor: Float = (word.count >= 7 ? 2.0 : (word.count >= 5 ? 2.5 : Self.autocorrectFloor))
            + (context.light ? Self.lightExtraFloor : 0)
        let margin: Float = context.light ? Self.lightMargin : Self.autocorrectMargin
        guard let best = options.first, best.score >= floor else {
            trace?("best fix \(options.first.map { "\($0.word) \($0.score)" } ?? "none") under the floor \(floor)")
            return checkerFix(word, taps: context.taps)
        }
        // A close call between two words is the context guessing, not a clear fix: leave the word for you
        // to pick from the suggestions instead of swapping it on the space. Apple's checker can still settle it
        // when it has one guess a slip away (or two slips the taps point to, in a long word).
        if options.count > 1, best.score - options[1].score < margin {
            trace?("close call: \(best.word) \(best.score) vs \(options[1].word) \(options[1].score), margin \(margin)")
            return checkerFix(word, taps: context.taps)
        }
        return matchCase(best.word, like: word)
    }

    /// A word left as typed ("mund", "keybkurd", or a real word like "fir" in "fir correction"), looked at again
    /// once the word after it is in: the fix it takes is the one that the word after it makes clearly the
    /// likeliest. Never one of your own words, a contact or text replacement, a word capitalised mid-sentence or
    /// one with a digit, and only a word the pretrained letter model finds more surprising than the median real
    /// word. The word after it has to lift the fix (the pair is listed and likelier than the next word on its
    /// own), and the fix has to clear the same floor and lead as a fix made on the space at this strength. A real
    /// word (in the list, or one Apple's checker takes) changes only when the fix, with the word after it, is at
    /// least a hundred times likelier than the word as typed (the same bar a fix read from where the fingers
    /// landed has to clear; Typing settings can make it ten or a thousand).
    func followOnFix(for typed: String, _ context: TypingContext, next: String) -> String? {
        guard isEnglish, correctsSpelling, typed.count >= 2, !typed.contains(where: { $0.isNumber }),
              let lexicon, let letters = lexicon.letters, let bigrams = lexicon.bigrams else { return nil }
        if context.previous != nil, let first = typed.first, first.isUppercase { return nil }
        let lower = typed.lowercased()
        // A word in the list is never "yours" by count alone: a slip into a real word ("id" for "of") is counted
        // every time it's typed. Only one you put back after a fix stays as typed.
        guard replacement(for: typed) == nil, !learned.isKept(lower), lexicon.contains(lower) || !isOwn(lower),
              !systemWords.contains(lower), let nextIndex = lexicon.index(of: next) else {
            trace?("follow-on: \(typed) is kept or yours, a contact, or \(next) isn't listed"); return nil
        }
        let real = isKnown(typed)
        // Looked at again when the letter model finds it unusual, or, for a real word, when a finger landed off
        // a key's middle ("id" with i hit toward o and d toward f, before "the").
        guard letters.looksLikeTypo(typed, cutoff: typoCutoff) || (real && landedOffCentre(lower, context.taps)) else {
            trace?("follow-on: \(typed) looks like a word and no tap was off centre"); return nil
        }
        // log10 of how likely the next word is on its own, on the pairs' scale.
        let alone = lexicon.zipf[nextIndex] - 9
        // How much the word after it lifts a word. The pairs file keeps only each word's commonest followers, so
        // a pair it doesn't list ("not being") counts only a little against.
        func lift(_ word: String) -> Float {
            guard let first = lexicon.index(of: word), bigrams.knows(first) else { return 0 }
            return bigrams.logProbability(of: nextIndex, after: first).map { min(3, $0 - alone) } ?? -0.25
        }
        var scored: [(word: String, score: Float, lift: Float)] = []
        for option in ranked(for: typed, context).prefix(8) {
            let up = lift(option.word)
            scored.append((option.word, option.score + up, up))
        }
        scored.sort { $0.score > $1.score }
        trace?("follow-on \(typed) before \(next): " + scored.prefix(3).map { "\($0.word) \($0.score) (lift \($0.lift))" }
            .joined(separator: ", ") + "; as typed \(score(lower, context)) (lift \(lift(lower)))")
        // A word the letter model flagged changes only when the word after it lifts the fix. A real word read
        // again from the taps needs the word after it to fit the fix about as well as the word as typed.
        // A rare real word ("nor", "hist") is often flagged by the letter model too: the taps still decide it.
        let tapped = real && landedOffCentre(lower, context.taps)
        guard let best = scored.first, tapped ? best.lift >= lift(lower) - 0.5 : best.lift > 0 else { return nil }
        let floor: Float = (typed.count >= 7 ? 2.0 : (typed.count >= 5 ? 2.5 : Self.autocorrectFloor))
            + (context.light ? Self.lightExtraFloor : 0)
        let margin: Float = context.light ? Self.lightMargin : Self.autocorrectMargin
        guard best.score >= floor else { return nil }
        if scored.count > 1, best.score - scored[1].score < margin { return nil }
        if real, best.score < score(lower, context) + lift(lower) + realWordBar { return nil }
        if wasUndone(typed, best.word) { return nil }
        return matchCase(best.word, like: typed)
    }

    /// A word the bundled list of 50,000 doesn't have ("autocorrwct" for "autocorrect"): Apple's on-device spell
    /// checker's guess, only for a word of six letters or more (or five with an off-centre tap pointing to a
    /// neighbour), only when the guess is one slip away (a neighbouring key, or one letter missing or extra) and
    /// no other guess is that close.
    private func checkerFix(_ word: String, taps: [[Character: Float]]? = nil) -> String? {
        let validTaps = taps?.count == word.count ? taps : nil
        guard (word.count >= 6 || (word.count == 5 && validTaps != nil)),
              correctsSpelling, word.allSatisfy({ $0.isLetter }) else { return nil }
        // The suggestion bar and the space both ask about the same word: the spell checker runs once for it.
        if let cached = checkerFixCache, cached.word == word, cached.language == language, cached.tapped == (validTaps != nil) {
            return cached.fix
        }
        let fix = checkerFixNow(word, taps: validTaps)
        checkerFixCache = (word, language, validTaps != nil, fix)
        return fix
    }
    private var checkerFixCache: (word: String, language: String, tapped: Bool, fix: String?)?

    /// A long word (eight letters or more) with two slipped keys, each tap landed off its key's middle and
    /// toward the guess's letter ("autocotrext": t hit on r's side, x on c's side), is as clear as one slip.
    private func twoTappedSlips(_ typed: [Character], _ guess: [Character], _ differ: [Int],
                                _ taps: [[Character: Float]]?) -> Bool {
        guard typed.count >= 8, differ.count == 2, let taps else { return false }
        return differ.allSatisfy { i in
            let hit = taps[i][typed[i]] ?? 0
            guard hit >= Self.offCentre, let toward = taps[i][guess[i]] else { return false }
            return toward < 1.0
        }
    }

    private func checkerFixNow(_ word: String, taps: [[Character: Float]]?) -> String? {
        let typed = Array(word.lowercased())
        let allGuesses = checkerGuesses(word)
        let eligible = allGuesses.filter { guess in
            // A guess with a capital the word didn't have is a name, not a fix.
            guess.allSatisfy({ $0.isLetter }) && guess.lowercased() != String(typed)
                && (guess.first?.isUppercase != true || word.first?.isUppercase == true)
        }
        let close = eligible.filter { guess in
            let g = Array(guess.lowercased())
            if g.count == typed.count {
                let differ = typed.indices.filter { typed[$0] != g[$0] }
                if typed.count == 5 {
                    guard differ.count == 1, let taps else { return false }
                    let i = differ[0]
                    guard Self.neighbours(typed[i]).contains(g[i]),
                          (taps[i][typed[i]] ?? 0) >= Self.offCentre,
                          let toward = taps[i][g[i]], toward < 0.8 else { return false }
                    return true
                }
                if twoTappedSlips(typed, g, differ, taps) { return true }
                return differ.count == 1 && Self.neighbours(typed[differ[0]]).contains(g[differ[0]])
            }
            return typed.count >= 6 && abs(g.count - typed.count) == 1 && Self.distance(guess, word) == 1
        }
        trace?("checker guesses for \(word): \(allGuesses.prefix(6).joined(separator: ", ")); close: \(close.joined(separator: ", "))")
        // Two or more guesses a slip away ("mistakez": mistakes or mistake): the one the finger pointed to, when
        // only one does (z hit toward s).
        if close.count > 1, let taps {
            let pointed = close.filter { guess in
                let g = Array(guess.lowercased())
                guard g.count == typed.count else { return false }
                return typed.indices.allSatisfy { i in typed[i] == g[i] || (taps[i][g[i]].map { $0 < 0.8 } ?? false) }
            }
            if pointed.count == 1, let fix = pointed.first { return matchCase(fix, like: word) }
        }
        if close.count == 1, let fix = close.first { return matchCase(fix, like: word) }
        // A long word (8+ letters) where Apple's checker has literally one guess at distance 2 and at least one
        // differing letter was tapped off-centre toward that guess ("keybkurd" -> "keyboard").
        if close.isEmpty, typed.count >= 8, eligible.count == 1, let only = eligible.first, let taps {
            let g = Array(only.lowercased())
            if g.count == typed.count {
                let differ = typed.indices.filter { typed[$0] != g[$0] }
                if differ.count == 2, differ.contains(where: { i in
                    (taps[i][typed[i]] ?? 0) >= Self.offCentre && (taps[i][g[i]].map { $0 < 0.8 } ?? false)
                }) {
                    return matchCase(only, like: word)
                }
            }
        }
        return nil
    }

    /// Up to `limit` fixes for a misspelled word, best first.
    func corrections(for word: String, limit: Int, _ context: TypingContext = TypingContext()) -> [String] {
        if !isEnglish {
            guard correctsSpelling else { return [] }
            return checkerGuesses(word).filter { $0.lowercased() != word.lowercased() }
                .prefix(limit).map { keepCase($0, like: word) }
        }
        return ranked(for: word, context).prefix(limit).map { matchCase($0.word, like: word) }
    }

    /// Completions of a word you're partway through, the likeliest here first.
    func completions(for prefix: String, limit: Int, _ context: TypingContext = TypingContext()) -> [String] {
        if !isEnglish {
            guard !prefix.isEmpty else { return [] }
            let lower = prefix.lowercased()
            var found: [String] = []
            if correctsSpelling {
                let range = NSRange(location: 0, length: (prefix as NSString).length)
                found += checker.completions(forPartialWordRange: range, in: prefix, language: language) ?? []
            }
            found += learned.words(startingWith: lower).map { learned.form(of: $0) ?? $0 }
            var seen = Set<String>()
            return found.filter { $0.lowercased() != lower && !$0.contains(" ") && seen.insert($0.lowercased()).inserted }
                .prefix(limit).map { keepCase($0, like: prefix) }
        }
        guard let lexicon, !prefix.isEmpty else { return [] }
        let lower = prefix.lowercased()
        var candidates = Set(lexicon.completionIndices(of: lower, limit: 40).map { lexicon.words[$0].lowercased() })
        candidates.formUnion(learned.words(startingWith: lower))
        candidates.formUnion(topic.words(startingWith: lower))
        if let before = context.previous {
            if let bigrams = lexicon.bigrams, let first = lexicon.index(of: before) {
                for follower in bigrams.followers(of: first) {
                    let word = lexicon.words[follower.word].lowercased()
                    if word.hasPrefix(lower) { candidates.insert(word) }
                }
            }
            for word in learned.followers(of: before, before: context.previous2) where word.hasPrefix(lower) {
                candidates.insert(word)
            }
        }
        candidates.remove(lower)
        return candidates
            .map { ($0, score($0, context)) }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map { matchCase(display($0.0), like: prefix) }
    }

    /// Likely next words after a space, best first. `smart` are guesses from Apple's on-device model,
    /// best first; they get a lift but still have to make sense here.
    func predictions(_ context: TypingContext, limit: Int, smart: [String] = []) -> [String] {
        if !isEnglish {
            // Only what you yourself usually type next: the bundled pairs are English.
            let words = learned.followers(of: context.previous ?? LearnedStore.start, before: context.previous2)
            return words.map { ($0, score($0, context)) }
                .sorted { $0.1 > $1.1 }
                .prefix(limit)
                .map { learned.form(of: $0.0) ?? $0.0 }
        }
        guard let lexicon else { return [] }
        var candidates: [String: Float] = [:]
        if let before = context.previous, let bigrams = lexicon.bigrams, let first = lexicon.index(of: before) {
            for follower in bigrams.followers(of: first) {
                candidates[lexicon.words[follower.word].lowercased()] = 0
            }
        }
        for word in learned.followers(of: context.previous ?? LearnedStore.start, before: context.previous2) {
            candidates[word] = 0
        }
        let lift: [Float] = [1.2, 0.8, 0.5]
        for (rank, word) in smart.enumerated() {
            let lower = word.lowercased()
            guard lexicon.contains(lower) || isOwn(lower) else { continue }
            candidates[lower] = lift[min(rank, 2)]
        }
        if candidates.isEmpty && context.previous == nil {
            for word in ["i", "the", "it"] { candidates[word] = 0 }
        }
        return candidates
            .map { ($0.key, score($0.key, context) + $0.value) }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map { display($0.0) }
    }

    private struct Candidate { let word: String; let score: Float }

    /// The word list has short rare entries ("tb", "th", "ms", "wen") that are nearly always a slip. Such a word,
    /// right where the bundled word pairs expect a common longer word ("in tb vicinity", "of th words"), is
    /// fixed like a misspelling. Never a word you've typed yourself before or one of your contacts, never a
    /// capitalised word, and only when the fix is far likelier there.
    private func rareShortSlip(_ word: String, _ context: TypingContext) -> String? {
        let lower = word.lowercased()
        guard (2...3).contains(lower.count), let previous = context.previous?.lowercased(), let lexicon,
              let index = lexicon.index(of: lower), lexicon.zipf[index] < 4.5,
              !isOwn(lower), !systemWords.contains(lower), !pairListed(previous, lower) else { return nil }
        if let first = word.first, first.isUppercase { return nil }
        let typed = score(lower, context)
        guard let best = ranked(for: word, context).first(where: {
            $0.word.filter { $0 != "'" }.count > lower.count && pairListed(previous, $0.word.lowercased())
        }), best.score - typed >= 2.0 else { return nil }
        return best.word
    }

    /// A single letter that isn't a word on its own: the two-letter word it makes with one letter put back,
    /// before or after it, when the word before makes one of them clearly the likeliest ("in y car" reads
    /// "in my car"). Only words the bundled pairs list after the word before, so a lone letter at the start of
    /// a sentence, or one the sentence doesn't point anywhere, stays as typed.
    private func droppedLetterFix(_ word: String, _ context: TypingContext) -> String? {
        let lower = word.lowercased()
        guard let letter = lower.first, letter.isLetter, let lexicon, !lexicon.contains(lower), !isOwn(lower),
              let previous = context.previous?.lowercased() else { return nil }
        var options: [(word: String, score: Float)] = []
        for c in "abcdefghijklmnopqrstuvwxyz" {
            for candidate in [String(c) + lower, lower + String(c)] where lexicon.contains(candidate)
                && pairListed(previous, candidate) && !options.contains(where: { $0.word == candidate }) {
                options.append((candidate, score(candidate, context)))
            }
        }
        options.sort { $0.score > $1.score }
        guard let best = options.first, best.score >= Self.autocorrectFloor else { return nil }
        if options.count > 1, best.score - options[1].score < Self.autocorrectMargin { return nil }
        return display(best.word)
    }

    /// Set only by the sample check (Tests/Corrector): told why a fix was or wasn't made. Nil on the phone.
    var trace: ((String) -> Void)?

    /// The best few fixes for `word` with their scores, for the sample check.
    func scoredFixes(for word: String, _ context: TypingContext, limit: Int = 4) -> [(word: String, score: Float)] {
        ranked(for: word, context).prefix(limit).map { ($0.word, $0.score) }
    }

    /// Typing settings: fix a digit typed inside a word for the letter below it ("b3cause").
    var digitInWord = true

    private static let underDigit: [Character: Character] = [
        "1": "q", "2": "w", "3": "e", "4": "r", "5": "t", "6": "y", "7": "u", "8": "i", "9": "o", "0": "p"
    ]

    /// One digit, with a letter on each side of it, the rest letters, and the letter under that digit makes a word
    /// in the list of four letters or more. A code like PC4 (digit at the end) or 4ever (at the start) stays.
    func digitSlip(_ word: String) -> String? {
        guard digitInWord else { return nil }
        let chars = Array(word)
        let digits = chars.indices.filter { chars[$0].isNumber }
        guard isEnglish, chars.count >= 4, digits.count == 1, let at = digits.first, at > 0, at < chars.count - 1,
              chars[at - 1].isLetter, chars[at + 1].isLetter,
              chars.indices.allSatisfy({ $0 == at || chars[$0].isLetter || chars[$0] == "'" }),
              let letter = Self.underDigit[chars[at]], let lexicon else { return nil }
        var fixed = chars
        fixed[at] = letter
        let candidate = String(fixed)
        guard lexicon.contains(candidate.lowercased()) else { return nil }
        return matchCase(display(candidate.lowercased()), like: candidate)
    }

    /// A lone letter that isn't a word, tapped close to the i or a key, where the word before is usually followed
    /// by that word ("am j typing": j hit for i). Only with the taps to show it and a word before it.
    private func loneSlip(_ word: String, _ context: TypingContext) -> String? {
        let lower = word.lowercased()
        guard isEnglish, lower != "a", lower != "i", let letter = lower.first, letter.isLetter,
              let previous = context.previous?.lowercased(), let near = context.taps?.first, context.taps?.count == 1
        else { return nil }
        var best: (word: String, score: Float)?
        for option in ["i", "a"] {
            trace?("lone \(lower): \(option) \(near[Character(option)].map { "\($0) away" } ?? "out of reach"), "
                   + "listed after \(previous): \(pairListed(previous, option)), score \(score(option, context))")
            // The pairs file keeps only the commonest followers ("am I" isn't listed), so the score decides.
            guard let d = near[Character(option)], d < 0.8 else { continue }
            let value = score(option, context) - min(2.6, 0.3 + tapCost * d * d)
            if value > (best?.score ?? -.infinity) { best = (option, value) }
        }
        let floor = Self.autocorrectFloor + (context.light ? Self.lightExtraFloor : 0)
        guard let best, best.score >= floor else { return nil }
        return best.word == "i" ? "I" : matchCase("a", like: word)
    }

    /// When the last `autocorrection` came from `touchFix` (a real word read again from the touches).
    private(set) var lastFixFromTouches = false

    /// A real word whose taps say you meant a far likelier one: each changed letter's tap landed off its key's
    /// middle and within about three quarters of a key of the other letter's middle (where you really hit that
    /// key, from calibration), and the other word is at least a hundred times likelier here ("if" tapped on
    /// i's right edge before "the" reads "of"). One or two letters, same length only. Never a word you've
    /// typed after the same word before, one of your contacts, or a capitalised word mid-sentence.
    private func touchFix(_ word: String, _ context: TypingContext) -> String? {
        guard context.readTouches, isEnglish, let lexicon, let taps = context.taps, taps.count == word.count,
              (2...12).contains(word.count) else { return nil }
        let lower = word.lowercased()
        guard lexicon.contains(lower), !systemWords.contains(lower) else { return nil }
        if learned.pair(context.previous?.lowercased() ?? LearnedStore.start, lower).count > 0 { return nil }
        let letters = Array(lower)
        let typed = letters.compactMap(Self.slot)
        guard typed.count == letters.count else { return nil }
        // Per letter: how far the tap was from the key it typed, and the letters it was close enough to be.
        var reach: [[Float]] = []
        var anyOff = false
        for i in letters.indices {
            let hit = taps[i][letters[i]] ?? 0
            var row = [Float](repeating: .infinity, count: 26)
            if hit >= 0.3 {
                anyOff = true
                for (c, d) in taps[i] where c != letters[i] && d <= 0.75 {
                    if let k = Self.slot(c) { row[k] = 0.3 + tapCost * max(0, d * d - hit * hit) }
                }
            }
            row[typed[i]] = 0
            reach.append(row)
        }
        guard anyOff else { return nil }
        let own = score(lower, context)
        var found: [(word: String, score: Float)] = []
        lexicon.forEachASCIIWord(ofLength: letters.count) { candidate in
            var cost: Float = 0
            var changed = 0
            for i in 0..<candidate.count {
                let w = Int(candidate[i]) - 97
                cost += reach[i][w]
                if w != typed[i] { changed += 1 }
                if cost == .infinity || changed > 2 { break }
            }
            guard cost < .infinity, (1...2).contains(changed) else { return }
            var key = String(decoding: candidate, as: UTF8.self)
            if !lexicon.contains(key) { guard let fixed = lexicon.withApostrophe(key)?.lowercased() else { return }; key = fixed }
            let value = score(key, context) - cost
            if value >= own + 2.0, value >= Self.autocorrectFloor { found.append((key, value)) }
        }
        found.sort { $0.score > $1.score }
        guard let best = found.first else { return nil }
        if found.count > 1, best.score - found[1].score < Self.autocorrectMargin { return nil }
        return display(best.word)
    }

    /// True when the bundled word pairs list `next` after `previous`.
    private func pairListed(_ previous: String, _ next: String) -> Bool {
        guard let lexicon, let bigrams = lexicon.bigrams, let first = lexicon.index(of: previous),
              let second = lexicon.index(of: next) else { return false }
        return bigrams.logProbability(of: second, after: first) != nil
    }

    /// The last few rankings, with the taps each was read from. A space asks for the word again after the
    /// mess fixes have ranked other words (a joined or split try), and a word typed again with taps elsewhere
    /// has to be ranked again.
    private var rankCache: [(key: String, taps: [[Character: Float]]?, value: [Candidate])] = []

    private func ranked(for word: String, _ context: TypingContext) -> [Candidate] {
        let key = [word, context.previous ?? "", context.previous2 ?? "", context.taps == nil ? "" : "t"].joined(separator: "|")
        if let hit = rankCache.last(where: { $0.key == key && $0.taps == context.taps }) { return hit.value }
        let value = rank(word, context)
        rankCache.append((key, context.taps, value))
        if rankCache.count > 4 { rankCache.removeFirst() }
        return value
    }

    private func rank(_ word: String, _ context: TypingContext) -> [Candidate] {
        guard let lexicon else { return [] }
        let lower = word.lowercased()
        // Where each letter was tapped: how far the finger was from nearby keys, in key widths.
        let taps = context.taps?.count == lower.count ? context.taps : nil
        var best: [String: Float] = [:]
        func offer(_ candidate: String, penalty: Float, overwrite: Bool = true) {
            var key = candidate.lowercased()
            guard key != lower else { return }
            if !(lexicon.contains(key) || isOwn(key)) {
                // "isnt" from "isn" plus a missing t: the word is "isn't". Before build 44 a fix that needed its
                // apostrophe put back was never offered.
                guard let fixed = lexicon.withApostrophe(key)?.lowercased(), fixed != lower else { return }
                key = fixed
            }
            let shown = display(key)
            if !overwrite, best[shown] != nil { return }
            best[shown] = max(best[shown] ?? -.infinity, score(key, context) - penalty)
        }

        if let fixed = lexicon.withApostrophe(lower) { offer(fixed, penalty: 0.1) }

        let letters = Array(lower)
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz")
        // A letter hit squarely was most likely meant: changing it, or dropping it, costs more.
        let square = squareCosts(letters, taps)
        for i in 0..<letters.count {
            // Worked out once per letter, not once per other key.
            let near = taps == nil ? Self.neighbours(letters[i]) : []
            // Wrong key: the closer your finger was to the other key, the likelier the slip.
            for c in alphabet where c != letters[i] {
                var copy = letters
                copy[i] = c
                let penalty: Float
                if let taps {
                    // Keys outside tap reach (>= 1.6 key widths from the finger) are physically implausible slips.
                    penalty = taps[i][c].map { min(2.6, 0.3 + tapCost * $0 * $0) } ?? 4.5
                } else {
                    penalty = near.contains(c) ? 0.9 : 2.2
                }
                offer(String(copy), penalty: penalty + square[i])
            }
            // Extra letter.
            var dropped = letters
            dropped.remove(at: i)
            if !dropped.isEmpty { offer(String(dropped), penalty: 1.3 + square[i]) }
            // Swapped letters.
            if i + 1 < letters.count, letters[i] != letters[i + 1] {
                var swapped = letters
                swapped.swapAt(i, i + 1)
                offer(String(swapped), penalty: 1.0 + (square[i] + square[i + 1]) / 2)
            }
        }
        // Several slipped keys in one word, like "shiwubg" for "showing": every word of the same length,
        // costed by how far each tap was from that word's key compared with the key that was hit.
        if let taps { offerSpatial(letters, taps: taps, square: square, offer: { offer($0, penalty: $1) }) }
        // One or two missing letters, alone or with a slipped key: "worin" for "working", "tb" for "the".
        offerGapped(letters, taps: taps, square: square, offer: { offer($0, penalty: $1) })
        // Missing letter.
        for i in 0...letters.count {
            for c in alphabet {
                var copy = letters
                copy.insert(c, at: i)
                // A key that never registered is the commonest slip in fast typing, more than an extra letter.
                offer(String(copy), penalty: 1.1)
            }
        }
        let range = NSRange(location: 0, length: (lower as NSString).length)
        for guess in (checker.guesses(forWordRange: range, in: lower, language: language) ?? []).prefix(6)
        where !guess.contains(" ") {
            // When we have tap coordinates, don't let Apple's tap-blind flat 1.5 penalty overwrite a candidate
            // already scored from the actual finger positions (e.g. "types" overriding "typos" on "typis").
            offer(guess, penalty: 1.5, overwrite: taps == nil)
        }
        return best.map { Candidate(word: $0.key, score: $0.value) }.sorted { $0.score > $1.score }
    }

    /// Your own words (ones the list doesn't have) by length, as bytes, rebuilt when they change.
    private var ownByLength: (revision: Int, words: [Int: [[UInt8]]])?

    private func ownWords(ofLength n: Int) -> [[UInt8]] {
        if ownByLength?.revision != learned.revision {
            var grouped: [Int: [[UInt8]]] = [:]
            for word in learned.ownWords where lexicon?.contains(word) != true && isOwn(word) {
                let bare = word.utf8.filter { $0 != 39 }
                guard bare.count >= 2, bare.count <= 16, bare.allSatisfy({ $0 >= 97 && $0 <= 122 }) else { continue }
                grouped[bare.count, default: []].append(Array(bare))
            }
            ownByLength = (learned.revision, grouped)
        }
        return ownByLength?.words[n] ?? []
    }

    /// a to z as 0 to 25.
    private static func slot(_ c: Character) -> Int? {
        guard let a = c.asciiValue, a >= 97, a <= 122 else { return nil }
        return Int(a) - 97
    }

    private func offerSpatial(_ letters: [Character], taps: [[Character: Float]], square: [Float],
                              offer: (String, Float) -> Void) {
        // Two-letter words too: "id" with both taps off toward o and f is "of".
        guard letters.count >= 2, let lexicon else { return }
        let typed = letters.compactMap(Self.slot)
        guard typed.count == letters.count else { return }
        // Cost of each tap reading as each letter: 0 for the key that was hit, more the further away.
        let cost: [[Float]] = letters.indices.map { i in
            let hit = taps[i][letters[i]] ?? 0
            var row = [Float](repeating: .infinity, count: 26)
            for (c, d) in taps[i] { if let k = Self.slot(c) { row[k] = max(0, tapCost * (d * d - hit * hit)) + square[i] } }
            row[typed[i]] = 0
            return row
        }
        let limit: Float = 4.0
        func check(_ word: UnsafeBufferPointer<UInt8>) {
            var total: Float = 0
            var changed = 0
            for i in 0..<word.count {
                let w = Int(word[i]) - 97
                total += cost[i][w]
                if w != typed[i] { changed += 1 }
                if total > limit { break }
            }
            // One slip is already covered above; this pass is for two or more.
            guard total <= limit, changed >= 2 else { return }
            offer(String(decoding: word, as: UTF8.self), total + 0.2 * Float(changed))
        }
        lexicon.forEachASCIIWord(ofLength: letters.count) { check($0) }
        for word in ownWords(ofLength: letters.count) { word.withUnsafeBufferPointer { check($0) } }
    }

    /// Words one or two letters longer than what was typed: letters your finger never registered, with up to
    /// one more slipped key. Costed letter by letter (a missing letter 1.1, a slipped key by how near the
    /// finger was, an extra letter 1.3) and only kept under 3, so a fix needs a clear match.
    private func offerGapped(_ letters: [Character], taps: [[Character: Float]]?, square: [Float],
                             offer: (String, Float) -> Void) {
        let n = letters.count
        guard n >= 2, n <= 14, let lexicon else { return }
        let typed = letters.compactMap(Self.slot)
        guard typed.count == n else { return }
        let missing: Float = 1.1, extra: Float = 1.3, limit: Float = 3.0, never: Float = 9
        // What each typed letter costs read as each other letter.
        var sub = [Float](repeating: never, count: n * 26)
        for i in 0..<n {
            sub[i * 26 + typed[i]] = 0
            if let taps {
                for (c, d) in taps[i] where c != letters[i] {
                    if let k = Self.slot(c) { sub[i * 26 + k] = min(2.6, 0.3 + tapCost * d * d) + square[i] }
                }
            } else {
                for c in Self.neighbours(letters[i]) { if let k = Self.slot(c) { sub[i * 26 + k] = 0.9 } }
            }
        }
        var previous = [Float](repeating: 0, count: n + 1)
        var current = previous
        func check(_ word: UnsafeBufferPointer<UInt8>, length m: Int) {
            // The first letter is nearly always there: start from words beginning near the first tap.
            guard sub[Int(word[0]) - 97] <= 1.5 else { return }
            for i in 0...n { previous[i] = Float(i) * extra }
            var within = true
            for j in 0..<m {
                let w = Int(word[j]) - 97
                current[0] = previous[0] + missing
                var lowest = current[0]
                for i in 1...n {
                    let v = min(previous[i - 1] + sub[(i - 1) * 26 + w], previous[i] + missing, current[i - 1] + extra)
                    current[i] = v
                    if v < lowest { lowest = v }
                }
                if lowest > limit { within = false; break }
                swap(&previous, &current)
            }
            guard within, previous[n] <= limit else { return }
            offer(String(decoding: word, as: UTF8.self), previous[n])
        }
        for m in (n + 1)...(n + 2) {
            lexicon.forEachASCIIWord(ofLength: m) { check($0, length: m) }
            for word in ownWords(ofLength: m) { word.withUnsafeBufferPointer { check($0, length: m) } }
        }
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

/// What's around the word being typed.
struct TypingContext {
    /// The word before, in the same sentence (nil at the start of a sentence).
    var previous: String?
    /// The word before that.
    var previous2: String?
    /// For each letter of the word being typed: nearby letter keys and how far the tap was from each
    /// key's centre, in key widths.
    var taps: [[Character: Float]]?
    /// Also read real words again from where the fingers landed (`Corrector.touchFix`).
    var readTouches = false
    /// Light autocorrect (Typing settings): a word that's already a word stays as typed, and a typo is only
    /// fixed when one fix is clearly ahead of the rest.
    var light = false
}

/// The words in the text you're writing, and the ones you typed in the last 24 hours (Typing settings), so
/// completions, predictions and the typo model lean towards your subject. The recent words are kept on the
/// phone in a locked file (iOS's complete file protection: unreadable while the phone is locked), never from
/// password fields, links, email addresses or number fields, and dropped once they're older than the hours set.
/// Only words of three letters or more that aren't everyday words ("the", "and") are kept. Separate from the
/// words Hushkeys learns from you (learned-words.json), which this never touches.
@MainActor
final class TopicCache {
    private var document: [String: Int] = [:]
    /// All the counts in `document` added up, kept with it: `share(of:)` runs for every word scored.
    private var documentTotal = 0
    private var recent: [String] = []
    /// When each word in `recent` was typed.
    private var recentTimes: [Date] = []
    private var recentCounts: [String: Int] = [:]
    private var lastText = ""
    /// Hours a recent word is kept (Typing settings).
    var keepHours = 24
    private var unsaved = 0
    /// Most recent words kept, so a very long day can't grow without end.
    private static let cap = 5000

    private struct Saved: Codable {
        var words: [String]
        var times: [Double]
    }

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup)?
            .appendingPathComponent("recent-context.json")
    }

    /// Reads the recent words back from the locked file, dropping any older than the hours set. Nothing is read
    /// while the phone is locked (iOS won't open the file), and the words stay as they were.
    func restore() {
        guard let url = Self.url, let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.words.count == saved.times.count else { expire(); return }
        recent = saved.words
        recentTimes = saved.times.map { Date(timeIntervalSince1970: $0) }
        recentCounts = [:]
        for word in recent { recentCounts[word, default: 0] += 1 }
        expire()
    }

    /// Writes the recent words to the locked file, if any came in since the last write.
    func save() {
        guard unsaved > 0, let url = Self.url else { return }
        let saved = Saved(words: recent, times: recentTimes.map(\.timeIntervalSince1970))
        guard let data = try? JSONEncoder().encode(saved) else { return }
        // Only counted as saved when the write went through (it can't while the phone is locked).
        if (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil { unsaved = 0 }
    }

    /// Drops words older than the hours set, and the oldest past the cap.
    private func expire() {
        let oldest = Date().addingTimeInterval(-Double(max(keepHours, 1)) * 3600)
        var drop = 0
        while drop < recent.count, recentTimes[drop] < oldest || recent.count - drop > Self.cap { drop += 1 }
        guard drop > 0 else { return }
        for word in recent.prefix(drop) {
            recentCounts[word, default: 1] -= 1
            if recentCounts[word] == 0 { recentCounts[word] = nil }
        }
        recent.removeFirst(drop)
        recentTimes.removeFirst(drop)
        unsaved += 1
    }

    /// Very common words ("the", "and") say nothing about the subject.
    private func meaningful(_ lower: String, lexicon: Lexicon?) -> Bool {
        guard lower.count >= 3 else { return false }
        if let zipf = lexicon?.frequency(of: lower), zipf > 5.4 { return false }
        return true
    }

    /// Re-reads the text around the cursor.
    func read(_ text: String, lexicon: Lexicon?) {
        guard text != lastText else { return }
        lastText = text
        var counts: [String: Int] = [:]
        for word in text.split(whereSeparator: { !($0.isLetter || $0 == "'") }) {
            let lower = word.lowercased()
            if meaningful(lower, lexicon: lexicon) { counts[lower, default: 0] += 1 }
        }
        document = counts
        documentTotal = counts.values.reduce(0, +)
    }

    /// Forgets every recent word (a typing-profile reset in the app).
    func clear() {
        recent = []
        recentTimes = []
        recentCounts = [:]
        unsaved = 0
    }

    /// A word you just finished.
    func add(_ word: String, lexicon: Lexicon?) {
        let lower = word.lowercased()
        guard meaningful(lower, lexicon: lexicon) else { return }
        recent.append(lower)
        recentTimes.append(Date())
        recentCounts[lower, default: 0] += 1
        unsaved += 1
        if recent.count > Self.cap || recentTimes.first.map({ Date().timeIntervalSince($0) > Double(keepHours) * 3600 }) == true {
            expire()
        }
        if unsaved >= 20 { save() }
    }

    func share(of lower: String) -> Float {
        let total = documentTotal + recent.count
        guard total > 0 else { return 0 }
        let count = Float(document[lower] ?? 0) + 0.5 * Float(recentCounts[lower] ?? 0)
        return count / Float(total)
    }

    func words(startingWith prefix: String) -> [String] {
        (Array(document.keys) + Array(recentCounts.keys)).filter { $0.hasPrefix(prefix) && $0 != prefix }
    }
}
