import Foundation
import UIKit

/// A keyboard theme as plain data: hex colours and a few numbers. It's stored as JSON in the App Group,
/// so the same theme files can drive an Android version later. See Design/PORTING.md.
struct ThemeSpec: Codable, Equatable, Identifiable, Sendable {
    struct Palette: Codable, Equatable, Sendable {
        /// Keyboard background. nil means the system keyboard backdrop.
        var background: String?
        /// With a background, a second colour makes a top-to-bottom gradient.
        var backgroundEnd: String?
        var key: String
        var special: String
        var label: String
        var secondary: String
        var action: String
        var actionLabel: String
        var shadow: String
        var trail: String
    }

    var id: String
    var name: String
    var light: Palette
    /// Colours in dark mode. nil means the theme looks the same in light and dark.
    var dark: Palette?
    /// Key corner radius in points.
    var keyCorner: Double
    /// false draws no key shapes, only the letters, like Gboard's borderless themes.
    var keyBorders: Bool
    /// Use the photo picked in the app as the background.
    var photo: Bool
    /// How much the photo is darkened so the letters stay readable, 0 to 0.8.
    var photoDim: Double
    /// Monospace key letters, like a terminal.
    var monospace: Bool? = nil
    /// Falling green characters behind the keys (the Matrix theme). Can be switched off in the app.
    var rain: Bool? = nil
    /// Keys glow in the label colour while pressed.
    var glow: Bool? = nil
    /// Draw the keyboard as a dot-matrix VFD panel (the Amber VFD theme). See Shared/VFD.swift.
    var vfd: Bool? = nil
    /// A starry nebula sky behind the keys (the Nebula theme).
    var space: Bool? = nil
    /// A texture drawn in code behind the keys, by id (see `ThemeTexture`), like "deck" or "caustics".
    /// nil for none. Old saved themes have no such field and decode as nil.
    var texture: String? = nil
    /// The Thermal theme: the live heat map is always on, in thermal camera colours.
    var thermal: Bool? = nil

    func palette(dark isDark: Bool) -> Palette { isDark ? (dark ?? light) : light }
}

extension ThemeSpec {
    static let customID = "custom"

    /// Close to Apple's own keyboard, light and dark.
    static let system = ThemeSpec(
        id: "system", name: "System",
        light: Palette(background: nil, backgroundEnd: nil, key: "#FFFFFF", special: "#ABB3BD",
                       label: "#000000", secondary: "#404040BF", action: "#0A84FF", actionLabel: "#FFFFFF",
                       shadow: "#898A8E", trail: "#0A84FF73"),
        dark: Palette(background: nil, backgroundEnd: nil, key: "#6B6B6B", special: "#454545",
                      label: "#FFFFFF", secondary: "#FFFFFF99", action: "#0A84FF", actionLabel: "#FFFFFF",
                      shadow: "#0000008C", trail: "#64D2FF8C"),
        keyCorner: 6, keyBorders: true, photo: false, photoDim: 0.35)

    static let presets: [ThemeSpec] = [
        system,
        ThemeSpec(
            id: "borderless", name: "Borderless",
            light: Palette(background: "#ECEFF3", backgroundEnd: nil, key: "#FFFFFF", special: "#D5DAE1",
                           label: "#1C1C1E", secondary: "#3C3C4399", action: "#1A73E8", actionLabel: "#FFFFFF",
                           shadow: "#00000000", trail: "#1A73E873"),
            dark: Palette(background: "#202124", backgroundEnd: nil, key: "#3C4043", special: "#2D2F33",
                          label: "#E8EAED", secondary: "#E8EAED99", action: "#8AB4F8", actionLabel: "#202124",
                          shadow: "#00000000", trail: "#8AB4F88C"),
            keyCorner: 8, keyBorders: false, photo: false, photoDim: 0.35),
        ThemeSpec(
            id: "midnight", name: "Midnight",
            light: Palette(background: "#0D1117", backgroundEnd: "#161B22", key: "#21262D", special: "#161B22",
                           label: "#E6EDF3", secondary: "#8B949E", action: "#2F81F7", actionLabel: "#FFFFFF",
                           shadow: "#00000099", trail: "#2F81F78C"),
            dark: nil, keyCorner: 8, keyBorders: true, photo: false, photoDim: 0.35),
        ThemeSpec(
            id: "ocean", name: "Ocean",
            light: Palette(background: "#0B3D5C", backgroundEnd: "#0E6E8C", key: "#FFFFFF2E", special: "#FFFFFF1A",
                           label: "#FFFFFF", secondary: "#FFFFFFB3", action: "#2EC4B6", actionLabel: "#00303D",
                           shadow: "#00000040", trail: "#2EC4B6A6"),
            dark: nil, keyCorner: 10, keyBorders: true, photo: false, photoDim: 0.35),
        ThemeSpec(
            id: "sakura", name: "Sakura",
            light: Palette(background: "#FCE4EC", backgroundEnd: "#F8BBD0", key: "#FFFFFF", special: "#F3C1D3",
                           label: "#4A1F33", secondary: "#4A1F3399", action: "#D81B60", actionLabel: "#FFFFFF",
                           shadow: "#C2185B40", trail: "#D81B6080"),
            dark: Palette(background: "#2A1420", backgroundEnd: "#3B1A2C", key: "#5A2D43", special: "#3F2030",
                          label: "#FDE7EF", secondary: "#FDE7EF99", action: "#F06292", actionLabel: "#2A1420",
                          shadow: "#00000080", trail: "#F062928C"),
            keyCorner: 12, keyBorders: true, photo: false, photoDim: 0.35),
        ThemeSpec(
            id: "forest", name: "Forest",
            light: Palette(background: "#1B2E22", backgroundEnd: "#24412F", key: "#2F5139", special: "#22392A",
                           label: "#E8F3EA", secondary: "#B5CDB9", action: "#7BC67E", actionLabel: "#10221A",
                           shadow: "#00000080", trail: "#7BC67E99"),
            dark: nil, keyCorner: 7, keyBorders: true, photo: false, photoDim: 0.35),
        ThemeSpec(
            id: "paper", name: "Paper",
            light: Palette(background: "#F4EFE6", backgroundEnd: nil, key: "#FFFDF8", special: "#E4DCCD",
                           label: "#2B2620", secondary: "#2B262099", action: "#B5651D", actionLabel: "#FFFFFF",
                           shadow: "#B9AE9C", trail: "#B5651D80"),
            dark: Palette(background: "#2B2620", backgroundEnd: nil, key: "#4A4239", special: "#3A332B",
                          label: "#F4EFE6", secondary: "#F4EFE699", action: "#E39B5A", actionLabel: "#2B2620",
                          shadow: "#00000080", trail: "#E39B5A8C"),
            keyCorner: 4, keyBorders: true, photo: false, photoDim: 0.35),
        ThemeSpec(
            id: "terminal", name: "Terminal",
            light: Palette(background: "#000000", backgroundEnd: nil, key: "#0A140A", special: "#000000",
                           label: "#39FF14", secondary: "#39FF1499", action: "#39FF14", actionLabel: "#000000",
                           shadow: "#39FF1433", trail: "#39FF14A6"),
            dark: nil, keyCorner: 2, keyBorders: true, photo: false, photoDim: 0.35),
        ThemeSpec(
            id: "matrix", name: "Matrix",
            light: Palette(background: "#000000", backgroundEnd: "#000A03", key: "#001A0BCC", special: "#000D05CC",
                           label: "#00FF41", secondary: "#00FF4199", action: "#00FF41", actionLabel: "#000000",
                           shadow: "#00FF4126", trail: "#00FF41A6"),
            dark: nil, keyCorner: 3, keyBorders: true, photo: false, photoDim: 0.35,
            monospace: true, rain: true, glow: true),
        ThemeSpec(
            id: "nebula", name: "Nebula",
            light: Palette(background: "#07031A", backgroundEnd: "#150A33", key: "#2A1B5CB3", special: "#1A1040B3",
                           label: "#F2ECFF", secondary: "#C9B8FFB3", action: "#B266FF", actionLabel: "#FFFFFF",
                           shadow: "#00000099", trail: "#E070FFB3"),
            dark: nil, keyCorner: 10, keyBorders: true, photo: false, photoDim: 0.35,
            glow: true, space: true),
        ThemeSpec.vfd(),
        // Theme-park moods, drawn only with colour and textures made in code (Shared/ThemeTextures.swift).
        ThemeSpec(
            id: "corsair", name: "Corsair Deck",
            light: Palette(background: "#2B1A10", backgroundEnd: "#3E2616", key: "#7A5634B3", special: "#4A2E1CB3",
                           label: "#F8EBCF", secondary: "#E6CFA0B3", action: "#D9A521", actionLabel: "#2B1A10",
                           shadow: "#00000099", trail: "#F0C04AB3"),
            dark: nil, keyCorner: 6, keyBorders: true, photo: false, photoDim: 0.35,
            texture: ThemeTexture.deck.rawValue),
        ThemeSpec(
            id: "spires", name: "Spires at Midnight",
            light: Palette(background: "#0B1033", backgroundEnd: "#2A1850", key: "#3A2A6EB3", special: "#22184AB3",
                           label: "#FFF6E0", secondary: "#E8DDFFB3", action: "#FFC857", actionLabel: "#1A1036",
                           shadow: "#00000099", trail: "#FFD98AB3"),
            dark: nil, keyCorner: 10, keyBorders: true, photo: false, photoDim: 0.35,
            glow: true, texture: ThemeTexture.spires.rawValue),
        ThemeSpec(
            id: "lagoon", name: "Sunken Lagoon",
            light: Palette(background: "#0F6E7A", backgroundEnd: "#04202E", key: "#1B5E6BB3", special: "#0D3A47B3",
                           label: "#E8FFFB", secondary: "#B8F2EAB3", action: "#3DE0C8", actionLabel: "#032027",
                           shadow: "#00000080", trail: "#7DF5E0B3"),
            dark: nil, keyCorner: 12, keyBorders: true, photo: false, photoDim: 0.35,
            texture: ThemeTexture.lagoon.rawValue),
        ThemeSpec(
            id: "manor", name: "Gaslight Manor",
            light: Palette(background: "#1A0F24", backgroundEnd: "#120A1A", key: "#3A2452B3", special: "#24163AB3",
                           label: "#EAF7E4", secondary: "#B9E6B5B3", action: "#7CFF9A", actionLabel: "#14091D",
                           shadow: "#00000099", trail: "#9DFFB0B3"),
            dark: nil, keyCorner: 4, keyBorders: true, photo: false, photoDim: 0.35,
            glow: true, texture: ThemeTexture.manor.rawValue),
        ThemeSpec(
            id: "canopy", name: "Canopy River",
            light: Palette(background: "#2F4A2A", backgroundEnd: "#1F3B3A", key: "#3A5A32B3", special: "#1E331CB3",
                           label: "#F3F7E6", secondary: "#D6E5C0B3", action: "#E0A43A", actionLabel: "#1A2410",
                           shadow: "#00000099", trail: "#F0C060B3"),
            dark: nil, keyCorner: 9, keyBorders: true, photo: false, photoDim: 0.35,
            texture: ThemeTexture.canopy.rawValue),
        ThemeSpec(
            id: "neonorbit", name: "Neon Orbit",
            light: Palette(background: "#05030F", backgroundEnd: "#0A0A2A", key: "#1A1446B3", special: "#110C30B3",
                           label: "#F4F0FF", secondary: "#9EE7FFB3", action: "#00E5FF", actionLabel: "#05030F",
                           shadow: "#00000099", trail: "#FF4FD8B3"),
            dark: nil, keyCorner: 8, keyBorders: true, photo: false, photoDim: 0.35,
            glow: true, texture: ThemeTexture.neon.rawValue),
        // Light rippling over a pool floor. Water and light colour and brightness are set in the app.
        ThemeSpec(
            id: "pool", name: "Pool Light",
            light: Palette(background: "#0B5D8F", backgroundEnd: "#084470", key: "#FFFFFF33", special: "#06304D66",
                           label: "#FFFFFF", secondary: "#E6FAFFCC", action: "#FFD24A", actionLabel: "#0A3550",
                           shadow: "#00000066", trail: "#FFFFFFB3"),
            dark: nil, keyCorner: 10, keyBorders: true, photo: false, photoDim: 0.35,
            texture: ThemeTexture.caustics.rawValue),
        ThemeSpec(
            id: "thermal", name: "Thermal",
            light: Palette(background: "#07020F", backgroundEnd: "#120626", key: "#1A1030CC", special: "#0E0820CC",
                           label: "#FFF4E0", secondary: "#FFB45ACC", action: "#FF6A1A", actionLabel: "#120626",
                           shadow: "#00000099", trail: "#FFC83CB3"),
            dark: nil, keyCorner: 8, keyBorders: true, photo: false, photoDim: 0.35,
            thermal: true),
        ThemeSpec(
            id: "contrast", name: "High contrast",
            light: Palette(background: "#FFFFFF", backgroundEnd: nil, key: "#FFFFFF", special: "#000000",
                           label: "#000000", secondary: "#000000", action: "#000000", actionLabel: "#FFFFFF",
                           shadow: "#000000", trail: "#000000A6"),
            dark: Palette(background: "#000000", backgroundEnd: nil, key: "#000000", special: "#FFFFFF",
                          label: "#FFFFFF", secondary: "#FFFFFF", action: "#FFFFFF", actionLabel: "#000000",
                          shadow: "#FFFFFF", trail: "#FFFFFFA6"),
            keyCorner: 6, keyBorders: true, photo: false, photoDim: 0.35),
    ]

    /// A starting point for the custom theme: a copy of `base` with the custom id.
    static func custom(from base: ThemeSpec) -> ThemeSpec {
        var theme = base
        theme.id = customID
        theme.name = "Custom"
        return theme
    }
}

extension UIColor {
    /// "#RRGGBB" or "#RRGGBBAA". Anything else gives clear.
    convenience init(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else {
            self.init(white: 0, alpha: 0)
            return
        }
        let rgba = text.count == 6 ? (value << 8) | 0xFF : value
        self.init(red: CGFloat((rgba >> 24) & 0xFF) / 255,
                  green: CGFloat((rgba >> 16) & 0xFF) / 255,
                  blue: CGFloat((rgba >> 8) & 0xFF) / 255,
                  alpha: CGFloat(rgba & 0xFF) / 255)
    }

    /// "#RRGGBBAA" in sRGB.
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X%02X", byte(r), byte(g), byte(b), byte(a))
    }
}
