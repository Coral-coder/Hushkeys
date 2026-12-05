import Foundation

/// What the mic does when the keyboard comes up.
enum StartListening: String, CaseIterable, Identifiable {
    case asLeft, always, never
    var id: String { rawValue }

    var title: String {
        switch self {
        case .asLeft: return "As I left it"
        case .always: return "Always listen"
        case .never: return "Don't listen"
        }
    }
}

/// Settings and remembered state, shared by the app and the keyboard through the App Group.
enum Prefs {
    private static var defaults: UserDefaults { UserDefaults(suiteName: Bridge.appGroup) ?? .standard }

    private static func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? value
    }

    // MARK: Remembered between opens

    /// True when the keyboard was showing its keys (keyboard mode) last time, false for the voice strip.
    static var lastExpanded: Bool {
        get { bool("lastExpanded", default: false) }
        set { defaults.set(newValue, forKey: "lastExpanded") }
    }

    /// True when the mic was on as the keyboard went away.
    static var micWasOn: Bool {
        get { bool("micWasOn", default: true) }
        set { defaults.set(newValue, forKey: "micWasOn") }
    }

    static var startListening: StartListening {
        get {
            if let raw = defaults.string(forKey: "startListening"), let value = StartListening(rawValue: raw) { return value }
            // Builds up to 1.0 (8) had an on/off switch; off meant never.
            return (defaults.object(forKey: "autoListen") as? Bool) == false ? .never : .asLeft
        }
        set { defaults.set(newValue.rawValue, forKey: "startListening") }
    }

    // MARK: Typing

    static var haptics: Bool {
        get { bool("haptics", default: true) }
        set { defaults.set(newValue, forKey: "haptics") }
    }

    static var sounds: Bool {
        get { bool("sounds", default: true) }
        set { defaults.set(newValue, forKey: "sounds") }
    }

    static var swipeTyping: Bool {
        get { bool("swipeTyping", default: true) }
        set { defaults.set(newValue, forKey: "swipeTyping") }
    }

    static var autocorrect: Bool {
        get { bool("autocorrect", default: true) }
        set { defaults.set(newValue, forKey: "autocorrect") }
    }

    static var autoCapitalize: Bool {
        get { bool("autoCapitalize", default: true) }
        set { defaults.set(newValue, forKey: "autoCapitalize") }
    }

    static var doubleSpacePeriod: Bool {
        get { bool("doubleSpacePeriod", default: true) }
        set { defaults.set(newValue, forKey: "doubleSpacePeriod") }
    }

    // MARK: Fallback session in the app

    /// How long the app keeps its listening session open with nothing said, so the keyboard needn't jump to it.
    static var sessionMinutes: Int {
        get { (defaults.object(forKey: "sessionMinutes") as? Int) ?? 30 }
        set { defaults.set(newValue, forKey: "sessionMinutes") }
    }

    // MARK: Why the keyboard last had to use the app

    static var keyboardMicProblem: String? { defaults.string(forKey: "keyboardMicProblem") }
    static var keyboardMicProblemAt: Date? { defaults.object(forKey: "keyboardMicProblemAt") as? Date }

    static func noteKeyboardMicProblem(_ reason: String) {
        defaults.set(reason, forKey: "keyboardMicProblem")
        defaults.set(Date(), forKey: "keyboardMicProblemAt")
    }

    static func clearKeyboardMicProblem() {
        defaults.removeObject(forKey: "keyboardMicProblem")
        defaults.removeObject(forKey: "keyboardMicProblemAt")
    }

    /// Where the keyboard keeps the words it has learned from your typing.
    static var learnedWordsURL: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("learned-words.json")
    }
}
