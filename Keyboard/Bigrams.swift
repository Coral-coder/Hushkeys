import Foundation

/// Which words tend to follow which: about 115,000 word pairs bundled with the keyboard
/// (Keyboard/Resources/bigrams_en.dat, built by Design/wordlist/make_bigrams.py).
/// Word numbers are positions in the Lexicon's word list.
final class Bigrams: @unchecked Sendable {
    private let data: Data
    private let count: Int
    private let firstOffset = 8
    private var secondOffset: Int { firstOffset + count * 4 }
    private var scoreOffset: Int { firstOffset + count * 8 }

    static func load() -> Bigrams? {
        guard let url = Bundle.main.url(forResource: "bigrams_en", withExtension: "dat"),
              let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        return Bigrams(data: data)
    }

    init?(data: Data) {
        guard data.count >= 8, data.prefix(4) == Data("HKB1".utf8) else { return nil }
        let count = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }.littleEndian)
        guard data.count >= 8 + count * 10 else { return nil }
        self.data = data
        self.count = count
    }

    private func int32(at offset: Int) -> Int {
        Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int32.self) }.littleEndian)
    }

    private func first(_ i: Int) -> Int { int32(at: firstOffset + i * 4) }
    private func second(_ i: Int) -> Int { int32(at: secondOffset + i * 4) }
    private func score(_ i: Int) -> Float {
        Float(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: scoreOffset + i * 2, as: Int16.self) }.littleEndian) / 1000
    }

    /// Where `word`'s followers start and end in the table.
    private func span(of word: Int) -> Range<Int> {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if first(mid) < word { low = mid + 1 } else { high = mid }
        }
        var end = low
        while end < count, first(end) == word { end += 1 }
        return low..<end
    }

    /// True when the table lists followers for `word`.
    func knows(_ word: Int) -> Bool { !span(of: word).isEmpty }

    /// Words that often come after `word`, with log10 of how likely each is, most likely first.
    func followers(of word: Int) -> [(word: Int, logProbability: Float)] {
        span(of: word).map { (second($0), score($0)) }
    }

    /// log10 P(next | word), or nil when the pair isn't listed.
    func logProbability(of next: Int, after word: Int) -> Float? {
        for i in span(of: word) where second(i) == next { return score(i) }
        return nil
    }
}
