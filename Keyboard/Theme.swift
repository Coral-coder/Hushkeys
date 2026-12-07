import SwiftUI
import UIKit

/// The keyboard's colours and shapes, from the theme chosen in the Hushkeys app (`ThemeSpec`).
/// The System theme leaves the background clear so iOS draws its own keyboard backdrop.
enum Theme {
    nonisolated(unsafe) private(set) static var spec = ThemeSpec.system
    nonisolated(unsafe) private(set) static var photo: UIImage?
    /// Draw the falling-character background (Matrix theme, animation switched on in the app).
    nonisolated(unsafe) private(set) static var rain = false
    nonisolated(unsafe) private(set) static var glassOn = true

    /// Reads the chosen theme again. Called each time the keyboard appears.
    /// Returns true if anything changed.
    @discardableResult
    static func reload() -> Bool {
        let new = Prefs.currentTheme
        let newPhoto = new.photo ? UIImage(contentsOfFile: Prefs.themePhotoURL.path) : nil
        let newRain = new.rain == true && Prefs.themeAnimation
        let newGlass = Prefs.glassKeys
        let changed = new != spec || (newPhoto == nil) != (photo == nil) || new.photo || newRain != rain
            || newGlass != glassOn
        spec = new
        photo = newPhoto
        rain = newRain
        glassOn = newGlass
        return changed
    }

    private static func color(_ pick: @escaping (ThemeSpec.Palette) -> String) -> UIColor {
        let theme = spec
        let light = UIColor(hex: pick(theme.light))
        guard let dark = theme.dark else { return light }
        let darkColor = UIColor(hex: pick(dark))
        return UIColor { $0.userInterfaceStyle == .dark ? darkColor : light }
    }

    /// Letter and character keys.
    static var key: UIColor { color { $0.key } }
    /// Shift, delete, 123, globe, return.
    static var special: UIColor { color { $0.special } }
    /// The thin shadow under each key.
    static var keyShadow: UIColor { color { $0.shadow } }
    static var label: UIColor { color { $0.label } }
    static var secondaryLabel: UIColor { color { $0.secondary } }
    /// Return key when the field names an action (Send, Go, Search...).
    static var action: UIColor { color { $0.action } }
    static var actionLabel: UIColor { color { $0.actionLabel } }
    static var swipeTrail: UIColor { color { $0.trail } }
    static var listening: UIColor { vfd ? UIColor(hex: VFD.alarm) : .systemRed }

    static var keyCorner: CGFloat { CGFloat(spec.keyCorner) }
    static var keyBorders: Bool { spec.keyBorders }
    static var monospace: Bool { spec.monospace == true }
    static var glow: Bool { spec.glow == true }
    /// Draw the keys as a dot-matrix display (Amber VFD).
    static var vfd: Bool { spec.vfd == true }
    static var vfdColors: VFDColors { VFDColors(spec.light) }

    static func font(size: CGFloat) -> UIFont {
        monospace ? .monospacedSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size, weight: .regular)
    }

    /// Keys are drawn as Liquid Glass. Amber VFD and borderless themes keep their own look.
    static var glass: Bool { glassOn && !vfd && keyBorders }

    /// The theme draws its own background (a colour, gradient or photo) instead of the system backdrop.
    static var hasBackground: Bool { photo != nil || spec.light.background != nil }
}

extension Color {
    static var hkKey: Color { Color(uiColor: Theme.key) }
    static var hkSpecial: Color { Color(uiColor: Theme.special) }
    static var hkLabel: Color { Color(uiColor: Theme.label) }
    static var hkSecondary: Color { Color(uiColor: Theme.secondaryLabel) }
    static var hkShadow: Color { Color(uiColor: Theme.keyShadow) }
    static var hkListening: Color { Color(uiColor: Theme.listening) }
}

/// The keyboard's background for themes that have one.
struct ThemeBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if Theme.vfd {
            VFDBackground()
        } else if let photo = Theme.photo {
            Image(uiImage: photo)
                .resizable()
                .scaledToFill()
                .overlay(Color.black.opacity(min(max(Theme.spec.photoDim, 0), 0.8)))
                .clipped()
        } else {
            let palette = Theme.spec.palette(dark: scheme == .dark)
            if let top = palette.background {
                let start = Color(uiColor: UIColor(hex: top))
                if let bottom = palette.backgroundEnd {
                    LinearGradient(colors: [start, Color(uiColor: UIColor(hex: bottom))],
                                   startPoint: .top, endPoint: .bottom)
                } else {
                    start
                }
            }
        }
        if Theme.rain {
            DigitalRain(color: Color(uiColor: Theme.label)).opacity(0.4)
        }
        if Theme.spec.space == true, Theme.photo == nil {
            Starfield(animated: Prefs.themeAnimation)
        }
    }
}
