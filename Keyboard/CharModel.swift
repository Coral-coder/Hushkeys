import Foundation

/// The pretrained letter model (Keyboard/Resources/charlm_en.dat, built ahead of time by
/// Design/charlm/make_charlm.py from SymSpell's English word counts): how surprising each next letter is, given
/// up to four letters before it in the word. Read straight from the mapped file, one small row per letter, so it
/// keeps up with fast typing and adds about 1.5 MB that iOS can page out.
///
/// A word whose letters are, on average, more surprising than the median real word's ("mund", "keybkurd",
/// "dont") reads as a likely typo. Tested on words it never saw while training: 99% of one-key slips of everyday
/// words read that way, as do 25% of everyday words typed right and 71% of real words it never saw (names, slang),
/// so it only ever decides which words are worth a second look, never a fix by itself.
final class CharModel: @unchecked Sendable {
    private let data: Data
    private let count: Int
    /// The median real word's surprise, in bits per letter (worked out when the model was built).
    let median: Float
    private let keysOffset = 12
    private var rowsOffset: Int { keysOffset + count * 4 }

    static func load() -> CharModel? {
        guard let url = Bundle.main.url(forResource: "charlm_en", withExtension: "dat"),
              let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        return CharModel(data: data)
    }

    init?(data: Data) {
        guard data.count >= 12, data.prefix(4) == Data("HKC1".utf8) else { return nil }
        let count = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }.littleEndian)
        let medianBits = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) }.littleEndian
        guard count > 0, data.count >= 12 + count * 4 + count * 28 else { return nil }
        self.data = data
        self.count = count
        self.median = Float(bitPattern: medianBits)
    }

    private func key(at i: Int) -> UInt32 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: keysOffset + i * 4, as: UInt32.self) }.littleEndian
    }

    /// The row of a context key, or nil when the model doesn't hold that context.
    private func row(of key: UInt32) -> Int? {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if self.key(at: mid) < key { low = mid + 1 } else { high = mid }
        }
        return low < count && self.key(at: low) == key ? low : nil
    }

    /// A context's key: its length times 30^4, plus its symbols in base 30, oldest first.
    private static func key(_ context: ArraySlice<UInt32>) -> UInt32 {
        var value: UInt32 = 0
        for symbol in context { value = value * 30 + symbol }
        return UInt32(context.count) * 810_000 + value
    }

    /// How surprising each letter of `word` is, then the word ending there, in bits; nil for anything but
    /// letters a to z and apostrophes.
    func surprises(of word: String) -> [Float]? {
        // Context symbols: start of word 1, a to z 2 to 27, apostrophe 28. Columns: a to z 0 to 25,
        // apostrophe 26, end of word 27.
        var columns: [Int] = []
        for scalar in word.lowercased().unicodeScalars {
            switch scalar.value {
            case 97...122: columns.append(Int(scalar.value) - 97)
            case 39, 0x2019: columns.append(26)
            default: return nil
            }
        }
        guard !columns.isEmpty else { return nil }
        var history: [UInt32] = [1]
        var out: [Float] = []
        out.reserveCapacity(columns.count + 1)
        for column in columns + [27] {
            var context = history.suffix(4)
            while true {
                if let row = row(of: Self.key(context)) {
                    let byte = data[data.startIndex + rowsOffset + row * 28 + column]
                    out.append(Float(byte) / 8)
                    break
                }
                guard !context.isEmpty else { return nil }
                context = context.dropFirst()
            }
            history.append(column == 26 ? 28 : UInt32(column + 2))
        }
        return out
    }

    /// How likely each letter a to z is to come next after `prefix` (the word typed so far, empty at the start of
    /// a word), adding up to 1 over the letters. Nil for anything but letters and apostrophes.
    func nextLetterOdds(after prefix: String) -> [Float]? {
        var history: [UInt32] = [1]
        for scalar in prefix.lowercased().unicodeScalars {
            switch scalar.value {
            case 97...122: history.append(scalar.value - 95)
            case 39, 0x2019: history.append(28)
            default: return nil
            }
        }
        var context = history.suffix(4)
        while true {
            if let row = row(of: Self.key(context)) {
                let base = data.startIndex + rowsOffset + row * 28
                var odds = (0..<26).map { exp2(-Float(data[base + $0]) / 8) }
                let total = odds.reduce(0, +)
                guard total > 0 else { return nil }
                for i in odds.indices { odds[i] /= total }
                return odds
            }
            guard !context.isEmpty else { return nil }
            context = context.dropFirst()
        }
    }

    /// The word's average surprise per letter, in bits.
    func perplexity(of word: String) -> Float? {
        guard let all = surprises(of: word) else { return nil }
        return all.reduce(0, +) / Float(all.count)
    }

    /// True when the word's letters are more surprising than the median real word's, moved by `cutoff` bits
    /// per letter (Typing settings: below zero flags more words, above flags fewer).
    func looksLikeTypo(_ word: String, cutoff: Float = 0) -> Bool {
        guard let value = perplexity(of: word) else { return false }
        return value > median + cutoff
    }
}
