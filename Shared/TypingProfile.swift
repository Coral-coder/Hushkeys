import Foundation

/// "Reset my typing profile" (Dec 27): only when you press the button and confirm. It starts Hushkeys over from
/// a plain keyboard: everything it learned from your typing goes. Your settings stay unless you also say yes to
/// putting them back to their defaults.
enum TypingProfile {
    /// Changes whenever the profile is reset, so a keyboard already open drops what it holds in memory too.
    static var resetStamp: Double {
        get { Prefs.defaults.double(forKey: "typingProfileResetAt") }
        set { Prefs.defaults.set(newValue, forKey: "typingProfileResetAt") }
    }

    /// Forgets what was learned: where you hit each key (touch calibration), the heat map, grown and shrunk
    /// keys (both layouts), fixes kept as context, what the self-tuning counted, your learned words and your
    /// recent typing. With `settingsToo`, every setting also goes back to its default.
    static func reset(settingsToo: Bool) {
        TouchCalibration.shared.reset()
        TouchCalibration.shared.resetHeatMap()
        Prefs.setKeyWeights([:], wide: false)
        Prefs.setKeyWeights([:], wide: true)
        Prefs.keyContext = [:]
        Prefs.autoTuneCounts = [:]
        Prefs.autoTuneLast = ""
        Prefs.autoTuneHistory = []
        Prefs.autoTuneUndo = [:]
        Prefs.emojiCounts = [:]
        let files = FileManager.default
        try? files.removeItem(at: Prefs.learnedWordsURL)
        if let group = files.containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup) {
            try? files.removeItem(at: group.appendingPathComponent("recent-context.json"))
        }
        if settingsToo {
            for key in settingKeys { Prefs.defaults.removeObject(forKey: key) }
        }
        resetStamp = Date().timeIntervalSince1970
    }

    /// Dec 27 (her words): "the next time anyone installs a build... up to build 83. If they don't have the new
    /// defaults, reset their defaults to these defaults for typing" / "For typing only." Once per phone,
    /// whichever of the keyboard and the app opens first: every setting on the Typing screen goes back to its
    /// default (the defaults she set from her screenshots). Every other setting, the languages and what was
    /// learned from typing stay as they were.
    static func resetSettingsOnce() {
        let version = 1
        guard Prefs.defaults.integer(forKey: "settingsDefaultsVersion") < version else { return }
        for key in typingKeys { Prefs.defaults.removeObject(forKey: key) }
        Prefs.defaults.set(version, forKey: "settingsDefaultsVersion")
    }

    /// The settings on the Typing screen.
    static let typingKeys: [String] = [
        "autoTune", "swipeTyping", "swipeSensitivity", "t9Keypad", "autocorrect", "autocorrectStrength",
        "touchCorrection", "pauseFixSeconds", "realWordFixBar", "squareHitWeight", "aimWeight", "ownWordUses",
        "fixDigitInWord", "typoCutoff", "contextHours", "adaptiveKeys", "gooNextLetter", "gooMisses", "gooMelt",
        "gooRound", "touchAreaShadows", "gooLimit", "gooShrinkLimit", "aimShiftShare", "aimShiftCap",
        "fixesToContext", "besideTouching", "smartPredictions", "autoCapitalize", "doubleSpacePeriod",
    ]

    /// Every setting in the app's menus. Not here, so a settings reset keeps them: your languages (keyboard
    /// languages and the language to translate to), your own theme photo and background, your Giphy key, and
    /// what Hushkeys records about itself.
    static let settingKeys: [String] = [
        "adaptiveKeys", "aimOverlay", "aimShiftCap", "aimShiftShare", "aimWeight", "autoCapitalize", "autoListen",
        "autoTune", "autocorrect", "autocorrectStrength", "backgroundDim", "besideTouching", "blendEdges",
        "blendSpeechModels", "bluetoothMic", "causticsLightBrightness", "causticsLightColor",
        "causticsWaterBrightness", "causticsWaterColor", "clipboardTray", "contextHours", "doubleSpacePeriod",
        "duoSplit", "edgeToEdge", "emojiRow", "emojiRowCount", "emojiSuggestions", "emojiTones", "fade", "fixDigitInWord", "fixesToContext",
        "gifSearchOn", "glassKeys", "gooLimit", "gooMelt", "gooMisses", "gooNextLetter", "gooRound",
        "gooShrinkLimit", "hapticFeel", "hapticStrength", "haptics", "heatAtFinger", "heatOverlay", "jumpBack",
        "keySize", "keySound", "keySoundPitch", "keySoundVolume", "likelyKeys", "oneHanded", "onlyMyVoice",
        "ownWordUses", "pauseFixSeconds", "rainPausesWhileTyping", "realWordFixBar", "replySuggestions",
        "sessionMinutes", "shakeToUndo", "smartPredictions", "sounds", "speechAccentHint", "splitLandscape",
        "squareHitWeight", "startListening", "stayReady", "strokeWriting", "swipeSensitivity", "swipeTyping",
        "t9Keypad", "themeAnimation", "themeID", "toneCheck", "touchAreaShadows", "touchCorrection",
        "touchDiagnostics", "touchLog", "tuneAllKeys", "typoCutoff", "vfdBase", "vignette",
        "vignetteStrength", "voiceMatch",
    ]
}
