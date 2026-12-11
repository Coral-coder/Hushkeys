import Foundation
import Speech

/// Builds your personal speech model on the phone from what you type in Hushkeys: the words you use, the
/// pairs and threes of words you put together, and the names you capitalise. Apple's dictation model then
/// leans toward them (SFSpeechLanguageModel). Nothing leaves the phone, and your typing data is only read.
enum PersonalSpeechBuilder {
    enum BuildError: LocalizedError {
        case tooLittle, noTyping

        var errorDescription: String? {
            switch self {
            case .tooLittle: return "Type a bit more with Hushkeys first, so there's enough of your own writing to learn from."
            case .noTyping: return "Hushkeys hasn't learned any of your typing yet."
            }
        }
    }

    /// The same file the keyboard keeps its learned words in (LearnedStore), read only.
    private struct Learned: Decodable {
        var counts: [String: Int]?
        var forms: [String: String]?
        var pairs: [String: [String: Int]]?
        var triples: [String: [String: Int]]?
    }

    /// Rebuilds when there's typing newer than the last build and that build is over a day old.
    static func buildIfDue() async {
        guard Prefs.personalSpeechModel else { return }
        let learnedAt = (try? FileManager.default.attributesOfItem(atPath: Prefs.learnedWordsURL.path))?[.modificationDate] as? Date
        if let built = PersonalSpeech.builtAt, !PersonalSpeech.failed {
            if Date().timeIntervalSince(built) < 20 * 3600 { return }
            if let learnedAt, learnedAt <= built { return }
        }
        _ = try? await build()
    }

    /// Builds now and returns how many of your phrases went in.
    @discardableResult
    static func build() async throws -> Int {
        guard let data = try? Data(contentsOf: Prefs.learnedWordsURL) else { throw BuildError.noTyping }
        let learned = try JSONDecoder().decode(Learned.self, from: data)
        let counts = learned.counts ?? [:]
        let forms = learned.forms ?? [:]
        guard counts.values.reduce(0, +) >= 150 else { throw BuildError.tooLittle }

        let locale = (SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")))?.locale
            ?? Locale(identifier: "en-US")
        func shown(_ word: String) -> String { forms[word] ?? word }

        // Words, pairs and threes you've typed at least twice, the most used first.
        var phrases: [(text: String, count: Int)] = []
        for (word, count) in counts where count >= 2 { phrases.append((shown(word), count)) }
        for (before, next) in learned.pairs ?? [:] where before != "^" {
            for (word, count) in next where count >= 2 { phrases.append((shown(before) + " " + shown(word), count)) }
        }
        for (key, next) in learned.triples ?? [:] {
            let two = key.split(separator: " ").map { shown(String($0)) }
            guard two.count == 2 else { continue }
            for (word, count) in next where count >= 2 {
                phrases.append((two.joined(separator: " ") + " " + shown(word), count))
            }
        }
        phrases.sort { $0.count > $1.count }
        let kept = Array(phrases.prefix(6000))
        guard !kept.isEmpty else { throw BuildError.tooLittle }

        let training = SFCustomLanguageModelData(locale: locale, identifier: PersonalSpeech.identifier,
                                                 version: String(Int(Date().timeIntervalSince1970)))
        for phrase in kept {
            training.insert(phraseCount: SFCustomLanguageModelData.PhraseCount(phrase: phrase.text, count: phrase.count))
        }
        let folder = PersonalSpeech.folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let trainingURL = folder.appendingPathComponent("training-data")
        try await training.export(to: trainingURL)

        // Built beside the one in use, then swapped in, so the keyboard never reads a half-made model.
        let newModel = folder.appendingPathComponent("language-model-new")
        let newVocabulary = folder.appendingPathComponent("vocabulary-new")
        let configuration = SFSpeechLanguageModel.Configuration(languageModel: newModel, vocabulary: newVocabulary)
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            SFSpeechLanguageModel.prepareCustomLanguageModel(for: trainingURL, configuration: configuration,
                                                             ignoresCache: true) { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
        try swapIn(newModel, at: PersonalSpeech.modelURL)
        if FileManager.default.fileExists(atPath: newVocabulary.path) {
            try swapIn(newVocabulary, at: PersonalSpeech.vocabularyURL)
        }

        // Names and words you write with capitals (people, places, apps), the most used first, to listen for.
        var names: [String] = ["Hushkeys", "Myna"]
        let capitalised = forms.filter { key, form in
            form.contains(where: { $0.isUppercase }) && form.lowercased() == key && (counts[key] ?? 0) >= 2 && key != "i"
                && !key.hasPrefix("i'")
        }
        for (key, form) in capitalised.sorted(by: { (counts[$0.key] ?? 0) > (counts[$1.key] ?? 0) })
            where !names.contains(where: { $0.lowercased() == key }) {
            names.append(form)
            if names.count == 100 { break }
        }
        try JSONEncoder().encode(names).write(to: PersonalSpeech.wordsURL, options: .atomic)

        PersonalSpeech.language = locale.language.languageCode?.identifier
        PersonalSpeech.phraseCount = kept.count
        PersonalSpeech.builtAt = Date()
        PersonalSpeech.failed = false
        return kept.count
    }

    private static func swapIn(_ new: URL, at url: URL) throws {
        let files = FileManager.default
        if files.fileExists(atPath: url.path) {
            _ = try files.replaceItemAt(url, withItemAt: new)
        } else {
            try files.moveItem(at: new, to: url)
        }
    }
}

/// Apple's newer on-device speech model (SpeechTranscriber), downloaded from Apple once on your tap and then
/// kept and updated by iOS. The keyboard can't download it itself.
enum NewerSpeechModel {
    static func isInstalled() async -> Bool {
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
        let installed = await SpeechTranscriber.installedLocales
        return installed.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
    }

    static var isSupported: Bool { SpeechTranscriber.isAvailable }

    /// Downloads and installs the newer model and the dictation model for your language.
    static func install() async throws {
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
        var modules: [any SpeechModule] = [SpeechTranscriber(locale: locale, preset: .progressiveTranscription)]
        if let dictationLocale = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            modules.append(DictationTranscriber(locale: dictationLocale, preset: .progressiveLongDictation))
        }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            try await request.downloadAndInstall()
        }
    }
}
