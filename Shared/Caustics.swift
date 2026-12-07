import CoreGraphics
import Foundation
import UIKit

/// How the Pool Light theme looks: the pool floor and the rippling light on it. Saved in the App Group
/// through `Prefs.causticsLook`.
struct CausticsLook: Equatable, Sendable {
    var water: String
    var waterBrightness: Double
    var light: String
    var lightBrightness: Double

    static let standard = CausticsLook(water: "#0E6FA8", waterBrightness: 1, light: "#E6FFFF", lightBrightness: 0.85)

    /// The floor colour at the top and bottom of the keyboard, with brightness applied.
    var waterColors: (top: UIColor, bottom: UIColor) {
        let base = UIColor(hex: water)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getRed(&r, green: &g, blue: &b, alpha: &a)
        func scaled(_ k: Double) -> UIColor {
            let f = CGFloat(waterBrightness * k)
            return UIColor(red: min(r * f, 1), green: min(g * f, 1), blue: min(b * f, 1), alpha: 1)
        }
        // Deeper water further down, like a pool floor sloping away.
        return (scaled(1), scaled(0.72))
    }

    var lightColor: UIColor { UIColor(hex: light).withAlphaComponent(1) }
}

/// Light rippling on a pool floor, made in code (no image files): two layers of moving cell edges
/// (Worley noise, F2 minus F1) on a gently warped plane. Thin bright edges where cells meet look like
/// the light network sunlight makes through waves; where the two layers' edges cross, it gets brighter.
///
/// The pattern is a small square tile that repeats seamlessly, and a loop of `frameCount` frames that
/// joins up with itself (every moving point travels a full circle per loop). Frames are white with the
/// light's strength in alpha, so the colour can change without drawing them again.
/// Cost: about 1.2 million pixels once, on a background queue; 224 x 224 x 4 bytes x 24 frames = 4.8 MB held.
enum Caustics {
    static let tile = 224
    static let frameCount = 24
    /// Frames a second when moving. A full loop takes 2.4 seconds.
    static let fps: Double = 10
    /// How wide one tile is on screen, in points.
    static let tilePoints: CGFloat = 176

    // MARK: Cache (main thread)

    nonisolated(unsafe) private static var all: [CGImage]?
    nonisolated(unsafe) private static var waiting: [([CGImage]) -> Void] = []
    private static let queue = DispatchQueue(label: "hushkeys.caustics", qos: .utility)

    /// The first frame, drawn once on first use (about 50,000 pixels, a few milliseconds) and kept
    /// (200 KB). Safe on any thread.
    static let stillTile: CGImage? = render(t: 0)

    /// The first frame, to show until the rest are ready or when nothing moves.
    static var firstFrame: CGImage? { stillTile }

    /// Every frame of the loop. Calls back on the main thread, right away when they're ready.
    /// Main thread.
    static func loadFrames(_ done: @escaping ([CGImage]) -> Void) {
        if let frames = all { done(frames); return }
        waiting.append(done)
        guard waiting.count == 1 else { return }
        queue.async {
            var frames: [CGImage] = []
            frames.reserveCapacity(frameCount)
            for k in 0..<frameCount {
                let image = k == 0 ? stillTile : render(t: Float(k) / Float(frameCount))
                if let image { frames.append(image) }
            }
            DispatchQueue.main.async {
                all = frames
                let callbacks = waiting
                waiting = []
                callbacks.forEach { $0(frames) }
            }
        }
    }

    /// Lets the frames go (about 4.8 MB), for when the keyboard no longer shows them. Main thread.
    static func purge() {
        guard waiting.isEmpty else { return }
        all = nil
    }

    // MARK: Drawing

    private static let twoPi = Float.pi * 2

    /// One frame at loop position `t` (0 up to 1).
    static func render(t: Float) -> CGImage? {
        let n = tile
        let layerA = Cells(grid: 4, seed: 11, radius: 0.22, turns: 1, t: t)
        let layerB = Cells(grid: 6, seed: 57, radius: 0.25, turns: -1, t: t)
        var alpha = [UInt8](repeating: 0, count: n * n)
        let inv = 1 / Float(n)
        for y in 0..<n {
            let v = (Float(y) + 0.5) * inv
            // The parts of the warp that only depend on the row.
            let rowU = 0.035 * sin(twoPi * (2 * v + t))
            for x in 0..<n {
                let u = (Float(x) + 0.5) * inv
                // A gentle sideways wobble, periodic over the tile so its edges still meet.
                let wu = u + rowU + 0.02 * sin(twoPi * (3 * v - u + 2 * t) + 1.3)
                let wv = v + 0.035 * sin(twoPi * (2 * u - t) + 0.7) + 0.02 * sin(twoPi * (3 * u + v + t) + 2.1)
                let eA = layerA.edge(wu, wv)
                let eB = layerB.edge(wu + 0.13, wv + 0.29)
                var light = 0.85 * exp(-18 * eA) + 0.35 * exp(-23.8 * eB) + 0.8 * exp(-12 * eA - 14 * eB)
                light += 0.06 * (1 - eA)
                alpha[y * n + x] = UInt8(min(max(light, 0), 1) * 255)
            }
        }
        // White, premultiplied: each pixel is (a, a, a, a).
        var rgba = [UInt8](repeating: 0, count: n * n * 4)
        for i in 0..<(n * n) {
            let a = alpha[i]
            rgba[i * 4] = a; rgba[i * 4 + 1] = a; rgba[i * 4 + 2] = a; rgba[i * 4 + 3] = a
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// One layer of moving cells on a grid that wraps around, so the tile repeats without a seam.
    private struct Cells {
        let grid: Int
        var px: [Float]
        var py: [Float]

        init(grid: Int, seed: UInt32, radius: Float, turns: Float, t: Float) {
            self.grid = grid
            px = []; py = []
            for iy in 0..<grid {
                for ix in 0..<grid {
                    let jx = Caustics.hash(UInt32(ix), UInt32(iy), seed)
                    let jy = Caustics.hash(UInt32(ix), UInt32(iy), seed &+ 7)
                    let phase = Caustics.hash(UInt32(ix), UInt32(iy), seed &+ 13)
                    // Each point circles once per loop, so the last frame leads straight into the first.
                    let angle = Caustics.twoPi * (turns * t + phase)
                    px.append(0.5 + (jx - 0.5) * 0.5 + radius * cos(angle))
                    py.append(0.5 + (jy - 0.5) * 0.5 + radius * sin(angle))
                }
            }
        }

        /// Distance to the second nearest point minus distance to the nearest, in cells. 0 on an edge.
        func edge(_ u: Float, _ v: Float) -> Float {
            let x = u * Float(grid), y = v * Float(grid)
            let cx = x.rounded(.down), cy = y.rounded(.down)
            var f1: Float = 9, f2: Float = 9
            for dy in -1...1 {
                for dx in -1...1 {
                    let nx = cx + Float(dx), ny = cy + Float(dy)
                    let ix = ((Int(nx) % grid) + grid) % grid
                    let iy = ((Int(ny) % grid) + grid) % grid
                    let i = iy * grid + ix
                    let ddx = x - (nx + px[i]), ddy = y - (ny + py[i])
                    let d = (ddx * ddx + ddy * ddy).squareRoot()
                    if d < f1 { f2 = f1; f1 = d } else if d < f2 { f2 = d }
                }
            }
            return f2 - f1
        }
    }

    /// A number from 0 to 1 that's always the same for the same cell.
    fileprivate static func hash(_ ix: UInt32, _ iy: UInt32, _ seed: UInt32) -> Float {
        var x = ix &* 374_761_393 &+ iy &* 668_265_263 &+ seed &* 1_442_695_041
        x = (x ^ (x >> 13)) &* 1_274_126_177
        x ^= x >> 16
        return Float(x & 0xFFFF) / 65535
    }
}
