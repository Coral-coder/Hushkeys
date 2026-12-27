import SwiftUI

/// Which languages the keyboard has, and their order. Saved in the App Group; the keyboard reads it when it
/// next comes up. With more than one on, a language key appears beside the space bar: tap it for the next
/// language, or hold it to pick one.
struct LanguagesScreen: View {
    @State private var enabled = KeyboardLanguages.enabled.map(\.id)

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
                Text("Tap Edit to change the order. The language key goes through them in this order; hold it to pick one.")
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
    }

    private func row(_ language: KeyboardLanguage) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(language.name)
            Text(language.nativeName + " · " + Self.detail(language))
                .font(.footnote)
                .foregroundStyle(.secondary)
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
