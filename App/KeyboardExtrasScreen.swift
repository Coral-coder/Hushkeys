import SwiftUI

/// Switches for the overlays on the keys, the layout, and the writing helpers. Every switch is saved in
/// the App Group, read by the keyboard when it next comes up, and kept across updates.
struct KeyboardExtrasScreen: View {
    @State private var split = Prefs.splitWanted
    @State private var oneHanded = Prefs.oneHanded
    @State private var keySize = Prefs.keySize
    @State private var clipboard = Prefs.clipboardTray
    @State private var tone = Prefs.toneCheck
    @State private var replies = Prefs.replySuggestions
    @State private var emoji = Prefs.emojiSuggestions
    @State private var emojiRow = Prefs.emojiRow
    @State private var emojiRowCount = Prefs.emojiRowCount
    @State private var shake = Prefs.shakeToUndo
    @State private var translate = Prefs.translateTarget
    @State private var slimCount = Prefs.keyboardSizes.count
    @State private var edge = Prefs.edgeToEdge
    @State private var edgeLog = Prefs.edgeLog
    @State private var blend = Prefs.blendEdges
    @State private var vignette = Prefs.vignette
    @State private var vignetteStrength = Prefs.vignetteStrength

    var body: some View {
        Form {
            Section {
                OverlayToggles()
            } header: {
                Text("On the keys")
            } footer: {
                Text("Both work in every theme and use the theme's own colours. The Thermal theme always shows the heat map. Counts and calibration stay on this iPhone.")
            }

            Section {
                Toggle(isOn: $split) {
                    InfoLabel(DuoScreen.isDuo ? "Split keyboard when sideways or open" : "Split keyboard when sideways",
                              DuoScreen.isDuo
                                ? "When on, the keys split down the middle when the phone is sideways or open. Off by default on the Duo."
                                : "When on, the keys split down the middle when the phone is sideways. On by default.")
                }
                    .onChange(of: split) { _, on in Prefs.splitWanted = on }
                Picker(selection: $oneHanded) {
                    ForEach(OneHanded.allCases) { Text($0.title).tag($0) }
                } label: {
                    InfoLabel("One-handed", "Left hand or Right hand narrows the keys and moves them to that side, with buttons on the other side to switch sides or go back to full width. It only applies with the phone upright. Off by default.")
                }
                .onChange(of: oneHanded) { _, value in Prefs.oneHanded = value }
                Picker(selection: $keySize) {
                    Text("Smaller").tag(0)
                    Text("Standard").tag(1)
                    Text("Bigger").tag(2)
                } label: {
                    InfoLabel("Key size", "How big the keys are. Bigger makes the rows taller and the gaps between keys narrower; Smaller makes them shorter with wider gaps. Standard is the default.")
                }
                .onChange(of: keySize) { _, value in Prefs.keySize = value }
                LabeledContent("Slim keyboard", value: slimCount == 0 ? "Nowhere yet" : "\(slimCount) place\(slimCount == 1 ? "" : "s")")
                if slimCount > 0 {
                    Button("Make every place full size again") {
                        Prefs.keyboardSizes = [:]
                        slimCount = 0
                    }
                }
            } header: {
                Text("Layout")
            } footer: {
                Text("To make the keyboard slim (no number row) somewhere, open the panel with the arrow at the top left of the keys, then Tools. iOS no longer tells keyboards which app they're in, so the choice is remembered for that kind of text field instead.")
            }

            Section {
                Toggle(isOn: $edge) {
                    InfoLabel("Draw over the top and bottom strips", "When on, the theme draws past the keys, over the strips iOS adds above and below them. It's an experiment: turn it off if anything looks wrong. On by default.")
                }
                    .onChange(of: edge) { _, on in Prefs.edgeToEdge = on }
                Toggle(isOn: $blend) {
                    InfoLabel("Fade into the strips", "When on, the theme fades into the strips iOS draws above and below the keyboard, so there's no hard edge. On by default.")
                }
                    .onChange(of: blend) { _, on in Prefs.blendEdges = on }
                Toggle(isOn: $vignette) {
                    InfoLabel("Vignette", "When on, the theme fades out toward the keyboard's edges and corners in a soft oval. The Soft to Strong slider sets how much. Off by default.")
                }
                    .onChange(of: vignette) { _, on in Prefs.vignette = on }
                if vignette {
                    HStack {
                        Text("Soft")
                        Slider(value: $vignetteStrength, in: 0...1)
                            .onChange(of: vignetteStrength) { _, v in Prefs.vignetteStrength = v }
                        Text("Strong")
                    }
                    .font(.footnote)
                }
                if edgeLog.isEmpty {
                    Text("Open the keyboard once, then come back here to see what it found.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(edgeLog.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            } header: {
                Text("Edge to edge (experiment)")
            } footer: {
                Text("Lets the theme draw past the keys, over the strips iOS adds above and below them. These lines say what the keyboard found last time, so we can tell what iOS allows on this iPhone.")
            }

            Section {
                Toggle(isOn: $clipboard) {
                    InfoLabel("Clipboard tray", "When on, the keyboard keeps the last 20 things you copied, on this iPhone only, and skips passwords from password managers. It needs Full Access. Suggested replies in the suggestion bar use it too. On by default.")
                }
                    .onChange(of: clipboard) { _, on in Prefs.clipboardTray = on }
                Toggle(isOn: $replies) {
                    InfoLabel("Suggested replies", "When on, the keyboard offers replies made by Apple Intelligence on this iPhone, in the pull-up panel, and in the suggestion bar when the box is empty and you copied a message in the last five minutes. On by default.")
                }
                    .onChange(of: replies) { _, on in Prefs.replySuggestions = on }
                Toggle(isOn: $tone) {
                    InfoLabel("Tone check", "When on, the keyboard flags a message that may read sharper than you mean and offers a softer version. Uses Apple Intelligence on this iPhone. On by default.")
                }
                    .onChange(of: tone) { _, on in Prefs.toneCheck = on }
                Toggle(isOn: $emoji) {
                    InfoLabel("Emoji for words", "When on, the suggestion bar offers an emoji for words like lol or pizza. On by default.")
                }
                    .onChange(of: emoji) { _, on in Prefs.emojiSuggestions = on }
                Toggle(isOn: $emojiRow) {
                    InfoLabel("Emoji row", "When on, a row of the emoji you type most sits above the letters, and a tap types one. Hushkeys counts them on this iPhone only. The row shows once you've typed an emoji, and its order updates each time the keyboard opens. On by default.")
                }
                    .onChange(of: emojiRow) { _, on in Prefs.emojiRow = on }
                Picker(selection: $emojiRowCount) {
                    ForEach([6, 8, 10, 12], id: \.self) { Text("\($0)").tag($0) }
                } label: {
                    InfoLabel("Emoji in the row", "How many emoji the emoji row holds. 8 by default.")
                }
                .disabled(!emojiRow)
                .onChange(of: emojiRowCount) { _, count in Prefs.emojiRowCount = count }
                Toggle(isOn: $shake) {
                    InfoLabel("Shake to undo", "When on, shaking the phone takes back the last thing the keyboard typed. On by default.")
                }
                    .onChange(of: shake) { _, on in Prefs.shakeToUndo = on }
                Picker(selection: $translate) {
                    ForEach(QuickTranslatorLanguages.list, id: \.code) { Text($0.name).tag($0.code) }
                } label: {
                    InfoLabel("Translate to", "The language quick translate in the keyboard turns your text into. German by default. It only works for languages already downloaded to this iPhone for Apple's Translate.")
                }
                .onChange(of: translate) { _, code in Prefs.translateTarget = code }
            } header: {
                Text("Helpers")
            } footer: {
                Text("All on this iPhone. Replies and tone check use Apple Intelligence; translate only uses languages already downloaded to this iPhone for Apple's Translate. The clipboard tray keeps the last 20 things you copied, and skips passwords from password managers.")
            }
        }
        .navigationTitle("Keys, layout and helpers")
        .onAppear {
            edgeLog = Prefs.edgeLog
        }
    }
}

/// The two overlay switches, also shown on the Themes screen.
struct OverlayToggles: View {
    @State private var heat = Prefs.heatOverlay
    @State private var aim = Prefs.aimOverlay
    @State private var atFinger = Prefs.heatAtFinger

    var body: some View {
        Toggle(isOn: $heat) {
            InfoLabel("Live heat map", "When on, each key is tinted by how often you press it, live as you type, in the theme's colours. Off by default.")
        }
            .onChange(of: heat) { _, on in Prefs.heatOverlay = on }
        Toggle(isOn: $atFinger) {
            InfoLabel("Heat where the finger lands", "When on, the heat map glows at the spots where your finger landed instead of filling the whole key. It only shows while Live heat map is on. Off by default.")
        }
            .onChange(of: atFinger) { _, on in Prefs.heatAtFinger = on }
        Toggle(isOn: $aim) {
            InfoLabel("Live calibration dots", "When on, each letter shows a dot where you really hit it, and the dot moves as calibration learns. Off by default.")
        }
            .onChange(of: aim) { _, on in Prefs.aimOverlay = on }
    }
}

/// The languages quick translate offers in the keyboard, German first. Kept in step with QuickTranslator.
enum QuickTranslatorLanguages {
    static let list: [(name: String, code: String)] = [
        ("Deutsch (German)", "de"), ("Español (Spanish)", "es"), ("Français (French)", "fr"),
        ("Italiano (Italian)", "it"), ("Português (Portuguese)", "pt-BR"), ("日本語 (Japanese)", "ja"),
        ("한국어 (Korean)", "ko"), ("简体中文 (Chinese, Simplified)", "zh-Hans"), ("العربية (Arabic)", "ar"),
        ("Русский (Russian)", "ru"), ("Nederlands (Dutch)", "nl"), ("Polski (Polish)", "pl"),
        ("Türkçe (Turkish)", "tr"), ("Українська (Ukrainian)", "uk"), ("हिन्दी (Hindi)", "hi"),
        ("Tiếng Việt (Vietnamese)", "vi"), ("ไทย (Thai)", "th"), ("Bahasa Indonesia (Indonesian)", "id"),
    ]
}
