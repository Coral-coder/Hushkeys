import CoreGraphics
import Foundation

/// Turns a swipe across the letter keys into words.
///
/// Each candidate word (same first and last key as the swipe) gets an ideal path through its keys' centres.
/// Both paths are compared at the same number of evenly spaced points, and the word's shape cost is how far
/// apart they are (in key widths, squared, like a Gaussian, with the start and end counted extra). A word
/// is only considered if the swipe passes within reach of each of its keys, in the word's order.
///
/// The shape cost is then mixed with how likely the word is: plain word frequency, or, when the caller passes
/// `contextScore`, a score that also knows the words before (bundled word pairs, your own pairs and triples,
/// your subject). Context only re-ranks a shortlist, so it is called a few dozen times per swipe at most.
///
/// Tuned with simulated swipes (a Python port of this file, in the style of Design/swipe/simulate.py) on the
/// bundled word list. On noisy swipes with a hand offset and rounded corners, words picked right first time
/// went from 281/360 to 310/360, and words inside 20 everyday sentences from 1074/1210 to 1116/1210 by shape
/// alone and 1130/1210 with context. Clean simulated swipes stayed about where they were (350/360).
/// Real thumbs will differ.
struct SwipeDecoder {
    let keys: [Character: CGPoint]
    /// Width of one letter key, in the same coordinates as the path.
    let unit: CGFloat

    private static let samples = 40
    private static let denseSamples = 120
    /// How forgiving the shape match is. Wider lets frequency and context settle more of the close calls.
    private static let sigma: CGFloat = 0.40
    private static let frequencyWeight: CGFloat = 0.55
    /// Extra weight on where the swipe starts and ends; those are the most deliberate points.
    private static let endWeight: CGFloat = 0.6
    /// How close, in key widths, the swipe has to come to each middle key of a word, in order.
    private static let passRadius: CGFloat = 1.6
    /// How many of the best candidates by shape and frequency are re-ranked with context.
    private static let contextShortlist = 24
    /// Plus this many of the best by shape alone, so a rarer word that fits the sentence still gets a look.
    private static let shapeShortlist = 8

    private struct Candidate {
        /// Index into the lexicon when 0 or more; otherwise learned word number `-1 - source`.
        var source: Int
        var shape: CGFloat
        var cost: CGFloat
    }

    /// Words for a swipe, best first.
    /// - Parameter contextScore: Optional likelihood of a lowercase word at this point in the sentence, on the
    ///   Zipf scale (7 is "the"-common, 3 is rare), already including how common the word is. When given, it
    ///   replaces plain word frequency for a shortlist of about 32 words. Called synchronously on the caller's
    ///   thread, once per distinct word.
    func decode(_ path: [CGPoint], lexicon: Lexicon, learned: [(String, Float)], limit: Int = 4,
                contextScore: ((String) -> Float)? = nil) -> [String] {
        guard path.count >= 2, unit > 0, limit > 0 else { return [] }

        // Key centres by letter number (a = 0), so the hot loop never touches the dictionary.
        var centres = [CGPoint](repeating: .zero, count: 26)
        var hasKey = [Bool](repeating: false, count: 26)
        for (character, point) in keys {
            guard let value = character.lowercased().unicodeScalars.first?.value, value >= 97, value <= 122 else { continue }
            centres[Int(value) - 97] = point
            hasKey[Int(value) - 97] = true
        }

        let n = Self.samples
        let user = Self.resample(path, count: n)
        let dense = Self.resample(path, count: Self.denseSamples)
        let pathLength = Self.length(path)

        // For each letter and each point along the swipe: the first point at or after it that is within reach
        // of that letter's key, or -1. Lets a word's keys be checked in order with one lookup each.
        let rowLength = dense.count + 1
        var nextPass = [Int16](repeating: -1, count: 26 * rowLength)
        let reach = (unit * Self.passRadius) * (unit * Self.passRadius)
        for letter in 0..<26 where hasKey[letter] {
            let centre = centres[letter]
            let base = letter * rowLength
            var i = dense.count - 1
            while i >= 0 {
                let dx = dense[i].x - centre.x, dy = dense[i].y - centre.y
                let value: Int16 = dx * dx + dy * dy <= reach ? Int16(i) : nextPass[base + i + 1]
                nextPass[base + i] = value
                i -= 1
            }
        }

        let starts = nearestLetters(to: path[0])
        let ends = nearestLetters(to: path[path.count - 1])

        var candidates: [Candidate] = []
        candidates.reserveCapacity(4096)
        // Scratch space reused for every candidate, so the loop below doesn't allocate.
        var letters: [Int] = []
        letters.reserveCapacity(48)
        var segments: [CGFloat] = []
        segments.reserveCapacity(48)

        let twoSigmaSquared = 2 * Self.sigma * Self.sigma
        let userFirst = user[0], userLast = user[n - 1]

        /// Shape cost of `word`, or nil when it can't be what was swiped.
        func shapeCost(_ word: String) -> CGFloat? {
            letters.removeAll(keepingCapacity: true)
            for byte in word.utf8 {
                var b = byte
                if b >= 65, b <= 90 { b += 32 }
                guard b >= 97, b <= 122 else { continue }
                let letter = Int(b) - 97
                guard hasKey[letter] else { return nil }
                // A double letter is one stop on its key, so it swipes the same as a single one.
                if letters.last != letter { letters.append(letter) }
            }
            guard letters.count >= 2 else { return nil }

            segments.removeAll(keepingCapacity: true)
            var ideal: CGFloat = 0
            for k in 1..<letters.count {
                let a = centres[letters[k - 1]], b = centres[letters[k]]
                let d = hypot(b.x - a.x, b.y - a.y)
                segments.append(d)
                ideal += d
            }
            guard ideal > 0 else { return nil }
            let ratio = pathLength / max(ideal, unit * 0.6)
            guard ratio > 0.4, ratio < 2.8 else { return nil }

            // Every middle key of the word must be passed near, in the word's order.
            if letters.count > 2 {
                var position = 0
                for k in 1..<(letters.count - 1) {
                    let found = nextPass[letters[k] * rowLength + position]
                    if found < 0 { return nil }
                    position = Int(found)
                }
            }

            // Walk the ideal path at n evenly spaced points, comparing each with the swipe's.
            let step = ideal / CGFloat(n - 1)
            var segment = 0
            var segmentStart: CGFloat = 0
            var total: CGFloat = 0
            var last = centres[letters[0]]
            for i in 0..<n {
                let s = min(CGFloat(i) * step, ideal)
                while segment < segments.count - 1, segmentStart + segments[segment] < s {
                    segmentStart += segments[segment]
                    segment += 1
                }
                let a = centres[letters[segment]], b = centres[letters[segment + 1]]
                let length = segments[segment]
                let t = length > 0 ? min(1, max(0, (s - segmentStart) / length)) : 0
                let point = CGPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y))
                total += hypot(user[i].x - point.x, user[i].y - point.y)
                last = point
            }
            let first = centres[letters[0]]
            let distance = total / CGFloat(n) / unit
            let startGap = hypot(userFirst.x - first.x, userFirst.y - first.y) / unit
            let endGap = hypot(userLast.x - last.x, userLast.y - last.y) / unit
            let spread = distance * distance + Self.endWeight * (endGap * endGap + startGap * startGap)
            return spread / twoSigmaSquared
        }

        for s in starts {
            for e in ends {
                for index in lexicon.words(first: s, last: e) {
                    let i = Int(index)
                    guard let shape = shapeCost(lexicon.words[i]) else { continue }
                    candidates.append(Candidate(source: i, shape: shape,
                                                cost: shape - Self.frequencyWeight * CGFloat(lexicon.zipf[i])))
                }
            }
        }
        let startSet = Set(starts), endSet = Set(ends)
        for (number, entry) in learned.enumerated() {
            let lower = entry.0.lowercased().filter { $0.isASCII && $0.isLetter }
            guard let f = lower.first, let l = lower.last, startSet.contains(f), endSet.contains(l),
                  let shape = shapeCost(entry.0) else { continue }
            candidates.append(Candidate(source: -1 - number, shape: shape,
                                        cost: shape - Self.frequencyWeight * CGFloat(entry.1)))
        }
        guard !candidates.isEmpty else { return [] }

        func word(_ c: Candidate) -> String { c.source >= 0 ? lexicon.words[c.source] : learned[-1 - c.source].0 }

        /// The first `limit` words, skipping any that only differ in capitals from one already taken
        /// (a learned word can also be in the word list).
        func best(_ list: [Candidate]) -> [String] {
            var result: [String] = []
            var seen = Set<String>()
            for c in list {
                let w = word(c)
                if seen.insert(w.lowercased()).inserted { result.append(w) }
                if result.count == limit { break }
            }
            return result
        }

        candidates.sort { $0.cost < $1.cost }
        guard let contextScore else { return best(candidates) }

        // Re-rank a shortlist by what fits the sentence.
        var shortlist = Array(candidates.prefix(Self.contextShortlist))
        if candidates.count > shortlist.count {
            var picked = Set(shortlist.map(\.source))
            let byShape = candidates.sorted { $0.shape < $1.shape }
            for c in byShape.prefix(Self.shapeShortlist) where !picked.contains(c.source) {
                shortlist.append(c)
                picked.insert(c.source)
            }
        }
        var likelihoods: [String: Float] = [:]
        for k in shortlist.indices {
            let lower = word(shortlist[k]).lowercased()
            let likelihood: Float
            if let known = likelihoods[lower] {
                likelihood = known
            } else {
                likelihood = contextScore(lower)
                likelihoods[lower] = likelihood
            }
            shortlist[k].cost = shortlist[k].shape - Self.frequencyWeight * CGFloat(likelihood)
        }
        shortlist.sort { $0.cost < $1.cost }
        return best(shortlist)
    }

    /// The letter keys under or near a point: always the nearest, plus any within one key width (up to three).
    private func nearestLetters(to point: CGPoint) -> [Character] {
        let sorted = keys.map { ($0.key.lowercased().first ?? $0.key, hypot($0.value.x - point.x, $0.value.y - point.y)) }
            .sorted { $0.1 < $1.1 }
        guard let first = sorted.first else { return [] }
        return [first.0] + sorted.dropFirst().prefix(2).filter { $0.1 < unit * 1.0 }.map(\.0)
    }

    static func length(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// `count` points spaced evenly along the path.
    static func resample(_ points: [CGPoint], count: Int) -> [CGPoint] {
        guard let first = points.first else { return [] }
        let total = length(points)
        guard total > 0, points.count > 1 else { return Array(repeating: first, count: count) }
        let step = total / CGFloat(count - 1)
        var result = [first]
        result.reserveCapacity(count)
        var carried: CGFloat = 0
        var previous = first
        var index = 1
        while index < points.count, result.count < count {
            let next = points[index]
            let segment = hypot(next.x - previous.x, next.y - previous.y)
            if carried + segment >= step, segment > 0 {
                let t = (step - carried) / segment
                let point = CGPoint(x: previous.x + t * (next.x - previous.x), y: previous.y + t * (next.y - previous.y))
                result.append(point)
                previous = point
                carried = 0
            } else {
                carried += segment
                previous = next
                index += 1
            }
        }
        while result.count < count { result.append(points[points.count - 1]) }
        return result
    }
}
