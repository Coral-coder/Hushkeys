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

    /// Read one at a time. Varied sounds give a steadier voiceprint than one phrase repeated.
    private let lines = [
        "The quick brown fox jumps over the lazy dog while the sun sets behind the hills.",
        "I'd like to schedule a meeting for next Thursday at ten, and please send the notes afterwards.",
        "Seven bright stars shone above the quiet harbor as the boats drifted slowly home.",
    ]

    var body: some View {
        List {
            Section {
                Toggle("Only type my voice", isOn: $onlyMine)
                    .disabled(!enrolled)
                    .onChange(of: onlyMine) { _, on in
                        Prefs.onlyMyVoice = on
                        if on { Task { try? await VoiceFilter.shared.prepare() } }
                    }
                Picker("Match", selection: $match) {
                    ForEach(VoiceMatch.allCases) { Text($0.title).tag($0) }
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
        .task { enrolled = await VoiceFilter.shared.isEnrolled }
        .onDisappear {
            if recording { _ = session.stopVoiceClip(); recording = false }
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
