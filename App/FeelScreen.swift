import SwiftUI
import UIKit

/// Key haptics and click sounds: on or off, strength and feel, which click, loudness and pitch.
struct FeelScreen: View {
    @State private var haptics = Prefs.haptics
    @State private var strength = Prefs.hapticStrength
    @State private var feel = Prefs.hapticFeel
    @State private var sounds = Prefs.sounds
    @State private var sound = Prefs.keySound
    @State private var volume = Prefs.keySoundVolume
    @State private var pitch = Prefs.keySoundPitch
    @State private var player = KeySounds()

    var body: some View {
        Form {
            Section {
                Toggle("Haptics", isOn: $haptics)
                    .onChange(of: haptics) { _, on in Prefs.haptics = on; if on { buzz() } }
                if haptics {
                    Picker("Feel", selection: $feel) {
                        ForEach(HapticFeel.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: feel) { _, value in Prefs.hapticFeel = value; buzz() }
                    LabeledContent("Strength") {
                        Slider(value: $strength, in: 0.2...1) { editing in
                            if !editing { Prefs.hapticStrength = strength; buzz() }
                        }
                    }
                }
            } header: {
                Text("Haptics")
            }

            Section {
                Toggle("Key sounds", isOn: $sounds)
                    .onChange(of: sounds) { _, on in Prefs.sounds = on; if on { click() } }
                if sounds {
                    Picker("Sound", selection: $sound) {
                        ForEach(KeySound.allCases) { Text($0.title).tag($0) }
                    }
                    .onChange(of: sound) { _, value in Prefs.keySound = value; click() }
                    if sound != .classic {
                        LabeledContent("Volume") {
                            Slider(value: $volume, in: 0.1...1) { editing in
                                if !editing { Prefs.keySoundVolume = volume; click() }
                            }
                        }
                        LabeledContent("Pitch") {
                            Slider(value: $pitch, in: 0.5...2) { editing in
                                if !editing { Prefs.keySoundPitch = pitch; click() }
                            }
                        }
                    }
                    Button("Play a sample") { click() }
                }
            } header: {
                Text("Sounds")
            } footer: {
                Text(sound == .classic
                     ? "Classic is Apple's own keyboard click, at your phone's volume. Pick another sound to set its volume and pitch."
                     : "Volume is a share of your phone's volume. Pitch is how high or low the click is. "
                        + "Key sounds never pause your music, and the silent switch mutes them, like Apple's.")
            }
        }
        .navigationTitle("Key feel and sounds")
    }

    private func buzz() {
        guard haptics else { return }
        let generator = UIImpactFeedbackGenerator(style: feel.style)
        generator.impactOccurred(intensity: CGFloat(strength))
    }

    private func click() {
        guard sounds else { return }
        player.reload()
        player.play(.letter)
    }
}
