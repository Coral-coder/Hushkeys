import UIKit

enum KeyLayer: Equatable { case letters, symbols, moreSymbols, numberPad }

enum ShiftState { case off, on, locked }

enum KeyKind: Equatable {
    case letter(String)   // lowercase letter: follows shift, swipeable
    case text(String)     // typed as is: digits, symbols, punctuation
    case shift, delete, space, ret, globe
    case layer(KeyLayer)

    var isCharacter: Bool {
        switch self {
        case .letter, .text: return true
        default: return false
        }
    }

    /// Keys drawn in the darker "function key" colour.
    var isSpecial: Bool {
        switch self {
        case .shift, .delete, .ret, .globe, .layer: return true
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
    static func rows(layer: KeyLayer, keyboardType: UIKeyboardType, showsGlobe: Bool, numberRow: Bool = true) -> [RowSpec] {
        if layer == .numberPad { return numberPad(keyboardType: keyboardType, showsGlobe: showsGlobe) }

        // Slim drops the number row from the letters; the symbol pages keep it, since that's where the digits are.
        var rows = numberRow || layer != .letters
            ? [RowSpec(keys: "1234567890".map { KeySpec(kind: .text(String($0))) }, isNumberRow: true)] : []
        switch layer {
        case .letters:
            rows.append(RowSpec(keys: letters("qwertyuiop")))
            rows.append(RowSpec(keys: letters("asdfghjkl"), indent: 0.5))
            rows.append(RowSpec(keys: [KeySpec(kind: .shift, width: 1.5)] + letters("zxcvbnm")
                                + [KeySpec(kind: .delete, width: 1.5)]))
        case .symbols:
            rows.append(RowSpec(keys: texts(["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""])))
            rows.append(RowSpec(keys: texts(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="])))
            rows.append(RowSpec(keys: [KeySpec(kind: .layer(.moreSymbols), width: 1.5)]
                                + texts([".", ",", "?", "!", "'"], width: 1.4)
                                + [KeySpec(kind: .delete, width: 1.5)]))
        case .moreSymbols:
            rows.append(RowSpec(keys: texts(["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"])))
            rows.append(RowSpec(keys: texts(["`", "§", "°", "…", "¿", "¡", "«", "»", "“", "”"])))
            rows.append(RowSpec(keys: [KeySpec(kind: .layer(.symbols), width: 1.5)]
                                + texts([".", ",", "?", "!", "'"], width: 1.4)
                                + [KeySpec(kind: .delete, width: 1.5)]))
        case .numberPad:
            break
        }
        rows.append(bottomRow(layer: layer, keyboardType: keyboardType, showsGlobe: showsGlobe))
        return rows
    }

    private static func bottomRow(layer: KeyLayer, keyboardType: UIKeyboardType, showsGlobe: Bool) -> RowSpec {
        // A wide space bar: the keys beside it give up width, so a thumb that lands a little off still hits it.
        var keys = [KeySpec(kind: .layer(layer == .letters ? .symbols : .letters), width: 1.3)]
        if showsGlobe { keys.append(KeySpec(kind: .globe, width: 1.2)) }
        switch keyboardType {
        case .emailAddress: keys.append(KeySpec(kind: .text("@"), width: 0.85))
        case .URL, .webSearch: keys.append(KeySpec(kind: .text("/"), width: 0.85))
        case .twitter: keys.append(KeySpec(kind: .text("@"), width: 0.85))
        default: keys.append(KeySpec(kind: .text(","), width: 0.85))
        }
        let after = [KeySpec(kind: .text("."), width: 0.85), KeySpec(kind: .ret, width: 2.0)]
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

    private static func letters(_ row: String) -> [KeySpec] { row.map { KeySpec(kind: .letter(String($0))) } }

    private static func texts(_ items: [String], width: CGFloat = 1) -> [KeySpec] {
        items.map { KeySpec(kind: .text($0), width: width) }
    }

    /// Long-press choices. The key's own character comes first, so letting go without moving types it.
    static func alternates(for kind: KeyKind, shifted: Bool) -> [String] {
        let base: String
        switch kind {
        case .letter(let letter): base = letter
        case .text(let text): base = text
        default: return []
        }
        guard let more = alternateTable[base] else { return [] }
        let all = [base] + more
        return shifted ? all.map { $0.uppercased() } : all
    }

    private static let alternateTable: [String: [String]] = [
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
