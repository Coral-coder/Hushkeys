import Foundation

/// How a language turns key presses into text.
enum KeyboardInputMethod: String {
    /// Each key types its letter.
    case direct
    /// Korean: jamo combine into syllables as you type (2-set / Dubeolsik).
    case hangul
    /// Japanese: romaji become kana, with kanji candidates from the bundled dictionary.
    case kana
    /// Chinese: pinyin letters with hanzi candidates from the bundled dictionary.
    case pinyinSimplified
    case pinyinTraditional

    /// Letters are held as a reading and turned into words from a candidate list.
    var usesCandidates: Bool { self == .kana || self == .pinyinSimplified || self == .pinyinTraditional }
}

/// What the shift key does.
enum KeyboardShiftMode {
    /// Upper and lower case.
    case letterCase
    /// A second page of keys (Korean double consonants, Hindi's second InScript layer).
    case page
    /// No shift key: the script has no case and no second page.
    case none
}

/// One keyboard language: its letter keys, long-press choices, script direction and how it types.
/// Data only, so the app can list them and the keyboard can lay them out.
struct KeyboardLanguage: Identifiable, Equatable {
    let id: String
    /// Name in English, for the settings list.
    let name: String
    /// Name in the language itself, shown on the space bar after a switch.
    let nativeName: String
    /// Two or three characters for the language key.
    let shortLabel: String
    /// Three letter rows, keys separated by spaces. Punctuation keys among them (like ' or ;) type as is.
    let rows: [String]
    /// The shift page, key for key with `rows` (for `.page`).
    let shiftedRows: [String]?
    /// Shifted forms the system's uppercasing gets wrong (Turkish i -> İ).
    let shiftOverrides: [String: String]
    /// Long-press choices for letters, after the key's own letter.
    let alternates: [String: [String]]
    /// Long-press choices for punctuation that differ from the common ones (German „ “).
    let punctuationAlternates: [String: [String]]
    let rightToLeft: Bool
    let input: KeyboardInputMethod
    let shiftMode: KeyboardShiftMode
    /// UITextChecker language for spelling and autocorrect (matched against what the phone has), or nil.
    let spellCheck: String?
    /// The comma and full stop keys beside the space bar.
    let comma: String
    let period: String
    /// Only English has the bundled word list, pairs and swipe typing.
    var isEnglish: Bool { id == "en" }

    init(id: String, name: String, nativeName: String, shortLabel: String, rows: [String],
         shiftedRows: [String]? = nil, shiftOverrides: [String: String] = [:], alternates: [String: [String]] = [:],
         punctuationAlternates: [String: [String]] = [:], rightToLeft: Bool = false,
         input: KeyboardInputMethod = .direct, shiftMode: KeyboardShiftMode = .letterCase,
         spellCheck: String? = nil, comma: String = ",", period: String = ".") {
        self.id = id
        self.name = name
        self.nativeName = nativeName
        self.shortLabel = shortLabel
        self.rows = rows
        self.shiftedRows = shiftedRows
        self.shiftOverrides = shiftOverrides
        self.alternates = alternates
        self.punctuationAlternates = punctuationAlternates
        self.rightToLeft = rightToLeft
        self.input = input
        self.shiftMode = shiftMode
        self.spellCheck = spellCheck
        self.comma = comma
        self.period = period
        self.shiftMap = Self.makeShiftMap(rows: rows, shiftedRows: shiftedRows, overrides: shiftOverrides)
    }

    static func == (a: KeyboardLanguage, b: KeyboardLanguage) -> Bool { a.id == b.id }

    /// The keys of each letter row.
    var keyRows: [[String]] { rows.map { $0.split(separator: " ").map(String.init) } }

    /// What each key types with shift on, when that isn't plain uppercase. Built once with the language,
    /// because `shifted(_:)` reads it for every key on the page-shift layouts.
    let shiftMap: [String: String]

    private static func makeShiftMap(rows: [String], shiftedRows: [String]?,
                                     overrides: [String: String]) -> [String: String] {
        var map = overrides
        if let shiftedRows {
            let plain = rows.map { $0.split(separator: " ").map(String.init) }
            let shifted = shiftedRows.map { $0.split(separator: " ").map(String.init) }
            for (row, keys) in plain.enumerated() where row < shifted.count {
                for (i, key) in keys.enumerated() where i < shifted[row].count && map[key] == nil {
                    map[key] = shifted[row][i]
                }
            }
        }
        return map
    }

    /// The key's character with shift on.
    func shifted(_ key: String) -> String {
        if let mapped = shiftOverrides[key] { return mapped }
        // Swift uppercases ß to "SS"; the capital is ẞ.
        if key == "ß" { return "ẞ" }
        switch shiftMode {
        case .letterCase: return key.uppercased()
        case .page: return shiftMap[key] ?? key
        case .none: return key
        }
    }

    /// Swipe typing, the bundled English word list and English autocorrect.
    var allowsSwipe: Bool { isEnglish }
    /// Auto capitals at the start of a sentence.
    var autoCapitalizes: Bool { shiftMode == .letterCase }
}

/// Every language the keyboard has, in the order the settings list shows them.
enum KeyboardLanguages {
    static let english = KeyboardLanguage(
        id: "en", name: "English", nativeName: "English", shortLabel: "EN",
        rows: ["q w e r t y u i o p", "a s d f g h j k l", "z x c v b n m"],
        alternates: [
            "a": ["à", "á", "â", "ä", "æ", "ã", "å", "ā"],
            "c": ["ç", "ć", "č"],
            "e": ["è", "é", "ê", "ë", "ē", "ė", "ę"],
            "i": ["ì", "í", "î", "ï", "ī", "į"],
            "l": ["ł"],
            "n": ["ñ", "ń"],
            "o": ["ò", "ó", "ô", "ö", "õ", "ø", "œ", "ō"],
            "s": ["ß", "ś", "š"],
            "u": ["ù", "ú", "û", "ü", "ū"],
            "y": ["ÿ"],
            "z": ["ž", "ź", "ż"],
        ],
        spellCheck: "en")

    static let qwerty = ["q w e r t y u i o p", "a s d f g h j k l", "z x c v b n m"]

    /// Pinyin: hold a vowel for its four tones, in tone order. v stands for ü (lv, nv), so it holds ü and its tones.
    static let pinyinTones: [String: [String]] = [
        "a": ["ā", "á", "ǎ", "à"],
        "e": ["ē", "é", "ě", "è"],
        "i": ["ī", "í", "ǐ", "ì"],
        "o": ["ō", "ó", "ǒ", "ò"],
        "u": ["ū", "ú", "ǔ", "ù"],
        "v": ["ü", "ǖ", "ǘ", "ǚ", "ǜ"],
    ]
    /// Every letter a hold on a pinyin key can type, apart from the key's own letter.
    static let pinyinToneLetters: Set<String> = Set(pinyinTones.values.flatMap { $0 })
    static let qwertz = ["q w e r t z u i o p", "a s d f g h j k l", "y x c v b n m"]

    static let all: [KeyboardLanguage] = [
        english,
        KeyboardLanguage(
            id: "de", name: "German", nativeName: "Deutsch", shortLabel: "DE",
            rows: ["q w e r t z u i o p ü", "a s d f g h j k l ö ä", "y x c v b n m"],
            alternates: [
                "a": ["à", "á", "â", "æ", "ã", "å", "ā"],
                "c": ["ç", "ć", "č"],
                "e": ["é", "è", "ê", "ë", "ė"],
                "i": ["ì", "į", "ī", "í", "ï", "î"],
                "l": ["ł"],
                "n": ["ñ", "ń"],
                "o": ["õ", "ō", "ø", "œ", "ó", "ò", "ô"],
                "s": ["ß", "ś", "š"],
                "u": ["ū", "ú", "ù", "û"],
                "y": ["ÿ"],
                "z": ["ž", "ź", "ż"],
            ],
            punctuationAlternates: ["\"": ["„", "“", "”", "»", "«"], "'": ["‚", "‘", "’"]],
            spellCheck: "de_DE"),
        KeyboardLanguage(
            id: "fr", name: "French (AZERTY)", nativeName: "Français", shortLabel: "FR",
            rows: ["a z e r t y u i o p", "q s d f g h j k l m", "w x c v b n ’"],
            alternates: [
                "a": ["à", "â", "æ", "á", "ä", "ã", "å", "ā"],
                "c": ["ç", "ć", "č"],
                "e": ["é", "è", "ê", "ë", "ę", "ė", "ē"],
                "i": ["î", "ï", "ì", "í", "į", "ī"],
                "n": ["ñ", "ń"],
                "o": ["ô", "œ", "ö", "ò", "ó", "õ", "ø", "ō"],
                "u": ["ù", "û", "ü", "ú", "ū"],
                "y": ["ÿ"],
            ],
            punctuationAlternates: ["\"": ["«", "»", "“", "”"], "’": ["'", "‘"]],
            spellCheck: "fr_FR"),
        KeyboardLanguage(
            id: "es", name: "Spanish", nativeName: "Español", shortLabel: "ES",
            rows: ["q w e r t y u i o p", "a s d f g h j k l ñ", "z x c v b n m"],
            alternates: [
                "a": ["á", "à", "ä", "â", "ã", "å", "ą", "æ", "ā"],
                "c": ["ç", "ć", "č"],
                "e": ["é", "è", "ë", "ê", "ę", "ė", "ē"],
                "i": ["í", "ï", "ì", "î", "į", "ī"],
                "n": ["ń"],
                "o": ["ó", "ò", "ö", "ô", "õ", "ø", "œ", "ō"],
                "u": ["ú", "ü", "ù", "û", "ū"],
            ],
            punctuationAlternates: ["\"": ["«", "»", "“", "”"]],
            spellCheck: "es_ES"),
        KeyboardLanguage(
            id: "it", name: "Italian", nativeName: "Italiano", shortLabel: "IT",
            rows: qwerty,
            alternates: [
                "a": ["à", "á", "â", "ä", "æ", "ã", "å", "ā"],
                "e": ["è", "é", "ê", "ë", "ę", "ė", "ē"],
                "i": ["ì", "í", "î", "ï", "į", "ī"],
                "o": ["ò", "ó", "ô", "ö", "õ", "ø", "œ", "ō"],
                "u": ["ù", "ú", "û", "ü", "ū"],
            ],
            punctuationAlternates: ["\"": ["«", "»", "“", "”"]],
            spellCheck: "it_IT"),
        KeyboardLanguage(
            id: "pt", name: "Portuguese", nativeName: "Português", shortLabel: "PT",
            rows: qwerty,
            alternates: [
                "a": ["á", "à", "â", "ã", "ä", "å", "æ", "ā"],
                "c": ["ç", "ć", "č"],
                "e": ["é", "ê", "è", "ë", "ę", "ė", "ē"],
                "i": ["í", "ì", "î", "ï", "į", "ī"],
                "o": ["ó", "ô", "õ", "ò", "ö", "ø", "œ", "ō"],
                "u": ["ú", "ü", "ù", "û", "ū"],
            ],
            punctuationAlternates: ["\"": ["“", "”", "«", "»"]],
            spellCheck: "pt_BR"),
        KeyboardLanguage(
            id: "nl", name: "Dutch", nativeName: "Nederlands", shortLabel: "NL",
            rows: qwerty,
            alternates: [
                "a": ["á", "ä", "à", "â", "æ", "ã", "å", "ā"],
                "e": ["é", "ë", "è", "ê", "ę", "ė", "ē"],
                "i": ["ï", "í", "ì", "î", "ĳ", "į", "ī"],
                "o": ["ó", "ö", "ò", "ô", "õ", "ø", "œ", "ō"],
                "u": ["ú", "ü", "ù", "û", "ū"],
            ],
            punctuationAlternates: ["\"": ["“", "”", "„"]],
            spellCheck: "nl_NL"),
        KeyboardLanguage(
            id: "sv", name: "Swedish", nativeName: "Svenska", shortLabel: "SV",
            rows: ["q w e r t y u i o p å", "a s d f g h j k l ö ä", "z x c v b n m"],
            alternates: [
                "a": ["à", "á", "â", "æ", "ã", "ā"],
                "e": ["é", "è", "ê", "ë"],
                "o": ["ø", "ò", "ó", "ô", "õ", "œ", "ō"],
                "u": ["ü", "ú", "ù", "û"],
                "ö": ["ø"],
                "ä": ["æ"],
            ],
            punctuationAlternates: ["\"": ["”", "“", "»", "«"]],
            spellCheck: "sv_SE"),
        KeyboardLanguage(
            id: "nb", name: "Norwegian (Bokmål)", nativeName: "Norsk", shortLabel: "NO",
            rows: ["q w e r t y u i o p å", "a s d f g h j k l ø æ", "z x c v b n m"],
            alternates: [
                "a": ["ä", "à", "á", "â", "ã", "ā"],
                "e": ["é", "è", "ê", "ë"],
                "o": ["ö", "ò", "ó", "ô", "õ", "œ", "ō"],
                "u": ["ü", "ú", "ù", "û"],
                "ø": ["ö"],
                "æ": ["ä"],
            ],
            punctuationAlternates: ["\"": ["«", "»", "“", "”"]],
            spellCheck: "nb_NO"),
        KeyboardLanguage(
            id: "da", name: "Danish", nativeName: "Dansk", shortLabel: "DA",
            rows: ["q w e r t y u i o p å", "a s d f g h j k l æ ø", "z x c v b n m"],
            alternates: [
                "a": ["ä", "à", "á", "â", "ã", "ā"],
                "e": ["é", "è", "ê", "ë"],
                "o": ["ö", "ò", "ó", "ô", "õ", "œ", "ō"],
                "u": ["ü", "ú", "ù", "û"],
                "æ": ["ä"],
                "ø": ["ö"],
            ],
            punctuationAlternates: ["\"": ["»", "«", "“", "”"]],
            spellCheck: "da_DK"),
        KeyboardLanguage(
            id: "fi", name: "Finnish", nativeName: "Suomi", shortLabel: "FI",
            rows: ["q w e r t y u i o p å", "a s d f g h j k l ö ä", "z x c v b n m"],
            alternates: [
                "a": ["à", "á", "â", "æ", "ã", "ā"],
                "e": ["é", "è", "ê", "ë"],
                "o": ["ø", "ò", "ó", "ô", "õ", "œ", "ō"],
                "s": ["š"],
                "u": ["ü", "ú", "ù", "û"],
                "z": ["ž"],
                "ö": ["ø"],
                "ä": ["æ"],
            ],
            punctuationAlternates: ["\"": ["”", "“", "»", "«"]],
            spellCheck: "fi_FI"),
        KeyboardLanguage(
            id: "pl", name: "Polish", nativeName: "Polski", shortLabel: "PL",
            rows: qwerty,
            alternates: [
                "a": ["ą", "à", "á", "â", "ä", "æ", "ã", "å", "ā"],
                "c": ["ć", "ç", "č"],
                "e": ["ę", "è", "é", "ê", "ë", "ė", "ē"],
                "l": ["ł"],
                "n": ["ń", "ñ"],
                "o": ["ó", "ò", "ô", "ö", "õ", "ø", "œ", "ō"],
                "s": ["ś", "ß", "š"],
                "z": ["ż", "ź", "ž"],
            ],
            punctuationAlternates: ["\"": ["„", "”", "“", "«", "»"]],
            spellCheck: "pl_PL"),
        KeyboardLanguage(
            id: "cs", name: "Czech", nativeName: "Čeština", shortLabel: "CS",
            rows: ["q w e r t z u i o p ú", "a s d f g h j k l ů", "y x c v b n m"],
            alternates: [
                "a": ["á", "ä"],
                "c": ["č", "ć", "ç"],
                "d": ["ď"],
                "e": ["é", "ě", "ë"],
                "i": ["í"],
                "n": ["ň"],
                "o": ["ó", "ö"],
                "r": ["ř"],
                "s": ["š"],
                "t": ["ť"],
                "u": ["ú", "ů", "ü"],
                "y": ["ý"],
                "z": ["ž"],
            ],
            punctuationAlternates: ["\"": ["„", "“", "”", "»", "«"]],
            spellCheck: "cs_CZ"),
        KeyboardLanguage(
            id: "sk", name: "Slovak", nativeName: "Slovenčina", shortLabel: "SK",
            rows: qwertz,
            alternates: [
                "a": ["á", "ä"],
                "c": ["č"],
                "d": ["ď"],
                "e": ["é"],
                "i": ["í"],
                "l": ["ľ", "ĺ"],
                "n": ["ň"],
                "o": ["ó", "ô"],
                "r": ["ŕ"],
                "s": ["š"],
                "t": ["ť"],
                "u": ["ú"],
                "y": ["ý"],
                "z": ["ž"],
            ],
            punctuationAlternates: ["\"": ["„", "“", "”"]],
            spellCheck: "sk_SK"),
        KeyboardLanguage(
            id: "hu", name: "Hungarian", nativeName: "Magyar", shortLabel: "HU",
            rows: qwertz,
            alternates: [
                "a": ["á"],
                "e": ["é"],
                "i": ["í"],
                "o": ["ó", "ö", "ő"],
                "u": ["ú", "ü", "ű"],
            ],
            punctuationAlternates: ["\"": ["„", "”", "»", "«"]],
            spellCheck: "hu_HU"),
        KeyboardLanguage(
            id: "ro", name: "Romanian", nativeName: "Română", shortLabel: "RO",
            rows: qwerty,
            alternates: [
                "a": ["ă", "â", "á", "à", "ä"],
                "i": ["î", "í"],
                "s": ["ș", "ş", "š"],
                "t": ["ț", "ţ"],
            ],
            punctuationAlternates: ["\"": ["„", "”", "«", "»"]],
            spellCheck: "ro_RO"),
        KeyboardLanguage(
            id: "hr", name: "Croatian", nativeName: "Hrvatski", shortLabel: "HR",
            rows: qwertz,
            alternates: [
                "c": ["č", "ć"],
                "d": ["đ"],
                "s": ["š"],
                "z": ["ž"],
            ],
            punctuationAlternates: ["\"": ["„", "“", "”", "»", "«"]],
            spellCheck: "hr_HR"),
        KeyboardLanguage(
            id: "ca", name: "Catalan", nativeName: "Català", shortLabel: "CA",
            rows: qwerty,
            alternates: [
                "a": ["à", "á"],
                "c": ["ç"],
                "e": ["è", "é"],
                "i": ["í", "ï"],
                "l": ["l·l"],
                "o": ["ò", "ó"],
                "u": ["ú", "ü"],
            ],
            punctuationAlternates: ["\"": ["«", "»", "“", "”"]],
            spellCheck: "ca_ES"),
        KeyboardLanguage(
            id: "et", name: "Estonian", nativeName: "Eesti", shortLabel: "ET",
            rows: ["q w e r t y u i o p ü õ", "a s d f g h j k l ö ä", "z x c v b n m"],
            alternates: ["s": ["š"], "z": ["ž"]],
            punctuationAlternates: ["\"": ["„", "“", "”"]],
            spellCheck: "et_EE"),
        KeyboardLanguage(
            id: "lv", name: "Latvian", nativeName: "Latviešu", shortLabel: "LV",
            rows: qwerty,
            alternates: [
                "a": ["ā"], "c": ["č"], "e": ["ē"], "g": ["ģ"], "i": ["ī"], "k": ["ķ"],
                "l": ["ļ"], "n": ["ņ"], "s": ["š"], "u": ["ū"], "z": ["ž"],
            ],
            punctuationAlternates: ["\"": ["“", "”", "„", "«", "»"]],
            spellCheck: "lv_LV"),
        KeyboardLanguage(
            id: "lt", name: "Lithuanian", nativeName: "Lietuvių", shortLabel: "LT",
            rows: qwerty,
            alternates: [
                "a": ["ą"], "c": ["č"], "e": ["ę", "ė"], "i": ["į"], "s": ["š"], "u": ["ų", "ū"], "z": ["ž"],
            ],
            punctuationAlternates: ["\"": ["„", "“", "”"]],
            spellCheck: "lt_LT"),
        KeyboardLanguage(
            id: "tr", name: "Turkish", nativeName: "Türkçe", shortLabel: "TR",
            rows: ["q w e r t y u ı o p ğ ü", "a s d f g h j k l ş i", "z x c v b n m ö ç"],
            shiftOverrides: ["i": "İ", "ı": "I"],
            alternates: [
                "a": ["â"],
                "c": ["ç"],
                "g": ["ğ"],
                "i": ["î"],
                "o": ["ö", "ô"],
                "s": ["ş"],
                "u": ["ü", "û"],
            ],
            punctuationAlternates: ["\"": ["“", "”", "«", "»"]],
            spellCheck: "tr_TR"),
        KeyboardLanguage(
            id: "id", name: "Indonesian", nativeName: "Bahasa Indonesia", shortLabel: "ID",
            rows: qwerty, spellCheck: "id_ID"),
        KeyboardLanguage(
            id: "ms", name: "Malay", nativeName: "Bahasa Melayu", shortLabel: "MS",
            rows: qwerty, spellCheck: "ms_MY"),
        KeyboardLanguage(
            id: "fil", name: "Filipino", nativeName: "Filipino", shortLabel: "FIL",
            rows: qwerty, alternates: ["n": ["ñ"]], spellCheck: nil),
        KeyboardLanguage(
            id: "sw", name: "Swahili", nativeName: "Kiswahili", shortLabel: "SW",
            rows: qwerty, spellCheck: nil),
        KeyboardLanguage(
            id: "ru", name: "Russian", nativeName: "Русский", shortLabel: "RU",
            rows: ["й ц у к е н г ш щ з х", "ф ы в а п р о л д ж э", "я ч с м и т ь б ю"],
            alternates: ["е": ["ё"], "ь": ["ъ"]],
            punctuationAlternates: ["\"": ["«", "»", "„", "“"]],
            spellCheck: "ru_RU"),
        KeyboardLanguage(
            id: "uk", name: "Ukrainian", nativeName: "Українська", shortLabel: "UK",
            rows: ["й ц у к е н г ш щ з х ї", "ф і в а п р о л д ж є", "я ч с м и т ь б ю"],
            alternates: ["г": ["ґ"], "і": ["ї"], "ь": ["’", "'", "ъ"], "и": ["ы"], "є": ["э"], "е": ["ё"]],
            punctuationAlternates: ["\"": ["«", "»", "„", "“"]],
            spellCheck: "uk_UA"),
        KeyboardLanguage(
            id: "el", name: "Greek", nativeName: "Ελληνικά", shortLabel: "EL",
            rows: ["; ς ε ρ τ υ θ ι ο π", "α σ δ φ γ η ξ κ λ", "ζ χ ψ ω β ν μ"],
            alternates: [
                "α": ["ά"], "ε": ["έ"], "η": ["ή"], "ι": ["ί", "ϊ", "ΐ"], "ο": ["ό"],
                "υ": ["ύ", "ϋ", "ΰ"], "ω": ["ώ"], "σ": ["ς"],
            ],
            punctuationAlternates: ["\"": ["«", "»", "“", "”"]],
            spellCheck: "el_GR"),
        KeyboardLanguage(
            id: "he", name: "Hebrew", nativeName: "עברית", shortLabel: "HE",
            rows: ["ק ר א ט ו ן ם פ", "ש ד ג כ ע י ח ל ך ף", "ז ס ב ה נ מ צ ת ץ"],
            punctuationAlternates: ["\"": ["״", "“", "”", "„"], "'": ["׳", "‘", "’"]],
            rightToLeft: true, shiftMode: .none, spellCheck: "he_IL"),
        KeyboardLanguage(
            id: "ar", name: "Arabic", nativeName: "العربية", shortLabel: "AR",
            rows: ["ض ص ث ق ف غ ع ه خ ح ج", "ش س ي ب ل ا ت ن م ك ط", "ذ ء ؤ ر ى ة و ز ظ د"],
            alternates: [
                "ا": ["أ", "إ", "آ", "ٱ"], "ي": ["ئ", "ى"], "و": ["ؤ"], "ه": ["ة"], "ء": ["ئ", "ؤ", "أ", "إ"],
                "ى": ["ئ"], "ك": ["گ"], "ف": ["ڤ"], "ب": ["پ"], "ج": ["چ"],
            ],
            punctuationAlternates: ["،": [",", "؛", ";"], "؟": ["?"]],
            rightToLeft: true, shiftMode: .none, spellCheck: "ar", comma: "،"),
        KeyboardLanguage(
            id: "hi", name: "Hindi (InScript)", nativeName: "हिन्दी", shortLabel: "हि",
            rows: ["ौ ै ा ी ू ब ह ग द ज ड", "ो े ् ि ु प र क त च ट", "ं म न व ल स य ृ"],
            shiftedRows: ["औ ऐ आ ई ऊ भ ङ घ ध झ ढ", "ओ ए अ इ उ फ ़ ख थ छ ठ", "ँ ण ञ श ष ः ऋ ॉ"],
            alternates: ["क": ["क्ष"], "त": ["त्र"], "ज": ["ज्ञ"], "श": ["श्र"], "र": ["ऱ", "र्"]],
            punctuationAlternates: ["।": [".", "॥", "?", "!"]],
            shiftMode: .page, spellCheck: "hi_IN", period: "।"),
        KeyboardLanguage(
            id: "ko", name: "Korean", nativeName: "한국어", shortLabel: "한",
            rows: ["ㅂ ㅈ ㄷ ㄱ ㅅ ㅛ ㅕ ㅑ ㅐ ㅔ", "ㅁ ㄴ ㅇ ㄹ ㅎ ㅗ ㅓ ㅏ ㅣ", "ㅋ ㅌ ㅊ ㅍ ㅠ ㅜ ㅡ"],
            shiftedRows: ["ㅃ ㅉ ㄸ ㄲ ㅆ ㅛ ㅕ ㅑ ㅒ ㅖ", "ㅁ ㄴ ㅇ ㄹ ㅎ ㅗ ㅓ ㅏ ㅣ", "ㅋ ㅌ ㅊ ㅍ ㅠ ㅜ ㅡ"],
            input: .hangul, shiftMode: .page, spellCheck: nil),
        KeyboardLanguage(
            id: "ja", name: "Japanese (Romaji)", nativeName: "日本語", shortLabel: "あ",
            rows: ["q w e r t y u i o p", "a s d f g h j k l", "z x c v b n m ー"],
            punctuationAlternates: ["、": [",", "，"], "。": [".", "．", "？", "！", "…"]],
            input: .kana, shiftMode: .none, spellCheck: nil, comma: "、", period: "。"),
        KeyboardLanguage(
            id: "zh-Hans-pinyin", name: "Chinese, Simplified (Pinyin)", nativeName: "简体中文", shortLabel: "简",
            rows: ["q w e r t y u i o p", "a s d f g h j k l", "z x c v b n m '"],
            alternates: pinyinTones,
            punctuationAlternates: ["，": [",", "、", "；", "："], "。": [".", "？", "！", "…"]],
            input: .pinyinSimplified, shiftMode: .none, spellCheck: nil, comma: "，", period: "。"),
        KeyboardLanguage(
            id: "zh-Hant-pinyin", name: "Chinese, Traditional (Pinyin)", nativeName: "繁體中文", shortLabel: "繁",
            rows: ["q w e r t y u i o p", "a s d f g h j k l", "z x c v b n m '"],
            alternates: pinyinTones,
            punctuationAlternates: ["，": [",", "、", "；", "："], "。": [".", "？", "！", "…"]],
            input: .pinyinTraditional, shiftMode: .none, spellCheck: nil, comma: "，", period: "。"),
    ]

    private static let byID: [String: KeyboardLanguage] = {
        var map: [String: KeyboardLanguage] = [:]
        for language in all where map[language.id] == nil { map[language.id] = language }
        return map
    }()

    static func language(id: String) -> KeyboardLanguage? { byID[id] }

    /// The languages turned on in the app, in the order chosen there. English alone until you pick others.
    static var enabled: [KeyboardLanguage] {
        let picked = Prefs.enabledLanguages.compactMap { language(id: $0) }
        return picked.isEmpty ? [english] : picked
    }
}
