// Checks that dictated words, once typed, are never deleted or retyped, and that a pause mid-dictation
// keeps the earlier text. Runs on the Mac before every TestFlight build (.github/scripts/pre-build.sh):
//   swiftc Shared/LiveWords.swift Shared/SpeechSegments.swift Tests/LiveWords/main.swift -o livewords && ./livewords
import Foundation

var failures = 0

func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok    \(what)") } else { failures += 1; print("FAIL  \(what) (line \(line))") }
}

/// Feeds results like the keyboard does and checks the field only ever grows (nothing deleted or retyped).
/// Each step: (raw recognizer text, seconds since the take started, final).
func run(_ steps: [(String, TimeInterval, Bool)], throughSegments: Bool) -> (text: String, onlyGrew: Bool) {
    var segments = SpeechSegments()
    var live = LiveWords()
    var field = ""
    var onlyGrew = true
    for (raw, at, final) in steps {
        let text = throughSegments && !final ? segments.take(raw, now: at) : raw
        let next = live.take(text, final: final)
        if !next.hasPrefix(field) { onlyGrew = false; print("      deleted: \"\(field)\" became \"\(next)\"") }
        field = next
    }
    return (field, onlyGrew)
}

// 1. Apple's recognizer starts its transcript over after a pause, and the keyboard's pause detection misses it
// (straight into LiveWords). Earlier text stays, the new sentence goes after it.
do {
    let r = run([
        ("I went", 0.0, false),
        ("I went to the", 0.4, false),
        ("I went to the store", 0.8, false),
        ("Then", 2.5, false),               // pause, then the recognizer starts over
        ("Then we", 2.8, false),
        ("Then we ate pizza", 3.2, false),
        ("Then we ate pizza", 3.6, true),
    ], throughSegments: false)
    check(r.onlyGrew, "pause: nothing typed is deleted")
    check(r.text == "I went to the store. Then we ate pizza", "pause: earlier sentence kept, new one after it (got \"\(r.text)\")")
}

// 2. Same take through the keyboard's pause detection (Shared/SpeechSegments), as the keyboard runs it.
do {
    let r = run([
        ("I went", 0.0, false),
        ("I went to the", 0.4, false),
        ("I went to the store", 0.8, false),
        ("Then", 2.5, false),
        ("Then we", 2.8, false),
        ("Then we ate pizza", 3.2, false),
        ("I went to the store. Then we ate pizza", 3.6, true),
    ], throughSegments: true)
    check(r.onlyGrew, "pause through pause detection: nothing typed is deleted")
    check(r.text == "I went to the store. Then we ate pizza", "pause through pause detection: both sentences (got \"\(r.text)\")")
}

// 3. Several pauses in one take.
do {
    let r = run([
        ("Hello there", 0.0, false),
        ("Hello there friend", 0.3, false),
        ("How", 2.0, false),
        ("How are you", 2.4, false),
        ("See", 4.5, false),
        ("See you soon", 4.9, false),
        ("See you soon", 5.2, true),
    ], throughSegments: false)
    check(r.onlyGrew, "three sentences: nothing typed is deleted")
    check(r.text == "Hello there friend. How are you. See you soon", "three sentences: all kept (got \"\(r.text)\")")
}

// 4. The recognizer revises a word it already gave: the typed word stays, nothing is retyped.
do {
    let r = run([
        ("I want", 0.0, false),
        ("I went to", 0.3, false),
        ("I went to the park", 0.6, false),
        ("I went to the park", 0.9, true),
    ], throughSegments: false)
    check(r.onlyGrew, "revision: nothing typed is deleted")
    check(r.text == "I went to the park", "revision: words typed once (got \"\(r.text)\")")
}

// 5. A revision that merges two words is not taken as a pause.
do {
    let r = run([
        ("I can not go", 0.0, false),
        ("I cannot go there", 0.2, false),
        ("I cannot go there", 0.4, true),
    ], throughSegments: false)
    check(r.onlyGrew, "merged words: nothing typed is deleted")
    check(r.text == "I can not go there", "merged words: no word lost or repeated, no sentence break (got \"\(r.text)\")")
}

// 6. Only a final transcript (no live words): everything goes in.
do {
    let r = run([("Pick up milk on the way home", 0.0, true)], throughSegments: false)
    check(r.text == "Pick up milk on the way home", "final only: all words (got \"\(r.text)\")")
}

if failures > 0 {
    print("\(failures) check(s) failed")
    exit(1)
}
print("All dictation checks passed")
