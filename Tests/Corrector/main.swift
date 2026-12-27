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
func square(_ word: String) -> [[Character: Float]] { taps(word, word.map { _ in (0, 0) }) }

@MainActor func run() {
    var passed = 0, failed = 0
    func check(_ label: String, _ got: String?, _ want: String?) {
        let ok = got == want
        if ok { passed += 1 } else { failed += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(label): got \(got ?? "left as typed"), wanted \(want ?? "left as typed")")
    }
    let corrector = Corrector()
    guard let lexicon = Lexicon.load() else { print("Autocorrect samples: word list not found"); return }
    corrector.lexicon = lexicon
    func light(_ previous: String?, _ previous2: String? = nil, _ t: [[Character: Float]]? = nil) -> TypingContext {
        TypingContext(previous: previous, previous2: previous2, taps: t, light: true)
    }

    print("Autocorrect samples at Light (her setting), build's corrector, fresh learned words")
    // Real words fixed from the word after them, because the fingers landed off-centre (log, 19:12).
    check("Most id the (log: i +0.64, d +0.79)",
          corrector.followOnFix(for: "id", light("most", nil, taps("id", [(0.64, 0.06), (0.79, -0.12)])), next: "the"), "of")
    check("are nor being (log: r +0.74)",
          corrector.followOnFix(for: "nor", light("are", "words", taps("nor", [(-0.08, 0.26), (-0.36, 0.29), (0.74, -0.02)])),
                                next: "being"), "not")
    check("are hist changing (log: h +0.89, i -0.89)",
          corrector.followOnFix(for: "hist", light("are", "keys", taps("hist", [(0.89, 0.26), (-0.89, 0.23), (0.01, 0.21), (0.07, -0.09)])),
                                next: "changing"), "just")
    check("make ir actually (? r toward t)",
          corrector.followOnFix(for: "ir", light("make", nil, taps("ir", [(0, 0), (0.6, 0)])), next: "actually"), "it")
    check("speed ans accuracy (? s toward d)",
          corrector.followOnFix(for: "ans", light("speed", nil, taps("ans", [(0, 0), (0, 0), (0.6, 0)])), next: "accuracy"), "and")
    check("we gave the (? g toward h)",
          corrector.followOnFix(for: "gave", light("we", nil, taps("gave", [(0.6, 0), (0, 0), (0, 0), (0, 0)])), next: "the"), "have")
    // Typed squarely: meant as typed, stays.
    check("Most id the, every key hit squarely",
          corrector.followOnFix(for: "id", light("most", nil, square("id")), next: "the"), nil)
    check("are nor being, every key hit squarely",
          corrector.followOnFix(for: "nor", light("are", nil, square("nor")), next: "being"), nil)

    // Misspellings on the space.
    check("autocotrext (log: t -0.57, x +0.57)",
          corrector.autocorrection(for: "autocotrext", light("the", nil, taps("autocotrext",
            [(-0.02, -0.14), (-0.27, 0.18), (0.02, -0.12), (-0.16, 0.20), (-0.03, 0.13), (-0.13, 0.26), (-0.57, -0.02),
             (-0.05, 0.03), (-0.58, -0.05), (0.57, 0.03), (-0.18, -0.18)]))), "autocorrect")
    check("piint (? i toward o)", corrector.autocorrection(for: "piint", light("the", nil, taps("piint",
            [(0, 0), (0.6, 0), (0, 0), (0, 0), (0, 0)]))), "point")
    check("poit (\"poi t\" joined)", corrector.autocorrection(for: "poit", light("the")), "point")
    check("dont", corrector.autocorrection(for: "dont", light("i")), "don't")
    check("am j typing (? j toward i)", corrector.autocorrection(for: "j", light("am", "fast", taps("j", [(0.2, -0.6)]))), "I")
    check("Gie (? how, sentence start)", corrector.autocorrection(for: "Gie", light(nil, nil, taps("gie",
            [(0.6, 0), (0.6, 0), (-0.6, -0.4)]))), "How")
    check("b3cause", corrector.digitSlip("b3cause"), "because")
    check("PC4 stays", corrector.digitSlip("PC4") ?? corrector.autocorrection(for: "PC4", light("the")), nil)
    // From her Dec 26 morning message, typed raw.
    check("keybkurd", corrector.autocorrection(for: "keybkurd", light("the")), "keyboard")
    check("mund", corrector.autocorrection(for: "mund", light("dont")), "mind")
    check("typis", corrector.autocorrection(for: "typis", light("these")), "typos")
    check("mistakez", corrector.autocorrection(for: "mistakez", light("many")), "mistakes")
    check("autocorrecrikn", corrector.autocorrection(for: "autocorrecrikn", light("my")), "autocorrection")
    check("fir correction", corrector.followOnFix(for: "fir", light("type"), next: "correction"), "for")

    // A slip typed and left five times stops being fixed; typed twice it's still fixed (Typing settings: 5).
    let fresh = Corrector()
    fresh.lexicon = lexicon
    for _ in 0..<2 { fresh.learned.note("dont", after: "i") }
    check("dont after typing it twice", fresh.autocorrection(for: "dont", light("i")), "don't")
    for _ in 0..<2 { fresh.learned.note("teh", after: "the") }
    check("teh after typing it twice", fresh.autocorrection(for: "teh", light("is")), "the")
    fresh.learned.approve("teh")
    check("teh once put back after a fix", fresh.autocorrection(for: "teh", light("is")), nil)

    print("Autocorrect samples: \(passed) came out right, \(failed) didn't")
    try? FileManager.default.removeItem(at: Prefs.learnedWordsURL)
}

MainActor.assumeIsolated { run() }
