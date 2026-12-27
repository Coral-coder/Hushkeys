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
                Toggle(isOn: $haptics) {
                    InfoLabel("Haptics", "When on, every key press gives a small tap you can feel. Off, the keys don't tap. On by default.")
                }
                    .onChange(of: haptics) { _, on in Prefs.haptics = on; if on { buzz() } }
                if haptics {
                    InfoLabel("Feel", "The kind of tap each key gives: Soft, Light, Medium or Firm. Light is the default.")
                    Picker("Feel", selection: $feel) {
                        ForEach(HapticFeel.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: feel) { _, value in Prefs.hapticFeel = value; buzz() }
                    LabeledContent {
                        Slider(value: $strength, in: 0.2...1) { editing in
                            if !editing { Prefs.hapticStrength = strength; buzz() }
                        }
                    } label: {
                        InfoLabel("Strength", "How hard each tap is, from faint at the left to strongest at the right. It's saved when you let go of the slider.")
                    }
                }
            } header: {
                Text("Haptics")
            }

            Section {
                Toggle(isOn: $sounds) {
                    InfoLabel("Key sounds", "When on, keys click as you type. The click follows your phone's volume, and the silent switch mutes it. On by default.")
                }
                    .onChange(of: sounds) { _, on in Prefs.sounds = on; if on { click() } }
                if sounds {
                    Picker(selection: $sound) {
                        ForEach(KeySound.allCases) { Text($0.title).tag($0) }
                    } label: {
                        InfoLabel("Sound", "Which click the keys make. Classic is Apple's own keyboard click and is the default. The other sounds are made on the phone, and only they let you set volume and pitch.")
                    }
                    .onChange(of: sound) { _, value in Prefs.keySound = value; click() }
                    if sound != .classic {
                        LabeledContent {
                            Slider(value: $volume, in: 0.1...1) { editing in
                                if !editing { Prefs.keySoundVolume = volume; click() }
                            }
                        } label: {
                            InfoLabel("Volume", "How loud the click is, as a share of your phone's volume, from 10 to 100 percent. Default is 70 percent.")
                        }
                        LabeledContent {
                            Slider(value: $pitch, in: 0.5...2) { editing in
                                if !editing { Prefs.keySoundPitch = pitch; click() }
                            }
                        } label: {
                            InfoLabel("Pitch", "How high or low the click is. The left end is an octave lower and the right end an octave higher. Default is the sound's own pitch.")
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
