import Foundation

/// Which language dictation listens in. It follows the keyboard's language (the language key), not the
/// iPhone's own language: switch the keyboard to German and the mic hears German.
///
/// This file only works out which of Apple's speech locales to ask for. Whether the iPhone has a model for
/// one is asked of iOS when the mic starts (DictationLocales).
enum DictationLanguage {
    /// The region Apple's speech models most often carry for each keyboard language, tried when the iPhone's
    /// own language list doesn't name one. Only an order to try them in: iOS says which ones exist.
    private static let usualRegion: [String: String] = [
        "en": "US", "de": "DE", "fr": "FR", "es": "ES", "it": "IT", "pt": "BR", "nl": "NL", "sv": "SE",
        "nb": "NO", "da": "DK", "fi": "FI", "pl": "PL", "cs": "CZ", "sk": "SK", "hu": "HU", "ro": "RO",
        "hr": "HR", "ca": "ES", "et": "EE", "lv": "LV", "lt": "LT", "tr": "TR", "id": "ID", "ms": "MY",
        "fil": "PH", "sw": "KE", "ru": "RU", "uk": "UA", "el": "GR", "he": "IL", "ar": "SA", "hi": "IN",
        "ko": "KR", "ja": "JP",
    ]

    /// Older codes some lists still use for the same language.
    private static let sameLanguage: [String: String] = ["no": "nb", "tl": "fil", "iw": "he", "in": "id"]

    /// Regions written in Simplified and in Traditional Chinese, for locales that don't name the script.
    private static let simplifiedRegions: Set<String> = ["CN", "SG"]
    private static let traditionalRegions: Set<String> = ["TW", "HK", "MO"]

    private struct Parts {
        var language = ""
        var script: String?
        var region: String?
    }

    /// Splits "de-AT", "de_AT", "zh-Hans-CN" or "zh-Hans-pinyin" into language, script and region.
    private static func parts(of identifier: String) -> Parts {
        let base = identifier.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let pieces = base.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        var parts = Parts()
        guard let first = pieces.first else { return parts }
        let language = first.lowercased()
        parts.language = sameLanguage[language] ?? language
        for piece in pieces.dropFirst() {
            if piece.count == 4, piece.allSatisfy(\.isLetter), parts.script == nil, parts.region == nil {
                parts.script = piece.prefix(1).uppercased() + piece.dropFirst().lowercased()
            } else if parts.region == nil,
                      (piece.count == 2 && piece.allSatisfy(\.isLetter)) || (piece.count == 3 && piece.allSatisfy(\.isNumber)) {
                parts.region = piece.uppercased()
            }
        }
        return parts
    }

    /// The language code of a keyboard language ("zh-Hans-pinyin" is "zh").
    static func code(of keyboardID: String) -> String { parts(of: keyboardID).language }

    /// The code Whisper models use for a keyboard language.
    static func whisperCode(of keyboardID: String) -> String {
        switch code(of: keyboardID) {
        case "nb": return "no"
        case "fil": return "tl"
        case let other: return other
        }
    }

    /// True when the locale `identifier` ("de-AT", "zh_TW") is in the keyboard language `keyboardID`.
    /// For Chinese the script has to match too: Simplified is not Traditional.
    static func matches(_ identifier: String, keyboardID: String) -> Bool {
        let wanted = parts(of: keyboardID)
        let found = parts(of: identifier)
        guard !wanted.language.isEmpty, wanted.language == found.language else { return false }
        guard let script = wanted.script else { return true }
        if let foundScript = found.script { return foundScript == script }
        guard let region = found.region else { return false }
        switch script {
        case "Hans": return simplifiedRegions.contains(region)
        case "Hant": return traditionalRegions.contains(region)
        default: return false
        }
    }

    /// Locale identifiers to ask iOS for, best first, for the keyboard language `keyboardID`:
    /// the iPhone's own locale when it is in that language, then the iPhone's language list, then the
    /// language with the iPhone's region, then its usual region, then the language alone.
    /// `phone` is Locale.current's identifier and `preferred` is Locale.preferredLanguages.
    static func candidates(for keyboardID: String, phone: String, preferred: [String]) -> [String] {
        let wanted = parts(of: keyboardID)
        guard !wanted.language.isEmpty else { return [] }
        var list: [String] = []
        func add(_ parts: Parts) {
            var identifier = parts.language
            if let script = parts.script { identifier += "-" + script }
            if let region = parts.region { identifier += "-" + region }
            if !list.contains(identifier) { list.append(identifier) }
        }
        let phoneParts = parts(of: phone)
        if matches(phone, keyboardID: keyboardID) { add(phoneParts) }
        for identifier in preferred where matches(identifier, keyboardID: keyboardID) { add(parts(of: identifier)) }
        if let script = wanted.script {
            // Chinese: the region says which script, so only regions written in this one.
            let regions = script == "Hans" ? ["CN", "SG"] : ["TW", "HK"]
            for region in regions { add(Parts(language: wanted.language, script: nil, region: region)) }
            add(Parts(language: wanted.language, script: script, region: nil))
        } else {
            if let region = phoneParts.region { add(Parts(language: wanted.language, script: nil, region: region)) }
            if let region = usualRegion[wanted.language] {
                add(Parts(language: wanted.language, script: nil, region: region))
            }
            add(Parts(language: wanted.language, script: nil, region: nil))
        }
        return list
    }

    /// A keyboard language's name for a sentence: "French" for "French (AZERTY)".
    static func plainName(_ name: String) -> String {
        guard let cut = name.range(of: " (") else { return name }
        return String(name[..<cut.lowerBound])
    }
}
