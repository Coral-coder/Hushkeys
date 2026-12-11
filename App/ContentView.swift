import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var session: DictationSession
    @EnvironmentObject private var setup: KeyboardSetup

    @State private var startListening = Prefs.startListening
    @State private var swipeTyping = Prefs.swipeTyping
    @State private var swipeSensitivity = Prefs.swipeSensitivity
    @State private var t9Keypad = Prefs.t9Keypad
    @State private var autocorrect = Prefs.autocorrect
    @State private var likelyKeys = Prefs.likelyKeys
    @State private var autoCapitalize = Prefs.autoCapitalize
    @State private var smartPredictions = Prefs.smartPredictions
    @State private var doubleSpace = Prefs.doubleSpacePeriod
    @State private var sessionMinutes = Prefs.sessionMinutes
    @State private var stayReady = Prefs.stayReady
    @State private var bluetoothMic = Prefs.bluetoothMic
    @State private var jumpBack = Prefs.jumpBack
    @State private var micProblem = Prefs.keyboardMicProblem
    @State private var micProblemAt = Prefs.keyboardMicProblemAt
    @State private var micTrace = MicTrace.steps
    @State private var traceEndedSilently = MicTrace.endedSilently
    @State private var traceException = MicTrace.exception
    @State private var clearedLearning = false
    @State private var calibrationTaps = TouchCalibration.shared.totalSamples
    @State private var confirmCalibrationReset = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            List {
                if !setup.ready {
                    SetupCard()
                }
                if session.alive {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Listening", systemImage: "waveform")
                                .font(.title2.weight(.semibold))
                            Text(jumpBack
                                 ? "Sending you back to your app. If you're still here in a second, swipe right along the bottom edge."
                                 : "Swipe right along the bottom edge of the screen to go back to your app. "
                                   + "Your words will appear there as you speak.")
                                .font(.body)
                            Text(stayReady
                                 ? "Hushkeys now stays ready in the background, so the Talk button works without coming here. "
                                   + "The mic turns off when the keyboard closes and comes back when you tap Talk."
                                 : "The mic stays on while the keyboard is open and turns off when it closes.")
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
                    Text("There's no Lock Screen or Dynamic Island card. iOS expects one when recording starts this way, "
                         + "so a start from Control Center or the Action Button may stop on its own.")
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
                    NavigationLink {
                        VoiceScreen()
                    } label: {
                        LabeledContent("Your voice", value: Prefs.onlyMyVoice ? "Only you" : "Everyone")
                    }
                    NavigationLink {
                        SpeechModelsScreen()
                    } label: {
                        Text("Speech models")
                    }
                    NavigationLink {
                        StatsScreen()
                    } label: {
                        Text("Typing stats")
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
                    if swipeTyping {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Swipe sensitivity")
                            Slider(value: $swipeSensitivity, in: 0...1) {
                                Text("Swipe sensitivity")
                            } minimumValueLabel: {
                                Text("Firm").font(.caption)
                            } maximumValueLabel: {
                                Text("Light").font(.caption)
                            }
                            .onChange(of: swipeSensitivity) { _, value in Prefs.swipeSensitivity = value }
                            Text("Firm needs a longer slide before it reads a swipe, so taps that slip stay taps.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle("T9 keypad", isOn: $t9Keypad)
                        .onChange(of: t9Keypad) { _, on in Prefs.t9Keypad = on }
                    if t9Keypad {
                        Text("Letters on a phone keypad: press each key once and Hushkeys picks the word. The circle key steps to the next word.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Toggle("Autocorrect", isOn: $autocorrect)
                        .onChange(of: autocorrect) { _, on in Prefs.autocorrect = on }
                    Toggle("Read words from where fingers land", isOn: $likelyKeys)
                        .onChange(of: likelyKeys) { _, on in Prefs.likelyKeys = on }
                    if likelyKeys {
                        Text("The letter likeliest to come next reaches a little past its edge, never into another key's middle. When you press space, the word is read from where each finger landed and fixed if a far likelier word fits. The touch log shows every change.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Toggle("Smart predictions (Apple Intelligence)", isOn: $smartPredictions)
                        .onChange(of: smartPredictions) { _, on in Prefs.smartPredictions = on }
                    Toggle("Auto-capitalization", isOn: $autoCapitalize)
                        .onChange(of: autoCapitalize) { _, on in Prefs.autoCapitalize = on }
                    Toggle("Double space for a full stop", isOn: $doubleSpace)
                        .onChange(of: doubleSpace) { _, on in Prefs.doubleSpacePeriod = on }
                    NavigationLink("Key feel and sounds") { FeelScreen() }
                    NavigationLink("Heat map and calibration") { KeyboardMapsScreen() }
                    NavigationLink("Overlays, layout and helpers") { KeyboardExtrasScreen() }
                    NavigationLink("Languages") { LanguagesScreen() }
                    NavigationLink("Stickers and GIFs") { StickersScreen() }
                    LabeledContent("Touch calibration",
                                   value: calibrationTaps < 30 ? "Learning" : "Tuned from \(calibrationTaps.formatted()) taps")
                    Button("Reset touch calibration", role: .destructive) { confirmCalibrationReset = true }
                        .disabled(calibrationTaps == 0)
                        .confirmationDialog("Start touch calibration over?", isPresented: $confirmCalibrationReset,
                                            titleVisibility: .visible) {
                            Button("Reset calibration", role: .destructive) {
                                TouchCalibration.shared.reset()
                                calibrationTaps = 0
                            }
                        } message: {
                            Text("The keyboard forgets where your fingers usually land and learns it again as you type.")
                        }
                    Button(clearedLearning ? "Learned words cleared" : "Clear learned words", role: .destructive) {
                        try? FileManager.default.removeItem(at: Prefs.learnedWordsURL)
                        clearedLearning = true
                    }
                    .disabled(clearedLearning)
                }

                Section {
                    Toggle("Stay ready in the background", isOn: $stayReady)
                        .onChange(of: stayReady) { _, on in
                            Prefs.stayReady = on
                        }
                    Toggle("Jump back to my app", isOn: $jumpBack)
                        .onChange(of: jumpBack) { _, on in Prefs.jumpBack = on }
                } header: {
                    Text("Dictating through this app")
                } footer: {
                    Text("Stay ready keeps Hushkeys running with a hidden, zero-height Picture in Picture window, for when you start "
                         + "dictation from the Action Button or Control Center. The keyboard records by itself and never needs this. "
                         + "Jump back uses private iOS calls to return you to the app you were typing in. "
                         + "Neither would pass App Review; that's fine for a build just for the two of you.")
                }

                Section {
                    LabeledContent("Keyboard", value: setup.keyboardAdded ? "On" : "Not turned on yet")
                    LabeledContent("Full Access", value: setup.fullAccessOn ? "On" : "Not seen yet")
                    LabeledContent("Microphone", value: setup.micAllowed ? "Allowed" : "Not allowed")
                    LabeledContent("Speech recognition", value: setup.speechAllowed ? "Allowed" : "Not allowed")
                    LabeledContent("Speech model", value: setup.modelStatus)
                    if !micTrace.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(traceEndedSilently ? "The keyboard quit while starting the mic. Its last steps:"
                                                    : "The keyboard mic's last steps")
                                .font(.subheadline.weight(.semibold))
                            if let traceException { Text(traceException).foregroundStyle(.red) }
                            Text(micTrace.joined(separator: "\n"))
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                    Toggle("Use AirPods or Bluetooth mic", isOn: $bluetoothMic)
                        .onChange(of: bluetoothMic) { _, on in Prefs.bluetoothMic = on }
                    if let micProblem {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Why the keyboard's mic last didn't start")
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
                    Text("The keyboard records by itself through a tiny hidden web view, using Apple's on-device speech recognition, "
                         + "so you never leave the app you're typing in. The mic and the web view exist only while you dictate, "
                         + "so nothing runs and your music is left alone when the mic is off. A future iOS update could stop it working.")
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
                Section("Credits") {
                    Text("Word frequencies from wordfreq by Robyn Speer (CC BY-SA 4.0), checked against SCOWL by Kevin Atkinson.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Hushkeys")
            // The hidden Picture in Picture window starts from this layer, so it has to be on screen.
            .background(alignment: .topLeading) { PiPSource().frame(width: 369, height: 1).allowsHitTesting(false) }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                setup.refresh()
                micProblem = Prefs.keyboardMicProblem
                micProblemAt = Prefs.keyboardMicProblemAt
                micTrace = MicTrace.steps
                traceEndedSilently = MicTrace.endedSilently
                traceException = MicTrace.exception
                TouchCalibration.shared.reload()
                calibrationTaps = TouchCalibration.shared.totalSamples
            }
        }
    }
}

/// The first thing you see until the keyboard is ready: one button per step, in order, and each step ticks
/// itself off when you come back from Settings.
private struct SetupCard: View {
    @EnvironmentObject private var setup: KeyboardSetup

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Set up the keyboard")
                    .font(.title2.weight(.semibold))
                Text("Three steps, about a minute.")
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)

            step(1, done: setup.keyboardAdded && setup.fullAccessOn,
                 title: "Turn on Hushkeys and Full Access",
                 detail: "Tap the button, then tap Keyboards. Turn on Hushkeys, then turn on Allow Full Access.") {
                Button("Open Hushkeys in Settings") { setup.openSettings() }
                    .buttonStyle(.borderedProminent)
            }

            step(2, done: setup.micAllowed && setup.speechAllowed,
                 title: "Allow the mic and speech recognition",
                 detail: "The keyboard can't ask for these itself, so the app asks for it. Nothing leaves your iPhone.") {
                if setup.permissionsAsked && !(setup.micAllowed && setup.speechAllowed) {
                    Button("Turn them on in Settings") { setup.openSettings() }
                        .buttonStyle(.bordered)
                } else {
                    Button("Allow") { Task { await setup.askPermissions() } }
                        .buttonStyle(.bordered)
                }
            }

            step(3, done: setup.fullAccessOn,
                 title: "Switch to Hushkeys once",
                 detail: "In any text box, hold the globe key and pick Hushkeys. That lets this app see Full Access is on.") {
                EmptyView()
            }

            if !setup.keyboardAdded {
                Text("If Keyboards isn't on that Settings page, restart your iPhone and try again. iOS sometimes "
                     + "doesn't list a keyboard from a new TestFlight build until it restarts.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func step<Action: View>(_ number: Int, done: Bool, title: String, detail: String,
                                    @ViewBuilder action: () -> Action) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(title).font(.headline)
            } icon: {
                Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                    .foregroundStyle(done ? Color.green : Color.accentColor)
            }
            if !done {
                Text(detail).font(.subheadline)
                action()
            }
        }
        .padding(.vertical, 4)
    }
}
