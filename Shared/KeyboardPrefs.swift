import Foundation

/// Where the one-handed keyboard sits.
enum OneHanded: String, CaseIterable, Identifiable {
    case off, left, right
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .left: return "Left hand"
        case .right: return "Right hand"
        }
    }
}

/// How much keyboard a text field gets: everything, or no number row.
enum KeyboardSize: String, CaseIterable, Identifiable {
    case full, slim
    var id: String { rawValue }
    var title: String { self == .full ? "Full" : "Slim (no number row)" }
}

/// Keyboard switches added with build 25. Each is its own key in the App Group with a default, so an
/// update never resets them, and the app and keyboard read the same values.
extension Prefs {
    // MARK: Overlays on the keys

    /// Each key tinted by how often you press it, live as you type, in the theme's colours.
    /// Matrix rain holds still while you type and starts again a moment after. Off unless you turn it on.
    static var rainPausesWhileTyping: Bool {
        get { defaults.object(forKey: "rainPausesWhileTyping") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "rainPausesWhileTyping") }
    }

    /// The touch log: every press written down (lengths and keys only, never password fields). On unless you
    /// turn it off, so a miss is in the log without remembering to switch anything on first.
    static var touchLog: Bool {
        get { defaults.object(forKey: "touchLog") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "touchLog") }
    }

    /// Touch diagnostics: a live line above the keys about what every press became. Off unless you turn it on.
    static var touchDiagnostics: Bool {
        get { defaults.object(forKey: "touchDiagnostics") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "touchDiagnostics") }
    }

    static var heatOverlay: Bool {
        get { defaults.object(forKey: "heatOverlay") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "heatOverlay") }
    }

    /// A dot on each letter where you really hit it, moving as calibration learns.
    /// The heat map glows where each finger landed instead of filling the whole key. Off unless you turn it on.
    static var heatAtFinger: Bool {
        get { defaults.object(forKey: "heatAtFinger") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "heatAtFinger") }
    }

    /// The letters likeliest to come next in the word reach a little past their edges (never into another key's
    /// middle), and the whole word is read from where your fingers landed when you press space. On unless
    /// you turn it off.
    static var likelyKeys: Bool {
        get { defaults.object(forKey: "likelyKeys") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "likelyKeys") }
    }

    /// Touch correction: how far a press may be read as another key than the one drawn under the finger.
    /// 0 off (always the key drawn under the finger), 1 light (learned aim between letters only), 2 strong (also
    /// likely next letters reaching past their edges, the space bar's and number row's edges, and words read
    /// again from where fingers landed, which "Read words from where fingers land" used to switch). Its own
    /// key; strong unless changed (Dec 27 defaults). Saved calibration and heat maps are kept either way.
    static var touchCorrection: Int {
        get { min(2, max(0, defaults.object(forKey: "touchCorrection") as? Int ?? 2)) }
        set { defaults.set(min(2, max(0, newValue)), forKey: "touchCorrection") }
    }

    /// Seconds without typing before the word being typed is fixed in place (0 is off). 1 unless you change it.
    static var pauseFixSeconds: Double {
        get { defaults.object(forKey: "pauseFixSeconds") as? Double ?? 1.0 }
        set { defaults.set(newValue, forKey: "pauseFixSeconds") }
    }

    /// Hours of recent typing kept, in a locked file on the phone, for the typo model's context. 24 unless changed.
    static var contextHours: Int {
        get { defaults.object(forKey: "contextHours") as? Int ?? 24 }
        set { defaults.set(newValue, forKey: "contextHours") }
    }

    /// How much likelier (as a power of ten) a fix has to be before the word after it changes a real word you
    /// typed: 1 is ten times, 2 a hundred, 3 a thousand. 2 unless changed.
    static var realWordFixBar: Int {
        get { defaults.object(forKey: "realWordFixBar") as? Int ?? 2 }
        set { defaults.set(newValue, forKey: "realWordFixBar") }
    }

    /// How much a letter hit squarely on its key counts against autocorrect changing it: 0 off, 0.75 some,
    /// 1.5 strong (a square hit is about 30 times less likely to be called a slip). 1.5 unless changed.
    /// How many times a word the word list doesn't have must be typed and left as typed before autocorrect
    /// treats it as yours (a word you put back after a fix is yours at once). 3 unless changed.
    static var ownWordUses: Int {
        get { defaults.object(forKey: "ownWordUses") as? Int ?? 3 }
        set { defaults.set(newValue, forKey: "ownWordUses") }
    }

    /// A digit typed inside a word for the letter under it on the number row ("b3cause") is fixed. On unless changed.
    static var fixDigitInWord: Bool {
        get { defaults.object(forKey: "fixDigitInWord") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "fixDigitInWord") }
    }

    static var squareHitWeight: Double {
        get { defaults.object(forKey: "squareHitWeight") as? Double ?? 1.5 }
        set { defaults.set(newValue, forKey: "squareHitWeight") }
    }

    /// Where the typo model starts calling a word unusual, in bits per letter from the median real word:
    /// -0.5 flags more words, 0 is the median, 0.5 flags fewer. 0 unless changed.
    static var typoCutoff: Double {
        get { defaults.object(forKey: "typoCutoff") as? Double ?? -0.5 }
        set { defaults.set(newValue, forKey: "typoCutoff") }
    }

    /// Goo keys: the furthest a key grows, as a share of its size. 0.3 unless changed (Dec 27 defaults).
    static var gooLimit: Double {
        get { defaults.object(forKey: "gooLimit") as? Double ?? 0.3 }
        set { defaults.set(newValue, forKey: "gooLimit") }
    }

    /// Touch areas: the furthest a less likely letter's touch area shrinks from its middle, as a share of its
    /// size. 0.25 unless changed.
    static var gooShrinkLimit: Double {
        get { defaults.object(forKey: "gooShrinkLimit") as? Double ?? 0.25 }
        set { defaults.set(newValue, forKey: "gooShrinkLimit") }
    }

    /// Touch areas: how much of a likely next letter's usual offset (where your taps on it land against where
    /// it's drawn) its touch area moves by. 0.3 unless changed (Dec 27 defaults).
    static var aimShiftShare: Double {
        get { defaults.object(forKey: "aimShiftShare") as? Double ?? 0.3 }
        set { defaults.set(newValue, forKey: "aimShiftShare") }
    }

    /// Touch areas: the furthest that move goes, as a share of the key's size. 0.25 unless changed.
    static var aimShiftCap: Double {
        get { defaults.object(forKey: "aimShiftCap") as? Double ?? 0.25 }
        set { defaults.set(newValue, forKey: "aimShiftCap") }
    }

    /// Touch areas: a fix of a key that grew because it was predicted is kept as context for those letters
    /// instead of growing the key you meant. On unless turned off.
    static var fixesToContext: Bool {
        get { defaults.object(forKey: "fixesToContext") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "fixesToContext") }
    }

    /// Touch areas: a key counts as beside the one you hit when it touches it (rows above and below too), or
    /// only when it's left or right of it in the same row. Touching unless changed.
    static var besideTouching: Bool {
        get { defaults.object(forKey: "besideTouching") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "besideTouching") }
    }

    /// The master switch (Dec 27): Hushkeys tunes its own amounts and switches over time, a small step at a time,
    /// from your backspaces and fixes. On unless turned off (Dec 27 defaults); off, your settings stand as set.
    static var autoTune: Bool {
        get { defaults.object(forKey: "autoTune") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "autoTune") }
    }

    /// What the self-tuning has counted since its last step (AutoTune), kept so closing the keyboard loses none.
    static var autoTuneCounts: [String: Int] {
        get { defaults.dictionary(forKey: "autoTuneCounts") as? [String: Int] ?? [:] }
        set { defaults.set(newValue, forKey: "autoTuneCounts") }
    }

    /// The self-tuning's last step, in words, with when, for the Typing settings screen.
    static var autoTuneLast: String {
        get { defaults.string(forKey: "autoTuneLast") ?? "" }
        set { defaults.set(newValue, forKey: "autoTuneLast") }
    }

    /// Recent self-tuning steps (newest first, up to 8) so you can see how settings evolved.
    static var autoTuneHistory: [String] {
        get { defaults.stringArray(forKey: "autoTuneHistory") ?? [] }
        set { defaults.set(Array(newValue.prefix(8)), forKey: "autoTuneHistory") }
    }

    /// Snapshot of the single setting AutoTune last changed, so the user can undo it in one tap.
    /// Keys: "key", "value", "kind" ("int" or "double").
    static var autoTuneUndo: [String: String] {
        get { defaults.dictionary(forKey: "autoTuneUndo") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "autoTuneUndo") }
    }

    /// Reverts the last AutoTune change if one is stored, returning true when a setting was restored.
    @discardableResult
    static func undoLastAutoTune() -> Bool {
        let snap = autoTuneUndo
        guard let key = snap["key"], let raw = snap["value"], let kind = snap["kind"] else { return false }
        switch kind {
        case "int":
            guard let v = Int(raw) else { return false }
            if key == "autocorrectStrength" {
                autocorrectStrength = v
            } else if key == "touchCorrection" {
                touchCorrection = v
            } else {
                defaults.set(v, forKey: key)
            }
        case "double":
            guard let v = Double(raw) else { return false }
            defaults.set(v, forKey: key)
        default:
            return false
        }
        autoTuneUndo = [:]
        var history = autoTuneHistory
        if !history.isEmpty { history.removeFirst() }
        autoTuneHistory = history
        autoTuneLast = history.first ?? ""
        return true
    }

    /// The walkthrough has opened by itself once (Dec 28); after that it opens from Walkthrough on the front page.
    static var walkthroughShown: Bool {
        get { defaults.bool(forKey: "walkthroughShown") }
        set { defaults.set(newValue, forKey: "walkthroughShown") }
    }

    /// Fixes kept as context (KeyWarp): "letters typed so far|letter" to a count.
    static var keyContext: [String: Int] {
        get { defaults.dictionary(forKey: "keyContext") as? [String: Int] ?? [:] }
        set { defaults.set(newValue, forKey: "keyContext") }
    }

    /// Autocorrect: how much where your finger landed against each key's usual spot counts when reading what you
    /// meant, against how likely the words are. 1.5 (heavy) unless changed.
    static var aimWeight: Double {
        get { defaults.object(forKey: "aimWeight") as? Double ?? 1.5 }
        set { defaults.set(newValue, forKey: "aimWeight") }
    }

    /// Goo keys: the letter the model expects next swells where you can see it. Only the look: the touch areas
    /// follow the next letter either way. On unless turned off.
    static var gooNextLetter: Bool {
        get { defaults.object(forKey: "gooNextLetter") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "gooNextLetter") }
    }

    /// Goo keys: a swelling key's glass melts into its neighbours. On unless turned off.
    static var gooMelt: Bool {
        get { defaults.object(forKey: "gooMelt") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "gooMelt") }
    }

    /// Each key casts a shadow at its touch area's size, so you can see how far each touch area reaches. On unless
    /// turned off.
    static var touchAreaShadows: Bool {
        get { defaults.object(forKey: "touchAreaShadows") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "touchAreaShadows") }
    }

    /// Goo keys: swelling keys get rounder and shrinking ones squarer. On unless turned off.
    static var gooRound: Bool {
        get { defaults.object(forKey: "gooRound") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "gooRound") }
    }

    /// Goo keys: keys you miss grow and stay grown. On unless turned off.
    static var gooMisses: Bool {
        get { defaults.object(forKey: "gooMisses") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "gooMisses") }
    }

    /// Keys that warp to how you type (KeyWarp): on unless you turn it off.
    static var adaptiveKeys: Bool {
        get { defaults.object(forKey: "adaptiveKeys") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "adaptiveKeys") }
    }

    /// Each letter's learned width (1 is normal), kept apart for the big-screen layout (the unfolded Duo) and
    /// the phone layout.
    static func keyWeights(wide: Bool) -> [String: Double] {
        defaults.dictionary(forKey: wide ? "keyWeightsWide" : "keyWeights") as? [String: Double] ?? [:]
    }

    static func setKeyWeights(_ weights: [String: Double], wide: Bool) {
        defaults.set(weights, forKey: wide ? "keyWeightsWide" : "keyWeights")
    }

    static var aimOverlay: Bool {
        get { defaults.object(forKey: "aimOverlay") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "aimOverlay") }
    }

    // MARK: Layout

    /// Split the keys down the middle when the phone is sideways.
    static var splitLandscape: Bool {
        get { defaults.object(forKey: "splitLandscape") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "splitLandscape") }
    }

    /// Whether the keys split. The Duo has its own switch, off unless you turn it on (her ask, Dec 16: original
    /// keys by default). Every other iPhone reads the sideways switch exactly as before.
    static var splitWanted: Bool {
        get { DuoScreen.isDuo ? (defaults.object(forKey: "duoSplit") as? Bool ?? false) : splitLandscape }
        set { if DuoScreen.isDuo { defaults.set(newValue, forKey: "duoSplit") } else { splitLandscape = newValue } }
    }

    static var oneHanded: OneHanded {
        get { OneHanded(rawValue: defaults.string(forKey: "oneHanded") ?? "") ?? .off }
        set { defaults.set(newValue.rawValue, forKey: "oneHanded") }
    }

    /// Full or slim keyboard per app (when iOS says which app) or per kind of text field.
    /// Keys are "app:<bundle id>" or "field:<kind>"; values are `KeyboardSize` raw values.
    static var keyboardSizes: [String: String] {
        get { defaults.dictionary(forKey: "keyboardSizes") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "keyboardSizes") }
    }

    // MARK: Helpers

    /// Keep the last few things you copied, on this phone only.
    static var clipboardTray: Bool {
        get { defaults.object(forKey: "clipboardTray") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "clipboardTray") }
    }

    /// Flag a message that may read sharper than you mean, with a softer version. Apple Intelligence, on the phone.
    static var toneCheck: Bool {
        get { defaults.object(forKey: "toneCheck") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "toneCheck") }
    }

    /// Suggested replies in the pull-up panel. Apple Intelligence, on the phone.
    static var replySuggestions: Bool {
        get { defaults.object(forKey: "replySuggestions") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "replySuggestions") }
    }

    /// Offer an emoji in the suggestion bar for words like "lol" or "pizza".
    static var emojiSuggestions: Bool {
        get { defaults.object(forKey: "emojiSuggestions") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "emojiSuggestions") }
    }

    /// Optional row of your most-used emoji above the letters. Off by default (turn on in Keys, layout and helpers).
    static var emojiRow: Bool {
        get { defaults.object(forKey: "emojiRow") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "emojiRow") }
    }

    /// How many emoji the row holds. 8 by default.
    static var emojiRowCount: Int {
        get { defaults.object(forKey: "emojiRowCount") as? Int ?? 8 }
        set { defaults.set(newValue, forKey: "emojiRowCount") }
    }

    /// How many times you typed each emoji (as typed, with its skin tone), on this iPhone only. The emoji row
    /// shows the most typed. Kept to the 200 most typed.
    static var emojiCounts: [String: Int] {
        get { (defaults.dictionary(forKey: "emojiCounts") as? [String: Int]) ?? [:] }
        set { defaults.set(newValue, forKey: "emojiCounts") }
    }

    /// Counts one more use of `emoji` for the emoji row.
    static func countEmoji(_ emoji: String) {
        guard !emoji.isEmpty else { return }
        var counts = emojiCounts
        counts[emoji, default: 0] += 1
        if counts.count > 200 {
            let kept = counts.sorted { $0.value > $1.value }.prefix(200)
            counts = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            if counts[emoji] == nil { counts[emoji] = 1 }
        }
        emojiCounts = counts
    }

    /// Shake the phone to take back the last thing the keyboard typed.
    static var shakeToUndo: Bool {
        get { defaults.object(forKey: "shakeToUndo") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "shakeToUndo") }
    }

    /// Quick translate's language, as a language code. German unless changed.
    static var translateTarget: String {
        get { defaults.string(forKey: "translateTarget") ?? "de" }
        set { defaults.set(newValue, forKey: "translateTarget") }
    }
}

extension Prefs {
    /// Experiment: let the keyboard's theme draw past its own edges, over the strips iOS puts above and
    /// below it. Switch it off if anything looks wrong.
    static var edgeToEdge: Bool {
        get { defaults.object(forKey: "edgeToEdge") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "edgeToEdge") }
    }

    /// Fade the theme into the strips iOS draws above and below the keyboard, so there's no hard edge.
    static var blendEdges: Bool {
        get { defaults.object(forKey: "blendEdges") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "blendEdges") }
    }

    /// A soft oval vignette: the theme fades out toward the keyboard's edges and corners.
    static var vignette: Bool {
        get { defaults.object(forKey: "vignette") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "vignette") }
    }

    /// How strong the vignette is, 0 (barely) to 1 (strong).
    static var vignetteStrength: Double {
        get { defaults.object(forKey: "vignetteStrength") as? Double ?? 0.4 }
        set { defaults.set(min(max(newValue, 0), 1), forKey: "vignetteStrength") }
    }

    /// What the keyboard found the last time it tried, for the app to show.
    static var edgeLog: [String] {
        get { defaults.stringArray(forKey: "edgeLog") ?? [] }
        set { defaults.set(Array(newValue.prefix(60)), forKey: "edgeLog") }
    }
}
