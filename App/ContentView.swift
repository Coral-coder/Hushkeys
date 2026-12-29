import SwiftUI

/// The app's front page: setup until the keyboard is ready, then one row per menu.
struct ContentView: View {
    @EnvironmentObject private var session: DictationSession
    @EnvironmentObject private var setup: KeyboardSetup
    @State private var showWalkthrough = false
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
                            Text("Swipe right along the bottom edge of the screen to go back to your app. "
                                 + "Your words will appear there as you speak.")
                                .font(.body)
                            Text("The mic stays on while the keyboard is open and turns off when it closes.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section {
                    Button {
                        showWalkthrough = true
                    } label: {
                        Label("Walkthrough", systemImage: "questionmark.circle")
                    }
                }

                Section {
                    NavigationLink {
                        TypingSettingsScreen()
                    } label: {
                        Label("Typing", systemImage: "keyboard")
                    }
                    NavigationLink {
                        KeyboardExtrasScreen()
                    } label: {
                        Label("Keys, layout and helpers", systemImage: "rectangle.grid.3x2")
                    }
                    NavigationLink {
                        FeelScreen()
                    } label: {
                        Label("Feel and sounds", systemImage: "hand.tap")
                    }
                    NavigationLink {
                        ThemeScreen()
                    } label: {
                        LabeledContent {
                            Text(Prefs.currentTheme.name)
                        } label: {
                            Label("Theme", systemImage: "paintpalette")
                        }
                    }
                    NavigationLink {
                        DictationSettingsScreen()
                    } label: {
                        Label("Dictation", systemImage: "mic")
                    }
                    NavigationLink {
                        TouchSettingsScreen()
                    } label: {
                        Label("Touch log and learning", systemImage: "hand.point.up.left")
                    }
                }
                Section("Credits & Acknowledgements") {
                    Text("On-device speech engines powered by FluidAudio (Parakeet) and WhisperKit (MIT, Argmax). Emoji catalog from Unicode (Unicode License v3). Word frequencies from wordfreq by Robyn Speer (CC BY-SA 4.0), checked against SCOWL by Kevin Atkinson.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Hushkeys")
            .onAppear {
                // The walkthrough opens by itself once, the first time the app opens with the keyboard set up.
                if setup.ready, !Prefs.walkthroughShown {
                    Prefs.walkthroughShown = true
                    showWalkthrough = true
                }
            }
            .onChange(of: setup.ready) { _, ready in
                if ready, !Prefs.walkthroughShown {
                    Prefs.walkthroughShown = true
                    showWalkthrough = true
                }
            }
            .sheet(isPresented: $showWalkthrough) {
                WalkthroughView()
                    .environmentObject(session)
                    .environmentObject(setup)
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                setup.refresh()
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

