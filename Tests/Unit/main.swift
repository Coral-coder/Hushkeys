import CoreGraphics
import Foundation

// Fast host-side checks for core pure-Swift keyboard engines (no Simulator needed).
// Runs in pre-build.sh and build.yml.

var failures = 0

func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    if condition() {
        print("PASS  \(label)")
    } else {
        print("FAIL  \(label)")
        failures += 1
    }
}

// MARK: 1. HKW1 binary Lexicon vs text fallback

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let res = root.appendingPathComponent("Keyboard/Resources")

guard let dat = try? Data(contentsOf: res.appendingPathComponent("words_en.dat"), options: .alwaysMapped),
      let binLex = Lexicon(data: dat) else {
    print("FAIL  Could not load Keyboard/Resources/words_en.dat")
    exit(1)
}
guard let txt = try? String(contentsOf: res.appendingPathComponent("words_en.txt"), encoding: .utf8) else {
    print("FAIL  Could not load Keyboard/Resources/words_en.txt")
    exit(1)
}
let txtLex = Lexicon(text: txt)

check(binLex.count == txtLex.count && binLex.count >= 50_000, "Lexicon count matches (\(binLex.count))")
check(binLex.words[0] == txtLex.words[0], "Top word matches (\(binLex.words[0]))")
check(binLex.index(of: "autocorrect") != nil, "Modern word 'autocorrect' present")
check(binLex.index(of: "autocorrection") != nil, "Modern word 'autocorrection' present")
check(binLex.index(of: "the") == txtLex.index(of: "the"), "index(of: 'the') matches")
check(binLex.index(of: "KEYBOARD") == binLex.index(of: "keyboard"), "Case-insensitive index lookup")
check(binLex.withApostrophe("dont") == "don't", "withApostrophe('dont') == \"don't\"")
check(binLex.withApostrophe("im") == "I'm", "withApostrophe('im') == \"I'm\"")
check(binLex.withApostrophe("zzzzz") == nil, "withApostrophe unknown returns nil")

if let bOdds = binLex.nextLetterOdds(after: "th"), let tOdds = txtLex.nextLetterOdds(after: "th") {
    let maxDiff = zip(bOdds, tOdds).map { abs($0 - $1) }.max() ?? 99
    check(maxDiff < 0.001, "nextLetterOdds(after: 'th') matches text fallback (maxDiff \(maxDiff))")
    // 'e' (index 4) should be far more likely after 'th' than 'z' (index 25).
    check(bOdds[4] > bOdds[25] + 2, "nextLetterOdds ranks 'e' well above 'z' after 'th'")
} else {
    check(false, "nextLetterOdds(after: 'th') returned nil")
}

let completions = binLex.completions(of: "keyb", limit: 5)
check(completions.contains("keyboard"), "completions(of: 'keyb') includes 'keyboard'")

var sawKeyboard = false
binLex.forEachASCIIWord(ofLength: 8) { buf in
    if String(decoding: buf, as: UTF8.self) == "keyboard" { sawKeyboard = true }
}
check(sawKeyboard, "forEachASCIIWord(ofLength: 8) yields 'keyboard'")

// MARK: 2. Bigrams + CharModel

if let bData = try? Data(contentsOf: res.appendingPathComponent("bigrams_en.dat"), options: .alwaysMapped),
   let bigrams = Bigrams(data: bData),
   let theIdx = binLex.index(of: "the") {
    check(bigrams.knows(theIdx), "Bigrams knows 'the' at preserved index \(theIdx)")
    check(!bigrams.followers(of: theIdx).isEmpty, "Bigrams has followers for 'the'")
} else {
    check(false, "Could not load bigrams_en.dat")
}

if let cData = try? Data(contentsOf: res.appendingPathComponent("charlm_en.dat"), options: .alwaysMapped),
   let charLM = CharModel(data: cData) {
    check(!charLM.looksLikeTypo("keyboard", cutoff: 0), "CharModel accepts 'keyboard'")
    check(charLM.looksLikeTypo("keybkurd", cutoff: 0), "CharModel flags 'keybkurd'")
} else {
    check(false, "Could not load charlm_en.dat")
}

// MARK: 3. SwipeDecoder

let qwertyRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
let rowShifts: [CGFloat] = [0, 0.5, 1.5]
let unit: CGFloat = 40
var keyMap: [Character: CGPoint] = [:]
for (r, row) in qwertyRows.enumerated() {
    for (i, ch) in row.enumerated() {
        keyMap[ch] = CGPoint(x: (CGFloat(i) + rowShifts[r] + 0.5) * unit, y: (CGFloat(r) + 0.5) * unit)
    }
}
func syntheticSwipe(_ word: String) -> [CGPoint] {
    let pts = word.compactMap { keyMap[$0] }
    var dense: [CGPoint] = []
    for i in 0..<(pts.count - 1) {
        let a = pts[i], b = pts[i + 1]
        for s in 0..<8 {
            let t = CGFloat(s) / 8.0
            dense.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
        }
    }
    if let last = pts.last { dense.append(last) }
    return dense
}
let decoder = SwipeDecoder(keys: keyMap, unit: unit)
for target in ["hello", "world", "keyboard", "autocorrect"] {
    let top = decoder.decode(syntheticSwipe(target), lexicon: binLex, learned: [], limit: 3)
    check(top.first?.lowercased() == target, "SwipeDecoder decodes '\(target)' (got \(top.first ?? "nil"))")
}

// MARK: 4. HangulComposer

var hangul = HangulComposer()
var out = ""
for jamo in Array("ㅎㅏㄴㅏ") {
    out += hangul.type(jamo)
}
out += hangul.text
check(out == "하나", "HangulComposer composes ㅎㅏㄴㅏ -> 하나 (got \(out))")

hangul.clear()
var chicken = ""
for jamo in Array("ㄷㅏㄹㄱㅏ") {
    chicken += hangul.type(jamo)
}
chicken += hangul.text
check(chicken == "달가", "HangulComposer splits double final ㄷㅏㄹㄱㅏ -> 달가 (got \(chicken))")

hangul.deleteBackward()
check(hangul.text == "ㄱ", "HangulComposer deleteBackward removes vowel leaving ㄱ (got \(hangul.text))")

// MARK: 5. EmojiWords, EmojiNameIndex & EmojiCatalog.search

check(EmojiWords.emoji(for: "lol").contains("😂"), "EmojiWords matches 'lol' -> 😂")
check(EmojiWords.emoji(for: "lol").count == 4, "EmojiWords returns up to 4 emoji for rich entries")
check(EmojiWords.emoji(for: "omw").contains("🏃"), "EmojiWords matches 'omw' -> 🏃")
check(EmojiWords.emoji(for: "exhausted").contains("🫩"), "EmojiWords matches 'exhausted' -> 🫩")
check(EmojiWords.emoji(for: "boba").contains("🧋"), "EmojiWords matches 'boba' -> 🧋")
check(EmojiWords.emoji(for: "sick").first == "🤒", "EmojiWords 'sick' -> 🤒 (not shadowed by 'cool')")
check(EmojiWords.emoji(for: "milk").first == "🥛", "EmojiWords 'milk' -> 🥛 (not shadowed by 'cow')")
check(EmojiWords.emoji(for: "babe").contains("❤️"), "EmojiWords matches 'babe' -> ❤️")
check(EmojiWords.emoji(for: "pilates").contains("🧘"), "EmojiWords matches 'pilates' -> 🧘")
check(EmojiWords.emoji(for: "amazing").contains("🤩"), "EmojiWords matches 'amazing' -> 🤩")
check(EmojiWords.emoji(for: "hugging").contains("🤗"), "EmojiWords stems 'hugging' -> 🤗")
check(EmojiWords.emoji(for: "puppies").contains("🐶"), "EmojiWords stems 'puppies' -> 🐶")
check(Array(EmojiWords.emoji(forPhrase: ["happy", "birthday"]).prefix(2)) == ["🎂", "🥳"], "EmojiWords phrase 'happy birthday'")
check(EmojiWords.emoji(forPhrase: ["happy", "birthday"]).count == 4, "EmojiWords phrase returns up to 4 emoji")
check(EmojiWords.emoji(forPhrase: ["on", "my", "way"]).contains("🏃"), "EmojiWords 3-word phrase 'on my way'")
check(EmojiWords.emoji(forPhrase: ["ice", "cream"]).contains("🍦"), "EmojiWords phrase 'ice cream'")
check(EmojiWords.emoji(forPhrase: ["red", "flags"]).contains("🚩"), "EmojiWords stems phrase 'red flags'")
check(EmojiWords.emoji(forPhrase: ["can't", "wait"]).contains("🤩"), "EmojiWords phrase 'can't wait'")
check(EmojiWords.emoji(forPhrase: ["proud", "of", "you"]).contains("🥹"), "EmojiWords phrase 'proud of you'")
check(EmojiWords.emoji(forPhrase: ["spill", "the", "tea"]).contains("☕"), "EmojiWords phrase 'spill the tea'")
check(EmojiWords.contextMatches(in: ["i'm", "so", "tired", "right", "now"]).contains("🫩"), "Clause lookback 'so tired right now' -> 🫩")
check(EmojiWords.contextMatches(in: ["love", "you", "so", "much"]).contains("❤️"), "Clause lookback 'love you so much' -> ❤️")
check(EmojiWords.contextMatches(in: ["happy", "birthday", "to", "you"]).contains("🎂"), "Clause lookback 'happy birthday to you' -> 🎂")
check(EmojiWords.contextMatches(in: ["that", "was", "so", "funny", "honestly"]).contains("😂"), "Clause lookback 'so funny honestly' -> 😂")
check(EmojiWords.contextMatches(in: ["i'm", "so", "tired", "seriously"]).contains("🫩"), "Clause lookback 'so tired seriously' -> 🫩")
check(EmojiWords.contextMatches(in: ["seriously"]).contains("🙄"), "Standalone filler 'seriously' still matches 🙄")
check(EmojiWords.contextMatches(in: ["you", "are", "pretty"]).contains("😍"), "Standalone 'you are pretty' still matches 😍")
check(EmojiWords.contextMatches(in: ["hope", "you", "feel", "better", "soon"]).contains("💐"), "Clause phrase 'feel better soon' -> 💐")
check(EmojiWords.contextMatches(in: ["did", "you", "see", "what", "happened", "yesterday"]).isEmpty, "Clause lookback avoids noisy false positives")

if let emojiText = try? String(contentsOf: res.appendingPathComponent("emoji.txt"), encoding: .utf8) {
    let idx = EmojiNameIndex.build(from: emojiText)
    check(idx.emojis(for: "giraffe").first == "🦒", "EmojiNameIndex matches 'giraffe' -> 🦒")
    check(idx.emojis(for: "cherries").contains("🍒"), "EmojiNameIndex stems 'cherries' -> 🍒")
    check(idx.emojis(for: "sandwiches").contains("🥪"), "EmojiNameIndex stems 'sandwiches' -> 🥪")
    check(idx.emojis(forPhrase: ["polar", "bear"]).contains("🐻‍❄️"), "EmojiNameIndex 2-word phrase 'polar bear'")
    check(idx.emojis(for: "japan").contains("🇯🇵"), "EmojiNameIndex strips 'flag ' for 'japan' -> 🇯🇵")

    let loaded = EmojiCatalog.Loaded(categories: EmojiCatalog.parse(emojiText), fromFile: true)
    let coffeeHits = EmojiCatalog.search("coffee", in: loaded)
    check(coffeeHits.first?.emoji == "☕", "EmojiCatalog.search('coffee') finds ☕ via curated synonyms")
    let lolHits = EmojiCatalog.search("lol", in: loaded)
    check(lolHits.contains(where: { $0.emoji == "😂" }), "EmojiCatalog.search('lol') finds 😂")
} else {
    check(false, "Could not load Keyboard/Resources/emoji.txt")
}

if failures > 0 {
    print("Unit tests failed: \(failures) failure(s)")
    exit(1)
}
print("All unit tests passed.")
