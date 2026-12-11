import Foundation
import Speech

/// Your own words for the speech models: a short list of names and words to listen for, and a language model
/// built from what you type, so dictation leans toward your words and the way you put them together.
/// The Hushkeys app builds both on the phone from your typing (PersonalSpeechBuilder); the keyboard only reads
/// them. Nothing leaves the phone.
enum PersonalSpeech {
    static let identifier = "com.hushkeys.personal"

    static var folder: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("personal-speech", isDirectory: true)
    }
    static var modelURL: URL { folder.appendingPathComponent("language-model") }
    static var vocabularyURL: URL { folder.appendingPathComponent("vocabulary") }
    static var wordsURL: URL { folder.appendingPathComponent("listen-for.json") }

    private static var defaults: UserDefaults { Prefs.defaults }

    /// When the model was last built, how many of your phrases went into it, and for which language.
    static var builtAt: Date? {
        get { defaults.object(forKey: "personalSpeechBuiltAt") as? Date }
        set { defaults.set(newValue, forKey: "personalSpeechBuiltAt") }
    }
    static var phraseCount: Int {
        get { defaults.integer(forKey: "personalSpeechPhrases") }
        set { defaults.set(newValue, forKey: "personalSpeechPhrases") }
    }
    static var language: String? {
        get { defaults.string(forKey: "personalSpeechLanguage") }
        set { defaults.set(newValue, forKey: "personalSpeechLanguage") }
    }
    /// Set when recognition with the personal model gave nothing at all, so the keyboard stops using it until
    /// the app builds a new one.
    static var failed: Bool {
        get { defaults.bool(forKey: "personalSpeechFailed") }
        set { defaults.set(newValue, forKey: "personalSpeechFailed") }
    }

    /// The built model, when there is one for `locale`'s language and it hasn't failed.
    static func configuration(for locale: Locale) -> SFSpeechLanguageModel.Configuration? {
        guard Prefs.personalSpeechModel, !failed,
              let language, language == locale.language.languageCode?.identifier,
              FileManager.default.fileExists(atPath: modelURL.path) else { return nil }
        let vocabulary = FileManager.default.fileExists(atPath: vocabularyURL.path) ? vocabularyURL : nil
        return SFSpeechLanguageModel.Configuration(languageModel: modelURL, vocabulary: vocabulary)
    }

    /// Up to 100 names and words of yours to listen for (Apple's limit for this list).
    static var listenFor: [String] {
        guard let data = try? Data(contentsOf: wordsURL),
              let words = try? JSONDecoder().decode([String].self, from: data) else { return ["Hushkeys", "Myna"] }
        return Array(words.prefix(100))
    }

    /// One line for the app.
    static var summary: String {
        guard let builtAt else { return "Not built yet" }
        return "\(phraseCount) of your phrases, \(builtAt.formatted(date: .abbreviated, time: .shortened))"
    }
}

extension Prefs {
    /// Dictation in the keyboard listens with two of Apple's on-device models and blends them.
    static var blendSpeechModels: Bool {
        get { defaults.object(forKey: "blendSpeechModels") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "blendSpeechModels") }
    }
    /// Tells the dictation model to expect an accent and its own way of saying things.
    static var accentHint: Bool {
        get { defaults.object(forKey: "speechAccentHint") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "speechAccentHint") }
    }
    /// Dictation uses the language model built from what you type.
    static var personalSpeechModel: Bool {
        get { defaults.object(forKey: "personalSpeechModel") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "personalSpeechModel") }
    }
    /// True while a blended take is starting and hasn't heard anything yet. Still true at the next take means
    /// the keyboard closed during the start, and the blend steps aside.
    static var blendStarting: Bool {
        get { defaults.bool(forKey: "blendStarting") }
        set { defaults.set(newValue, forKey: "blendStarting") }
    }
    /// The blend switched itself off after the keyboard closed while starting it. Turning it on in the app clears this.
    static var blendStoodDown: Bool {
        get { defaults.bool(forKey: "blendStoodDown") }
        set { defaults.set(newValue, forKey: "blendStoodDown") }
    }
}
