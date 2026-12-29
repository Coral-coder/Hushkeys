import Foundation

/// The English word list the keyboard ranks with: about 50,000 words with how common each is.
/// Built from wordfreq's usage data and checked against SCOWL's dictionary (see Design/wordlist).
///
/// Loaded by memory-mapping `words_en.dat` (format HKW1, built by `Design/wordlist/make_wordlist_bin.py`) so the
/// display strings, sorted index, contraction table, swipe buckets, length-grouped ASCII words, and linear
/// weights live in clean read-only mmap pages instead of ~15-20 MB of dirty heap. Falls back to compiling
/// `words_en.txt` in memory if the binary file isn't present.
final class Lexicon: @unchecked Sendable {
    struct WordList: RandomAccessCollection, Sendable {
        fileprivate let lexicon: Lexicon
        var startIndex: Int { 0 }
        var endIndex: Int { lexicon.count }
        subscript(index: Int) -> String { lexicon.word(at: index) }
    }

    struct ZipfList: RandomAccessCollection, Sendable {
        fileprivate let lexicon: Lexicon
        var startIndex: Int { 0 }
        var endIndex: Int { lexicon.count }
        subscript(index: Int) -> Float { lexicon.zipfValue(at: index) }
    }

    struct Int32Slice: RandomAccessCollection, Sendable {
        static let empty = Int32Slice(data: Data(), byteOffset: 0, count: 0)
        fileprivate let data: Data
        fileprivate let byteOffset: Int
        let count: Int
        var startIndex: Int { 0 }
        var endIndex: Int { count }
        subscript(index: Int) -> Int32 {
            data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: byteOffset + index * 4, as: Int32.self) }.littleEndian
        }
    }

    private let data: Data
    let count: Int
    private let stringsOffset: Int
    private let metaOffset: Int
    private let sortedOffset: Int
    private let bareKeysOffset: Int
    private let bareMetaOffset: Int
    private let bareCount: Int
    private let endsTableOffset: Int
    private let endsDataOffset: Int
    private let lenBlobOffset: Int
    private let lenTableOffset: Int
    private let firstOddsOffset: Int
    private let weightsOffset: Int

    /// Display forms ("I'm", "Florida", "NASA"), most common first. Backed directly by the mmap'd buffer.
    var words: WordList { WordList(lexicon: self) }
    /// How common each word is, on the Zipf scale (7 is "the"-common, 3 is rare).
    var zipf: ZipfList { ZipfList(lexicon: self) }
    /// Which words tend to follow which. Set once, by load().
    private(set) var bigrams: Bigrams?
    /// The pretrained letter model, for spotting typos. Set once, by load().
    private(set) var letters: CharModel?

    /// One word list per process. iOS can keep two keyboards alive at once, and each built its own copy.
    nonisolated(unsafe) private static var loaded: Lexicon?
    private static let loadLock = NSLock()

    static func load() -> Lexicon? {
        loadLock.lock()
        defer { loadLock.unlock() }
        if let loaded { return loaded }
        let lexicon: Lexicon?
        if let url = Bundle.main.url(forResource: "words_en", withExtension: "dat"),
           let mapped = try? Data(contentsOf: url, options: .alwaysMapped),
           let bin = Lexicon(data: mapped) {
            lexicon = bin
        } else if let url = Bundle.main.url(forResource: "words_en", withExtension: "txt"),
                  let text = try? String(contentsOf: url, encoding: .utf8) {
            lexicon = Lexicon(text: text)
        } else {
            return nil
        }
        guard let lexicon else { return nil }
        lexicon.bigrams = Bigrams.load()
        lexicon.letters = CharModel.load()
        loaded = lexicon
        return lexicon
    }

    init?(data: Data) {
        guard data.count >= 64, data.prefix(4) == Data("HKW1".utf8) else { return nil }
        func readU32(_ offset: Int) -> Int {
            Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }.littleEndian)
        }
        let count = readU32(4)
        let stringsOffset = readU32(8)
        let stringsLength = readU32(12)
        let metaOffset = readU32(16)
        let sortedOffset = readU32(20)
        let bareKeysOffset = readU32(24)
        let bareMetaOffset = readU32(28)
        let bareCount = readU32(32)
        let endsTableOffset = readU32(36)
        let endsDataOffset = readU32(40)
        let endsDataCount = readU32(44)
        let lenBlobOffset = readU32(48)
        let lenTableOffset = readU32(52)
        let firstOddsOffset = readU32(56)
        let weightsOffset = readU32(60)
        guard stringsOffset + stringsLength <= data.count,
              metaOffset + count * 8 <= data.count,
              sortedOffset + count * 4 <= data.count,
              bareMetaOffset + bareCount * 8 <= data.count,
              endsTableOffset + 676 * 8 <= data.count,
              endsDataOffset + endsDataCount * 4 <= data.count,
              lenTableOffset + 17 * 8 <= data.count,
              firstOddsOffset + 26 * 4 <= data.count,
              weightsOffset + count * 4 <= data.count else { return nil }
        self.data = data
        self.count = count
        self.stringsOffset = stringsOffset
        self.metaOffset = metaOffset
        self.sortedOffset = sortedOffset
        self.bareKeysOffset = bareKeysOffset
        self.bareMetaOffset = bareMetaOffset
        self.bareCount = bareCount
        self.endsTableOffset = endsTableOffset
        self.endsDataOffset = endsDataOffset
        self.lenBlobOffset = lenBlobOffset
        self.lenTableOffset = lenTableOffset
        self.firstOddsOffset = firstOddsOffset
        self.weightsOffset = weightsOffset
    }

    convenience init(text: String) {
        self.init(data: Self.compile(text: text))!
    }

    private func u32(at offset: Int) -> UInt32 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }.littleEndian
    }

    private func f32(at offset: Int) -> Float {
        Float(bitPattern: u32(at: offset))
    }

    func word(at index: Int) -> String {
        data.withUnsafeBytes { raw in
            let meta = metaOffset + index * 8
            let boff = Int(raw.loadUnaligned(fromByteOffset: meta, as: UInt32.self).littleEndian)
            let blen = Int(raw.loadUnaligned(fromByteOffset: meta + 4, as: UInt16.self).littleEndian)
            let slice = UnsafeRawBufferPointer(rebasing: raw[(stringsOffset + boff)..<(stringsOffset + boff + blen)])
            return String(decoding: slice, as: UTF8.self)
        }
    }

    func zipfValue(at index: Int) -> Float {
        data.withUnsafeBytes { raw in
            let z100 = raw.loadUnaligned(fromByteOffset: metaOffset + index * 8 + 6, as: UInt16.self).littleEndian
            return Float(z100) / 100
        }
    }

    private static func lowerASCII(_ s: String) -> [UInt8] {
        var out = Array(s.utf8)
        for i in out.indices where out[i] >= 65 && out[i] <= 90 { out[i] += 32 }
        return out
    }

    private func compareLower(wordIndex: Int, against query: [UInt8], raw: UnsafeRawBufferPointer,
                              bytes: UnsafePointer<UInt8>) -> Int {
        let meta = metaOffset + wordIndex * 8
        let boff = Int(raw.loadUnaligned(fromByteOffset: meta, as: UInt32.self).littleEndian)
        let blen = Int(raw.loadUnaligned(fromByteOffset: meta + 4, as: UInt16.self).littleEndian)
        let start = stringsOffset + boff
        let n = min(blen, query.count)
        for k in 0..<n {
            var b = bytes[start + k]
            if b >= 65 && b <= 90 { b += 32 }
            let q = query[k]
            if b != q { return b < q ? -1 : 1 }
        }
        if blen != query.count { return blen < query.count ? -1 : 1 }
        return 0
    }

    private func hasLowerPrefix(wordIndex: Int, prefix: [UInt8], raw: UnsafeRawBufferPointer,
                                bytes: UnsafePointer<UInt8>) -> (match: Bool, len: Int, start: Int) {
        let meta = metaOffset + wordIndex * 8
        let boff = Int(raw.loadUnaligned(fromByteOffset: meta, as: UInt32.self).littleEndian)
        let blen = Int(raw.loadUnaligned(fromByteOffset: meta + 4, as: UInt16.self).littleEndian)
        let start = stringsOffset + boff
        guard blen >= prefix.count else { return (false, blen, start) }
        for k in 0..<prefix.count {
            var b = bytes[start + k]
            if b >= 65 && b <= 90 { b += 32 }
            if b != prefix[k] { return (false, blen, start) }
        }
        return (true, blen, start)
    }

    private func lowerBound(for query: [UInt8], raw: UnsafeRawBufferPointer, bytes: UnsafePointer<UInt8>) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) >> 1
            let idx = Int(raw.loadUnaligned(fromByteOffset: sortedOffset + mid * 4, as: UInt32.self).littleEndian)
            if compareLower(wordIndex: idx, against: query, raw: raw, bytes: bytes) < 0 { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// How likely each letter a to z is to come next after `prefix` (lowercase), as log10 of the summed use of
    /// the words that continue that way, or nil when no word in the list starts with `prefix`. Uses precomputed
    /// linear weights from the mmap'd buffer so the hot loop calls no `pow()` and allocates no strings.
    func nextLetterOdds(after prefix: String) -> [Float]? {
        if prefix.isEmpty {
            return (0..<26).map { f32(at: firstOddsOffset + $0 * 4) }
        }
        let query = Self.lowerASCII(prefix)
        let n = query.count
        return data.withUnsafeBytes { raw in
            guard let bytes = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            let low = lowerBound(for: query, raw: raw, bytes: bytes)
            var weight = [Float](repeating: 0, count: 26)
            var found = false
            var i = low
            while i < count, i - low < 20_000 {
                let idx = Int(raw.loadUnaligned(fromByteOffset: sortedOffset + i * 4, as: UInt32.self).littleEndian)
                let check = hasLowerPrefix(wordIndex: idx, prefix: query, raw: raw, bytes: bytes)
                guard check.match else { break }
                if check.len > n {
                    var b = bytes[check.start + n]
                    if b >= 65 && b <= 90 { b += 32 }
                    if b >= 97 && b <= 122 {
                        let w = Float(bitPattern: raw.loadUnaligned(fromByteOffset: weightsOffset + idx * 4, as: UInt32.self).littleEndian)
                        weight[Int(b) - 97] += w
                        found = true
                    }
                }
                i += 1
            }
            return found ? weight.map { log10(max($0, 1)) } : nil
        }
    }

    static func endsKey(_ lower: String) -> Int? {
        let letters = lower.unicodeScalars.filter { $0.value >= 97 && $0.value <= 122 }
        guard let first = letters.first, let last = letters.last, letters.count >= 2 else { return nil }
        return Int(first.value - 97) * 26 + Int(last.value - 97)
    }

    func index(of word: String) -> Int? {
        guard !word.isEmpty else { return nil }
        let query = Self.lowerASCII(word)
        return data.withUnsafeBytes { raw in
            guard let bytes = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            let low = lowerBound(for: query, raw: raw, bytes: bytes)
            guard low < count else { return nil }
            let idx = Int(raw.loadUnaligned(fromByteOffset: sortedOffset + low * 4, as: UInt32.self).littleEndian)
            return compareLower(wordIndex: idx, against: query, raw: raw, bytes: bytes) == 0 ? idx : nil
        }
    }

    func contains(_ word: String) -> Bool { index(of: word) != nil }
    func frequency(of word: String) -> Float? { index(of: word).map { zipfValue(at: $0) } }

    /// The word with its apostrophe put back, if that's a known word: "dont" -> "don't".
    func withApostrophe(_ word: String) -> String? {
        guard bareCount > 0, !word.isEmpty else { return nil }
        let query = Self.lowerASCII(word)
        let matchIndex: Int? = data.withUnsafeBytes { raw in
            guard let bytes = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            func cmp(_ mid: Int) -> Int {
                let packed = raw.loadUnaligned(fromByteOffset: bareMetaOffset + mid * 8, as: UInt32.self).littleEndian
                let boff = Int(packed >> 8), blen = Int(packed & 0xFF)
                let start = bareKeysOffset + boff
                let n = min(blen, query.count)
                for k in 0..<n {
                    let b = bytes[start + k], q = query[k]
                    if b != q { return b < q ? -1 : 1 }
                }
                if blen != query.count { return blen < query.count ? -1 : 1 }
                return 0
            }
            var low = 0, high = bareCount
            while low < high {
                let mid = (low + high) >> 1
                if cmp(mid) < 0 { low = mid + 1 } else { high = mid }
            }
            guard low < bareCount, cmp(low) == 0 else { return nil }
            return Int(raw.loadUnaligned(fromByteOffset: bareMetaOffset + low * 8 + 4, as: UInt32.self).littleEndian)
        }
        return matchIndex.map { self.word(at: $0) }
    }

    func words(first: Character, last: Character) -> Int32Slice {
        guard let fa = first.asciiValue, let la = last.asciiValue else { return .empty }
        let f = Int(fa >= 65 && fa <= 90 ? fa + 32 : fa) - 97
        let l = Int(la >= 65 && la <= 90 ? la + 32 : la) - 97
        guard f >= 0, f < 26, l >= 0, l < 26 else { return .empty }
        let slot = f * 26 + l
        let start = Int(u32(at: endsTableOffset + slot * 8))
        let cnt = Int(u32(at: endsTableOffset + slot * 8 + 4))
        guard cnt > 0 else { return .empty }
        return Int32Slice(data: data, byteOffset: endsDataOffset + start * 4, count: cnt)
    }

    /// Iterates every lowercase ASCII bare word (apostrophes stripped) of exact byte length `n` (2...16) directly
    /// over the mmap'd buffer without allocating Swift Arrays or Strings.
    func forEachASCIIWord(ofLength n: Int, _ body: (UnsafeBufferPointer<UInt8>) -> Void) {
        guard n >= 2, n <= 16 else { return }
        let startByte = Int(u32(at: lenTableOffset + n * 8))
        let wordCount = Int(u32(at: lenTableOffset + n * 8 + 4))
        guard wordCount > 0 else { return }
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let ptr = base.advanced(by: lenBlobOffset + startByte)
            for k in 0..<wordCount {
                body(UnsafeBufferPointer(start: ptr.advanced(by: k * n), count: n))
            }
        }
    }

    /// The most common words that start with `prefix`, not counting the prefix itself, as word numbers.
    func completionIndices(of prefix: String, limit: Int) -> [Int] {
        guard !prefix.isEmpty, limit > 0 else { return [] }
        let query = Self.lowerASCII(prefix)
        return data.withUnsafeBytes { raw in
            guard let bytes = raw.bindMemory(to: UInt8.self).baseAddress else { return [] }
            let low = lowerBound(for: query, raw: raw, bytes: bytes)
            var found: [Int] = []
            var i = low
            while i < count, found.count < 8000 {
                let idx = Int(raw.loadUnaligned(fromByteOffset: sortedOffset + i * 4, as: UInt32.self).littleEndian)
                let check = hasLowerPrefix(wordIndex: idx, prefix: query, raw: raw, bytes: bytes)
                guard check.match else { break }
                if check.len != query.count { found.append(idx) }
                i += 1
            }
            return Array(found.sorted().prefix(limit))
        }
    }

    /// The most common words that start with `prefix`, not counting the prefix itself.
    func completions(of prefix: String, limit: Int) -> [String] {
        completionIndices(of: prefix, limit: limit).map { word(at: $0) }
    }

    /// Fallback compiler for `words_en.txt` -> HKW1 binary layout in memory (used only if `words_en.dat` is absent).
    private static func compile(text: String) -> Data {
        var words: [String] = []
        var zipf100: [UInt16] = []
        words.reserveCapacity(50_000)
        zipf100.reserveCapacity(50_000)
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count == 2, let value = Float(parts[1]) else { continue }
            words.append(String(parts[0]))
            zipf100.append(UInt16(max(0, min(65535, Int(value.rounded())))))
        }
        let count = words.count
        let lowers = words.map { $0.lowercased() }

        var stringsBlob = Data()
        var meta: [(UInt32, UInt16, UInt16)] = []
        meta.reserveCapacity(count)
        for i in 0..<count {
            let raw = Array(words[i].utf8)
            meta.append((UInt32(stringsBlob.count), UInt16(raw.count), zipf100[i]))
            stringsBlob.append(contentsOf: raw)
        }

        let sortedIndices = (0..<count).sorted {
            if lowers[$0] != lowers[$1] { return lowers[$0] < lowers[$1] }
            return $0 < $1
        }

        var bareSeen: [String: Int] = [:]
        for i in 0..<count where lowers[i].contains("'") {
            let bare = lowers[i].replacingOccurrences(of: "'", with: "")
            if bareSeen[bare] == nil { bareSeen[bare] = i }
        }
        let bareSorted = bareSeen.sorted { $0.key < $1.key }
        var bareKeysBlob = Data()
        var bareMeta: [(UInt32, UInt32)] = []
        for (k, idx) in bareSorted {
            let raw = Array(k.utf8)
            bareMeta.append(((UInt32(bareKeysBlob.count) << 8) | UInt32(raw.count & 0xFF), UInt32(idx)))
            bareKeysBlob.append(contentsOf: raw)
        }

        var endsBuckets = [[Int32]](repeating: [], count: 676)
        var firstSum = [Float](repeating: 0, count: 26)
        var weights = [Float](repeating: 0, count: count)
        var byLen = [[[UInt8]]](repeating: [], count: 17)
        for i in 0..<count {
            let wLin = pow(10, Float(zipf100[i]) / 100)
            weights[i] = wLin
            let raw = Array(lowers[i].utf8)
            if let b = raw.first, b >= 97, b <= 122 { firstSum[Int(b) - 97] += wLin }
            let asciiLetters = raw.filter { $0 >= 97 && $0 <= 122 }
            if asciiLetters.count >= 2, let f = asciiLetters.first, let l = asciiLetters.last {
                endsBuckets[Int(f - 97) * 26 + Int(l - 97)].append(Int32(i))
            }
            let bare = raw.filter { $0 != 39 }
            if bare.count >= 2, bare.count <= 16, bare.allSatisfy({ $0 >= 97 && $0 <= 122 }) {
                byLen[bare.count].append(bare)
            }
        }
        let firstOdds = firstSum.map { log10(max($0, 1)) }

        var out = Data(repeating: 0, count: 64)
        func align4() -> UInt32 {
            let pad = (4 - (out.count % 4)) % 4
            if pad > 0 { out.append(contentsOf: [UInt8](repeating: 0, count: pad)) }
            return UInt32(out.count)
        }
        func putU32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { out.append(contentsOf: $0) } }
        func putI32(_ v: Int32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { out.append(contentsOf: $0) } }
        func putU16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { out.append(contentsOf: $0) } }

        let stringsOff = align4()
        out.append(stringsBlob)
        let metaOff = align4()
        for (boff, blen, z) in meta { putU32(boff); putU16(blen); putU16(z) }
        let sortedOff = align4()
        for idx in sortedIndices { putU32(UInt32(idx)) }
        let bareKeysOff = align4()
        out.append(bareKeysBlob)
        let bareMetaOff = align4()
        for (packed, idx) in bareMeta { putU32(packed); putU32(idx) }
        let endsTableOff = align4()
        var endsData: [Int32] = []
        for b in endsBuckets { putU32(UInt32(endsData.count)); putU32(UInt32(b.count)); endsData.append(contentsOf: b) }
        let endsDataOff = align4()
        for v in endsData { putI32(v) }
        let lenBlobOff = align4()
        var lenTable: [(UInt32, UInt32)] = []
        var curLenOff: UInt32 = 0
        for n in 0...16 {
            lenTable.append((curLenOff, UInt32(byLen[n].count)))
            for w in byLen[n] { out.append(contentsOf: w); curLenOff += UInt32(n) }
        }
        let lenTableOff = align4()
        for (s, c) in lenTable { putU32(s); putU32(c) }
        let firstOddsOff = align4()
        for f in firstOdds { putU32(f.bitPattern) }
        let weightsOff = align4()
        for w in weights { putU32(w.bitPattern) }

        var header = Data("HKW1".utf8)
        let fields: [UInt32] = [
            UInt32(count), stringsOff, UInt32(stringsBlob.count), metaOff, sortedOff,
            bareKeysOff, bareMetaOff, UInt32(bareMeta.count), endsTableOff, endsDataOff,
            UInt32(endsData.count), lenBlobOff, lenTableOff, firstOddsOff, weightsOff,
        ]
        for f in fields { var x = f.littleEndian; withUnsafeBytes(of: &x) { header.append(contentsOf: $0) } }
        out.replaceSubrange(0..<64, with: header)
        return out
    }
}

/// Words, word pairs and word triples learned from your own typing, kept on the phone in the App Group.
@MainActor
final class LearnedStore {
    /// Stands for "start of a sentence" in pairs, so sentence openers can be predicted.
    static let start = "^"

    private struct Saved: Codable {
        var counts: [String: Int] = [:]
        var forms: [String: String] = [:]
        var pairs: [String: [String: Int]] = [:]
        /// "previous before" -> next word -> count.
        var triples: [String: [String: Int]] = [:]
        /// Words you put back after autocorrect changed them, or picked as typed from the suggestions: always yours.
        var kept: [String] = []

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            counts = try c.decodeIfPresent([String: Int].self, forKey: .counts) ?? [:]
            forms = try c.decodeIfPresent([String: String].self, forKey: .forms) ?? [:]
            pairs = try c.decodeIfPresent([String: [String: Int]].self, forKey: .pairs) ?? [:]
            triples = try c.decodeIfPresent([String: [String: Int]].self, forKey: .triples) ?? [:]
            kept = try c.decodeIfPresent([String].self, forKey: .kept) ?? []
        }
    }

    private var saved = Saved()
    private var dirty = false
    private var totalCount = 0
    private var pairTotals: [String: Int] = [:]
    private var tripleTotals: [String: Int] = [:]
    private var keptSet = Set<String>()
    /// Typing settings: how many times a word the list doesn't have has to be typed and left as typed before
    /// autocorrect treats it as yours. A slip typed fast and never fixed gets counted too, so two wasn't enough.
    var ownAfter = 5
    /// Goes up whenever the learned words change, so lists built from them know to rebuild.
    private(set) var revision = 0

    init() { reload() }

    /// When the saved file was last written, so opening the keyboard reads it again only if it changed.
    private var loadedDate: Date?

    func reload() {
        let date = (try? FileManager.default.attributesOfItem(atPath: Prefs.learnedWordsURL.path))?[.modificationDate] as? Date
        if let loadedDate, loadedDate == date { return }
        loadedDate = date
        if let data = try? Data(contentsOf: Prefs.learnedWordsURL),
           let value = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = value
        } else {
            saved = Saved()
        }
        recount()
    }

    private func recount() {
        totalCount = saved.counts.values.reduce(0, +)
        pairTotals = saved.pairs.mapValues { $0.values.reduce(0, +) }
        tripleTotals = saved.triples.mapValues { $0.values.reduce(0, +) }
        keptSet = Set(saved.kept)
        revision += 1
    }

    /// A word you've typed and kept at least twice, or put back after autocorrect changed it.
    func knows(_ word: String) -> Bool { (saved.counts[word.lowercased()] ?? 0) >= 2 }

    /// A word you put back after a fix or picked as typed: always left alone.
    func isKept(_ word: String) -> Bool { keptSet.contains(word.lowercased()) }

    /// A word autocorrect treats as yours: one you kept, or one typed and left as typed `ownAfter` times.
    func owns(_ word: String) -> Bool {
        let key = word.lowercased()
        return keptSet.contains(key) || (saved.counts[key] ?? 0) >= max(2, ownAfter)
    }

    /// Every word you own (see `owns`), lowercase.
    var ownWords: [String] {
        let uses = max(2, ownAfter)
        return saved.counts.compactMap { key, count in count >= uses || keptSet.contains(key) ? key : nil }
    }

    func form(of word: String) -> String? { saved.forms[word.lowercased()] }

    /// How often you've used `word`, as a share of everything you've typed.
    func share(of word: String) -> Float {
        guard totalCount > 0, let count = saved.counts[word.lowercased()] else { return 0 }
        return Float(count) / Float(totalCount)
    }

    /// Learned words treated like dictionary words: each use counts for a little more.
    var knownWords: [(String, Float)] {
        saved.counts.compactMap { key, count in
            guard count >= 2, let form = saved.forms[key] else { return nil }
            return (form, 4.0 + min(2.5, log10(Float(count)) * 1.5))
        }
    }

    /// Learned words starting with `prefix` (lowercase keys).
    func words(startingWith prefix: String) -> [String] {
        let lower = prefix.lowercased()
        return saved.counts.keys.filter { $0.hasPrefix(lower) && $0 != lower }
    }

    /// How often you've followed `previous` with `word`, and how often you've typed anything after it.
    func pair(_ previous: String, _ word: String) -> (count: Int, total: Int) {
        let key = previous.lowercased()
        return (saved.pairs[key]?[word.lowercased()] ?? 0, pairTotals[key] ?? 0)
    }

    /// The same for the two words before.
    func triple(_ previous2: String, _ previous: String, _ word: String) -> (count: Int, total: Int) {
        let key = previous2.lowercased() + " " + previous.lowercased()
        return (saved.triples[key]?[word.lowercased()] ?? 0, tripleTotals[key] ?? 0)
    }

    /// Words you've typed after `previous` (and after `previous2 previous`), lowercase keys.
    func followers(of previous: String, before previous2: String?) -> [String] {
        var result = Array((saved.pairs[previous.lowercased()] ?? [:]).keys)
        if let previous2, let more = saved.triples[previous2.lowercased() + " " + previous.lowercased()] {
            result += more.keys.filter { !result.contains($0) }
        }
        return result
    }

    func note(_ word: String, after previous: String?, before previous2: String? = nil) {
        let key = word.lowercased()
        guard key.count < 40, key.rangeOfCharacter(from: .letters) != nil else { return }
        saved.counts[key, default: 0] += 1
        totalCount += 1
        // Keep the capitals you use mid-sentence; a capital at a sentence start doesn't count.
        if previous != nil || saved.forms[key] == nil { saved.forms[key] = word }
        let before = (previous ?? Self.start).lowercased()
        saved.pairs[before, default: [:]][key, default: 0] += 1
        pairTotals[before, default: 0] += 1
        if let previous, let previous2 {
            let tripleKey = previous2.lowercased() + " " + previous.lowercased()
            saved.triples[tripleKey, default: [:]][key, default: 0] += 1
            tripleTotals[tripleKey, default: 0] += 1
        }
        trim()
        dirty = true
        revision += 1
    }

    /// Takes back one `note`, for a word the word after it then fixed: the slip isn't counted as a word of yours.
    func unnote(_ word: String, after previous: String?, before previous2: String? = nil) {
        let key = word.lowercased()
        func lower(_ value: inout [String: Int], _ k: String) -> Bool {
            guard let count = value[k], count > 0 else { return false }
            if count == 1 { value[k] = nil } else { value[k] = count - 1 }
            return true
        }
        guard lower(&saved.counts, key) else { return }
        totalCount = max(0, totalCount - 1)
        if saved.counts[key] == nil { saved.forms[key] = nil }
        let before = (previous ?? Self.start).lowercased()
        if lower(&saved.pairs[before, default: [:]], key) { pairTotals[before] = max(0, (pairTotals[before] ?? 1) - 1) }
        if saved.pairs[before]?.isEmpty == true { saved.pairs[before] = nil }
        if let previous, let previous2 {
            let tripleKey = previous2.lowercased() + " " + previous.lowercased()
            if lower(&saved.triples[tripleKey, default: [:]], key) {
                tripleTotals[tripleKey] = max(0, (tripleTotals[tripleKey] ?? 1) - 1)
            }
            if saved.triples[tripleKey]?.isEmpty == true { saved.triples[tripleKey] = nil }
        }
        dirty = true
        revision += 1
    }

    /// You undid an autocorrect: keep this word as typed from now on.
    func approve(_ word: String) {
        let key = word.lowercased()
        let old = saved.counts[key] ?? 0
        let count = max(2, old)
        saved.counts[key] = count
        saved.forms[key] = word
        if keptSet.insert(key).inserted { saved.kept.append(key) }
        // Only this word's count changed: adjust the total instead of adding up every word, pair and triple
        // again (this runs on the backspace that undoes an autocorrect).
        totalCount += count - old
        dirty = true
        revision += 1
    }

    func save() {
        guard dirty, let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: Prefs.learnedWordsURL, options: .atomic)
        loadedDate = (try? FileManager.default.attributesOfItem(atPath: Prefs.learnedWordsURL.path))?[.modificationDate] as? Date
        dirty = false
    }

    private func trim() {
        var changed = false
        if saved.counts.count > 6000 {
            for (key, _) in saved.counts.sorted(by: { $0.value < $1.value }).prefix(700) {
                saved.counts[key] = nil
                saved.forms[key] = nil
            }
            changed = true
        }
        if saved.pairs.count > 4000 {
            // Ranked by the totals already kept for each word, not by adding them up again in every comparison.
            let keep = Set(saved.pairs.keys.sorted { (pairTotals[$0] ?? 0) > (pairTotals[$1] ?? 0) }
                .prefix(3400))
            saved.pairs = saved.pairs.filter { keep.contains($0.key) }
            changed = true
        }
        if saved.triples.count > 6000 {
            let keep = Set(saved.triples.keys.sorted { (tripleTotals[$0] ?? 0) > (tripleTotals[$1] ?? 0) }
                .prefix(5000))
            saved.triples = saved.triples.filter { keep.contains($0.key) }
            changed = true
        }
        if changed { recount() }
    }
}
