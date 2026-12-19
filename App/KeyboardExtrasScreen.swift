import SwiftUI

/// Switches for the overlays on the keys, the layout, and the writing helpers. Every switch is saved in
/// the App Group, read by the keyboard when it next comes up, and kept across updates.
struct KeyboardExtrasScreen: View {
    @State private var split = Prefs.splitWanted
    @State private var oneHanded = Prefs.oneHanded
    @State private var keySize = Prefs.keySize
    @State private var clipboard = Prefs.clipboardTray
    @State private var diagnostics = Prefs.touchDiagnostics
    @State private var tone = Prefs.toneCheck
    @State private var replies = Prefs.replySuggestions
    @State private var emoji = Prefs.emojiSuggestions
    @State private var shake = Prefs.shakeToUndo
    @State private var translate = Prefs.translateTarget
    @State private var slimCount = Prefs.keyboardSizes.count
    @State private var edge = Prefs.edgeToEdge
    @State private var edgeLog = Prefs.edgeLog
    @State private var health = KeyboardHealth.log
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
                Toggle(DuoScreen.isDuo ? "Split keyboard when sideways or open" : "Split keyboard when sideways", isOn: $split)
                    .onChange(of: split) { _, on in Prefs.splitWanted = on }
                Picker("One-handed", selection: $oneHanded) {
                    ForEach(OneHanded.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: oneHanded) { _, value in Prefs.oneHanded = value }
                Picker("Key size", selection: $keySize) {
                    Text("Standard").tag(0)
                    Text("Bigger").tag(1)
                    Text("Biggest").tag(2)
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
                Toggle("Draw over the top and bottom strips", isOn: $edge)
                    .onChange(of: edge) { _, on in Prefs.edgeToEdge = on }
                Toggle("Fade into the strips", isOn: $blend)
                    .onChange(of: blend) { _, on in Prefs.blendEdges = on }
                Toggle("Vignette", isOn: $vignette)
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
                Text("App build \(KeyboardHealth.build), keyboard last ran build \(KeyboardHealth.keyboardBuild ?? "unknown")")
                    .font(.footnote)
                if health.isEmpty {
                    Text("Nothing yet. If the keyboard ever closes by itself, what it was doing shows here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(health.reversed().enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            } header: {
                Text("Keyboard health")
            } footer: {
                Text("iOS doesn't send a crash report when a keyboard closes by itself, so Hushkeys notes what it was doing and how much memory it had. Newest first. Stays on this iPhone.")
            }

            Section {
                Toggle("Touch diagnostics above the keys", isOn: $diagnostics)
                    .onChange(of: diagnostics) { _, on in Prefs.touchDiagnostics = on }
                NavigationLink("Touch log") { TouchLogScreen() }
            } footer: {
                Text("A test mode. Every press is written to the touch log, and the strip above the keys shows it live in place of suggestions: the key, how late it reached the keyboard (lag), how long your finger was down (held), where it landed from the key's middle (off, in keys across and rows down), and whether the app shows it. Lines marked MISS? typed nothing, came late, or went somewhere you might not have meant. Takes effect the next time the keyboard comes up. The log keeps the keys you pressed and the words autocorrect changed, stays on this iPhone, and never includes password fields.")
            }

            Section {
                Toggle("Clipboard tray", isOn: $clipboard)
                    .onChange(of: clipboard) { _, on in Prefs.clipboardTray = on }
                Toggle("Suggested replies", isOn: $replies)
                    .onChange(of: replies) { _, on in Prefs.replySuggestions = on }
                Toggle("Tone check", isOn: $tone)
                    .onChange(of: tone) { _, on in Prefs.toneCheck = on }
                Toggle("Emoji for words", isOn: $emoji)
                    .onChange(of: emoji) { _, on in Prefs.emojiSuggestions = on }
                Toggle("Shake to undo", isOn: $shake)
                    .onChange(of: shake) { _, on in Prefs.shakeToUndo = on }
                Picker("Translate to", selection: $translate) {
                    ForEach(QuickTranslatorLanguages.list, id: \.code) { Text($0.name).tag($0.code) }
                }
                .onChange(of: translate) { _, code in Prefs.translateTarget = code }
            } header: {
                Text("Helpers")
            } footer: {
                Text("All on this iPhone. Replies and tone check use Apple Intelligence; translate only uses languages already downloaded to this iPhone for Apple's Translate. The clipboard tray keeps the last 20 things you copied, and skips passwords from password managers.")
            }
        }
        .navigationTitle("Keys and helpers")
        .onAppear {
            edgeLog = Prefs.edgeLog
            health = KeyboardHealth.log
        }
    }
}

/// The two overlay switches, also shown on the Themes screen.
struct OverlayToggles: View {
    @State private var heat = Prefs.heatOverlay
    @State private var aim = Prefs.aimOverlay
    @State private var atFinger = Prefs.heatAtFinger

    var body: some View {
        Toggle("Live heat map", isOn: $heat)
            .onChange(of: heat) { _, on in Prefs.heatOverlay = on }
        Toggle("Heat where the finger lands", isOn: $atFinger)
            .onChange(of: atFinger) { _, on in Prefs.heatAtFinger = on }
        Toggle("Live calibration dots", isOn: $aim)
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
