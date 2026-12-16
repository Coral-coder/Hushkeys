import UIKit

/// Colours for the live heat map on the keys.
enum HeatColors {
    /// The thermal camera palette ("ironbow"): black, deep purple, magenta, red, orange, yellow, white.
    private static let stops: [(CGFloat, CGFloat, CGFloat)] = [
        (0.00, 0.00, 0.02), (0.18, 0.04, 0.38), (0.48, 0.07, 0.52), (0.80, 0.16, 0.36),
        (0.96, 0.42, 0.12), (1.00, 0.78, 0.16), (1.00, 1.00, 0.86),
    ]

    static func ironbow(_ t: CGFloat) -> UIColor {
        let t = min(max(t, 0), 1) * CGFloat(stops.count - 1)
        let i = min(Int(t), stops.count - 2)
        let f = t - CGFloat(i)
        let a = stops[i], b = stops[i + 1]
        return UIColor(red: a.0 + (b.0 - a.0) * f, green: a.1 + (b.1 - a.1) * f, blue: a.2 + (b.2 - a.2) * f, alpha: 1)
    }

    /// Straight blend of two colours, `t` from 0 (all `a`) to 1 (all `b`).
    static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = min(max(t, 0), 1)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1 + (a2 - a1) * t)
    }
}
