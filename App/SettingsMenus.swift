import SwiftUI

/// Typing: swipe, T9, autocorrect and the other typing switches, and the languages and stickers screens.
struct TypingSettingsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var swipeTyping = Prefs.swipeTyping
    @State private var swipeSensitivity = Prefs.swipeSensitivity
    @State private var t9Keypad = Prefs.t9Keypad
    @State private var autocorrectStrength = Prefs.autocorrectStrength
    @State private var touchCorrection = Prefs.touchCorrection
    @State private var adaptiveKeys = Prefs.adaptiveKeys
    @State private var gooLimit = Prefs.gooLimit
    @State private var gooNextLetter = Prefs.gooNextLetter
    @State private var gooMisses = Prefs.gooMisses
    @State private var gooMelt = Prefs.gooMelt
    @State private var gooRound = Prefs.gooRound
    @State private var touchAreaShadows = Prefs.touchAreaShadows
    @State private var pauseFixSeconds = Prefs.pauseFixSeconds
    @State private var contextHours = Prefs.contextHours
    @State private var realWordFixBar = Prefs.realWordFixBar
    @State private var typoCutoff = Prefs.typoCutoff
    @State private var squareHitWeight = Prefs.squareHitWeight
    @State private var aimWeight = Prefs.aimWeight
    @State private var gooShrinkLimit = Prefs.gooShrinkLimit
    @State private var aimShiftShare = Prefs.aimShiftShare
    @State private var aimShiftCap = Prefs.aimShiftCap
    @State private var fixesToContext = Prefs.fixesToContext
    @State private var besideTouching = Prefs.besideTouching
    @State private var autoTune = Prefs.autoTune
    @State private var autoTuneLast = Prefs.autoTuneLast
    @State private var confirmProfileReset = false
    @State private var askSettingsReset = false
    @State private var profileReset = false
    @State private var ownWordUses = Prefs.ownWordUses
    @State private var fixDigitInWord = Prefs.fixDigitInWord
    @State private var autoCapitalize = Prefs.autoCapitalize
    @State private var smartPredictions = Prefs.smartPredictions
    @State private var doubleSpace = Prefs.doubleSpacePeriod

    var body: some View {
        List {
            Section {
                Toggle("Tune itself as I type", isOn: $autoTune)
                    .onChange(of: autoTune) { _, on in Prefs.autoTune = on }
                    .confirmationDialog("Put every setting back to its default too?", isPresented: $askSettingsReset,
                                        titleVisibility: .visible) {
                        Button("Reset settings too", role: .destructive) {
                            TypingProfile.reset(settingsToo: true)
                            profileReset = true
                            // Every switch on this screen showed the old settings: back out so they're read again.
                            dismiss()
                        }
                        Button("Keep my settings", role: .cancel) { profileReset = true }
                    } message: {
                        Text("Your languages, your own theme photo and your Giphy key stay either way.")
                    }
                if !autoTuneLast.isEmpty {
                    LabeledContent("Last change", value: autoTuneLast)
                }
                Button(profileReset ? "Typing profile reset" : "Reset my typing profile", role: .destructive) {
                    confirmProfileReset = true
                }
                .disabled(profileReset)
                .confirmationDialog("Start over from a plain keyboard?", isPresented: $confirmProfileReset,
                                    titleVisibility: .visible) {
                    Button("Reset typing profile", role: .destructive) {
                        TypingProfile.reset(settingsToo: false)
                        autoTuneLast = ""
                        // The second question waits for this one to close, or iOS won't show it.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { askSettingsReset = true }
                    }
                } message: {
                    Text("Hushkeys forgets everything it learned from your typing: where you hit each key, the heat map, grown and shrunk keys, fixes it learned from, your learned words and your recent typing. This can't be undone.")
                }
            } header: {
                Text("Your typing profile")
            } footer: {
                Text("Tune itself as I type: every 300 letters, Hushkeys looks at how often you backed out of a fix, fixed a key that was predicted, or fixed a key you missed, and moves one setting a small step that way, such as how far keys grow, how heavily your usual spot counts, or the touch correction and autocorrect strength. Each change shows in these settings and in the touch log. Off, your settings stay as you set them. Everything stays on this iPhone.")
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
                Picker("Autocorrect", selection: $autocorrectStrength) {
                    Text("Off").tag(0)
                    Text("Light").tag(1)
                    Text("Strong").tag(2)
                }
                .onChange(of: autocorrectStrength) { _, level in Prefs.autocorrectStrength = level }
                Text(["Words stay exactly as typed. Fixes show above the keys to tap.",
                      "Only fixes a word that isn't a word, and only when one fix is clear. Real words, your words, names and anything with a number stay as typed.",
                      "Also swaps short rare words and joined words, as before. Anything with a number still stays as typed."][autocorrectStrength])
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker("Touch correction", selection: $touchCorrection) {
                    Text("Off").tag(0)
                    Text("Light").tag(1)
                    Text("Strong").tag(2)
                }
                .onChange(of: touchCorrection) { _, level in Prefs.touchCorrection = level }
                Text(["Every press types the key drawn under your finger.",
                      "Letters follow where you usually aim, a little. Every other key is the one under your finger.",
                      "Also lets the likeliest next letter reach past its edge, reads the space bar's and number row's edges as the key above or below, and fixes words from where your fingers landed."][touchCorrection])
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker("Fix while typing", selection: $pauseFixSeconds) {
                    Text("Off").tag(0.0)
                    Text("After 0.5 s").tag(0.5)
                    Text("After 1 s").tag(1.0)
                    Text("After 1.5 s").tag(1.5)
                    Text("After 2 s").tag(2.0)
                    Text("After 3 s").tag(3.0)
                }
                .onChange(of: pauseFixSeconds) { _, value in Prefs.pauseFixSeconds = value }
                Text("When you stop typing this long, the word you're on gets the fix it would get on the space, without a space. Backspace right after puts it back.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker("Real word fixed by the next word", selection: $realWordFixBar) {
                    Text("10 times likelier").tag(1)
                    Text("100 times likelier").tag(2)
                    Text("1000 times likelier").tag(3)
                }
                .onChange(of: realWordFixBar) { _, value in Prefs.realWordFixBar = value }
                Text("How much likelier the fix has to be, with the word after it, before a real word you typed changes (fir correction to for correction). Your own words, names and anything with a number never change.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker("Square hits", selection: $squareHitWeight) {
                    Text("Don't count").tag(0.0)
                    Text("Count some").tag(0.75)
                    Text("Count strongly").tag(1.5)
                }
                .onChange(of: squareHitWeight) { _, value in Prefs.squareHitWeight = value }
                Text("A letter your finger hit squarely (against where you usually hit that key) is most likely the one you meant, so autocorrect is slower to change it. A tap off the key's middle is more likely a slip.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker("Where you usually hit each key", selection: $aimWeight) {
                    Text("Counts as before").tag(1.0)
                    Text("Counts heavily").tag(1.5)
                    Text("Counts most").tag(2.0)
                }
                .onChange(of: aimWeight) { _, value in Prefs.aimWeight = value }
                Text("Every tap is measured from the spot you usually hit on each key. The heavier this counts, the more where your finger landed decides what you meant, against how likely the words are.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker("New words become yours after", selection: $ownWordUses) {
                    Text("2 uses").tag(2)
                    Text("3 uses").tag(3)
                    Text("5 uses").tag(5)
                    Text("10 uses").tag(10)
                }
                .onChange(of: ownWordUses) { _, value in Prefs.ownWordUses = value }
                Text("A word the dictionary doesn't have is left alone once you've typed it this many times without fixing it. A word you put back after autocorrect changed it is yours right away.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Toggle("Fix a number typed inside a word", isOn: $fixDigitInWord)
                    .onChange(of: fixDigitInWord) { _, on in Prefs.fixDigitInWord = on }
                Picker("Typo model", selection: $typoCutoff) {
                    Text("Flags more words").tag(-0.5)
                    Text("Median").tag(0.0)
                    Text("Flags fewer words").tag(0.5)
                }
                .onChange(of: typoCutoff) { _, value in Prefs.typoCutoff = value }
                Text("Where the letter model calls a word unusual enough to look at again once the next word is in. Median: more surprising than the median real word.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Stepper(value: $contextHours, in: 1...168) {
                    Text("Keep recent typing for \(contextHours) h")
                }
                .onChange(of: contextHours) { _, value in Prefs.contextHours = value }
                Text("Words you typed lately, kept on the phone in a file that can't be read while the phone is locked, so fixes and suggestions follow what you're writing about. Never from passwords, links or email addresses. Older words are deleted.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Toggle("Touch areas warp to how you type", isOn: $adaptiveKeys)
                    .onChange(of: adaptiveKeys) { _, on in Prefs.adaptiveKeys = on }
                if adaptiveKeys {
                    Toggle("Likely next letter swells", isOn: $gooNextLetter)
                        .onChange(of: gooNextLetter) { _, on in Prefs.gooNextLetter = on }
                    Toggle("Keys you miss grow", isOn: $gooMisses)
                        .onChange(of: gooMisses) { _, on in Prefs.gooMisses = on }
                    Toggle("Swelling keys melt together", isOn: $gooMelt)
                        .onChange(of: gooMelt) { _, on in Prefs.gooMelt = on }
                    Toggle("Swelling keys get rounder", isOn: $gooRound)
                        .onChange(of: gooRound) { _, on in Prefs.gooRound = on }
                    Toggle("Show touch areas as shadows", isOn: $touchAreaShadows)
                        .onChange(of: touchAreaShadows) { _, on in Prefs.touchAreaShadows = on }
                    Stepper(value: $gooLimit, in: 0.05...0.9, step: 0.05) {
                        Text("Grow up to \(Int((gooLimit * 100).rounded()))%")
                    }
                    .onChange(of: gooLimit) { _, value in Prefs.gooLimit = value }
                    Stepper(value: $gooShrinkLimit, in: 0.05...0.9, step: 0.05) {
                        Text("Shrink up to \(Int((gooShrinkLimit * 100).rounded()))%")
                    }
                    .onChange(of: gooShrinkLimit) { _, value in Prefs.gooShrinkLimit = value }
                    Stepper(value: $aimShiftShare, in: 0...1, step: 0.1) {
                        Text("Likely key moves \(Int((aimShiftShare * 100).rounded()))% toward your spot")
                    }
                    .onChange(of: aimShiftShare) { _, value in Prefs.aimShiftShare = value }
                    Stepper(value: $aimShiftCap, in: 0.05...0.5, step: 0.05) {
                        Text("At most \(Int((aimShiftCap * 100).rounded()))% of the key")
                    }
                    .onChange(of: aimShiftCap) { _, value in Prefs.aimShiftCap = value }
                    Toggle("A fix of a predicted key teaches context", isOn: $fixesToContext)
                        .onChange(of: fixesToContext) { _, on in Prefs.fixesToContext = on }
                    Picker("Keys beside the one you hit", selection: $besideTouching) {
                        Text("Every key touching it").tag(true)
                        Text("Left and right only").tag(false)
                    }
                    .onChange(of: besideTouching) { _, value in Prefs.besideTouching = value }
                }
                Text("After each key, the touch areas of the letters likely to come next grow from their middles and the unlikely ones shrink, and a bigger touch area takes the overlap. The likelier a letter, the further its touch area moves toward the spot you usually hit on it. Likely next letter swells: the keys you see swell and move with them and melt together. Off, the keys you see stay put and the touch areas still change. A letter you miss and fix with a key beside it gets a bigger touch area and keeps it, and that neighbour's shrinks. When the key you hit had grown because it was predicted, that fix is the prediction's mistake: nothing grows, and after those same letters the key you meant becomes likelier next time. Each key's shadow shows its touch area. Folded and unfolded learn apart.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Toggle("Smart predictions (Apple Intelligence)", isOn: $smartPredictions)
                    .onChange(of: smartPredictions) { _, on in Prefs.smartPredictions = on }
                Toggle("Auto-capitalization", isOn: $autoCapitalize)
                    .onChange(of: autoCapitalize) { _, on in Prefs.autoCapitalize = on }
                Toggle("Double space for a full stop", isOn: $doubleSpace)
                    .onChange(of: doubleSpace) { _, on in Prefs.doubleSpacePeriod = on }
            }
            Section {
                NavigationLink("Languages") { LanguagesScreen() }
                NavigationLink("Stickers and GIFs") { StickersScreen() }
            }
        }
        .navigationTitle("Typing")
    }
}

/// Dictation: when the mic starts, your voice, speech models, and the keyboard's and the app's mic.
struct DictationSettingsScreen: View {
    @EnvironmentObject private var session: DictationSession
    @EnvironmentObject private var setup: KeyboardSetup
    @State private var startListening = Prefs.startListening
    @State private var sessionMinutes = Prefs.sessionMinutes
    @State private var stayReady = Prefs.stayReady
    @State private var bluetoothMic = Prefs.bluetoothMic
    @State private var jumpBack = Prefs.jumpBack
    @State private var micProblem = Prefs.keyboardMicProblem
    @State private var micProblemAt = Prefs.keyboardMicProblemAt
    @State private var micTrace = MicTrace.steps
    @State private var traceEndedSilently = MicTrace.endedSilently
    @State private var traceException = MicTrace.exception
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section("When the keyboard opens") {
                Picker("Microphone", selection: $startListening) {
                    ForEach(StartListening.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: startListening) { _, value in Prefs.startListening = value }
                Text("Keys or voice strip: it opens the way you last left it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                NavigationLink {
                    VoiceScreen()
                } label: {
                    LabeledContent("Your voice", value: Prefs.onlyMyVoice ? "Only you" : "Everyone")
                }
                NavigationLink("Speech models") { SpeechModelsScreen() }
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
        }
        .navigationTitle("Dictation")
        .onAppear { refresh() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            setup.refresh()
            refresh()
        }
    }

    private func refresh() {
        micProblem = Prefs.keyboardMicProblem
        micProblemAt = Prefs.keyboardMicProblemAt
        micTrace = MicTrace.steps
        traceEndedSilently = MicTrace.endedSilently
        traceException = MicTrace.exception
    }
}

/// The touch log first (it's what to send when keys are missed), then what the keyboard learns from your
/// typing, and the keyboard's own health notes.
struct TouchSettingsScreen: View {
    @State private var touchLog = Prefs.touchLog
    @State private var diagnostics = Prefs.touchDiagnostics
    @State private var clearedLearning = false
    @State private var calibrationTaps = TouchCalibration.shared.totalSamples
    @State private var confirmCalibrationReset = false
    @State private var health = KeyboardHealth.log
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                NavigationLink {
                    TouchLogScreen()
                } label: {
                    Label("Touch log: read, copy or share", systemImage: "list.bullet.rectangle")
                }
                Toggle("Keep a touch log", isOn: $touchLog)
                    .onChange(of: touchLog) { _, on in Prefs.touchLog = on }
                Toggle("Touch diagnostics above the keys", isOn: $diagnostics)
                    .onChange(of: diagnostics) { _, on in Prefs.touchDiagnostics = on }
            } footer: {
                Text("The touch log writes down every press: the key, how late it reached the keyboard, how long your finger was down and where it landed. Lines marked MISS? typed nothing or went somewhere you might not have meant. Diagnostics also shows each press live above the keys, in place of suggestions. Both take effect the next time the keyboard comes up. Stays on this iPhone and never includes password fields.")
            }

            Section("Learning") {
                NavigationLink("Heat map and calibration") { KeyboardMapsScreen() }
                NavigationLink("Typing stats") { StatsScreen() }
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
        }
        .navigationTitle("Touch log and learning")
        .onAppear { refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
    }

    private func refresh() {
        health = KeyboardHealth.log
        TouchCalibration.shared.reload()
        calibrationTaps = TouchCalibration.shared.totalSamples
    }
}
