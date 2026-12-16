import UIKit

/// Writing: one stroke per letter, drawn anywhere on the pad that takes the letter keys' place (Tools > Write).
/// Hushkeys' own alphabet: each letter is the way most people write it by hand, in one line without lifting
/// (a and d are a round loop with a line down or up, l is a corner, k is an open angle, t is a top bar and a
/// line down). A line to the right is a space, a line to the left deletes.
///
/// Recognition runs on the phone and takes well under a millisecond: the stroke is evened out to 32 points,
/// centred and sized by its longer side (so a straight line stays a line), and compared point by point with
/// each letter's shapes, the built-in ones and the ones you taught it by writing over a misread letter.
@MainActor
final class StrokeRecognizer {
    static let shared = StrokeRecognizer()

    enum Symbol: Equatable {
        case letter(String)
        case space
        case delete

        var key: String {
            switch self {
            case .letter(let l): return l
            case .space: return "space"
            case .delete: return "delete"
            }
        }

        init?(key: String) {
            switch key {
            case "space": self = .space
            case "delete": self = .delete
            default:
                guard key.count == 1, let c = key.first, c.isLetter else { return nil }
                self = .letter(key)
            }
        }
    }

    struct Match {
        let symbol: Symbol
        /// The average gap between the stroke and the shape, as a share of the stroke's size (0 is exact).
        let distance: CGFloat
    }

    static let points = 32
    /// Shorter than this many points from end to end: a tap, not a stroke.
    static let minimumLength: CGFloat = 14

    private var builtIn: [(Symbol, [CGPoint])] = []
    private var personal: [String: [[CGPoint]]] = [:]
    private var loaded = false
    /// Strokes you taught it per letter, newest kept.
    private static let perSymbol = 5

    private init() {
        builtIn = Self.shapes.compactMap { key, line in
            guard let symbol = Symbol(key: key), let shape = Self.normalise(line) else { return nil }
            return (symbol, shape)
        }
    }

    /// Every shape it could be, best first. Nil for a tap or a stroke too short to read.
    func recognise(_ raw: [CGPoint]) -> (matches: [Match], shape: [CGPoint])? {
        loadIfNeeded()
        guard Self.length(raw) >= Self.minimumLength, let shape = Self.normalise(raw) else { return nil }
        var best: [String: Match] = [:]
        func consider(_ symbol: Symbol, _ template: [CGPoint]) {
            let d = Self.distance(shape, template)
            if d < best[symbol.key]?.distance ?? .infinity { best[symbol.key] = Match(symbol: symbol, distance: d) }
        }
        for (symbol, template) in builtIn { consider(symbol, template) }
        for (key, samples) in personal {
            guard let symbol = Symbol(key: key) else { continue }
            for sample in samples { consider(symbol, sample) }
        }
        return (best.values.sorted { $0.distance < $1.distance }, shape)
    }

    /// Keep `shape` (already normalised) as one of the ways you write `symbol`.
    func learn(_ shape: [CGPoint], as symbol: Symbol) {
        loadIfNeeded()
        guard shape.count == Self.points else { return }
        var list = personal[symbol.key] ?? []
        list.append(shape)
        if list.count > Self.perSymbol { list.removeFirst(list.count - Self.perSymbol) }
        personal[symbol.key] = list
        save()
    }

    // MARK: Shapes

    /// Built-in shapes in a box 1 wide and 1 high, y going down. Arcs are drawn by `arc`.
    private static let shapes: [(String, [CGPoint])] = [
        ("a", join(arc(0.42, 0.55, 0.36, from: -30, to: -360), line([(0.78, 0.55), (0.8, 1.0)]))),
        ("b", line([(0.15, 0), (0.15, 1), (0.55, 1), (0.85, 0.8), (0.55, 0.55), (0.15, 0.6)])),
        ("c", arc(0.5, 0.5, 0.5, from: -40, to: -320)),
        ("d", join(arc(0.42, 0.62, 0.36, from: -30, to: -360), line([(0.78, 0.62), (0.8, 0)]))),
        ("e", join(line([(0.1, 0.5), (0.9, 0.5)]), arc(0.5, 0.5, 0.4, from: 0, to: -310))),
        ("f", line([(0.85, 0.1), (0.6, 0), (0.4, 0.1), (0.4, 1)])),
        ("g", join(arc(0.45, 0.35, 0.3, from: -30, to: -360), line([(0.75, 0.35), (0.75, 0.95), (0.55, 1.1), (0.25, 1.0)]))),
        ("h", line([(0.15, 0), (0.15, 1), (0.15, 0.65), (0.4, 0.45), (0.7, 0.45), (0.85, 0.65), (0.85, 1)])),
        ("i", line([(0.5, 0), (0.5, 1)])),
        ("j", line([(0.65, 0), (0.65, 0.8), (0.5, 1), (0.2, 0.9)])),
        ("k", line([(0.85, 0), (0.15, 0.5), (0.85, 1)])),
        ("l", line([(0.2, 0), (0.2, 1), (0.8, 1)])),
        ("m", line([(0.05, 0.3), (0.05, 1), (0.05, 0.5), (0.2, 0.3), (0.35, 0.3), (0.5, 0.5), (0.5, 1),
                    (0.5, 0.5), (0.65, 0.3), (0.8, 0.3), (0.95, 0.5), (0.95, 1)])),
        ("n", line([(0.15, 0.3), (0.15, 1), (0.15, 0.55), (0.4, 0.3), (0.7, 0.3), (0.85, 0.5), (0.85, 1)])),
        ("o", arc(0.5, 0.5, 0.5, from: -90, to: -450)),
        ("p", line([(0.2, 0.3), (0.2, 1.1), (0.2, 0.3), (0.6, 0.25), (0.85, 0.45), (0.6, 0.7), (0.2, 0.65)])),
        ("q", join(arc(0.45, 0.35, 0.3, from: -30, to: -360), line([(0.75, 0.35), (0.75, 1.1), (0.95, 0.95)]))),
        ("r", line([(0.2, 0.2), (0.2, 1), (0.2, 0.5), (0.45, 0.25), (0.8, 0.25)])),
        ("s", line([(0.85, 0.1), (0.5, 0), (0.15, 0.15), (0.2, 0.4), (0.5, 0.5), (0.8, 0.6), (0.85, 0.85),
                    (0.5, 1), (0.15, 0.9)])),
        ("t", line([(0, 0), (1, 0), (0.5, 0.02), (0.5, 1)])),
        ("u", line([(0.15, 0), (0.15, 0.7), (0.3, 0.95), (0.5, 1), (0.7, 0.95), (0.85, 0.7), (0.85, 0), (0.85, 1)])),
        ("v", line([(0, 0), (0.5, 1), (1, 0)])),
        ("w", line([(0, 0), (0.25, 1), (0.5, 0.35), (0.75, 1), (1, 0)])),
        ("x", line([(0, 0), (1, 1), (1, 0), (0, 1)])),
        ("y", line([(0, 0), (0.5, 0.5), (1, 0), (0.35, 1)])),
        ("z", line([(0, 0), (1, 0), (0, 1), (1, 1)])),
        ("space", line([(0, 0.5), (1, 0.5)])),
        ("delete", line([(1, 0.5), (0, 0.5)])),
    ]

    private static func join(_ a: [CGPoint], _ b: [CGPoint]) -> [CGPoint] { a + b }

    private static func line(_ pairs: [(CGFloat, CGFloat)]) -> [CGPoint] { pairs.map { CGPoint(x: $0.0, y: $0.1) } }

    /// Points round a circle centred on (cx, cy), from one angle to another in degrees. With y going down,
    /// a falling angle runs anticlockwise on screen (0 is the right-hand side, -90 the top).
    private static func arc(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, from: CGFloat, to: CGFloat) -> [CGPoint] {
        let steps = 24
        return (0...steps).map { i in
            let a = (from + (to - from) * CGFloat(i) / CGFloat(steps)) * .pi / 180
            return CGPoint(x: cx + r * cos(a), y: cy + r * sin(a))
        }
    }

    // MARK: Maths

    static func length(_ p: [CGPoint]) -> CGFloat {
        guard p.count > 1 else { return 0 }
        var total: CGFloat = 0
        for i in 1..<p.count { total += hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y) }
        return total
    }

    /// Evened out to `points` points, centred on (0, 0), and scaled so the longer side of its box is 1.
    static func normalise(_ raw: [CGPoint]) -> [CGPoint]? {
        guard raw.count > 1 else { return nil }
        let even = resample(raw, points)
        let xs = even.map(\.x), ys = even.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        let size = max(maxX - minX, maxY - minY)
        guard size > 0 else { return nil }
        let cx = xs.reduce(0, +) / CGFloat(even.count), cy = ys.reduce(0, +) / CGFloat(even.count)
        return even.map { CGPoint(x: ($0.x - cx) / size, y: ($0.y - cy) / size) }
    }

    private static func resample(_ p: [CGPoint], _ n: Int) -> [CGPoint] {
        let step = length(p) / CGFloat(n - 1)
        guard step > 0 else { return Array(repeating: p[0], count: n) }
        var out = [p[0]]
        out.reserveCapacity(n)
        var carried: CGFloat = 0
        var previous = p[0]
        var i = 1
        while i < p.count, out.count < n {
            let next = p[i]
            let d = hypot(next.x - previous.x, next.y - previous.y)
            if d > 0, carried + d >= step {
                let t = (step - carried) / d
                let q = CGPoint(x: previous.x + t * (next.x - previous.x), y: previous.y + t * (next.y - previous.y))
                out.append(q)
                previous = q
                carried = 0
            } else {
                carried += d
                previous = next
                i += 1
            }
        }
        while out.count < n { out.append(p[p.count - 1]) }
        return out
    }

    static func distance(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var total: CGFloat = 0
        for i in a.indices { total += hypot(a[i].x - b[i].x, a[i].y - b[i].y) }
        return total / CGFloat(a.count)
    }

    // MARK: Saved strokes (App Group, so an update keeps them)

    private static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup)?
            .appendingPathComponent("Library/Application Support/Hushkeys", isDirectory: true)
            .appendingPathComponent("stroke-shapes.json")
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let url = Self.fileURL, let data = try? Data(contentsOf: url) else { return }
        if let stored = try? JSONDecoder().decode([String: [[Float]]].self, from: data) {
            personal = stored.mapValues { samples in
                samples.compactMap { flat -> [CGPoint]? in
                    guard flat.count == Self.points * 2 else { return nil }
                    return (0..<Self.points).map { CGPoint(x: CGFloat(flat[$0 * 2]), y: CGFloat(flat[$0 * 2 + 1])) }
                }
            }
        } else {
            // Never throw what you taught it away: keep the unreadable file beside the new one.
            let aside = url.deletingLastPathComponent()
                .appendingPathComponent("stroke-shapes.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
        }
    }

    private func save() {
        guard let url = Self.fileURL else { return }
        let flat = personal.mapValues { samples in samples.map { $0.flatMap { [Float($0.x), Float($0.y)] } } }
        guard let data = try? JSONEncoder().encode(flat) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
