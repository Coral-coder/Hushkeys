import SwiftUI

/// Pick the engine that writes your words when you dictate through the Hushkeys app, manage downloaded
/// models, and open the Hugging Face browser.
struct SpeechModelsScreen: View {
    @ObservedObject private var store = SpeechModelStore.shared
    @State private var appleOnDevice = AppleSpeechEngine.runsOnDevice
    @State private var pendingDelete: DownloadedSpeechModel?

    var body: some View {
        List {
            if let note = store.fallbackNote {
                Section {
                    Label(note, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            Section {
                EngineRow(title: "Parakeet",
                          detail: "NVIDIA Parakeet TDT v3, on your iPhone. The default.",
                          selected: store.engine == .parakeet) {
                    store.useParakeet()
                }
                if appleOnDevice {
                    EngineRow(title: "Apple on-device speech",
                              detail: "Apple's speech recognizer, kept on your iPhone.",
                              selected: store.engine == .apple) {
                        Task { await store.useApple() }
                    }
                }
                ForEach(store.installed) { model in
                    EngineRow(title: model.displayName,
                              detail: "Whisper from \(model.repo) · \(SpeechModelFormat.bytes(model.bytes))",
                              selected: store.engine == .downloaded && store.selectedModelID == model.id) {
                        store.use(model)
                    }
                }
            } header: {
                Text("Dictation model")
            } footer: {
                Text("Dictation uses only the model you pick here, in the keyboard and in the app. Nothing else "
                     + "runs beside it, and if it can't run, nothing stands in: you'll see why. "
                     + "Apple runs right in the keyboard and types words as you speak. "
                     + "Parakeet and downloaded models run in the Hushkeys app. If it isn't running, the keyboard "
                     + "mic opens it, starts listening and jumps back to your app; after that the mic works right in "
                     + "the keyboard. Your words come in a sentence at a time, after each pause. Words are typed once "
                     + "and never deleted and retyped.")
            }

            if let download = store.download {
                Section("Downloading") {
                    DownloadProgressRow(download: download) { store.cancelDownload() }
                }
            }

            if let message = store.message {
                Section {
                    Text(message).font(.footnote)
                }
            }

            Section {
                if store.installed.isEmpty {
                    Text("None yet.").foregroundStyle(.secondary)
                }
                ForEach(store.installed) { model in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.displayName)
                            Text(model.repo + (model.license.map { " · " + $0 } ?? ""))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(SpeechModelFormat.bytes(model.bytes))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button(role: .destructive) {
                            pendingDelete = model
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete \(model.displayName)")
                    }
                }
            } header: {
                Text("Downloaded models")
            } footer: {
                Text("Kept in Hushkeys' own storage, which app updates don't touch, and left out of backups.")
            }

            Section {
                NavigationLink {
                    HubBrowserScreen()
                } label: {
                    Label("Browse Hugging Face models", systemImage: "magnifyingglass")
                }
            } footer: {
                Text("Hugging Face is contacted only while you browse and when you tap Download. Your voice and "
                     + "your words never leave this iPhone.")
            }
        }
        .navigationTitle("Speech models")
        .onAppear {
            store.refresh()
            appleOnDevice = AppleSpeechEngine.runsOnDevice
        }
        .confirmationDialog("Delete this model?",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible,
                            presenting: pendingDelete) { model in
            Button("Delete \(model.displayName)", role: .destructive) {
                store.delete(model)
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { model in
            Text("Frees \(SpeechModelFormat.bytes(model.bytes)). You can download it again from Hugging Face.")
        }
    }
}

/// A row you tap to pick an engine, with a checkmark on the one in use.
private struct EngineRow: View {
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct DownloadProgressRow: View {
    let download: SpeechModelDownload
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(download.name).lineLimit(1)
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .buttonStyle(.borderless)
                    .disabled(download.stage == .stopping)
            }
            switch download.stage {
            case .downloading:
                ProgressView(value: download.fraction)
                Text("\(SpeechModelFormat.bytes(download.doneBytes)) of \(SpeechModelFormat.bytes(download.totalBytes)). "
                     + "Keep Hushkeys open until it finishes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .checking:
                ProgressView()
                Text("Checking it runs on this iPhone. The first load can take a minute.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .stopping:
                ProgressView()
                Text("Stopping…").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

enum SpeechModelFormat {
    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static func date(_ iso: String?) -> String? {
        guard let iso else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let parsed = parser.date(from: iso) ?? {
            parser.formatOptions = [.withInternetDateTime]
            return parser.date(from: iso)
        }()
        return parsed.map { $0.formatted(date: .abbreviated, time: .omitted) }
    }
}

// MARK: Hugging Face browser

/// Searches the public Hugging Face Hub for WhisperKit models, the only downloaded format Hushkeys runs.
struct HubBrowserScreen: View {
    @State private var query = ""
    @State private var results: [HuggingFaceHub.RepoSummary] = []
    @State private var loading = false
    @State private var problem: String?
    @State private var searchedOnce = false

    var body: some View {
        List {
            if let problem {
                Section { Text(problem).foregroundStyle(.red) }
            }
            Section {
                if loading && results.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if searchedOnce && results.isEmpty && problem == nil {
                    Text("No WhisperKit models match.").foregroundStyle(.secondary)
                }
                ForEach(results) { repo in
                    NavigationLink {
                        HubRepoScreen(repo: repo)
                    } label: {
                        RepoRow(repo: repo)
                    }
                }
            } footer: {
                Text("Only repos tagged for WhisperKit are listed, most downloaded first. Gated repos, which need "
                     + "a Hugging Face account, are left out.")
            }
        }
        .navigationTitle("Hugging Face")
        .searchable(text: $query, prompt: "Search WhisperKit models")
        .onSubmit(of: .search) { Task { await search() } }
        .refreshable { await search() }
        .task {
            if !searchedOnce { await search() }
        }
    }

    private func search() async {
        loading = true
        problem = nil
        defer { loading = false; searchedOnce = true }
        do {
            results = try await HuggingFaceHub.search(query)
        } catch {
            problem = "Couldn't search Hugging Face: \(error.localizedDescription)"
        }
    }
}

private struct RepoRow: View {
    let repo: HuggingFaceHub.RepoSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(repo.id).lineLimit(2)
            HStack(spacing: 12) {
                Label {
                    Text(repo.downloads, format: .number.notation(.compactName))
                } icon: {
                    Image(systemName: "arrow.down.circle")
                }
                Label {
                    Text(repo.likes, format: .number.notation(.compactName))
                } icon: {
                    Image(systemName: "heart")
                }
                if let license = repo.license {
                    Text(license)
                }
                if let updated = SpeechModelFormat.date(repo.lastModified) {
                    Text(updated)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
        }
    }
}

/// The models inside one repo that can run on this iPhone, with their sizes and a Download button.
struct HubRepoScreen: View {
    let repo: HuggingFaceHub.RepoSummary

    @ObservedObject private var store = SpeechModelStore.shared
    @State private var rows: [VariantRow] = []
    @State private var hidden = 0
    @State private var loading = true
    @State private var problem: String?

    struct VariantRow: Identifiable {
        let variant: HubModelVariant
        /// True when the repo's maker (or WhisperKit's own list) names it for this iPhone.
        let listedForDevice: Bool
        var id: String { variant.id }
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Downloads") { Text(repo.downloads, format: .number) }
                LabeledContent("Likes") { Text(repo.likes, format: .number) }
                LabeledContent("License", value: repo.license ?? "Not stated")
            }

            if let download = store.download {
                Section("Downloading") {
                    DownloadProgressRow(download: download) { store.cancelDownload() }
                }
            }

            if let message = store.message {
                Section { Text(message).font(.footnote) }
            }

            if let problem {
                Section { Text(problem).foregroundStyle(.red) }
            }

            Section {
                if loading {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if rows.isEmpty && problem == nil {
                    Text("Nothing in this repo runs on this iPhone with Hushkeys.").foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    variantRow(row)
                }
            } header: {
                Text("Models")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if hidden > 0 {
                        Text("\(hidden) more \(hidden == 1 ? "model is" : "models are") left out because "
                             + "\(hidden == 1 ? "it's" : "they're") too big for this iPhone.")
                    }
                    Text("After downloading, Hushkeys loads the model once to make sure it runs here, and fetches "
                         + "Whisper's tokenizer from Hugging Face if the model doesn't include one. A model that "
                         + "doesn't load is removed.")
                }
            }
        }
        .navigationTitle(repo.id.split(separator: "/").last.map(String.init) ?? repo.id)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder
    private func variantRow(_ row: VariantRow) -> some View {
        let variant = row.variant
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(variant.name).lineLimit(2)
                Text(SpeechModelFormat.bytes(variant.bytes)
                     + (row.listedForDevice ? " · Listed for this iPhone" : " · Checked after download"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let model = store.installed.first(where: { $0.id == variant.id }) {
                if store.engine == .downloaded && store.selectedModelID == model.id {
                    Text("In use").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Use") { store.use(model) }
                        .buttonStyle(.borderless)
                }
            } else if store.download?.variantID == variant.id {
                ProgressView()
            } else {
                Button("Download") { store.startDownload(variant, license: repo.license) }
                    .buttonStyle(.borderless)
                    .disabled(store.download != nil)
            }
        }
    }

    private func load() async {
        loading = true
        problem = nil
        defer { loading = false }
        do {
            let entries = try await HuggingFaceHub.files(in: repo.id)
            let variants = HubModelVariant.find(in: repo.id, entries: entries)
            // The repo's own device list, if its top-level config.json is in WhisperKit's format.
            var config: Data?
            if entries.contains(where: { $0.type == "file" && $0.path == "config.json" }) {
                config = await HuggingFaceHub.smallFile(repo: repo.id, path: "config.json")
            }
            let fit = WhisperEngine.deviceFit(repoConfig: config)
            // Without the maker's word, a model is offered only if it's at most a quarter of this iPhone's memory.
            let limit = Int64(ProcessInfo.processInfo.physicalMemory / 4)
            var kept: [VariantRow] = []
            var left = 0
            for variant in variants {
                let name = variant.folder.isEmpty ? repo.id : variant.folder
                if fit.supported.contains(name) {
                    kept.append(VariantRow(variant: variant, listedForDevice: true))
                } else if fit.disabled.contains(name) {
                    left += 1
                } else if variant.bytes > 0 && variant.bytes <= limit {
                    kept.append(VariantRow(variant: variant, listedForDevice: false))
                } else {
                    left += 1
                }
            }
            rows = kept
            hidden = left
        } catch {
            problem = "Couldn't read this repo: \(error.localizedDescription)"
        }
    }
}
