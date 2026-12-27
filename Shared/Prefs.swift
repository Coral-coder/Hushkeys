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
    /// One shared instance: making a new one on every read was slow enough to show on a key press.
    static let defaults: UserDefaults = UserDefaults(suiteName: Bridge.appGroup) ?? .standard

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

    // MARK: Your voice

    /// Only type speech that sounds like the voice learned in the app; other people nearby are left out.
    static var onlyMyVoice: Bool {
        get { bool("onlyMyVoice", default: false) }
        set { defaults.set(newValue, forKey: "onlyMyVoice") }
    }

    /// How closely a voice must match (a VoiceMatch raw value; the type lives in the app).
    static var voiceMatchRaw: String {
        get { defaults.string(forKey: "voiceMatch") ?? "normal" }
        set { defaults.set(newValue, forKey: "voiceMatch") }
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

    /// How easily a sliding finger becomes a swipe word, 0 (only a long, clear slide) to 1 (a short slide).
    static var swipeSensitivity: Double {
        get { defaults.object(forKey: "swipeSensitivity") as? Double ?? 0.35 }
        set { defaults.set(min(1, max(0, newValue)), forKey: "swipeSensitivity") }
    }

    /// Writing letters one stroke at a time on a pad in the letter keys' place (Tools > Write).
    static var strokeWriting: Bool {
        get { bool("strokeWriting", default: false) }
        set { defaults.set(newValue, forKey: "strokeWriting") }
    }

    /// How big the keys are: 0 smaller, 1 standard, 2 bigger (Tools > Keys). Taller rows and narrower gaps.
    /// Dec 27 (her words): "the bigger keyboard size should be the standard size, and then the smaller one is
    /// smaller and the bigger one is bigger", so standard (1) is the default.
    static var keySize: Int {
        get { min(2, max(0, defaults.object(forKey: "keySize") as? Int ?? 1)) }
        set { defaults.set(min(2, max(0, newValue)), forKey: "keySize") }
    }

    /// Letters on a T9 number pad instead of the full keyboard.
    static var t9Keypad: Bool {
        get { bool("t9Keypad", default: false) }
        set { defaults.set(newValue, forKey: "t9Keypad") }
    }

    static var autocorrect: Bool {
        get { bool("autocorrect", default: true) }
        set { defaults.set(newValue, forKey: "autocorrect") }
    }

    /// Autocorrect strength: 0 off, 1 light (only a word that isn't a word, only when one fix is clearly
    /// ahead; real words, your words, names and anything with a digit stay as typed), 2 strong (as it was up to
    /// build 67). Starts at strong (Dec 27 defaults), or at off for anyone who had switched autocorrect off.
    static var autocorrectStrength: Int {
        get {
            if let saved = defaults.object(forKey: "autocorrectStrength") as? Int { return min(2, max(0, saved)) }
            return autocorrect ? 2 : 0
        }
        set {
            let level = min(2, max(0, newValue))
            defaults.set(level, forKey: "autocorrectStrength")
            autocorrect = level > 0
        }
    }

    /// Touch calibration for every key, not just letters: the number row, space, return, delete, shift and
    /// the 123 and symbol keys learn where you really hit them, and their borders follow a little.
    static var tuneAllKeys: Bool {
        get { bool("tuneAllKeys", default: true) }
        set { defaults.set(newValue, forKey: "tuneAllKeys") }
    }

    /// Next-word guesses from Apple's on-device model (Apple Intelligence), when the phone has it.
    /// Runs on the phone; nothing is sent anywhere.
    static var smartPredictions: Bool {
        get { bool("smartPredictions", default: true) }
        set { defaults.set(newValue, forKey: "smartPredictions") }
    }

    /// Record from AirPods or another Bluetooth mic when one is connected. Off: always the iPhone's own mic,
    /// so your headphones stay in music mode.
    static var bluetoothMic: Bool {
        get { bool("bluetoothMic", default: false) }
        set { defaults.set(newValue, forKey: "bluetoothMic") }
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

    /// Keep Hushkeys running between dictations with a hidden Picture in Picture window, so the keyboard
    /// can start the mic without the app opening. Hacky; App Review wouldn't allow it.
    static var stayReady: Bool {
        get { bool("stayReady", default: true) }
        set { defaults.set(newValue, forKey: "stayReady") }
    }

    /// After the keyboard opens Hushkeys, jump straight back to the app you were in (private iOS calls).
    static var jumpBack: Bool {
        get { bool("jumpBack", default: true) }
        set { defaults.set(newValue, forKey: "jumpBack") }
    }

    /// How long the app keeps its listening session open with nothing said, so the keyboard needn't jump to it.
    static var sessionMinutes: Int {
        get { (defaults.object(forKey: "sessionMinutes") as? Int) ?? 5 }
        set { defaults.set(newValue, forKey: "sessionMinutes") }
    }

    // MARK: Why the keyboard last had to use the app

    static var keyboardMicProblem: String? { defaults.string(forKey: "keyboardMicProblem") }
    static var keyboardMicProblemAt: Date? { defaults.object(forKey: "keyboardMicProblemAt") as? Date }

    static func noteKeyboardMicProblem(_ reason: String) {
        defaults.set(reason, forKey: "keyboardMicProblem")
        defaults.set(Date(), forKey: "keyboardMicProblemAt")
    }

    /// When the keyboard last opened with Full Access on. The keyboard can only write here with Full Access,
    /// so the app reads this to tell whether setup is finished.
    static var keyboardFullAccessSeenAt: Date? { defaults.object(forKey: "keyboardFullAccessSeenAt") as? Date }

    static func noteKeyboardHasFullAccess() {
        defaults.set(Date(), forKey: "keyboardFullAccessSeenAt")
    }

    /// Mic and speech recognition permission as the app last saw them (nil: not checked yet). The keyboard
    /// reads these instead of asking iOS, because iOS refuses some permission calls inside keyboards.
    static var appSawMicAllowed: Bool? {
        get { defaults.object(forKey: "appSawMicAllowed") as? Bool }
        set { defaults.set(newValue, forKey: "appSawMicAllowed") }
    }

    static var appSawSpeechAllowed: Bool? {
        get { defaults.object(forKey: "appSawSpeechAllowed") as? Bool }
        set { defaults.set(newValue, forKey: "appSawSpeechAllowed") }
    }

    static func clearKeyboardMicProblem() {
        defaults.removeObject(forKey: "keyboardMicProblem")
        defaults.removeObject(forKey: "keyboardMicProblemAt")
    }

    /// Where the keyboard keeps the words it has learned from your typing.
    // MARK: Theme

    /// The chosen theme: a preset's id, or ThemeSpec.customID.
    static var themeID: String {
        get { defaults.string(forKey: "themeID") ?? ThemeSpec.system.id }
        set { defaults.set(newValue, forKey: "themeID") }
    }

    /// The theme made in the app, saved as JSON.
    static var customTheme: ThemeSpec? {
        get { defaults.data(forKey: "customTheme").flatMap { try? JSONDecoder().decode(ThemeSpec.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "customTheme") }
    }

    /// How hard each key's tap feels, 0.2 to 1.
    static var hapticStrength: Double {
        get { defaults.object(forKey: "hapticStrength") as? Double ?? 0.65 }
        set { defaults.set(min(max(newValue, 0.2), 1), forKey: "hapticStrength") }
    }

    /// The feel of the tap (see `HapticFeel`).
    static var hapticFeel: HapticFeel {
        get { HapticFeel(rawValue: defaults.string(forKey: "hapticFeel") ?? "") ?? .light }
        set { defaults.set(newValue.rawValue, forKey: "hapticFeel") }
    }

    /// Which click the keys make (see `KeySound`).
    static var keySound: KeySound {
        get { KeySound(rawValue: defaults.string(forKey: "keySound") ?? "") ?? .classic }
        set { defaults.set(newValue.rawValue, forKey: "keySound") }
    }

    /// Click loudness, 0.1 to 1, as a share of the phone's own volume. Not used by Classic (Apple's clicks).
    static var keySoundVolume: Double {
        get { defaults.object(forKey: "keySoundVolume") as? Double ?? 0.7 }
        set { defaults.set(min(max(newValue, 0.1), 1), forKey: "keySoundVolume") }
    }

    /// Click pitch, 0.5 (an octave lower) to 2 (an octave higher). Not used by Classic.
    static var keySoundPitch: Double {
        get { defaults.object(forKey: "keySoundPitch") as? Double ?? 1 }
        set { defaults.set(min(max(newValue, 0.5), 2), forKey: "keySoundPitch") }
    }

    /// Liquid Glass keys (iOS 26's glass material) instead of flat coloured keys. Not used by Amber VFD.
    static var glassKeys: Bool {
        get { bool("glassKeys", default: true) }
        set { defaults.set(newValue, forKey: "glassKeys") }
    }

    /// Moving theme backgrounds, like the Matrix rain. Off saves a little battery.
    static var themeAnimation: Bool {
        get { bool("themeAnimation", default: false) }
        set { defaults.set(newValue, forKey: "themeAnimation") }
    }

    /// The Amber VFD theme's base colour, "#RRGGBB". Amber unless changed in the app.
    static var vfdBase: String {
        get { defaults.string(forKey: "vfdBase") ?? VFD.amber }
        set { defaults.set(newValue, forKey: "vfdBase") }
    }

    static var currentTheme: ThemeSpec {
        let id = themeID
        if id == ThemeSpec.customID { return customTheme ?? .system }
        if id == "vfd" { return .vfd(base: vfdBase) }
        return ThemeSpec.presets.first { $0.id == id } ?? .system
    }

    /// The custom theme's background photo, already shrunk to keyboard size by the app.
    static var themePhotoURL: URL { groupFile("theme-photo.jpg") }

    private static func groupFile(_ name: String) -> URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(name)
    }

    static var learnedWordsURL: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("learned-words.json")
    }
}
