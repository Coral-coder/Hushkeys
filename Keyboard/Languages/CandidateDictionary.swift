import Foundation

/// A sorted word list bundled with the keyboard (Chinese pinyin and Japanese kana; built by
/// Design/languages/build_dicts.py, sources and licences in LANGUAGES.md). The file is memory mapped and
/// searched in place, so it costs almost nothing until a lookup touches a few of its pages.
///
/// Format, little-endian: "HKD1", UInt32 N, N+1 UInt32 record offsets, then the records. Record i is
/// `key \t word \u{1F} score \t word \u{1F} score ...`, words best first; keys are sorted by their UTF-8 bytes.
final class CandidateDictionary {
    struct Entry {
        let word: String
        let score: Int
    }

    private let data: Data
    let count: Int
    private let base: Int

    /// Nil when the file is missing or isn't a dictionary: typing then falls back to the letters as typed.
    static func load(_ name: String) -> CandidateDictionary? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "dat"),
              let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        return CandidateDictionary(data: data)
    }

    init?(data: Data) {
        guard data.count >= 12, data.prefix(4) == Data("HKD1".utf8) else { return nil }
        let n = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }.littleEndian)
        let base = 8 + (n + 1) * 4
        guard n > 0, data.count >= base else { return nil }
        let end = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8 + n * 4, as: UInt32.self) }.littleEndian)
        guard base + end <= data.count else { return nil }
        self.data = data
        self.count = n
        self.base = base
    }

    private func offset(_ i: Int) -> Int {
        Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8 + i * 4, as: UInt32.self) }.littleEndian)
    }

    /// Where record i's bytes are, or nil if the offsets are damaged.
    private func span(_ i: Int) -> Range<Int>? {
        guard i >= 0, i < count else { return nil }
        let start = base + offset(i)
        let end = base + offset(i + 1)
        guard start <= end, end <= data.count else { return nil }
        return start..<end
    }

    /// Record i's key against `query`: negative, zero or positive. With `prefix`, a key that starts with the
    /// query counts as equal.
    private func compare(_ i: Int, _ query: [UInt8], prefix: Bool) -> Int {
        guard let span = span(i) else { return 1 }
        return data.withUnsafeBytes { raw -> Int in
            var j = 0
            while true {
                let p = span.lowerBound + j
                let atKeyEnd = p >= span.upperBound || raw[p] == 9
                if j == query.count { return atKeyEnd || prefix ? 0 : 1 }
                if atKeyEnd { return -1 }
                let a = raw[p]
                let b = query[j]
                if a != b { return a < b ? -1 : 1 }
                j += 1
            }
        }
    }

    /// The first record whose key is not below `query`.
    private func lowerBound(_ query: [UInt8]) -> Int {
        var low = 0
        var high = count
        while low < high {
            let mid = (low + high) / 2
            if compare(mid, query, prefix: false) < 0 { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// How many times `byte` appears in record i's key (for pinyin, the syllable breaks).
    private func keyCount(of byte: UInt8, in i: Int) -> Int {
        guard let span = span(i) else { return 0 }
        return data.withUnsafeBytes { raw -> Int in
            var n = 0
            var p = span.lowerBound
            while p < span.upperBound, raw[p] != 9 {
                if raw[p] == byte { n += 1 }
                p += 1
            }
            return n
        }
    }

    private func record(_ i: Int) -> (key: String, entries: [Entry]) {
        guard let span = span(i) else { return ("", []) }
        let text = String(decoding: data[span], as: UTF8.self)
        var parts = text.split(separator: "\t", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return ("", []) }
        let key = String(parts.removeFirst())
        let entries = parts.compactMap { part -> Entry? in
            guard let mark = part.firstIndex(of: "\u{1F}") else { return nil }
            let word = String(part[..<mark])
            let score = Int(part[part.index(after: mark)...]) ?? 0
            return word.isEmpty ? nil : Entry(word: word, score: score)
        }
        return (key, entries)
    }

    /// Words filed under exactly `key`, best first.
    func words(for key: String) -> [Entry] {
        let query = Array(key.utf8)
        guard !query.isEmpty else { return [] }
        let i = lowerBound(query)
        guard i < count, compare(i, query, prefix: false) == 0 else { return [] }
        return record(i).entries
    }

    /// Words under every key that starts with `prefix`, best first. `separators`: only keys with exactly this
    /// many `separator` bytes (pinyin: syllables minus one). Looks at no more than `scanLimit` keys.
    func words(startingWith prefix: String, separators: Int? = nil, separator: UInt8 = 39,
               scanLimit: Int = 4000, limit: Int = 60) -> [Entry] {
        let query = Array(prefix.utf8)
        guard !query.isEmpty else { return [] }
        var i = lowerBound(query)
        var scanned = 0
        var found: [Entry] = []
        while i < count, scanned < scanLimit, compare(i, query, prefix: true) == 0 {
            if separators == nil || keyCount(of: separator, in: i) == separators {
                found.append(contentsOf: record(i).entries.prefix(limit))
            }
            i += 1
            scanned += 1
        }
        found.sort { $0.score > $1.score }
        return Array(found.prefix(limit))
    }
}
