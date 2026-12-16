import Foundation

/// Typing languages: which are on, in what order, and the one last used. Their own keys in the App Group,
/// with defaults, so an update never loses them and nothing changes until you pick languages in the app.
extension Prefs {
    /// Language ids (see KeyboardLanguages) in the order the language key cycles through them.
    static var enabledLanguages: [String] {
        get {
            let saved = defaults.array(forKey: "enabledLanguages") as? [String] ?? []
            return saved.isEmpty ? ["en"] : saved
        }
        set { defaults.set(newValue.isEmpty ? ["en"] : newValue, forKey: "enabledLanguages") }
    }

    /// The language the keyboard was on when it last went away.
    static var currentLanguage: String {
        get { defaults.string(forKey: "currentLanguage") ?? "en" }
        set { defaults.set(newValue, forKey: "currentLanguage") }
    }
}
