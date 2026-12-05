import AudioToolbox
import UIKit

/// Key haptics and click sounds. Both need Full Access in a keyboard, and both can be turned off in the app.
@MainActor
final class Feedback {
    private let impact = UIImpactFeedbackGenerator(style: .light)
    private let tick = UISelectionFeedbackGenerator()
    private var hapticsOn = Prefs.haptics
    private var soundsOn = Prefs.sounds

    /// Re-reads the settings; called each time the keyboard comes up.
    func reload() {
        hapticsOn = Prefs.haptics
        soundsOn = Prefs.sounds
        if hapticsOn { impact.prepare() }
    }

    func keyDown(_ kind: KeyKind) {
        if hapticsOn { impact.impactOccurred(intensity: 0.65); impact.prepare() }
        guard soundsOn else { return }
        // The same system sounds Apple's keyboard uses: click, delete, and modifier.
        switch kind {
        case .delete: AudioServicesPlaySystemSound(1155)
        case .letter, .text: AudioServicesPlaySystemSound(1104)
        default: AudioServicesPlaySystemSound(1156)
        }
    }

    /// A light tick for each step of cursor moves and long-press choices.
    func step() {
        if hapticsOn { tick.selectionChanged() }
    }
}
