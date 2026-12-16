import UIKit

enum KeyLayer: Equatable { case letters, symbols, moreSymbols, numberPad }

enum ShiftState { case off, on, locked }

enum KeyKind: Equatable {
    case letter(String)   // lowercase letter: follows shift, swipeable
    case text(String)     // typed as is: digits, symbols, punctuation
    case shift, delete, space, ret, globe
    case layer(KeyLayer)
    /// Next typing language (tap), or a list of the ones you turned on (hold). Only shown with 2 or more.
    case language
    /// The T9 keypad: a number key (2 is abc, 1 is punctuation), and the key that steps to the next word.
    case t9(Int)
    case t9Next

    var isCharacter: Bool {
        switch self {
        case .letter, .text: return true
        default: return false
        }
    }

    /// Keys drawn in the darker "function key" colour.
    var isSpecial: Bool {
        switch self {
        case .shift, .delete, .ret, .globe, .layer, .language, .t9Next: return true
        default: return false
        }
    }
}

struct KeySpec: Equatable {
    var kind: KeyKind
    /// Width in letter-key units; a row adds up to 10.
    var width: CGFloat = 1
}

struct RowSpec: Equatable {
    var keys: [KeySpec]
    /// Empty space before the first key, in letter-key units (the a-row's half-key indent).
    var indent: CGFloat = 0
    var isNumberRow = false
}

enum Layouts {
    static func rows(layer: KeyLayer, keyboardType: UIKeyboardType, showsGlobe: Bool, numberRow: Bool = true,
                     language: KeyboardLanguage = KeyboardLanguages.english, languageKey: Bool = false) -> [RowSpec] {
        if layer == .numberPad { return numberPad(keyboardType: keyboardType, showsGlobe: showsGlobe) }

        // The number row shows above the letters unless slim. The symbol pages always have the digits, but in
        // slim they take the place of a symbol row (like Apple's own), so every page is the same height and the
        // bottom row is never pushed off.
        let digits = RowSpec(keys: "1234567890".map { KeySpec(kind: .text(String($0))) }, isNumberRow: numberRow)
        var rows = numberRow ? [digits] : []
        switch layer {
        case .letters:
            rows.append(contentsOf: letterRows(language))
        case .symbols:
            if !numberRow { rows.append(digits) }
            rows.append(RowSpec(keys: texts(["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""])))
            if numberRow { rows.append(RowSpec(keys: texts(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="]))) }
            rows.append(RowSpec(keys: [KeySpec(kind: .layer(.moreSymbols), width: 1.5)]
                                + texts([".", ",", "?", "!", "'"], width: 1.4)
                                + [KeySpec(kind: .delete, width: 1.5)]))
        case .moreSymbols:
            // Slim: the brackets row moves here; the row of § ° … ¿ ¡ « » “ ” goes to long-press on & 0 . ? ! and ".
            if !numberRow { rows.append(RowSpec(keys: texts(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="]))) }
            rows.append(RowSpec(keys: texts(["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"])))
            if numberRow { rows.append(RowSpec(keys: texts(["`", "§", "°", "…", "¿", "¡", "«", "»", "“", "”"]))) }
            rows.append(RowSpec(keys: [KeySpec(kind: .layer(.symbols), width: 1.5)]
                                + texts([".", ",", "?", "!", "'"], width: 1.4)
                                + [KeySpec(kind: .delete, width: 1.5)]))
        case .numberPad:
            break
        }
        rows.append(bottomRow(layer: layer, keyboardType: keyboardType, showsGlobe: showsGlobe,
                              language: language, languageKey: languageKey))
        return rows
    }

    /// The T9 keypad in place of the letters: three rows of number keys with delete, next word and shift
    /// beside them, then the usual bottom row. Same height as the letters, so nothing grows.
    static func t9Rows(keyboardType: UIKeyboardType, showsGlobe: Bool, language: KeyboardLanguage,
                       languageKey: Bool) -> [RowSpec] {
        func pad(_ digits: [Int], _ last: KeyKind) -> RowSpec {
            RowSpec(keys: digits.map { KeySpec(kind: .t9($0), width: 2.6) } + [KeySpec(kind: last, width: 2.2)])
        }
        return [pad([1, 2, 3], .delete), pad([4, 5, 6], .t9Next), pad([7, 8, 9], .shift),
                bottomRow(layer: .letters, keyboardType: keyboardType, showsGlobe: showsGlobe,
                          language: language, languageKey: languageKey)]
    }

    /// The three letter rows of a language. Rows of more than 10 keys get narrower keys (like Apple's German
    /// and Russian keyboards), never taller rows, so every language is the same height. Shift and delete sit
    /// either side of the last row; a script with no shift gets a wider delete key instead.
    private static func letterRows(_ language: KeyboardLanguage) -> [RowSpec] {
        var keys = language.keyRows
        if keys.count < 3 || keys.contains(where: { $0.isEmpty }) { keys = KeyboardLanguages.english.keyRows }
        var result: [RowSpec] = []
        var topWidth: CGFloat = 1
        for r in 0..<2 {
            let row = keys[r]
            let count = CGFloat(row.count)
            let width: CGFloat = count > 10 ? 10 / count : 1
            if r == 0 { topWidth = width }
            let indent = max(0, (10 - width * count) / 2)
            result.append(RowSpec(keys: row.map { KeySpec(kind: kind(for: $0), width: width) }, indent: indent))
        }
        let last = keys[2]
        let count = CGFloat(last.count)
        if language.shiftMode == .none {
            let width = min(topWidth, (10 - 1.5) / max(count, 1))
            let delete = min(2.5, 10 - count * width)
            let indent = max(0, 10 - count * width - delete)
            result.append(RowSpec(keys: last.map { KeySpec(kind: kind(for: $0), width: width) }
                                  + [KeySpec(kind: .delete, width: delete)], indent: indent))
        } else {
            var width: CGFloat = 1
            var side: CGFloat = 1.5
            if count + 3 > 10 {
                width = min(topWidth, 10 / (count + 2))
                side = (10 - count * width) / 2
                if side < width {
                    width = 10 / (count + 2)
                    side = width
                }
            }
            let indent = max(0, (10 - count * width - 2 * side) / 2)
            result.append(RowSpec(keys: [KeySpec(kind: .shift, width: side)]
                                  + last.map { KeySpec(kind: kind(for: $0), width: width) }
                                  + [KeySpec(kind: .delete, width: side)], indent: indent))
        }
        return result
    }

    /// Letters and combining signs (Devanagari vowel signs, virama) are letter keys; anything else types as is.
    private static func kind(for key: String) -> KeyKind {
        let isLetter = key.unicodeScalars.contains { scalar in
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .nonspacingMark, .spacingMark, .enclosingMark:
                return true
            default:
                return false
            }
        }
        return isLetter ? .letter(key) : .text(key)
    }

    private static func bottomRow(layer: KeyLayer, keyboardType: UIKeyboardType, showsGlobe: Bool,
                                  language: KeyboardLanguage, languageKey: Bool) -> RowSpec {
        // A wide space bar: the keys beside it give up width, so a thumb that lands a little off still hits it.
        var keys = [KeySpec(kind: .layer(layer == .letters ? .symbols : .letters), width: 1.3)]
        if showsGlobe { keys.append(KeySpec(kind: .globe, width: 1.2)) }
        // The language key's width comes out of the space bar.
        if languageKey { keys.append(KeySpec(kind: .language, width: 1.0)) }
        let comma = layer == .letters ? language.comma : ","
        let period = layer == .letters ? language.period : "."
        switch keyboardType {
        case .emailAddress: keys.append(KeySpec(kind: .text("@"), width: 0.85))
        case .URL, .webSearch: keys.append(KeySpec(kind: .text("/"), width: 0.85))
        case .twitter: keys.append(KeySpec(kind: .text("@"), width: 0.85))
        default: keys.append(KeySpec(kind: .text(comma), width: 0.85))
        }
        let after = [KeySpec(kind: .text(period), width: 0.85), KeySpec(kind: .ret, width: 2.0)]
        let used = (keys + after).reduce(0) { $0 + $1.width }
        keys.append(KeySpec(kind: .space, width: max(2, 10 - used)))
        return RowSpec(keys: keys + after)
    }

    private static func numberPad(keyboardType: UIKeyboardType, showsGlobe: Bool) -> [RowSpec] {
        let third: CGFloat = 10.0 / 3
        var rows = ["123", "456", "789"].map { RowSpec(keys: texts($0.map(String.init), width: third)) }
        var last: [KeySpec] = []
        switch keyboardType {
        case .decimalPad: last.append(KeySpec(kind: .text(Locale.current.decimalSeparator ?? ".")))
        case .phonePad: last.append(KeySpec(kind: .text("+")))
        default: if showsGlobe { last.append(KeySpec(kind: .globe)) }
        }
        last.append(KeySpec(kind: .text("0")))
        last.append(KeySpec(kind: .delete))
        let width = 10 / CGFloat(last.count)
        rows.append(RowSpec(keys: last.map { KeySpec(kind: $0.kind, width: width) }))
        return rows
    }

    private static func texts(_ items: [String], width: CGFloat = 1) -> [KeySpec] {
        items.map { KeySpec(kind: .text($0), width: width) }
    }

    /// Long-press choices. The key's own character comes first, so letting go without moving types it.
    /// Letters come from the language (English keeps the same accents it always had); punctuation from the
    /// language where it differs (German „ “) and otherwise from the common table.
    static func alternates(for kind: KeyKind, shifted: Bool,
                           language: KeyboardLanguage = KeyboardLanguages.english) -> [String] {
        var base: String
        switch kind {
        case .letter(let letter): base = letter
        case .text(let text): base = text
        default: return []
        }
        // A shift page (Hindi, Korean): the shifted key's own choices, as they are.
        if shifted, language.shiftMode == .page, case .letter = kind {
            base = language.shifted(base)
            guard let more = language.alternates[base] else { return [] }
            return [base] + more
        }
        guard let more = language.alternates[base] ?? language.punctuationAlternates[base] ?? alternateTable[base]
        else { return [] }
        let all = [base] + more
        guard shifted, language.shiftMode == .letterCase else { return all }
        return all.map { language.shifted($0) }
    }

    /// Punctuation every language shares.
    private static let alternateTable: [String: [String]] = [
        ".": [",", "?", "!", "'", "\"", ":", ";", "…"],
        ",": [";", ":", "'", "\""],
        "-": ["–", "—", "•"],
        "$": ["€", "£", "¥", "₩", "¢"],
        "'": ["‘", "’", "`"],
        "\"": ["“", "”", "„", "«", "»"],
        "?": ["¿"],
        "!": ["¡"],
        "&": ["§"],
        "%": ["‰"],
        "0": ["°"],
        "/": ["\\"],
        "@": ["#"],
    ]
}
