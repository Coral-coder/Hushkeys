import SwiftUI
import UIKit

/// Keyboard colours that follow the system light/dark look, close to Apple's own keyboard.
/// The keyboard's background is left clear so iOS draws its standard keyboard backdrop behind the keys.
enum Theme {
    private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }

    /// Letter and character keys.
    static let key = dynamic(light: .white, dark: UIColor(white: 0.42, alpha: 1))
    /// Shift, delete, 123, globe, return.
    static let special = dynamic(light: UIColor(red: 0.67, green: 0.70, blue: 0.74, alpha: 1),
                                 dark: UIColor(white: 0.27, alpha: 1))
    /// The thin shadow under each key.
    static let keyShadow = dynamic(light: UIColor(red: 0.53, green: 0.54, blue: 0.56, alpha: 1),
                                   dark: UIColor(white: 0, alpha: 0.55))
    static let label = dynamic(light: .black, dark: .white)
    static let secondaryLabel = dynamic(light: UIColor(white: 0.25, alpha: 0.75), dark: UIColor(white: 1, alpha: 0.6))
    /// Return key when the field names an action (Send, Go, Search...).
    static let action = UIColor.systemBlue
    static let swipeTrail = dynamic(light: UIColor.systemBlue.withAlphaComponent(0.45),
                                    dark: UIColor.systemTeal.withAlphaComponent(0.55))
    static let listening = UIColor.systemRed

    static let keyCorner: CGFloat = 6
}

extension Color {
    static let hkKey = Color(uiColor: Theme.key)
    static let hkSpecial = Color(uiColor: Theme.special)
    static let hkLabel = Color(uiColor: Theme.label)
    static let hkSecondary = Color(uiColor: Theme.secondaryLabel)
    static let hkShadow = Color(uiColor: Theme.keyShadow)
    static let hkListening = Color(uiColor: Theme.listening)
}
