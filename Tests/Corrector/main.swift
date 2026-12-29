import Foundation

// Shellz's own typing from her Dec 26 touch log and messages, run through the real corrector with Apple's
// spell checker (on the iPhone simulator). Each sample: what she typed, where each finger landed against the
// key's middle (from the log; "?" samples have no log line, so a slip toward the meant key is assumed), and what
// she meant. Prints a line per sample; reports only, never stops the build.

/// Key centres in key widths, rows a key apart, as the letter rows are laid out.
let centre: [Character: (x: Double, y: Double)] = {
    let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    let rowShift: [Double] = [0, 0.5, 1.5]
    var result: [Character: (x: Double, y: Double)] = [:]
    for (r, row) in rows.enumerated() {
        for (i, c) in row.enumerated() { result[c] = (Double(i) + rowShift[r], Double(r)) }
    }
    return result
}()

/// For each letter: how far the finger was from every letter key within reach, as the keyboard measures it.
func taps(_ word: String, _ offsets: [(Double, Double)]) -> [[Character: Float]] {
    zip(Array(word.lowercased()), offsets).map { (letter, off) -> [Character: Float] in
        guard let c = centre[letter] else { return [:] }
        let x = c.x + off.0, y = c.y + off.1
        var near: [Character: Float] = [:]
        for (k, p) in centre {
            let d = hypot(p.x - x, p.y - y)
            if d < 1.6 { near[k] = Float(d) }
        }
        return near
    }
}

/// Every letter hit on its key's middle.
func square(_ word: String) -> [[Character: Float]] { taps(word, word.map { _ in (0.0, 0.0) }) }

@MainActor func run() {
    var passed = 0, failed = 0
    var notes: [String] = []
    let corrector = Corrector()
    corrector.trace = { notes.append($0) }
    guard let lexicon = Lexicon.load() else { print("Autocorrect samples: word list not found"); return }
    corrector.lexicon = lexicon
    func light(_ previous: String?, _ previous2: String? = nil, _ t: [[Character: Float]]? = nil) -> TypingContext {
        TypingContext(previous: previous, previous2: previous2, taps: t, light: true)
    }
    /// Taps for `word` with every letter square except the slips given (letter index: offset toward the meant key).
    func slips(_ word: String, _ off: [Int: (Double, Double)]) -> [[Character: Float]] {
        taps(word, word.indices.map { off[word.distance(from: word.startIndex, to: $0)] ?? (0, 0) })
    }
    func check(_ label: String, _ want: String?, _ context: TypingContext? = nil, _ word: String? = nil,
               _ got: () -> String?) {
        notes = []
        let result = got()
        let ok = result == want
        if ok { passed += 1 } else { failed += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(label): got \(result ?? "left as typed"), wanted \(want ?? "left as typed")")
        guard !ok else { return }
        for note in notes { print("        \(note)") }
        if let context, let word {
            let top = corrector.scoredFixes(for: word, context).map { "\($0.word) \($0.score)" }.joined(separator: ", ")
            print("        ranked: \(top); as typed \(corrector.score(word.lowercased(), context))")
        }
    }

    print("Autocorrect samples at Light (her setting), this build's corrector, fresh learned words")
    // Real words fixed from the word after them, because the fingers landed off-centre (log, Dec 26 19:12).
    var c = light("most", nil, taps("id", [(0.64, 0.06), (0.79, -0.12)]))
    check("Most id the (log: i +0.64, d +0.79)", "of", c, "id") { corrector.followOnFix(for: "id", c, next: "the") }
    c = light("are", "words", taps("nor", [(-0.08, 0.26), (-0.36, 0.29), (0.74, -0.02)]))
    check("are nor being (log: r +0.74)", "not", c, "nor") { corrector.followOnFix(for: "nor", c, next: "being") }
    c = light("are", "keys", taps("hist", [(0.89, 0.26), (-0.89, 0.23), (0.01, 0.21), (0.07, -0.09)]))
    check("are hist changing (log: h +0.89, i -0.89)", "just", c, "hist") { corrector.followOnFix(for: "hist", c, next: "changing") }
    c = light("make", nil, slips("ir", [1: (0.6, 0)]))
    check("make ir actually (? r toward t)", "it", c, "ir") { corrector.followOnFix(for: "ir", c, next: "actually") }
    c = light("speed", nil, slips("ans", [2: (0.6, 0)]))
    check("speed ans accuracy (? s toward d)", "and", c, "ans") { corrector.followOnFix(for: "ans", c, next: "accuracy") }
    c = light("we", nil, slips("gave", [0: (0.6, 0)]))
    check("we gave the (? g toward h)", "have", c, "gave") { corrector.followOnFix(for: "gave", c, next: "the") }
    c = light("type", nil, slips("fir", [1: (0.6, 0)]))
    check("type fir correction (? i toward o)", "for", c, "fir") { corrector.followOnFix(for: "fir", c, next: "correction") }
    // Typed squarely: meant as typed, stays.
    c = light("most", nil, square("id"))
    check("Most id the, every key hit squarely", nil) { corrector.followOnFix(for: "id", c, next: "the") }
    c = light("are", nil, square("nor"))
    check("are nor being, every key hit squarely", nil) { corrector.followOnFix(for: "nor", c, next: "being") }
    c = light("i", nil, square("of"))
    check("of the, typed right", nil) { corrector.followOnFix(for: "of", c, next: "the") }

    // Misspellings on the space.
    c = light("the", nil, taps("autocotrext", [(-0.02, -0.14), (-0.27, 0.18), (0.02, -0.12), (-0.16, 0.20), (-0.03, 0.13),
        (-0.13, 0.26), (-0.57, -0.02), (-0.05, 0.03), (-0.58, -0.05), (0.57, 0.03), (-0.18, -0.18)]))
    check("autocotrext (log: t -0.57, x +0.57)", "autocorrect", c, "autocotrext") { corrector.autocorrection(for: "autocotrext", c) }
    c = light("the", nil, slips("piint", [1: (0.6, 0)]))
    check("piint (? i toward o)", "point", c, "piint") { corrector.autocorrection(for: "piint", c) }
    // "poi t": the join fills the space with a letter over the space bar (Typing.joinedFix, not run here).
    c = light("i")
    check("dont", "don't", c, "dont") { corrector.autocorrection(for: "dont", c) }
    c = light("am", "fast", taps("j", [(0.2, -0.6)]))
    check("am j typing (? j toward i)", "I", c, "j") { corrector.autocorrection(for: "j", c) }
    c = light(nil, nil, taps("gie", [(0.6, 0), (0.6, 0), (-0.6, -0.4)]))
    check("Gie (? how, sentence start)", "How", c, "Gie") { corrector.autocorrection(for: "Gie", c) }
    check("b3cause", "because") { corrector.digitSlip("b3cause") }
    c = light("the")
    check("PC4 stays", nil) { corrector.digitSlip("PC4") ?? corrector.autocorrection(for: "PC4", c) }
    // From her Dec 26 morning message, typed raw (no log of those taps: the slipped letter toward the meant key).
    c = light("the", nil, slips("keybkurd", [4: (0.4, -0.6)]))
    check("keybkurd", "keyboard", c, "keybkurd") { corrector.autocorrection(for: "keybkurd", c) }
    c = light("dont", nil, slips("mund", [1: (0.6, 0)]))
    check("mund", "mind", c, "mund") { corrector.autocorrection(for: "mund", c) }
    c = light("these", nil, slips("typis", [3: (0.6, 0)]))
    check("typis", "typos", c, "typis") { corrector.autocorrection(for: "typis", c) }
    c = light("many", nil, slips("mistakez", [7: (0.4, -0.6)]))
    check("mistakez", "mistakes", c, "mistakez") { corrector.autocorrection(for: "mistakez", c) }
    c = light("my", nil, slips("autocorrecrikn", [10: (0.6, 0), 12: (0.3, -0.6)]))
    check("autocorrecrikn", "autocorrection", c, "autocorrecrikn") { corrector.autocorrection(for: "autocorrecrikn", c) }

    // A slip typed and left five times stops being fixed; typed twice it's still fixed (Typing settings: 5).
    let fresh = Corrector()
    fresh.lexicon = lexicon
    for _ in 0..<2 { fresh.learned.note("dont", after: "i") }
    c = light("i")
    check("dont after typing it twice", "don't") { fresh.autocorrection(for: "dont", c) }
    for _ in 0..<2 { fresh.learned.note("teh", after: "the") }
    c = light("is")
    check("teh after typing it twice", "the") { fresh.autocorrection(for: "teh", c) }
    fresh.learned.approve("teh")
    check("teh once put back after a fix", nil) { fresh.autocorrection(for: "teh", c) }

    // Her own word in a several-slips fix: "autocorrect" is now in the word list too, and works either way.
    let mine = Corrector()
    mine.lexicon = lexicon
    mine.learned.approve("autocorrect")
    c = light("the", nil, taps("autocotrext", [(-0.02, -0.14), (-0.27, 0.18), (0.02, -0.12), (-0.16, 0.20), (-0.03, 0.13),
        (-0.13, 0.26), (-0.57, -0.02), (-0.05, 0.03), (-0.58, -0.05), (0.57, 0.03), (-0.18, -0.18)]))
    check("autocotrext, with autocorrect one of her words", "autocorrect") { mine.autocorrection(for: "autocotrext", c) }

    // Strong mode (the default since build 84): also covers rareShortSlip and touchFix on space.
    func strong(_ previous: String?, _ previous2: String? = nil, _ t: [[Character: Float]]? = nil) -> TypingContext {
        TypingContext(previous: previous, previous2: previous2, taps: t, readTouches: t != nil, light: false)
    }
    c = strong("in", nil, slips("tb", [1: (0.2, 0.6)]))
    check("Strong: in tb -> the (rareShortSlip)", "the", c, "tb") { corrector.autocorrection(for: "tb", c) }
    c = strong("the", nil, slips("keybkurd", [4: (0.4, -0.6)]))
    check("Strong: keybkurd -> keyboard", "keyboard", c, "keybkurd") { corrector.autocorrection(for: "keybkurd", c) }
    c = strong("these", nil, slips("typis", [3: (0.6, 0)]))
    check("Strong: typis -> typos", "typos", c, "typis") { corrector.autocorrection(for: "typis", c) }
    c = strong("most", nil, square("id"))
    check("Strong: Most id the hit squarely stays", nil) { corrector.autocorrection(for: "id", c) }

    print("Autocorrect samples: \(passed) came out right, \(failed) didn't")
    try? FileManager.default.removeItem(at: Prefs.learnedWordsURL)
}

MainActor.assumeIsolated { run() }
