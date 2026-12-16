import SwiftUI
import ImageIO
import UIKit

/// The keyboard's colours and shapes, from the theme chosen in the Hushkeys app (`ThemeSpec`).
/// The System theme leaves the background clear so iOS draws its own keyboard backdrop.
enum Theme {
    nonisolated(unsafe) private(set) static var spec = ThemeSpec.system
    /// A picture drawn fully opaque behind the keys: your background picture (its first frame), the custom
    /// theme's photo, or a texture theme's drawing.
    nonisolated(unsafe) private(set) static var photo: UIImage?
    /// Draw the falling-character background (Matrix theme, animation switched on in the app).
    nonisolated(unsafe) private(set) static var rain = false
    nonisolated(unsafe) private(set) static var glassOn = true
    /// Your background picture or GIF, shown over whichever theme is chosen (not Amber VFD, which is a display).
    nonisolated(unsafe) private(set) static var media: FrameSequence?
    nonisolated(unsafe) private static var mediaStamp: Double = -1
    /// How much your picture is veiled, 0 to 0.8.
    nonisolated(unsafe) private(set) static var mediaDim: Double = 0.4
    /// The theme's texture drawn in code, unless your own picture replaces it.
    nonisolated(unsafe) private(set) static var texture: ThemeTexture?
    /// Pool Light's colours.
    nonisolated(unsafe) private(set) static var caustics = CausticsLook.standard
    /// Moving backgrounds switched on in the app (Reduce Motion and Low Power Mode are checked as they play).
    nonisolated(unsafe) private(set) static var animation = true
    /// The custom theme's photo as last read, with its file's date, so an open doesn't read it again.
    nonisolated(unsafe) private static var themePhoto: (date: Date, image: UIImage)?

    /// Reads the chosen theme again. Called each time the keyboard appears.
    /// Returns true if anything changed. Textures are drawn here once and kept until the theme changes;
    /// your picture's files are read once and kept until you pick another.
    @discardableResult
    static func reload() -> Bool {
        let new = Prefs.currentTheme
        let newRain = new.rain == true && Prefs.themeAnimation
        let newGlass = Prefs.glassKeys
        let newAnimation = Prefs.themeAnimation
        let newDim = Prefs.backgroundDim
        let newLook = Prefs.causticsLook

        // Your own picture wins over the theme's background.
        var newMedia: FrameSequence?
        if Prefs.backgroundOverride, new.vfd != true {
            let stamp = Prefs.backgroundStamp
            if let current = media, stamp == mediaStamp {
                newMedia = current
            } else {
                newMedia = FrameSequence.load()
                mediaStamp = stamp
            }
        }
        let newTexture = newMedia == nil ? new.texture.flatMap(ThemeTexture.init(rawValue:)) : nil
        if newTexture != texture { ThemeTexture.purge() }
        if newTexture != .caustics { Caustics.purge() }

        let newPhoto: UIImage?
        if let newMedia {
            newPhoto = newMedia === media && photo != nil ? photo : UIImage(cgImage: newMedia.still)
        } else if new.photo {
            // Read again only when the app saved a new photo. Before build 40 the photo was read and the
            // whole keyboard rebuilt on every open of a photo theme.
            let url = Prefs.themePhotoURL
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let date, let kept = themePhoto, kept.date == date {
                newPhoto = kept.image
            } else {
                newPhoto = Self.keyboardPhoto(url)
                themePhoto = date.flatMap { d in newPhoto.map { (d, $0) } }
            }
        } else if let newTexture {
            // Pool Light plays its ripples live; its still only needs to be small.
            let size = newTexture == .caustics ? CGSize(width: 110, height: 82) : ThemeTexture.keyboardSize
            newPhoto = ThemeTexture.image(newTexture, size: size, look: newLook)
        } else {
            newPhoto = nil
        }

        let changed = new != spec || newPhoto !== photo || newRain != rain
            || newGlass != glassOn || newMedia !== media || newTexture != texture || newAnimation != animation
            || (newMedia != nil && newDim != mediaDim) || (newTexture == .caustics && newLook != caustics)
        if new != spec { colors = Colors(new) }
        spec = new
        photo = newPhoto
        rain = newRain
        glassOn = newGlass
        media = newMedia
        mediaDim = newDim
        texture = newTexture
        caustics = newLook
        animation = newAnimation
        return changed
    }

    /// The theme's colours, made once whenever the theme changes (in `reload`). Before, every read parsed the
    /// hex text again, several times for each key press and each redraw of the suggestion bar.
    nonisolated(unsafe) private static var colors = Colors(ThemeSpec.system)

    private struct Colors {
        let key, special, keyShadow, label, secondaryLabel, action, actionLabel, swipeTrail: UIColor

        init(_ theme: ThemeSpec) {
            key = Self.color(theme) { $0.key }
            special = Self.color(theme) { $0.special }
            keyShadow = Self.color(theme) { $0.shadow }
            label = Self.color(theme) { $0.label }
            secondaryLabel = Self.color(theme) { $0.secondary }
            action = Self.color(theme) { $0.action }
            actionLabel = Self.color(theme) { $0.actionLabel }
            swipeTrail = Self.color(theme) { $0.trail }
        }

        private static func color(_ theme: ThemeSpec, _ pick: (ThemeSpec.Palette) -> String) -> UIColor {
            let light = UIColor(hex: pick(theme.light))
            guard let dark = theme.dark else { return light }
            let darkColor = UIColor(hex: pick(dark))
            return UIColor { $0.userInterfaceStyle == .dark ? darkColor : light }
        }
    }

    /// Letter and character keys.
    static var key: UIColor { colors.key }
    /// Shift, delete, 123, globe, return.
    static var special: UIColor { colors.special }
    /// The thin shadow under each key.
    static var keyShadow: UIColor { colors.keyShadow }
    static var label: UIColor { colors.label }
    static var secondaryLabel: UIColor { colors.secondaryLabel }
    /// Return key when the field names an action (Send, Go, Search...).
    static var action: UIColor { colors.action }
    static var actionLabel: UIColor { colors.actionLabel }
    static var swipeTrail: UIColor { colors.swipeTrail }
    static var listening: UIColor { vfd ? UIColor(hex: VFD.alarm) : .systemRed }

    static var keyCorner: CGFloat { CGFloat(spec.keyCorner) }
    static var keyBorders: Bool { spec.keyBorders }
    static var monospace: Bool { spec.monospace == true }
    static var glow: Bool { spec.glow == true }
    /// Draw the keys as a dot-matrix display (Amber VFD).
    static var vfd: Bool { spec.vfd == true }
    static var thermal: Bool { spec.thermal == true }
    static var vfdColors: VFDColors { VFDColors(spec.light) }

    static func font(size: CGFloat) -> UIFont {
        monospace ? .monospacedSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size, weight: .regular)
    }

    /// Keys are drawn as Liquid Glass. Amber VFD and borderless themes keep their own look.
    static var glass: Bool { glassOn && !vfd && keyBorders }

    /// The theme draws its own background (a colour, gradient, photo, texture or your picture) instead of the
    /// system backdrop.
    static var hasBackground: Bool { photo != nil || spec.light.background != nil }
    /// A solid colour for the views around the keyboard: the theme's bottom colour, nil for the System theme.
    static var edgeColor: UIColor? {
        guard let hex = spec.light.backgroundEnd ?? spec.light.background else { return nil }
        return UIColor(hex: hex)
    }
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
extension Theme {
    /// Your photo, cut to the keyboard's shape before it's drawn. The keyboard only ever shows a wide band of
    /// it (scaled to fill), so a tall photo would otherwise hold twice the memory for rows nobody sees.
    static func keyboardPhoto(_ url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = full.width, height = full.height
        // The keyboard is always wider than 1.25 to 1, so a band that shape keeps everything it shows.
        let keptHeight = min(height, Int((Double(width) / 1.25).rounded(.up)))
        guard keptHeight < height else { return UIImage(cgImage: full) }
        let top = (height - keptHeight) / 2
        guard let ctx = CGContext(data: nil, width: width, height: keptHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return UIImage(cgImage: full) }
        // Core Graphics counts up from the bottom: shift the photo down so its middle band lands in the context.
        ctx.draw(full, in: CGRect(x: 0, y: -(height - top - keptHeight), width: width, height: height))
        guard let band = ctx.makeImage() else { return UIImage(cgImage: full) }
        return UIImage(cgImage: band)
    }
}

struct ThemeBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if Theme.vfd {
            VFDBackground()
        } else if let media = Theme.media {
            AnimatedBackground(source: .media(media), animated: Theme.animation)
                .overlay(Theme.veil(dark: scheme == .dark).opacity(max(Theme.mediaDim, 0.15)))
        } else if Theme.texture == .caustics {
            AnimatedBackground(source: .caustics(Theme.caustics), animated: Theme.animation)
        } else if let photo = Theme.photo {
            Image(uiImage: photo)
                .resizable()
                .scaledToFill()
                .overlay(Color.black.opacity(Theme.texture == nil ? min(max(Theme.spec.photoDim, 0), 0.8) : 0))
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
        if Theme.spec.space == true, Theme.photo == nil {
            Starfield(animated: Prefs.themeAnimation)
        }
    }
}

extension Theme {
    /// The veil over your own picture: dark under light letters, light under dark letters, so the letters
    /// always stand out whatever the picture is.
    static func veil(dark: Bool) -> Color {
        Color(uiColor: BackgroundMedia.veilColor(forLabel: spec.palette(dark: dark).label))
    }
}
