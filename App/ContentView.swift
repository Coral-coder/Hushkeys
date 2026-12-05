import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var session: DictationSession
    @EnvironmentObject private var setup: KeyboardSetup
    @State private var autoListen = Bridge.autoListen

    var body: some View {
        NavigationStack {
            List {
                if session.alive {
                    Section {
                        Label("Listening session is on. Swipe back to your app and tap the mic.",
                              systemImage: "waveform")
                            .font(.headline)
                    }
                }
                Section("Keyboard dictation") {
                    Toggle("Start listening when the keyboard opens", isOn: $autoListen)
                        .onChange(of: autoListen) { _, on in Bridge.autoListen = on }
                    LabeledContent("Microphone", value: setup.micAllowed ? "Allowed" : "Not allowed")
                    LabeledContent("Speech model", value: setup.modelStatus)
                }
                Section("Fallback: dictating through this app") {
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
                    Text("3. In any app, switch to Hushkeys with the globe key and just talk. Your words appear as you speak; tap the bar when you're done.")
                }
            }
            .navigationTitle("Hushkeys")
        }
    }
}
