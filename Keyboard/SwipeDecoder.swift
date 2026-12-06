import CoreGraphics
import Foundation

/// Turns a swipe across the letter keys into words.
///
/// Each candidate word (same first and last key as the swipe) gets an ideal path through its keys' centres.
/// Both paths are resampled to the same number of evenly spaced points, and the word's cost is how far apart
/// they are (in key widths, squared, like a Gaussian, with the start and end counted extra) minus how common
/// the word is. Lowest cost wins. Tuned on simulated noisy swipes over 36 everyday words (353 of 360 right
/// first time); real thumbs will differ.
struct SwipeDecoder {
    let keys: [Character: CGPoint]
    /// Width of one letter key, in the same coordinates as the path.
    let unit: CGFloat

    private static let samples = 40
    private static let sigma: CGFloat = 0.32
    private static let frequencyWeight: CGFloat = 0.55
    /// Extra weight on where the swipe starts and ends; those are the most deliberate points.
    private static let endWeight: CGFloat = 0.6

    func decode(_ path: [CGPoint], lexicon: Lexicon, learned: [(String, Float)], limit: Int = 4) -> [String] {
        guard path.count >= 2, unit > 0 else { return [] }
        let user = Self.resample(path, count: Self.samples)
        let dense = Self.resample(path, count: 120)
        let pathLength = Self.length(path)

        let starts = nearestLetters(to: path[0])
        let ends = nearestLetters(to: path[path.count - 1])

        var scored: [(String, CGFloat)] = []
        var seen = Set<String>()

        func consider(_ word: String, zipf: Float) {
            let lower = word.lowercased()
            guard !seen.contains(lower) else { return }
            var letters: [Character] = []
            for c in lower where c.isASCII && c.isLetter {
                if letters.last != c { letters.append(c) }
            }
            guard letters.count >= 2 else { return }
            var points: [CGPoint] = []
            for c in letters {
                guard let p = keys[c] else { return }
                points.append(p)
            }
            let ideal = Self.length(points)
            let ratio = pathLength / max(ideal, unit * 0.6)
            guard ratio > 0.4, ratio < 2.8 else { return }
            // Every key of the word must be near the swipe somewhere.
            for p in points.dropFirst().dropLast() {
                var best = CGFloat.greatestFiniteMagnitude
                for q in dense { best = min(best, hypot(p.x - q.x, p.y - q.y)) }
                if best > unit * 1.2 { return }
            }
            let template = Self.resample(points, count: Self.samples)
            var total: CGFloat = 0
            for i in 0..<Self.samples { total += hypot(user[i].x - template[i].x, user[i].y - template[i].y) }
            let distance = total / CGFloat(Self.samples) / unit
            let endGap = hypot(user[Self.samples - 1].x - template[Self.samples - 1].x,
                               user[Self.samples - 1].y - template[Self.samples - 1].y) / unit
            let startGap = hypot(user[0].x - template[0].x, user[0].y - template[0].y) / unit
            let spread = distance * distance + Self.endWeight * (endGap * endGap + startGap * startGap)
            let cost = spread / (2 * Self.sigma * Self.sigma) - Self.frequencyWeight * CGFloat(zipf)
            seen.insert(lower)
            scored.append((word, cost))
        }

        for s in starts {
            for e in ends {
                for index in lexicon.words(first: s, last: e) {
                    consider(lexicon.words[Int(index)], zipf: lexicon.zipf[Int(index)])
                }
            }
        }
        let startSet = Set(starts), endSet = Set(ends)
        for (word, zipf) in learned {
            let lower = word.lowercased().filter { $0.isASCII && $0.isLetter }
            guard let f = lower.first, let l = lower.last, startSet.contains(f), endSet.contains(l) else { continue }
            consider(word, zipf: zipf)
        }
        return scored.sorted { $0.1 < $1.1 }.prefix(limit).map(\.0)
    }

    /// The letter keys under or near a point: always the nearest, plus any within one key width (up to three).
    private func nearestLetters(to point: CGPoint) -> [Character] {
        let sorted = keys.map { ($0.key, hypot($0.value.x - point.x, $0.value.y - point.y)) }.sorted { $0.1 < $1.1 }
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
