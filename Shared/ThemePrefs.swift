import Foundation

/// Theme settings added with background pictures and the Pool Light theme. Each one is its own key in the
/// App Group with a default, so an update never resets them.
extension Prefs {
    // MARK: Background picture over any theme

    /// Show your own picture or GIF behind the keys, whichever theme is chosen. The theme keeps its key colours.
    static var backgroundOverride: Bool {
        get { defaults.object(forKey: "backgroundOverride") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "backgroundOverride") }
    }

    /// How much the picture is veiled so the letters stay readable, 0 to 0.8.
    static var backgroundDim: Double {
        get { min(max(defaults.object(forKey: "backgroundDim") as? Double ?? 0.4, 0), 0.8) }
        set { defaults.set(min(max(newValue, 0), 0.8), forKey: "backgroundDim") }
    }

    /// Changes each time a new picture is saved, so the keyboard knows to load it again.
    static var backgroundStamp: Double {
        get { defaults.object(forKey: "backgroundStamp") as? Double ?? 0 }
        set { defaults.set(newValue, forKey: "backgroundStamp") }
    }

    /// Where the prepared picture lives: `info.json` and small JPEG frames. See `BackgroundMedia`.
    static var backgroundFolder: URL { themeGroupFile("theme-background") }

    // MARK: Pool Light

    /// Pool floor colour, "#RRGGBB".
    static var causticsWaterColor: String {
        get { defaults.string(forKey: "causticsWaterColor") ?? CausticsLook.standard.water }
        set { defaults.set(newValue, forKey: "causticsWaterColor") }
    }

    /// Pool floor brightness, 0.2 to 1.6. 1 is the colour as picked.
    static var causticsWaterBrightness: Double {
        get { min(max(defaults.object(forKey: "causticsWaterBrightness") as? Double ?? CausticsLook.standard.waterBrightness, 0.2), 1.6) }
        set { defaults.set(min(max(newValue, 0.2), 1.6), forKey: "causticsWaterBrightness") }
    }

    /// Colour of the rippling light, "#RRGGBB".
    static var causticsLightColor: String {
        get { defaults.string(forKey: "causticsLightColor") ?? CausticsLook.standard.light }
        set { defaults.set(newValue, forKey: "causticsLightColor") }
    }

    /// Brightness of the rippling light, 0 to 1.
    static var causticsLightBrightness: Double {
        get { min(max(defaults.object(forKey: "causticsLightBrightness") as? Double ?? CausticsLook.standard.lightBrightness, 0), 1) }
        set { defaults.set(min(max(newValue, 0), 1), forKey: "causticsLightBrightness") }
    }

    static var causticsLook: CausticsLook {
        get {
            CausticsLook(water: causticsWaterColor, waterBrightness: causticsWaterBrightness,
                         light: causticsLightColor, lightBrightness: causticsLightBrightness)
        }
        set {
            causticsWaterColor = newValue.water
            causticsWaterBrightness = newValue.waterBrightness
            causticsLightColor = newValue.light
            causticsLightBrightness = newValue.lightBrightness
        }
    }

    /// A file in the App Group (Prefs' own helper is private to Prefs.swift).
    static func themeGroupFile(_ name: String) -> URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(name)
    }
}
