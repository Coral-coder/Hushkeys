import SwiftUI

/// Teaches Hushkeys your voice, and turns on "Only my voice" so other people nearby aren't typed.
struct VoiceScreen: View {
    @EnvironmentObject private var session: DictationSession

    @State private var enrolled = false
    @State private var onlyMine = Prefs.onlyMyVoice
    @State private var match = VoiceMatch(rawValue: Prefs.voiceMatchRaw) ?? .normal
    @State private var clips: [[Float]] = []
    @State private var recording = false
    @State private var startedAt = Date()
    @State private var working = false
    @State private var problem: String?
    @State private var blend = Prefs.blendSpeechModels && !Prefs.blendStoodDown
    @State private var accent = Prefs.accentHint
    @State private var personal = Prefs.personalSpeechModel
    @State private var newerInstalled = false
    @State private var installing = false
    @State private var building = false
    @State private var modelLine = PersonalSpeech.summary
    @State private var speechProblem: String?

    /// Read one at a time. Varied sounds give a steadier voiceprint than one phrase repeated.
    private let lines = [
        "The quick brown fox jumps over the lazy dog while the sun sets behind the hills.",
        "I'd like to schedule a meeting for next Thursday at ten, and please send the notes afterwards.",
        "Seven bright stars shone above the quiet harbor as the boats drifted slowly home.",
    ]

    var body: some View {
        List {
            Section {
                Toggle(isOn: $blend) {
                    InfoLabel("Blend two speech models", "When on, the keyboard mic listens with two of Apple's speech models at once, and where they disagree the version that reads more like your writing wins. Off, it uses Apple's dictation model alone. On by default. It turns itself off if the keyboard closes while starting it.")
                }
                    .onChange(of: blend) { _, on in
                        Prefs.blendSpeechModels = on
                        if on { Prefs.blendStoodDown = false; Prefs.blendStarting = false }
                    }
                if Prefs.blendStoodDown {
                    Text("This turned itself off because the keyboard closed while starting it. Turn it on to try again.")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if NewerSpeechModel.isSupported {
                    if newerInstalled {
                        LabeledContent("Apple's newer model", value: "Installed")
                    } else {
                        Button(installing ? "Getting Apple's newer model…" : "Get Apple's newer speech model") {
                            Task { await installNewer() }
                        }
                        .disabled(installing)
                    }
                } else {
                    LabeledContent("Apple's newer model", value: "Not on this iPhone")
                }
                Toggle(isOn: $accent) {
                    InfoLabel("Tune for my accent", "When on, the dictation model is told to expect an accent and its own way of saying things. On by default.")
                }
                    .onChange(of: accent) { _, on in Prefs.accentHint = on }
                Toggle(isOn: $personal) {
                    InfoLabel("Learn from what I type", "When on, Hushkeys builds a speech model from how you type, on this iPhone, and dictation uses it. Turning it on builds it right away. On by default.")
                }
                    .onChange(of: personal) { _, on in
                        Prefs.personalSpeechModel = on
                        if on { Task { await rebuild() } }
                    }
                if personal {
                    LabeledContent("Your speech model", value: modelLine)
                    Button(building ? "Building…" : "Rebuild now") { Task { await rebuild() } }
                        .disabled(building)
                }
                if let speechProblem {
                    Text(speechProblem).foregroundStyle(.red)
                }
            } header: {
                Text("How the keyboard hears you")
            } footer: {
                Text("The keyboard mic listens with two of Apple's speech models at once: the newer one Notes uses, "
                     + "and the dictation model, which takes your own words, a model built from how you type, and a "
                     + "hint to expect an accent. Where they disagree, the version that reads more like your writing wins. "
                     + "Everything runs on this iPhone. Getting the newer model is a one-time download from Apple; "
                     + "your speech and typing never leave the phone.")
            }

            Section {
                Toggle(isOn: $onlyMine) {
                    InfoLabel("Only type my voice", "When on, Hushkeys checks who spoke when you finish talking and types only the parts that sound like you. It can only be turned on once your voice is learned. Off by default.")
                }
                    .disabled(!enrolled)
                    .onChange(of: onlyMine) { _, on in
                        Prefs.onlyMyVoice = on
                        if on { Task { try? await VoiceFilter.shared.prepare() } }
                    }
                Picker(selection: $match) {
                    ForEach(VoiceMatch.allCases) { Text($0.title).tag($0) }
                } label: {
                    InfoLabel("Match", "How closely a voice must sound like yours to be typed. Strict leaves out more people but may miss you on a bad mic, Relaxed does the opposite, and Normal is in between. Normal is the default.")
                }
                .disabled(!enrolled)
                .onChange(of: match) { _, value in Prefs.voiceMatchRaw = value.rawValue }
            } footer: {
                Text("When you finish talking, Hushkeys checks who spoke and types only the parts that sound like you. "
                     + "Strict leaves out more people but may miss you on a bad mic; Relaxed does the opposite. "
                     + "The words that appear while you talk still include everyone, and the others are removed when you finish.")
            }

            Section {
                LabeledContent("Your voice", value: enrolled ? "Learned" : "Not set up")
                if enrolled {
                    Button("Forget my voice", role: .destructive) {
                        Task {
                            await VoiceFilter.shared.forget()
                            Prefs.onlyMyVoice = false
                            onlyMine = false
                            enrolled = false
                        }
                    }
                }
            } footer: {
                Text("Your voiceprint is a short list of numbers made on this phone. It stays in Hushkeys' own storage, "
                     + "is left out of backups and is never sent anywhere.")
            }

            Section {
                if clips.count < lines.count {
                    Text("Somewhere quiet, read this out in your normal voice:")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(lines[clips.count])
                        .font(.title3)
                    Button(recording ? "Stop" : "Record line \(clips.count + 1) of \(lines.count)") {
                        Task { if recording { await stop() } else { await start() } }
                    }
                    .disabled(working)
                } else {
                    Button(working ? "Learning…" : "Save my voice") { Task { await save() } }
                        .disabled(working)
                }
                if !clips.isEmpty && !working {
                    Button("Start over") { clips = [] }
                }
                if let problem {
                    Text(problem).foregroundStyle(.red)
                }
            } header: {
                Text(enrolled ? "Teach it again" : "Teach Hushkeys your voice")
            }
        }
        .navigationTitle("Your voice")
        .task {
            enrolled = await VoiceFilter.shared.isEnrolled
            newerInstalled = await NewerSpeechModel.isInstalled()
        }
        .onDisappear {
            if recording { _ = session.stopVoiceClip(); recording = false }
        }
    }

    private func installNewer() async {
        installing = true
        speechProblem = nil
        defer { installing = false }
        do {
            try await NewerSpeechModel.install()
            newerInstalled = await NewerSpeechModel.isInstalled()
            if !newerInstalled { speechProblem = "Apple's model didn't finish installing. Try again on Wi-Fi." }
        } catch {
            speechProblem = error.localizedDescription
        }
    }

    private func rebuild() async {
        // The toggle can start one while the button's is still running; two builds write the same model files.
        guard !building else { return }
        building = true
        speechProblem = nil
        defer { building = false }
        do {
            try await PersonalSpeechBuilder.build()
            modelLine = PersonalSpeech.summary
        } catch {
            speechProblem = error.localizedDescription
        }
    }

    private func start() async {
        problem = nil
        guard await session.startVoiceClip() else {
            problem = session.errorText ?? "Couldn't start recording. Finish any dictation first."
            return
        }
        startedAt = Date()
        recording = true
    }

    private func stop() async {
        let clip = session.stopVoiceClip()
        recording = false
        if Date().timeIntervalSince(startedAt) < 3 || clip.count < 16_000 * 2 {
            problem = "That was too short. Read the whole line, then tap Stop."
            return
        }
        clips.append(clip)
    }

    private func save() async {
        working = true
        problem = nil
        defer { working = false }
        do {
            try await VoiceFilter.shared.enroll(clips)
            enrolled = true
            onlyMine = true
            Prefs.onlyMyVoice = true
            clips = []
        } catch {
            problem = error.localizedDescription
        }
    }
}
