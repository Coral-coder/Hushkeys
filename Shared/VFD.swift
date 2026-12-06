import SwiftUI
import UIKit

/// The Amber VFD theme: a vacuum fluorescent display drawn as a grid of dots, like the panel on an old
/// stereo. Built from Dev_deploy_setup's vfd-theme spec: one dot every 5 device pixels, a 4 pixel lit
/// square, unlit dots #090909 on black, and the original 5x7 font in `VFDFont`.
enum VFD {
    static let amber = "#FFB014"
    static let alarm = "#FF5028"
    static let unlit = "#090909"

    /// The base colours offered in the app. Amber is the classic.
    static let bases: [(name: String, hex: String)] = [
        ("Amber", "#FFB014"), ("Green", "#3CFF6E"), ("Cyan", "#30E8FF"),
        ("Blue", "#4CA0FF"), ("Red", "#FF4030"), ("White", "#F0F0F0"),
    ]

    /// Highlight, text and dim colours for a base colour. Amber uses the spec's own values; other
    /// bases use the spec's formula.
    static func colors(base: String) -> (highlight: String, text: String, dim: String) {
        var hex = base.trimmingCharacters(in: .whitespaces).uppercased()
        if !hex.hasPrefix("#") { hex = "#" + hex }
        if hex.count == 9 { hex = String(hex.prefix(7)) }
        guard hex.count == 7, let value = Int(hex.dropFirst(), radix: 16) else {
            return (amber, "#FFE8C4", "#966428")
        }
        if hex == amber { return (amber, "#FFE8C4", "#966428") }
        let rgb = [Double((value >> 16) & 0xFF), Double((value >> 8) & 0xFF), Double(value & 0xFF)]
        let luma = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
        func hexOf(_ parts: [Double]) -> String {
            let b = parts.map { Int(min(max($0.rounded(), 0), 255)) }
            return String(format: "#%02X%02X%02X", b[0], b[1], b[2])
        }
        let dim = rgb.map { 0.59 * (0.85 * $0 + 0.15 * luma) }
        let text = rgb.map { 0.75 * 255 + 0.25 * $0 }
        return (hex, hexOf(text), hexOf(dim))
    }

    /// Device pixels per point. Falls back to 3 before a view is on screen.
    static func scale(_ trait: UITraitCollection) -> CGFloat {
        trait.displayScale > 0 ? trait.displayScale : 3
    }

    /// Distance between dots in points: 5 device pixels.
    static func pitch(scale: CGFloat) -> CGFloat { 5 / scale }

    /// One tile of unlit dots, to fill a background with.
    static func unlitTile(scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let p = pitch(scale: scale)
        return UIGraphicsImageRenderer(size: CGSize(width: p, height: p), format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: p, height: p))
            UIColor(hex: unlit).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4 / scale, height: 4 / scale))
        }
    }
}

/// The font's glyphs as grids of dots, at 1x, 2x (Scale2x) and 3x (Scale3x).
enum VFDGlyphs {
    typealias Grid = [[UInt8]]

    static let size1: [Character: Grid] = VFDFont.glyphs.mapValues(VFDGlyphs.grid)
    static let size2: [Character: Grid] = size1.mapValues(VFDGlyphs.scale2x)
    static let size3: [Character: Grid] = size1.mapValues(VFDGlyphs.scale3x)

    static func lookup(_ ch: Character, size: Int) -> Grid {
        let table = size >= 3 ? size3 : (size == 2 ? size2 : size1)
        return table[ch] ?? table["?"] ?? []
    }

    /// 9 rows of 5 dots; rows 8 and 9 are blank unless the glyph has a descender.
    private static func grid(_ rows: [UInt8]) -> Grid {
        var out = rows.map { row in (0..<5).map { UInt8((row >> (4 - $0)) & 1) } }
        while out.count < 9 { out.append([0, 0, 0, 0, 0]) }
        return out
    }

    /// EPX / Scale2x: doubles the size and smooths diagonals.
    private static func scale2x(_ g: Grid) -> Grid {
        let h = g.count, w = g.first?.count ?? 0
        func at(_ y: Int, _ x: Int) -> UInt8 { y >= 0 && y < h && x >= 0 && x < w ? g[y][x] : 0 }
        var out = Grid(repeating: [UInt8](repeating: 0, count: w * 2), count: h * 2)
        for y in 0..<h {
            for x in 0..<w {
                let p = g[y][x]
                let a = at(y - 1, x), b = at(y, x + 1), c = at(y, x - 1), d = at(y + 1, x)
                var e0 = p, e1 = p, e2 = p, e3 = p
                if c == a && c != d && a != b { e0 = a }
                if a == b && a != c && b != d { e1 = b }
                if d == c && d != b && c != a { e2 = c }
                if b == d && b != a && d != c { e3 = d }
                out[2 * y][2 * x] = e0
                out[2 * y][2 * x + 1] = e1
                out[2 * y + 1][2 * x] = e2
                out[2 * y + 1][2 * x + 1] = e3
            }
        }
        return out
    }

    /// Scale3x: triples the size and smooths diagonals.
    private static func scale3x(_ g: Grid) -> Grid {
        let h = g.count, w = g.first?.count ?? 0
        func at(_ y: Int, _ x: Int) -> UInt8 { y >= 0 && y < h && x >= 0 && x < w ? g[y][x] : 0 }
        var out = Grid(repeating: [UInt8](repeating: 0, count: w * 3), count: h * 3)
        for y in 0..<h {
            for x in 0..<w {
                let A = at(y - 1, x - 1), B = at(y - 1, x), C = at(y - 1, x + 1)
                let D = at(y, x - 1), E = at(y, x), F = at(y, x + 1)
                let G = at(y + 1, x - 1), H = at(y + 1, x), I = at(y + 1, x + 1)
                var e = [UInt8](repeating: E, count: 9)
                if B != H && D != F {
                    e[0] = D == B ? D : E
                    e[1] = (D == B && E != C) || (B == F && E != A) ? B : E
                    e[2] = B == F ? F : E
                    e[3] = (D == B && E != G) || (D == H && E != A) ? D : E
                    e[5] = (B == F && E != I) || (H == F && E != C) ? F : E
                    e[6] = D == H ? D : E
                    e[7] = (D == H && E != I) || (H == F && E != G) ? H : E
                    e[8] = H == F ? F : E
                }
                for i in 0..<9 { out[3 * y + i / 3][3 * x + i % 3] = e[i] }
            }
        }
        return out
    }
}

/// A block of dots. Each cell holds a colour index: 0 unlit, 1 highlight, 2 text, 3 dim, 4 alarm.
struct VFDFrame: Equatable {
    static let highlight: UInt8 = 1, text: UInt8 = 2, dim: UInt8 = 3, alarm: UInt8 = 4

    let cols: Int
    let rows: Int
    var cells: [UInt8]

    init(cols: Int, rows: Int) {
        self.cols = max(cols, 0)
        self.rows = max(rows, 0)
        cells = [UInt8](repeating: 0, count: self.cols * self.rows)
    }

    subscript(x: Int, y: Int) -> UInt8 { cells[y * cols + x] }

    mutating func set(_ x: Int, _ y: Int, _ c: UInt8) {
        guard x >= 0, x < cols, y >= 0, y < rows else { return }
        cells[y * cols + x] = c
    }

    mutating func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: UInt8) {
        for yy in y..<max(y, y + h) { for xx in x..<max(x, x + w) { set(xx, yy, c) } }
    }

    mutating func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: UInt8) {
        guard w > 0, h > 0 else { return }
        for xx in x..<(x + w) { set(xx, y, c); set(xx, y + h - 1, c) }
        for yy in y..<(y + h) { set(x, yy, c); set(x + w - 1, yy, c) }
    }

    mutating func glyph(_ ch: Character, _ x: Int, _ y: Int, size: Int, _ c: UInt8) {
        for (gy, row) in VFDGlyphs.lookup(ch, size: size).enumerated() {
            for (gx, on) in row.enumerated() where on != 0 { set(x + gx, y + gy, c) }
        }
    }

    static func textWidth(_ s: String, size: Int) -> Int { s.isEmpty ? 0 : s.count * 6 * size - size }

    mutating func text(_ s: String, _ x: Int, _ y: Int, size: Int, _ c: UInt8) {
        for (i, ch) in s.enumerated() { glyph(ch, x + i * 6 * size, y, size: size, c) }
    }

    mutating func centered(_ s: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int, size: Int, _ c: UInt8) {
        let tw = Self.textWidth(s, size: size)
        let th = 7 * size
        text(s, x + Int(floor(Double(w - tw) / 2)), y + Int(floor(Double(h - th) / 2)), size: size, c)
    }

    /// The largest size up to `maxSize` at which `s` fits inside a w by h area with `margin` dots
    /// to spare on each side, and the text cut short if even size 1 is too wide.
    static func fit(_ s: String, w: Int, h: Int, maxSize: Int, margin: Int = 2) -> (String, Int) {
        var size = maxSize
        while size > 1 && (textWidth(s, size: size) > w - 2 * margin || 7 * size > h - 2 * margin) { size -= 1 }
        var text = s
        while text.count > 1 && textWidth(text, size: 1) > w - 2 * margin { text.removeLast() }
        return (text, size)
    }

    /// A key as the spec draws it: a dim outline and a centred label, or, inverted, filled with the
    /// highlight colour with the label cut out.
    static func key(cols: Int, rows: Int, label: String, maxSize: Int, color: UInt8, inverted: Bool) -> VFDFrame {
        var frame = VFDFrame(cols: cols, rows: rows)
        let (text, size) = fit(label, w: cols, h: rows, maxSize: maxSize)
        if inverted {
            frame.fill(0, 0, cols, rows, highlight)
            frame.centered(text, 0, 0, cols, rows, size: size, 0)
        } else {
            frame.box(0, 0, cols, rows, dim)
            frame.centered(text, 0, 0, cols, rows, size: size, color)
        }
        return frame
    }
}

/// Colours for the five indices, from a theme's palette.
struct VFDColors {
    var highlight: UIColor
    var text: UIColor
    var dim: UIColor
    var alarm = UIColor(hex: VFD.alarm)

    init(_ palette: ThemeSpec.Palette) {
        highlight = UIColor(hex: palette.action)
        text = UIColor(hex: palette.label)
        dim = UIColor(hex: palette.secondary)
    }

    func color(_ index: UInt8) -> UIColor? {
        switch index {
        case VFDFrame.highlight: return highlight
        case VFDFrame.text: return text
        case VFDFrame.dim: return dim
        case VFDFrame.alarm: return alarm
        default: return nil
        }
    }

    /// Draws the lit dots of `frame`, cell (0, 0) at `origin`. With `drawUnlit`, the other cells
    /// get unlit dots too, for views that sit above the dotted background.
    func draw(_ frame: VFDFrame, in context: CGContext, origin: CGPoint, scale: CGFloat, drawUnlit: Bool) {
        let p = VFD.pitch(scale: scale)
        let dot = 4 / scale
        var groups: [UInt8: [CGRect]] = [:]
        for y in 0..<frame.rows {
            for x in 0..<frame.cols {
                let c = frame[x, y]
                guard c != 0 || drawUnlit else { continue }
                groups[c, default: []].append(CGRect(x: origin.x + CGFloat(x) * p, y: origin.y + CGFloat(y) * p,
                                                     width: dot, height: dot))
            }
        }
        for (c, rects) in groups {
            let color = c == 0 ? UIColor(hex: VFD.unlit) : (self.color(c) ?? .clear)
            context.setFillColor(color.cgColor)
            context.fill(rects)
        }
    }
}

/// A UIKit view that draws a `VFDFrame`. Lit dots line up with a dotted background when `origin`
/// is set from the view's position in that background.
final class VFDCanvasView: UIView {
    var frameData: VFDFrame? { didSet { if frameData != oldValue { setNeedsDisplay() } } }
    var origin: CGPoint = .zero { didSet { if origin != oldValue { setNeedsDisplay() } } }
    var colors: VFDColors?
    var drawUnlit = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ rect: CGRect) {
        guard let frameData, let colors, let context = UIGraphicsGetCurrentContext() else { return }
        if drawUnlit {
            context.setFillColor(UIColor.black.cgColor)
            context.fill(bounds)
        }
        colors.draw(frameData, in: context, origin: origin, scale: VFD.scale(traitCollection), drawUnlit: drawUnlit)
    }

    /// The cells that fit inside `rect` (in the coordinates of the dotted background, with one
    /// dot every `pitch` points from its top-left), and where cell (0, 0) sits inside `rect`.
    static func cells(in rect: CGRect, scale: CGFloat) -> (cols: Int, rows: Int, origin: CGPoint) {
        let p = VFD.pitch(scale: scale)
        let dot = 4 / scale
        let x0 = Int(ceil(rect.minX / p - 0.001)), y0 = Int(ceil(rect.minY / p - 0.001))
        let x1 = Int(floor((rect.maxX - dot) / p + 0.001)) + 1
        let y1 = Int(floor((rect.maxY - dot) / p + 0.001)) + 1
        return (max(x1 - x0, 0), max(y1 - y0, 0),
                CGPoint(x: CGFloat(x0) * p - rect.minX, y: CGFloat(y0) * p - rect.minY))
    }
}

/// Text in the VFD font, for SwiftUI.
struct VFDText: View {
    let text: String
    var color: Color
    var size = 1
    @Environment(\.displayScale) private var displayScale

    init(_ text: String, color: Color, size: Int = 1) {
        self.text = text.uppercased()
        self.color = color
        self.size = size
    }

    var body: some View {
        let p = VFD.pitch(scale: displayScale)
        let dot = 4 / displayScale
        let cols = VFDFrame.textWidth(text, size: size)
        Canvas { context, canvas in
            let left = max(0, ((canvas.width / p - CGFloat(cols)) / 2).rounded(.down)) * p
            let top = max(0, ((canvas.height / p - CGFloat(7 * size)) / 2).rounded(.down)) * p
            var path = Path()
            for (i, ch) in text.enumerated() {
                for (gy, row) in VFDGlyphs.lookup(ch, size: size).enumerated() {
                    for (gx, on) in row.enumerated() where on != 0 {
                        path.addRect(CGRect(x: left + CGFloat(i * 6 * size + gx) * p,
                                            y: top + CGFloat(gy) * p, width: dot, height: dot))
                    }
                }
            }
            context.fill(path, with: .color(color))
        }
        .frame(minWidth: CGFloat(cols) * p, minHeight: CGFloat(9 * size) * p)
        .accessibilityLabel(text.capitalized)
    }
}

/// One key drawn on its own dot grid, for SwiftUI previews.
struct VFDKeyFace: View {
    let label: String
    var color: UInt8 = VFDFrame.text
    var maxSize = 2
    var inverted = false
    let colors: VFDColors
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Canvas { context, size in
            let p = VFD.pitch(scale: displayScale)
            let frame = VFDFrame.key(cols: Int(size.width / p), rows: Int(size.height / p), label: label.uppercased(),
                                     maxSize: maxSize, color: color, inverted: inverted)
            context.withCGContext { cg in
                colors.draw(frame, in: cg, origin: .zero, scale: displayScale, drawUnlit: false)
            }
        }
    }
}

/// Unlit dots on black, for SwiftUI backgrounds.
struct VFDBackground: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle().fill(ImagePaint(image: Image(uiImage: VFD.unlitTile(scale: displayScale)), scale: 1))
    }
}

extension ThemeSpec {
    /// The VFD theme in a base colour. With the default base it's Amber VFD.
    static func vfd(base: String = VFD.amber) -> ThemeSpec {
        let c = VFD.colors(base: base)
        return ThemeSpec(
            id: "vfd", name: "Amber VFD",
            light: Palette(background: "#000000", backgroundEnd: nil, key: "#000000", special: "#000000",
                           label: c.text, secondary: c.dim, action: c.highlight, actionLabel: "#000000",
                           shadow: c.dim, trail: c.highlight + "A6"),
            dark: nil, keyCorner: 0, keyBorders: true, photo: false, photoDim: 0.35,
            monospace: true, vfd: true)
    }
}
