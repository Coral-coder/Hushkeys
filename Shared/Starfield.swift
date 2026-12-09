import SwiftUI

/// The Nebula theme's sky: soft purple, pink and teal gas clouds with stars over them, drawn in one Canvas.
/// The stars twinkle slowly (8 frames a second, 4 in Low Power Mode) when theme animation is on,
/// and hold still with Reduce Motion or with animation off.
struct Starfield: View {
    var animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let frozen = !animated || reduceMotion
        let fps: Double = ProcessInfo.processInfo.isLowPowerModeEnabled ? 4 : 8
        TimelineView(.animation(minimumInterval: 1.0 / fps, paused: frozen)) { timeline in
            Canvas { context, size in
                Self.draw(in: &context, size: size, time: frozen ? 0 : timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func draw(in context: inout GraphicsContext, size: CGSize, time: Double) {
        // Gas clouds: big, soft radial glows.
        let clouds: [(x: CGFloat, y: CGFloat, r: CGFloat, color: Color)] = [
            (0.18, 0.30, 0.55, Color(red: 0.55, green: 0.18, blue: 0.85).opacity(0.55)),
            (0.78, 0.22, 0.45, Color(red: 0.95, green: 0.25, blue: 0.62).opacity(0.38)),
            (0.62, 0.85, 0.60, Color(red: 0.10, green: 0.55, blue: 0.80).opacity(0.40)),
            (0.32, 0.92, 0.35, Color(red: 0.35, green: 0.85, blue: 0.85).opacity(0.22)),
        ]
        for cloud in clouds {
            let center = CGPoint(x: cloud.x * size.width, y: cloud.y * size.height)
            let radius = cloud.r * max(size.width, size.height)
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: rect),
                         with: .radialGradient(Gradient(colors: [cloud.color, cloud.color.opacity(0)]),
                                               center: center, startRadius: 0, endRadius: radius))
        }
        // Stars: the same places every time, about one per 900 square points.
        let count = Int(size.width * size.height / 900)
        var state: UInt64 = 0x5EED_1234_ABCD_0001
        func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
        for _ in 0..<count {
            let x = next() * size.width, y = next() * size.height
            let big = next() > 0.93
            let dot = big ? 1.8 + next() * 1.2 : 0.6 + next() * 0.9
            let phase = next() * 2 * .pi, speed = 0.6 + next() * 1.4
            let twinkle = time == 0 ? 0.8 : 0.55 + 0.45 * (0.5 + 0.5 * sin(time * speed + phase))
            let warm = next() > 0.8
            let color = warm ? Color(red: 1, green: 0.88, blue: 0.78) : Color(red: 0.86, green: 0.92, blue: 1)
            let rect = CGRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot)
            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(twinkle)))
            if big {
                let glow = rect.insetBy(dx: -dot * 1.5, dy: -dot * 1.5)
                context.fill(Path(ellipseIn: glow), with: .color(color.opacity(0.12 * twinkle)))
            }
        }
    }
}
