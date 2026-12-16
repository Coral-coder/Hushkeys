import AudioToolbox
import UIKit

/// Key haptics and click sounds. Both need Full Access in a keyboard, and both are set in the app:
/// haptics on or off, how strong and how they feel; sounds on or off, which click, how loud and its pitch.
@MainActor
final class Feedback {
    /// Made with the saved feel, matching `feel` below: `reload()` only rebuilds it when the feel changes.
    private var impact = UIImpactFeedbackGenerator(style: Prefs.hapticFeel.style)
    private let tick = UISelectionFeedbackGenerator()
    private let sounds = KeySounds()
    private var hapticsOn = Prefs.haptics
    private var soundsOn = Prefs.sounds
    private var strength = CGFloat(Prefs.hapticStrength)
    private var feel = Prefs.hapticFeel

    /// Re-reads the settings; called each time the keyboard comes up.
    func reload() {
        hapticsOn = Prefs.haptics
        soundsOn = Prefs.sounds
        strength = CGFloat(Prefs.hapticStrength)
        if feel != Prefs.hapticFeel {
            feel = Prefs.hapticFeel
            impact = UIImpactFeedbackGenerator(style: feel.style)
        }
        if hapticsOn { impact.prepare() }
        if soundsOn { sounds.reload() }
    }

    func keyDown(_ kind: KeyKind) {
        if hapticsOn { impact.impactOccurred(intensity: strength); impact.prepare() }
        guard soundsOn else { return }
        switch kind {
        case .delete: sounds.play(.delete)
        case .letter, .text: sounds.play(.letter)
        default: sounds.play(.other)
        }
    }

    /// A light tick for each step of cursor moves and long-press choices.
    func step() {
        if hapticsOn { tick.selectionChanged() }
    }
}
