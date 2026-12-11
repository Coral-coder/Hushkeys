import Foundation

/// A candidate for the letters being composed: what it types and how much of the input it uses up.
struct CompositionCandidate: Equatable {
    let text: String
    /// Pinyin: letters (and ' marks) of the input used, from the start. Kana: kana of the reading.
    let consumed: Int
}

/// Pinyin to hanzi: splits the letters into syllables (the last may be unfinished), then offers words
/// for the whole input, a best guess for the whole sentence, and words for its first few syllables.
final class PinyinEngine {
    private let dictionary: CandidateDictionary

    init(dictionary: CandidateDictionary) { self.dictionary = dictionary }

    /// Every pinyin syllable the dictionary uses (ü written v, as on Chinese keyboards: lv, nv).
    static let syllables: Set<String> = Set("""
    a ai an ang ao ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu ca cai can cang cao ce cen \
    ceng cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo ci \
    cong cou cu cuan cui cun cuo da dai dan dang dao de dei den deng di dia dian diao die ding diu dong dou du \
    duan dui dun duo e ei en eng er fa fan fang fei fen feng fiao fo fou fu ga gai gan gang gao ge gei gen geng \
    gong gou gu gua guai guan guang gui gun guo ha hai han hang hao he hei hen heng hong hou hu hua huai huan \
    huang hui hun huo ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun ka kai kan kang kao ke kei \
    ken keng kong kou ku kua kuai kuan kuang kui kun kuo la lai lan lang lao le lei leng li lia lian liang liao \
    lie lin ling liu lo long lou lu luan lue lun luo lv ma mai man mang mao me mei men meng mi mian miao mie \
    min ming miu mo mou mu na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong nou \
    nu nuan nue nuo nv o ou pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu qi qia qian \
    qiang qiao qie qin qing qiong qiu qu quan que qun ran rang rao re ren reng ri rong rou ru ruan rui run ruo sa \
    sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai shuan \
    shuang shui shun shuo si song sou su suan sui sun suo ta tai tan tang tao te tei teng ti tian tiao tie ting \
    tong tou tu tuan tui tun tuo wa wai wan wang wei wen weng wo wu xi xia xian xiang xiao xie xin xing xiong xiu \
    xu xuan xue xun ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun za zai zan zang zao ze zei zen \
    zeng zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui zhun zhuo \
    zi zong zou zu zuan zui zun zuo
    """.split(separator: " ").map(String.init))

    /// Unfinished syllables: every start of a syllable that isn't a whole syllable on its own ("zh", "x", "ji").
    static let starts: Set<String> = {
        var result = Set<String>()
        for syllable in syllables {
            let letters = Array(syllable)
            for n in 1..<max(1, letters.count) { result.insert(String(letters[0..<n])) }
        }
        return result.subtracting(syllables)
    }()

    struct Piece {
        let text: String
        /// The input's last letters, not a whole syllable yet.
        let partial: Bool
        /// Where the piece ends in the input (characters, counting ' marks).
        let end: Int
    }

    /// Ways to read `input` as syllables, fewest syllables first, at most `limit`.
    static func segmentations(_ input: [Character], limit: Int = 8) -> [[Piece]] {
        var results: [[Piece]] = []
        var current: [Piece] = []
        // Places in the input from which no reading reaches the end, so a long input can't take forever.
        var deadEnds = Set<Int>()
        func walk(_ i: Int) {
            if results.count >= limit { return }
            if i == input.count {
                if !current.isEmpty { results.append(current) }
                return
            }
            if deadEnds.contains(i) { return }
            let before = results.count
            defer { if results.count == before { deadEnds.insert(i) } }
            if input[i] == "'" { walk(i + 1); return }
            let longest = min(6, input.count - i)
            guard longest > 0 else { return }
            for length in stride(from: longest, through: 1, by: -1) {
                let slice = input[i..<(i + length)]
                if slice.contains("'") { continue }
                let text = String(slice)
                if syllables.contains(text) {
                    current.append(Piece(text: text, partial: false, end: i + length))
                    walk(i + length)
                    current.removeLast()
                } else if i + length == input.count, starts.contains(text) {
                    current.append(Piece(text: text, partial: true, end: i + length))
                    walk(i + length)
                    current.removeLast()
                }
                if results.count >= limit { return }
            }
        }
        walk(0)
        return results.sorted { $0.count < $1.count }
    }

    private var cache: [String: [CandidateDictionary.Entry]] = [:]

    /// Words for exactly these syllables (the last may be unfinished).
    private func lookup(_ pieces: ArraySlice<Piece>) -> [CandidateDictionary.Entry] {
        guard let last = pieces.last else { return [] }
        let key = pieces.map(\.text).joined(separator: "'")
        let cacheKey = key + (last.partial ? "*" : "")
        if let hit = cache[cacheKey] { return hit }
        let found = last.partial
            ? dictionary.words(startingWith: key, separators: pieces.count - 1, limit: 40)
            : dictionary.words(for: key)
        cache[cacheKey] = found
        return found
    }

    /// The likeliest words for the whole input, one after another, by how common each word is.
    private func sentence(_ pieces: [Piece]) -> String? {
        let n = pieces.count
        guard n >= 2 else { return nil }
        // ln of the dictionary's total weight, so each word's score is ln P(word).
        let total = 19.0
        var best = [Double](repeating: -Double.infinity, count: n + 1)
        var back = [(from: Int, word: String)?](repeating: nil, count: n + 1)
        best[0] = 0
        for i in 1...n {
            for j in max(0, i - 6)..<i where best[j] > -Double.infinity {
                guard let top = lookup(pieces[j..<i]).first else { continue }
                let score = best[j] + log(Double(max(top.score, 1))) - total
                if score > best[i] {
                    best[i] = score
                    back[i] = (j, top.word)
                }
            }
        }
        guard back[n] != nil else { return nil }
        var words: [String] = []
        var i = n
        while i > 0, let step = back[i] {
            words.append(step.word)
            i = step.from
        }
        guard i == 0 else { return nil }
        return words.reversed().joined()
    }

    /// Candidates for `input` (lowercase letters and ' marks), best first.
    func candidates(for input: String, limit: Int = 60) -> [CompositionCandidate] {
        cache.removeAll(keepingCapacity: true)
        var letters = Array(input)
        var all = Self.segmentations(letters)
        // Letters that don't make syllables to the end: use the longest start that does.
        while all.isEmpty, letters.count > 1 {
            letters.removeLast()
            all = Self.segmentations(letters)
        }
        guard let first = all.first else { return [] }
        var result: [CompositionCandidate] = []
        var seen = Set<String>()
        func add(_ text: String, _ consumed: Int) {
            guard !text.isEmpty, result.count < limit, seen.insert(text).inserted else { return }
            result.append(CompositionCandidate(text: text, consumed: consumed))
        }
        let whole = letters.count
        if let guess = sentence(first) { add(guess, whole) }
        // Words for the whole input, from every reading of it, most common first.
        var full: [CandidateDictionary.Entry] = []
        for pieces in all.prefix(4) { full.append(contentsOf: lookup(pieces[...]).prefix(40)) }
        for entry in full.sorted(by: { $0.score > $1.score }) { add(entry.word, whole) }
        // Then words for the first few syllables, longest first, to type a long input a piece at a time.
        for pieces in all.prefix(2) where pieces.count > 1 {
            for k in stride(from: pieces.count - 1, through: 1, by: -1) {
                for entry in lookup(pieces[0..<k]).prefix(k == 1 ? 30 : 12) { add(entry.word, pieces[k - 1].end) }
            }
        }
        return result
    }
}
