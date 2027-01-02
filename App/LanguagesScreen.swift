import SwiftUI

/// Which languages the keyboard has, and their order. Saved in the App Group; the keyboard reads it when it
/// next comes up. With more than one on, a language key appears beside the space bar: tap it for the next
/// language, or hold it to pick one.
struct LanguagesScreen: View {
    @State private var enabled = KeyboardLanguages.enabled.map(\.id)
    /// Whether each language on the keyboard has dictation on this iPhone. Empty until iOS has answered.
    @State private var dictation: [String: DictationSupport] = [:]
    /// The language whose speech model is downloading, if any.
    @State private var downloading: String?
    @State private var downloadProblem: String?

    var body: some View {
        Form {
            Section {
                ForEach(enabled, id: \.self) { id in
                    if let language = KeyboardLanguages.language(id: id) {
                        row(language)
                    }
                }
                .onMove { from, to in
                    enabled.move(fromOffsets: from, toOffset: to)
                    save()
                }
            } header: {
                Text("On the keyboard")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tap Edit to change the order. The language key goes through them in this order; hold it to pick one.")
                    Text("Dictation follows the keyboard's language. Where a language's speech model isn't on this iPhone yet, Download gets it from Apple; until then the mic listens in your iPhone's language and says so.")
                    if let downloadProblem {
                        Text(downloadProblem).foregroundStyle(.red)
                    }
                }
            }

            Section {
                ForEach(KeyboardLanguages.all) { language in
                    Toggle(isOn: binding(for: language.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            InfoLabel(language.name, Self.info(language))
                            Text(language.nativeName + " · " + Self.detail(language))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                        .disabled(enabled == [language.id])
                }
            } header: {
                Text("All languages")
            } footer: {
                Text("Spelling and autocorrect use the dictionaries Apple puts on your iPhone, when it has one for that language. Chinese and Japanese words come from dictionaries inside Hushkeys. Nothing is downloaded and nothing you type leaves the phone.")
            }
        }
        .navigationTitle("Languages")
        .toolbar { EditButton() }
        .task(id: enabled) { await checkDictation() }
    }

    private func row(_ language: KeyboardLanguage) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(language.name)
                Text(language.nativeName + " · " + Self.detail(language))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let support = dictation[language.id] {
                    Text(Self.dictationLine(support, downloading: downloading == language.id))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if downloading == language.id {
                ProgressView()
            } else if dictation[language.id] == .needsDownload {
                Button("Download") { Task { await download(language) } }
                    .buttonStyle(.borderless)
                    .disabled(downloading != nil)
            }
        }
    }

    private static func dictationLine(_ support: DictationSupport, downloading: Bool) -> String {
        if downloading { return "Dictation: downloading Apple's speech model…" }
        switch support {
        case .ready: return "Dictation: on this iPhone"
        case .needsDownload: return "Dictation: Apple's speech model isn't on this iPhone yet"
        case .none: return "Dictation: Apple has no speech model for it on this iPhone"
        }
    }

    /// Asks iOS, for each language on the keyboard, whether its dictation is on this iPhone.
    private func checkDictation() async {
        for id in enabled {
            let support = await DictationModels.support(for: id)
            guard !Task.isCancelled else { return }
            dictation[id] = support
        }
    }

    private func download(_ language: KeyboardLanguage) async {
        guard downloading == nil else { return }
        downloading = language.id
        downloadProblem = nil
        defer { downloading = nil }
        let name = DictationLanguage.plainName(language.name)
        do {
            try await DictationModels.install(for: language.id)
            let support = await DictationModels.support(for: language.id)
            dictation[language.id] = support
            if support != .ready {
                downloadProblem = "\(name)'s speech model didn't finish installing. Try again on Wi-Fi."
            }
        } catch {
            downloadProblem = "\(name)'s speech model didn't download: \(error.localizedDescription)"
        }
    }

    private static func detail(_ language: KeyboardLanguage) -> String {
        switch language.input {
        case .hangul: return "syllables build as you type"
        case .kana: return "romaji to kana, kanji candidates"
        case .pinyinSimplified, .pinyinTraditional: return "pinyin with candidates"
        case .direct:
            if language.isEnglish { return "autocorrect, swipe and predictions" }
            return language.spellCheck == nil ? "layout" : "layout and spelling"
        }
    }

    /// What the (i) beside a language says: what turning it on does, and how that language types.
    private static func info(_ language: KeyboardLanguage) -> String {
        let base = "When on, \(language.name) is on the keyboard. With more than one language on, the language key beside the space bar switches between them. The last language left on can't be turned off."
        switch language.input {
        case .hangul: return base + " Syllables build as you type."
        case .kana: return base + " You type romaji, it turns into kana, and kanji candidates are offered."
        case .pinyinSimplified, .pinyinTraditional: return base + " You type pinyin and pick from the candidates."
        case .direct:
            if language.isEnglish { return base + " It has autocorrect, swipe typing and predictions." }
            return language.spellCheck == nil
                ? base + " It has its own layout, with no spelling dictionary."
                : base + " It has its own layout, and spelling uses Apple's dictionary on this iPhone."
        }
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { enabled.contains(id) },
            set: { on in
                if on {
                    if !enabled.contains(id) { enabled.append(id) }
                } else if enabled.count > 1 {
                    enabled.removeAll { $0 == id }
                }
                save()
            })
    }

    private func save() {
        if enabled.isEmpty { enabled = ["en"] }
        Prefs.enabledLanguages = enabled
    }
}
