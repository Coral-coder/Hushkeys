import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var session: DictationSession
    @EnvironmentObject private var setup: KeyboardSetup

    @State private var startListening = Prefs.startListening
    @State private var swipeTyping = Prefs.swipeTyping
    @State private var autocorrect = Prefs.autocorrect
    @State private var autoCapitalize = Prefs.autoCapitalize
    @State private var doubleSpace = Prefs.doubleSpacePeriod
    @State private var haptics = Prefs.haptics
    @State private var sounds = Prefs.sounds
    @State private var recordInKeyboard = Prefs.recordInKeyboard
    @State private var sessionMinutes = Prefs.sessionMinutes
    @State private var micProblem = Prefs.keyboardMicProblem
    @State private var micProblemAt = Prefs.keyboardMicProblemAt
    @State private var clearedLearning = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            List {
                if session.alive {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Listening", systemImage: "waveform")
                                .font(.title2.weight(.semibold))
                            Text("Swipe right along the bottom edge of the screen to go back to your app. "
                                 + "Your words will appear there as you speak.")
                                .font(.body)
                            Text("iOS doesn't let keyboards send you back on their own, so this one swipe is yours. "
                                 + "The mic stays on while the keyboard is open and turns off when it closes.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section {
                    Text("Turn the mic on from Control Center or the Action Button and the keyboard's Talk button works without this app opening.")
                    Text("Control Center: swipe down from the top right, tap +, Add a Control, then Hushkeys.")
                        .font(.footnote)
                    Text("Action Button: Settings > Action Button, swipe to Controls, then Start Hushkeys.")
                        .font(.footnote)
                    Text("Back Tap or Siri: \"Start Hushkeys\" is in the Shortcuts app.")
                        .font(.footnote)
                    Text("A Hushkeys card on the Lock Screen and Dynamic Island shows while the mic is ready. Tap Stop there to turn it off.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Start without opening the app")
                }
                Section {
                    NavigationLink {
                        ThemeScreen()
                    } label: {
                        LabeledContent("Theme", value: Prefs.currentTheme.name)
                    }
                }

                Section("When the keyboard opens") {
                    Picker("Microphone", selection: $startListening) {
                        ForEach(StartListening.allCases) { Text($0.title).tag($0) }
                    }
                    .onChange(of: startListening) { _, value in Prefs.startListening = value }
                    Text("Keys or voice strip: it opens the way you last left it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Typing") {
                    Toggle("Swipe typing", isOn: $swipeTyping)
                        .onChange(of: swipeTyping) { _, on in Prefs.swipeTyping = on }
                    Toggle("Autocorrect", isOn: $autocorrect)
                        .onChange(of: autocorrect) { _, on in Prefs.autocorrect = on }
                    Toggle("Auto-capitalization", isOn: $autoCapitalize)
                        .onChange(of: autoCapitalize) { _, on in Prefs.autoCapitalize = on }
                    Toggle("Double space for a full stop", isOn: $doubleSpace)
                        .onChange(of: doubleSpace) { _, on in Prefs.doubleSpacePeriod = on }
                    Toggle("Haptic feedback", isOn: $haptics)
                        .onChange(of: haptics) { _, on in Prefs.haptics = on }
                    Toggle("Key sounds", isOn: $sounds)
                        .onChange(of: sounds) { _, on in Prefs.sounds = on }
                    Button(clearedLearning ? "Learned words cleared" : "Clear learned words", role: .destructive) {
                        try? FileManager.default.removeItem(at: Prefs.learnedWordsURL)
                        clearedLearning = true
                    }
                    .disabled(clearedLearning)
                }

                Section {
                    Toggle("Record in the keyboard", isOn: $recordInKeyboard)
                        .onChange(of: recordInKeyboard) { _, on in Prefs.recordInKeyboard = on }
                    LabeledContent("Microphone", value: setup.micAllowed ? "Allowed" : "Not allowed")
                    LabeledContent("Speech model", value: setup.modelStatus)
                    if let micProblem {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Why the keyboard last opened this app")
                                .font(.subheadline.weight(.semibold))
                            Text(micProblem)
                            if let micProblemAt {
                                Text(micProblemAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Keyboard dictation")
                } footer: {
                    Text("Experimental. The keyboard records through a hidden web view, so you don't leave the app you're in, and the mic is on only while you dictate. It uses Apple's on-device speech model. If it can't start, the keyboard opens Hushkeys instead. A future iOS update may stop it working.")
                }

                Section("Fallback: dictating through this app") {
                    Text("The mic turns off about \(Int(DictationSession.keyboardGrace)) seconds after the keyboard closes, "
                         + "or after \(sessionMinutes) quiet minutes if you started it from Control Center and never opened the keyboard. "
                         + "The speech model stays loaded while iOS keeps this app in memory, so the next dictation starts faster.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    LabeledContent("Parakeet model", value: session.modelReady ? "Ready" : "Downloading…")
                    LabeledContent("Session", value: session.alive ? "On" : "Off")
                    LabeledContent("Now", value: session.phase.rawValue.capitalized)
                    Button(session.alive ? "End session" : "Start session") {
                        if session.alive { session.endSession() } else { Task { await session.startSession() } }
                    }
                }
                if !session.lastText.isEmpty {
                    Section("Last dictation") { Text(session.lastText).textSelection(.enabled) }
                }
                if let error = session.errorText {
                    Section("Problem") { Text(error).foregroundStyle(.red) }
                }
                Section("Set up the keyboard") {
                    Text("1. Settings > General > Keyboard > Keyboards > Add New Keyboard > Hushkeys")
                    Text("2. Tap Hushkeys and turn on Allow Full Access")
                    Text("3. In any app, switch to Hushkeys with the globe key and just talk. Your words appear as you speak.")
                }
                Section("Credits") {
                    Text("Word frequencies from wordfreq by Robyn Speer (CC BY-SA 4.0), checked against SCOWL by Kevin Atkinson.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Hushkeys")
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                micProblem = Prefs.keyboardMicProblem
                micProblemAt = Prefs.keyboardMicProblemAt
            }
        }
    }
}
