import SwiftUI

/// Falling green characters for the Matrix theme, drawn in one Canvas at 12 frames a second.
/// It keeps falling in Low Power Mode and with Reduce Motion on, and while you type unless you choose to pause
/// it then; the app's theme animation switch turns it off.
struct DigitalRain: View {
    var color: Color
    /// Holds the rain on its current frame (while typing if you turned that on, or when iOS is short of memory).
    var paused = false

    private static let glyphs: [String] =
        Array("ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ0123456789").map(String.init)
    private static let column: CGFloat = 14
    private static let row: CGFloat = 15
    private static let tail = 14

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: paused)) { timeline in
            // The characters are drawn once as symbols and reused every frame, instead of being laid out again
            // 15 times a second; that keeps the rain light on memory and on the glass keys above it.
            Canvas { context, size in
                Self.draw(in: &context, size: size,
                          time: timeline.date.timeIntervalSinceReferenceDate)
            } symbols: {
                ForEach(Self.glyphs.indices, id: \.self) { i in
                    Text(Self.glyphs[i])
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(color)
                        .tag(i)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func draw(in context: inout GraphicsContext, size: CGSize, time: Double) {
        let columns = Int(size.width / column) + 1
        let rows = Int(size.height / row) + 1
        let resolved = glyphs.indices.compactMap { context.resolveSymbol(id: $0) }
        guard !resolved.isEmpty else { return }
        for c in 0..<columns {
            // Each column gets its own speed and starting point.
            let seed = UInt64(c + 1) &* 0x9E37_79B9_7F4A_7C15
            let speed = 4 + Double(seed % 7)
            let span = Double(rows + tail + Int((seed >> 20) % UInt64(max(rows, 1))))
            let offset = Double((seed >> 8) % 1000) / 1000 * span
            let head = Int((time * speed + offset).truncatingRemainder(dividingBy: span))
            let x = CGFloat(c) * column + column / 2
            for i in 0..<tail {
                let r = head - i
                guard r >= 0, r < rows else { continue }
                // Each character changes a few times a second, on its own beat.
                let tick = Int(time * 3) &+ r &* 7 &+ c &* 13
                let pick = Int(UInt(bitPattern: tick &* 2_654_435_761) % UInt(resolved.count))
                context.opacity = i == 0 ? 1 : (1 - Double(i) / Double(tail)) * 0.7
                context.draw(resolved[pick], at: CGPoint(x: x, y: CGFloat(r) * row + row / 2))
            }
        }
    }
}
