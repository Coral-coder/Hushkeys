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
                              detail: "\(model.kind.name) from \(model.repo) · \(SpeechModelFormat.bytes(model.bytes))",
                              selected: store.engine == .downloaded && store.selectedModelID == model.id) {
                        store.use(model)
                    }
                }
            } header: {
                Text("Dictation in the app")
            } footer: {
                Text("The keyboard mic uses Apple's on-device speech; the models here are used when dictating "
                     + "through the Hushkeys app. Live words while you talk still come from Parakeet's streaming "
                     + "model in English; the engine picked here writes the final text.")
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

/// Every public speech model on Hugging Face that Hushkeys can load on this iPhone, most downloaded first,
/// ten at a time, with search. A repo is listed only after its files were read and something in it runs here.
struct HubBrowserScreen: View {
    @State private var query = ""
    @State private var catalog = HubCatalog(text: "")
    @State private var pageIndex = 0
    @State private var listings: [HubListing] = []
    @State private var more = false
    @State private var loading = false
    @State private var problem: String?
    @State private var loadedOnce = false
    /// Marks the newest request, so an older one that finishes late doesn't overwrite it.
    @State private var request = UUID()

    var body: some View {
        List {
            if let problem {
                Section { Text(problem).foregroundStyle(.red) }
            }
            Section {
                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Checking which models run on this iPhone…").foregroundStyle(.secondary)
                    }
                } else if loadedOnce && listings.isEmpty && problem == nil {
                    Text(more ? "Nothing that runs on this iPhone so far. Tap Next 10 to keep looking."
                              : "No speech models that run on this iPhone match.")
                        .foregroundStyle(.secondary)
                }
                if !loading {
                    ForEach(listings) { listing in
                        NavigationLink {
                            HubRepoScreen(listing: listing)
                        } label: {
                            RepoRow(listing: listing)
                        }
                    }
                }
            } header: {
                if !listings.isEmpty && !loading {
                    Text("\(pageIndex * HubCatalog.pageSize + 1) to \(pageIndex * HubCatalog.pageSize + listings.count)")
                }
            } footer: {
                Text("Speech models on Hugging Face that Hushkeys can load: Whisper and Parakeet in Core ML format, "
                     + "most downloaded first. Repos with nothing that runs on this iPhone are left out, and so "
                     + "are gated repos, which need a Hugging Face account.")
            }
            Section {
                HStack {
                    Button("Previous 10") { Task { await show(page: pageIndex - 1) } }
                        .buttonStyle(.borderless)
                        .disabled(loading || pageIndex == 0)
                    Spacer()
                    Button("Next 10") { Task { await show(page: pageIndex + 1) } }
                        .buttonStyle(.borderless)
                        .disabled(loading || !more)
                }
            }
        }
        .navigationTitle("Hugging Face")
        .searchable(text: $query, prompt: "Search speech models")
        .onSubmit(of: .search) { Task { await search() } }
        .onChange(of: query) { _, text in
            // Clearing the search box goes back to the full list.
            if text.isEmpty && loadedOnce { Task { await search() } }
        }
        .refreshable { await search() }
        .task {
            if !loadedOnce { await search() }
        }
    }

    /// Starts the list over for the text in the search box.
    private func search() async {
        catalog = HubCatalog(text: query)
        await show(page: 0)
    }

    private func show(page: Int) async {
        guard page >= 0 else { return }
        let mine = UUID()
        request = mine
        let current = catalog
        loading = true
        problem = nil
        do {
            let result = try await current.page(page)
            guard request == mine else { return }
            listings = result.listings
            more = result.more
            pageIndex = page
        } catch {
            guard request == mine else { return }
            problem = "Couldn't read Hugging Face: \(error.localizedDescription)"
        }
        loading = false
        loadedOnce = true
    }
}

private struct RepoRow: View {
    let listing: HubListing

    var body: some View {
        let repo = listing.repo
        VStack(alignment: .leading, spacing: 4) {
            Text(repo.id).lineLimit(2)
            Text("\(listing.kinds) · \(listing.rows.count) \(listing.rows.count == 1 ? "model" : "models") for this iPhone")
                .font(.caption)
                .foregroundStyle(.secondary)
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

/// The models inside one repo that can run on this iPhone, with their sizes and a Download button. The list
/// was worked out before the repo was shown, so it's never empty.
struct HubRepoScreen: View {
    let listing: HubListing

    @ObservedObject private var store = SpeechModelStore.shared

    private var repo: HuggingFaceHub.RepoSummary { listing.repo }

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

            Section {
                ForEach(listing.rows) { row in
                    variantRow(row)
                }
            } header: {
                Text("Models")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if listing.hidden > 0 {
                        Text("\(listing.hidden) more \(listing.hidden == 1 ? "model is" : "models are") left out because "
                             + "\(listing.hidden == 1 ? "it's" : "they're") too big for this iPhone.")
                    }
                    Text("After downloading, Hushkeys loads the model once to make sure it runs here (for Whisper, "
                         + "it also fetches the tokenizer from Hugging Face if the model doesn't include one). "
                         + "A model that doesn't load is removed.")
                }
            }
        }
        .navigationTitle(repo.id.split(separator: "/").last.map(String.init) ?? repo.id)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func variantRow(_ row: HubVariantRow) -> some View {
        let variant = row.variant
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(variant.name).lineLimit(2)
                Text(variant.kind.name + " · " + SpeechModelFormat.bytes(variant.bytes)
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
}
