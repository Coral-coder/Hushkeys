import CoreGraphics
import Foundation
import UIKit

/// Backgrounds drawn in code for the theme-park mood themes. All original: shapes, colours and noise made
/// here, no image files, characters, logos or anyone else's artwork. See TEXTURES.md.
///
/// Each is drawn once into a bitmap (about 880 x 660 pixels, 2.3 MB) when the keyboard first needs it,
/// then kept until the theme changes. Pool Light (`caustics`) moves, so the keyboard plays it with
/// `AnimatedBackground`; the still drawn here is for the theme list and as a first frame.
enum ThemeTexture: String, CaseIterable, Identifiable, Sendable {
    case deck, spires, lagoon, manor, canopy, neon, caustics

    var id: String { rawValue }

    /// Name in the custom theme editor.
    var title: String {
        switch self {
        case .deck: return "Ship deck"
        case .spires: return "Fireworks"
        case .lagoon: return "Lagoon"
        case .manor: return "Gaslight"
        case .canopy: return "Jungle"
        case .neon: return "Neon"
        case .caustics: return "Pool light"
        }
    }

    /// The size textures are drawn at for the keyboard, in points. Shown scaled to fill.
    static let keyboardSize = CGSize(width: 440, height: 330)

    // MARK: Cache (main thread)

    nonisolated(unsafe) private static var cache: [String: (look: CausticsLook, image: UIImage)] = [:]

    /// The texture drawn at `size`, from the cache when it's there. Main thread.
    /// One entry per texture, size and scale: a new Pool Light colour replaces the old drawing, so dragging
    /// a slider in the app never piles up copies.
    static func image(_ texture: ThemeTexture, size: CGSize = keyboardSize, scale: CGFloat = 2,
                      look: CausticsLook = .standard) -> UIImage? {
        let key = "\(texture.rawValue)|\(Int(size.width))x\(Int(size.height))@\(scale)"
        let wanted = texture == .caustics ? look : .standard
        if let hit = cache[key], hit.look == wanted { return hit.image }
        guard let cg = render(texture, size: size, scale: scale, look: wanted) else { return nil }
        let image = UIImage(cgImage: cg, scale: scale, orientation: .up)
        if cache[key] == nil, cache.count >= 16 { cache.removeAll() }
        cache[key] = (wanted, image)
        return image
    }

    /// Forgets every drawn texture (the keyboard keeps at most one in use). Main thread.
    static func purge() { cache.removeAll() }

    // MARK: Drawing

    /// Draws a texture. Safe on any thread.
    static func render(_ texture: ThemeTexture, size: CGSize, scale: CGFloat, look: CausticsLook = .standard) -> CGImage? {
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Points, with y going down.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        let paint = Painter(ctx: ctx, size: size)
        switch texture {
        case .deck: paint.deck()
        case .spires: paint.spires()
        case .lagoon: paint.lagoon()
        case .manor: paint.manor()
        case .canopy: paint.canopy()
        case .neon: paint.neon()
        case .caustics: paint.caustics(look)
        }
        return ctx.makeImage()
    }
}

/// A repeatable random sequence (SplitMix64), so each texture looks the same every time.
private struct Seeded {
    var state: UInt64
    mutating func next() -> CGFloat {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return CGFloat(Double((z ^ (z >> 31)) >> 11) / Double(1 << 53))
    }
    mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * next() }
}

private struct Painter {
    let ctx: CGContext
    let size: CGSize
    var w: CGFloat { size.width }
    var h: CGFloat { size.height }

    func color(_ hex: String, _ alpha: CGFloat = 1) -> CGColor {
        UIColor(hex: hex).withAlphaComponent(alpha).cgColor
    }

    func linear(_ hexes: [String], from: CGPoint, to: CGPoint, alpha: CGFloat = 1) {
        let colors = hexes.map { color($0, alpha) } as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil) else { return }
        ctx.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    func glow(_ hex: String, alpha: CGFloat, at center: CGPoint, radius: CGFloat) {
        let colors = [color(hex, alpha), color(hex, 0)] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    /// Darker towards the edges, so the middle stays calm behind the letters.
    func vignette(_ strength: CGFloat) {
        let center = CGPoint(x: w / 2, y: h / 2)
        let colors = [color("#000000", 0), color("#000000", strength)] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.35, 1]) else { return }
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center,
                               endRadius: hypot(w, h) / 2, options: [.drawsAfterEndLocation])
    }

    func dot(_ center: CGPoint, _ radius: CGFloat, _ fill: CGColor) {
        ctx.setFillColor(fill)
        ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    func line(_ a: CGPoint, _ b: CGPoint, _ stroke: CGColor, width: CGFloat) {
        ctx.setStrokeColor(stroke)
        ctx.setLineWidth(width)
        ctx.move(to: a)
        ctx.addLine(to: b)
        ctx.strokePath()
    }

    func stars(count: Int, seed: UInt64, maxY: CGFloat? = nil) {
        var rng = Seeded(state: seed)
        for _ in 0..<count {
            let p = CGPoint(x: rng.next() * w, y: rng.next() * (maxY ?? h))
            let r = rng.range(0.3, 1.1)
            dot(p, r, color("#FFFFFF", rng.range(0.25, 0.8)))
        }
    }

    /// A leaf: two curves meeting at both tips, with a centre vein.
    func leaf(at center: CGPoint, length: CGFloat, width: CGFloat, angle: CGFloat, fill: CGColor, vein: CGColor) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -length / 2, y: 0))
        path.addQuadCurve(to: CGPoint(x: length / 2, y: 0), control: CGPoint(x: -length * 0.05, y: -width))
        path.addQuadCurve(to: CGPoint(x: -length / 2, y: 0), control: CGPoint(x: -length * 0.05, y: width))
        ctx.addPath(path)
        ctx.setFillColor(fill)
        ctx.fillPath()
        line(CGPoint(x: -length / 2, y: 0), CGPoint(x: length * 0.45, y: 0), vein, width: 0.7)
        ctx.restoreGState()
    }

    // MARK: Corsair Deck: worn ship planks with treasure-map gold

    func deck() {
        ctx.setFillColor(color("#2A190D"))
        ctx.fill(CGRect(origin: .zero, size: size))
        var rng = Seeded(state: 0xDEC4_0001)
        let plank: CGFloat = 24
        let rows = Int(h / plank) + 1
        for row in 0..<rows {
            let y = CGFloat(row) * plank
            var x = -rng.range(0, 160)
            while x < w {
                let length = rng.range(120, 260)
                let tone = rng.next()
                let base = UIColor(red: 0.29 + 0.08 * tone, green: 0.18 + 0.05 * tone, blue: 0.10 + 0.03 * tone, alpha: 1)
                ctx.setFillColor(base.cgColor)
                let rect = CGRect(x: x + 0.8, y: y + 0.9, width: length - 1.6, height: plank - 1.8)
                ctx.fill(rect)
                // Grain: thin wavy lines along the plank.
                ctx.saveGState()
                ctx.clip(to: rect)
                for g in 0..<8 {
                    let gy = y + 2 + CGFloat(g) * (plank - 4) / 7 + rng.range(-1, 1)
                    let amp = rng.range(0.4, 1.6), freq = rng.range(0.02, 0.06), phase = rng.range(0, 6.3)
                    let dark = g % 3 != 0
                    ctx.setStrokeColor(dark ? color("#1E1008", 0.35) : color("#8A603C", 0.18))
                    ctx.setLineWidth(dark ? 0.6 : 0.5)
                    ctx.move(to: CGPoint(x: rect.minX, y: gy))
                    var gx = rect.minX
                    while gx <= rect.maxX {
                        ctx.addLine(to: CGPoint(x: gx, y: gy + amp * sin(gx * freq + phase)))
                        gx += 4
                    }
                    ctx.strokePath()
                }
                if rng.next() < 0.3 {
                    let k = CGPoint(x: rng.range(rect.minX + 12, rect.maxX - 12), y: rng.range(y + 7, y + plank - 7))
                    let kr = rng.range(2.5, 5)
                    ctx.setFillColor(color("#1E1008", 0.7))
                    ctx.fillEllipse(in: CGRect(x: k.x - kr * 1.4, y: k.y - kr * 0.7, width: kr * 2.8, height: kr * 1.4))
                    ctx.setStrokeColor(color("#1E1008", 0.35))
                    ctx.setLineWidth(0.6)
                    ctx.strokeEllipse(in: CGRect(x: k.x - kr * 2.4, y: k.y - kr * 1.2, width: kr * 4.8, height: kr * 2.4))
                }
                ctx.restoreGState()
                // Nails at each end.
                for nx in [x + 6, x + length - 6] {
                    for ny in [y + 6, y + plank - 6] {
                        dot(CGPoint(x: nx, y: ny), 1.3, color("#120804"))
                        dot(CGPoint(x: nx - 0.4, y: ny - 0.4), 0.5, color("#B08A5A", 0.5))
                    }
                }
                x += length
            }
        }
        // A treasure route: dashed gold line ending in an X.
        ctx.setStrokeColor(color("#D9A521", 0.38))
        ctx.setLineWidth(2)
        ctx.setLineCap(.round)
        ctx.setLineDash(phase: 0, lengths: [6, 6])
        ctx.move(to: CGPoint(x: w * 0.06, y: h * 0.5))
        ctx.addCurve(to: CGPoint(x: w * 0.78, y: h * 0.74),
                     control1: CGPoint(x: w * 0.3, y: h * 0.18), control2: CGPoint(x: w * 0.5, y: h * 0.95))
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        let xMark = CGPoint(x: w * 0.82, y: h * 0.76)
        line(CGPoint(x: xMark.x - 7, y: xMark.y - 7), CGPoint(x: xMark.x + 7, y: xMark.y + 7), color("#E8B431", 0.55), width: 3)
        line(CGPoint(x: xMark.x + 7, y: xMark.y - 7), CGPoint(x: xMark.x - 7, y: xMark.y + 7), color("#E8B431", 0.55), width: 3)
        // A plain eight-point compass star, top right.
        let c = CGPoint(x: w - 46, y: 42)
        ctx.setStrokeColor(color("#D9A521", 0.28))
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: CGRect(x: c.x - 24, y: c.y - 24, width: 48, height: 48))
        for i in 0..<8 {
            let angle = CGFloat(i) * .pi / 4 - .pi / 2
            let long: CGFloat = i % 2 == 0 ? 30 : 17
            let side: CGFloat = 4
            let tip = CGPoint(x: c.x + cos(angle) * long, y: c.y + sin(angle) * long)
            let left = CGPoint(x: c.x + cos(angle - .pi / 2) * side, y: c.y + sin(angle - .pi / 2) * side)
            let right = CGPoint(x: c.x + cos(angle + .pi / 2) * side, y: c.y + sin(angle + .pi / 2) * side)
            ctx.move(to: left)
            ctx.addLine(to: tip)
            ctx.addLine(to: right)
            ctx.closePath()
            ctx.setFillColor(color("#D9A521", i % 2 == 0 ? 0.32 : 0.2))
            ctx.fillPath()
        }
        ctx.setFillColor(color("#000000", 0.12))
        ctx.fill(CGRect(origin: .zero, size: size))
        vignette(0.5)
    }

    // MARK: Spires at Midnight: night sky, fireworks, far-off towers

    func spires() {
        linear(["#0B1033", "#1C1446", "#2A1850"], from: .zero, to: CGPoint(x: 0, y: h))
        stars(count: 140, seed: 0x5717_0002, maxY: h * 0.8)
        let bursts: [(x: CGFloat, y: CGFloat, r: CGFloat, hex: String)] = [
            (0.18, 0.22, 52, "#FFC857"), (0.52, 0.14, 68, "#FF6FB5"),
            (0.83, 0.28, 48, "#7FE3FF"), (0.36, 0.44, 34, "#C79BFF"), (0.7, 0.52, 28, "#FFE9A8"),
        ]
        var rng = Seeded(state: 0xF1E2_0003)
        for burst in bursts {
            let center = CGPoint(x: burst.x * w, y: burst.y * h)
            glow(burst.hex, alpha: 0.22, at: center, radius: burst.r * 1.5)
            let rays = 30
            for i in 0..<rays {
                let angle = CGFloat(i) / CGFloat(rays) * 2 * .pi + rng.range(-0.05, 0.05)
                let reach = burst.r * rng.range(0.8, 1.05)
                for step in 0..<7 {
                    let f = 0.32 + CGFloat(step) * 0.11
                    // Sparks droop a little as they fall.
                    let p = CGPoint(x: center.x + cos(angle) * reach * f,
                                    y: center.y + sin(angle) * reach * f + f * f * 7)
                    dot(p, 1.5 - CGFloat(step) * 0.15, color(burst.hex, 0.9 - CGFloat(step) * 0.11))
                }
            }
            dot(center, 2.4, color("#FFFFFF", 0.8))
        }
        // Little four-point twinkles.
        for _ in 0..<10 {
            let p = CGPoint(x: rng.next() * w, y: rng.next() * h * 0.6)
            let s = rng.range(3, 6)
            line(CGPoint(x: p.x - s, y: p.y), CGPoint(x: p.x + s, y: p.y), color("#FFFFFF", 0.55), width: 0.7)
            line(CGPoint(x: p.x, y: p.y - s), CGPoint(x: p.x, y: p.y + s), color("#FFFFFF", 0.55), width: 0.7)
        }
        // Hills and a cluster of plain towers with pointed roofs along the bottom.
        ctx.setFillColor(color("#160E33"))
        ctx.fillEllipse(in: CGRect(x: -w * 0.2, y: h * 0.82, width: w * 1.4, height: h * 0.5))
        let towers: [(x: CGFloat, width: CGFloat, top: CGFloat, roof: CGFloat)] = [
            (0.30, 16, 0.70, 26), (0.38, 22, 0.62, 34), (0.46, 18, 0.56, 40), (0.50, 26, 0.48, 46),
            (0.55, 18, 0.57, 38), (0.62, 22, 0.63, 32), (0.70, 15, 0.71, 24),
        ]
        ctx.setFillColor(color("#110A28"))
        ctx.fill(CGRect(x: w * 0.28, y: h * 0.72, width: w * 0.46, height: h * 0.28))
        for t in towers {
            let left = t.x * w - t.width / 2, top = t.top * h
            ctx.setFillColor(color("#110A28"))
            ctx.fill(CGRect(x: left, y: top, width: t.width, height: h - top))
            ctx.move(to: CGPoint(x: left - 3, y: top))
            ctx.addLine(to: CGPoint(x: t.x * w, y: top - t.roof))
            ctx.addLine(to: CGPoint(x: left + t.width + 3, y: top))
            ctx.closePath()
            ctx.fillPath()
            for k in 0..<3 {
                let wy = top + 10 + CGFloat(k) * 14
                guard wy < h - 6 else { continue }
                ctx.setFillColor(color("#FFD27A", 0.6))
                ctx.fill(CGRect(x: t.x * w - 1.5, y: wy, width: 3, height: 5))
            }
        }
        vignette(0.4)
    }

    // MARK: Sunken Lagoon: deep water, light shafts, bubbles, swaying grass

    func lagoon() {
        linear(["#138A94", "#0B4F63", "#04202E"], from: .zero, to: CGPoint(x: 0, y: h))
        // Soft dapples from the surface: the ripple tile, faint, fading with depth.
        if let tile = Caustics.render(t: 0.35) {
            let side: CGFloat = 150
            var y: CGFloat = 0
            var row = 0
            while y < h {
                ctx.setAlpha([0.16, 0.09, 0.04, 0.02][min(row, 3)])
                var x: CGFloat = 0
                while x < w {
                    ctx.draw(tile, in: CGRect(x: x, y: y, width: side, height: side))
                    x += side
                }
                y += side
                row += 1
            }
            ctx.setAlpha(1)
        }
        // Light shafts fanning down from the surface.
        var rng = Seeded(state: 0x1A60_0004)
        for _ in 0..<6 {
            let x0 = rng.range(0.05, 0.95) * w, spread = rng.range(-0.25, 0.25) * w
            let top = rng.range(6, 18), bottom = rng.range(24, 60)
            ctx.saveGState()
            ctx.move(to: CGPoint(x: x0 - top, y: -4))
            ctx.addLine(to: CGPoint(x: x0 + top, y: -4))
            ctx.addLine(to: CGPoint(x: x0 + spread + bottom, y: h))
            ctx.addLine(to: CGPoint(x: x0 + spread - bottom, y: h))
            ctx.closePath()
            ctx.clip()
            let colors = [color("#DFFFFA", 0.16), color("#DFFFFA", 0)] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h * 0.9), options: [])
            }
            ctx.restoreGState()
        }
        // Grass along the bottom.
        ctx.setLineCap(.round)
        for _ in 0..<26 {
            let x = rng.next() * w, tall = rng.range(40, 110), lean = rng.range(-28, 28)
            ctx.setStrokeColor(color(rng.next() > 0.5 ? "#0A3A3A" : "#0F4A44", 0.85))
            ctx.setLineWidth(rng.range(2.5, 5))
            ctx.move(to: CGPoint(x: x, y: h + 4))
            ctx.addQuadCurve(to: CGPoint(x: x + lean, y: h - tall), control: CGPoint(x: x - lean * 0.6, y: h - tall * 0.5))
            ctx.strokePath()
        }
        // Bubbles drifting up.
        for _ in 0..<42 {
            let p = CGPoint(x: rng.next() * w, y: rng.next() * h)
            let r = rng.range(1.2, 5.5)
            ctx.setStrokeColor(color("#E8FFFB", 0.35))
            ctx.setLineWidth(0.8)
            ctx.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            dot(CGPoint(x: p.x - r * 0.35, y: p.y - r * 0.35), max(r * 0.22, 0.4), color("#FFFFFF", 0.55))
        }
        vignette(0.45)
    }

    // MARK: Gaslight Manor: old wallpaper in purple, green gas lamps, low mist

    func manor() {
        ctx.setFillColor(color("#1A0F24"))
        ctx.fill(CGRect(origin: .zero, size: size))
        let stripe: CGFloat = 22
        var sx: CGFloat = 0
        var odd = false
        while sx < w {
            if odd {
                ctx.setFillColor(color("#21132E"))
                ctx.fill(CGRect(x: sx, y: 0, width: stripe, height: h))
            }
            odd.toggle()
            sx += stripe
        }
        // A diamond trellis with a small four-petal flower at each crossing.
        let cell = CGSize(width: 44, height: 56)
        ctx.setStrokeColor(color("#5A3A78", 0.35))
        ctx.setLineWidth(0.7)
        var k: CGFloat = -h
        while k < w + h {
            ctx.move(to: CGPoint(x: k, y: 0)); ctx.addLine(to: CGPoint(x: k + h * cell.width / cell.height, y: h))
            ctx.move(to: CGPoint(x: k, y: 0)); ctx.addLine(to: CGPoint(x: k - h * cell.width / cell.height, y: h))
            k += cell.width
        }
        ctx.strokePath()
        var row = 0
        var y: CGFloat = 0
        while y <= h + cell.height {
            var x: CGFloat = row % 2 == 0 ? 0 : cell.width / 2
            while x <= w + cell.width {
                for petal in 0..<4 {
                    let a = CGFloat(petal) * .pi / 2
                    let center = CGPoint(x: x + cos(a) * 4, y: y + sin(a) * 4)
                    ctx.saveGState()
                    ctx.translateBy(x: center.x, y: center.y)
                    ctx.rotate(by: a)
                    ctx.setFillColor(color("#6B4590", 0.35))
                    ctx.fillEllipse(in: CGRect(x: -4, y: -2, width: 8, height: 4))
                    ctx.restoreGState()
                }
                dot(CGPoint(x: x, y: y), 1.4, color("#7CFF9A", 0.3))
                x += cell.width
            }
            y += cell.height / 2
            row += 1
        }
        // Two gas lamps glowing green.
        for fx in [0.12, 0.88] as [CGFloat] {
            let lamp = CGPoint(x: fx * w, y: h * 0.2)
            glow("#7CFF9A", alpha: 0.3, at: lamp, radius: 130)
            glow("#CFFFD8", alpha: 0.6, at: lamp, radius: 12)
            ctx.setFillColor(color("#E8FFEC", 0.85))
            ctx.fillEllipse(in: CGRect(x: lamp.x - 2.5, y: lamp.y - 5, width: 5, height: 9))
            ctx.setFillColor(color("#0C0712"))
            ctx.fill(CGRect(x: lamp.x - 7, y: lamp.y + 6, width: 14, height: 3))
            ctx.fill(CGRect(x: lamp.x - 1.5, y: lamp.y + 9, width: 3, height: 14))
        }
        // Low mist.
        var rng = Seeded(state: 0x6A55_0005)
        for _ in 0..<9 {
            let center = CGPoint(x: rng.next() * w, y: h * rng.range(0.72, 1.0))
            ctx.saveGState()
            ctx.translateBy(x: center.x, y: center.y)
            ctx.scaleBy(x: 3, y: 1)
            glow("#9FB8A8", alpha: 0.1, at: .zero, radius: rng.range(30, 60))
            ctx.restoreGState()
        }
        vignette(0.55)
    }

    // MARK: Canopy River: leaves overhead, warm haze, ripples on brown-green water

    func canopy() {
        linear(["#3E5A30", "#2A4A34", "#1C3638"], from: .zero, to: CGPoint(x: 0, y: h))
        glow("#FFD27A", alpha: 0.28, at: CGPoint(x: w * 0.5, y: h * 0.2), radius: w * 0.6)
        var rng = Seeded(state: 0xCA40_0006)
        // Ripples on the river.
        ctx.setLineCap(.round)
        for _ in 0..<70 {
            let p = CGPoint(x: rng.next() * w, y: rng.range(0.45, 1) * h)
            let length = rng.range(10, 40)
            ctx.setStrokeColor(color("#FFF3D0", rng.range(0.05, 0.12)))
            ctx.setLineWidth(0.8)
            ctx.move(to: CGPoint(x: p.x - length / 2, y: p.y))
            ctx.addQuadCurve(to: CGPoint(x: p.x + length / 2, y: p.y), control: CGPoint(x: p.x, y: p.y - 2))
            ctx.strokePath()
        }
        let greens = ["#0F2A14", "#163A1C", "#1F4A22", "#2A5A2A"]
        // Hanging vines with small leaves.
        for _ in 0..<5 {
            let x = rng.next() * w, drop = rng.range(60, 150), sway = rng.range(-20, 20)
            ctx.setStrokeColor(color("#132E16", 0.9))
            ctx.setLineWidth(1.4)
            ctx.move(to: CGPoint(x: x, y: -2))
            ctx.addQuadCurve(to: CGPoint(x: x + sway, y: drop), control: CGPoint(x: x - sway, y: drop * 0.5))
            ctx.strokePath()
            var t: CGFloat = 0.2
            while t < 1 {
                // Point on the curve at t.
                let p0 = CGPoint(x: x, y: -2), c = CGPoint(x: x - sway, y: drop * 0.5), p1 = CGPoint(x: x + sway, y: drop)
                let a = (1 - t) * (1 - t), b = 2 * (1 - t) * t, d = t * t
                let p = CGPoint(x: a * p0.x + b * c.x + d * p1.x, y: a * p0.y + b * c.y + d * p1.y)
                let side: CGFloat = Int(t * 10) % 2 == 0 ? 1 : -1
                leaf(at: CGPoint(x: p.x + side * 5, y: p.y), length: 12, width: 4, angle: side * 0.6 + .pi / 2,
                     fill: color("#1F4A22"), vein: color("#0F2A14", 0.6))
                t += 0.16
            }
        }
        // Big leaves along the top and both sides.
        for _ in 0..<30 {
            let p = CGPoint(x: rng.next() * w, y: rng.range(-10, 34))
            leaf(at: p, length: rng.range(34, 70), width: rng.range(9, 16), angle: rng.range(0.6, 2.5),
                 fill: color(greens[Int(rng.next() * 4) % 4]), vein: color("#0A1E0E", 0.5))
        }
        for side in [0, 1] {
            for _ in 0..<11 {
                let x = side == 0 ? rng.range(-12, 24) : w - rng.range(-12, 24)
                let p = CGPoint(x: x, y: rng.range(0, h * 0.85))
                let base: CGFloat = side == 0 ? 0 : .pi
                leaf(at: p, length: rng.range(36, 64), width: rng.range(9, 15), angle: base + rng.range(-0.7, 0.7),
                     fill: color(greens[Int(rng.next() * 4) % 4]), vein: color("#0A1E0E", 0.5))
            }
        }
        vignette(0.4)
    }

    // MARK: Neon Orbit: a dark ride through space in neon light

    func neon() {
        linear(["#05030F", "#0A0A2A"], from: .zero, to: CGPoint(x: 0, y: h))
        stars(count: 110, seed: 0x4E07_0007)
        let vanish = CGPoint(x: w * 0.5, y: h * 0.38)
        var rng = Seeded(state: 0x0B17_0008)
        ctx.setLineCap(.round)
        // Light streaks rushing past, out from the middle.
        for i in 0..<56 {
            let angle = rng.range(0, 2 * .pi)
            let r0 = rng.range(24, 90), r1 = r0 + rng.range(50, 210)
            let hex = i % 3 == 0 ? "#FF4FD8" : "#00E5FF"
            let a = CGPoint(x: vanish.x + cos(angle) * r0, y: vanish.y + sin(angle) * r0)
            let b = CGPoint(x: vanish.x + cos(angle) * r1, y: vanish.y + sin(angle) * r1)
            let width = rng.range(0.8, 1.6), alpha = rng.range(0.22, 0.5)
            line(a, b, color(hex, alpha * 0.2), width: width * 4)
            line(a, b, color(hex, alpha), width: width)
        }
        // A tilted orbit ring.
        ctx.saveGState()
        ctx.translateBy(x: vanish.x, y: vanish.y)
        ctx.rotate(by: -0.14)
        ctx.setStrokeColor(color("#00E5FF", 0.18))
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: CGRect(x: -w * 0.46, y: -h * 0.13, width: w * 0.92, height: h * 0.26))
        ctx.restoreGState()
        // A grid floor running off to the horizon.
        let horizon = h * 0.58
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: horizon, width: w, height: h - horizon))
        let band = [color("#FF4FD8", 0.32), color("#FF4FD8", 0)] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: band, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: horizon + 40), options: [])
        }
        for k in 1...11 {
            let f = CGFloat(k) / 11
            let y = horizon + (h - horizon) * f * f
            line(CGPoint(x: 0, y: y), CGPoint(x: w, y: y), color("#FF4FD8", 0.18 + 0.2 * f), width: 1)
        }
        for i in -12...12 {
            let bottom = CGPoint(x: w / 2 + CGFloat(i) * w / 8, y: h)
            line(CGPoint(x: w / 2 + CGFloat(i) * 6, y: horizon), bottom, color("#FF4FD8", 0.25), width: 1)
        }
        ctx.restoreGState()
        vignette(0.45)
    }

    // MARK: Pool Light still: the first ripple frame over the floor colour

    func caustics(_ look: CausticsLook) {
        let water = look.waterColors
        let colors = [water.top.cgColor, water.bottom.cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h), options: [])
        }
        guard let tile = Caustics.stillTile else { return }
        ctx.saveGState()
        ctx.setAlpha(CGFloat(look.lightBrightness))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        let side = Caustics.tilePoints
        var y: CGFloat = 0
        while y < h {
            var x: CGFloat = 0
            while x < w {
                ctx.draw(tile, in: CGRect(x: x, y: y, width: side, height: side))
                x += side
            }
            y += side
        }
        // Keep the ripples' shape, take the light's colour.
        ctx.setBlendMode(.sourceIn)
        ctx.setFillColor(look.lightColor.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}
