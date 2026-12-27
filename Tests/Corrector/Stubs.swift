import Foundation

// Just enough of the app around the corrector to run it alone (see main.swift). Learned words go to a scratch
// file, so the samples run against a fresh keyboard, never anyone's typing.
enum Bridge { static let appGroup = "group.com.lightwave.hush" }

enum Prefs {
    static var learnedWordsURL: URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hushkeys-samples-learned.json")
    }
}

struct KeyboardLanguage {
    var isEnglish = true
    var spellCheck: String?
}
