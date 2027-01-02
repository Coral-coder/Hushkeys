import Foundation

/// Which engine runs a downloaded model.
enum SpeechModelKind: String, Codable {
    /// Whisper in WhisperKit's Core ML format.
    case whisper
    /// A Parakeet TDT model in FluidAudio's Core ML format.
    case parakeet

    var name: String {
        switch self {
        case .whisper: return "Whisper"
        case .parakeet: return "Parakeet"
        }
    }
}

/// A speech model downloaded from Hugging Face, as written to its folder's info.json once it was checked
/// to load on this iPhone. Only models with that file are listed or used.
struct DownloadedSpeechModel: Codable, Identifiable, Hashable {
    /// "owner/repo/variant-folder", or "owner/repo" when the model sits at the top of the repo.
    let id: String
    let repo: String
    /// The folder inside the repo that holds the model, "" for the top of the repo.
    let variant: String
    let license: String?
    let bytes: Int64
    let downloadedAt: Date
    /// The engine that runs it. Models downloaded before Hushkeys ran anything but Whisper have no kind
    /// in their info.json and are Whisper.
    let kind: SpeechModelKind
    /// For Parakeet, which member of the family it is (ParakeetLayout's flavor names).
    let flavor: String?

    var displayName: String {
        variant.isEmpty ? repo : variant
    }

    static func makeID(repo: String, variant: String) -> String {
        variant.isEmpty ? repo : repo + "/" + variant
    }

    private enum CodingKeys: String, CodingKey {
        case id, repo, variant, license, bytes, downloadedAt, kind, flavor
    }

    init(id: String, repo: String, variant: String, license: String?, bytes: Int64, downloadedAt: Date,
         kind: SpeechModelKind, flavor: String?) {
        self.id = id
        self.repo = repo
        self.variant = variant
        self.license = license
        self.bytes = bytes
        self.downloadedAt = downloadedAt
        self.kind = kind
        self.flavor = flavor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        repo = try c.decode(String.self, forKey: .repo)
        variant = try c.decode(String.self, forKey: .variant)
        license = try c.decodeIfPresent(String.self, forKey: .license)
        bytes = try c.decode(Int64.self, forKey: .bytes)
        downloadedAt = try c.decode(Date.self, forKey: .downloadedAt)
        kind = (try? c.decodeIfPresent(SpeechModelKind.self, forKey: .kind)) ?? .whisper
        flavor = try? c.decodeIfPresent(String.self, forKey: .flavor)
    }
}

/// The files a Parakeet TDT model needs on disk, by family member. The names are FluidAudio's
/// (ModelNames.ASR and ModelNames.TDTJa): its loader looks for exactly these in the model's folder.
enum ParakeetLayout {
    struct Spec: Hashable {
        /// "v3", "ultra", "redux", "phonon2", "bark3", "bark3Clean", "v2", "tdtCtc110m" or "tdtJa".
        let flavor: String
        /// The compiled Core ML folders.
        let parts: [String]
        let vocabulary: String
    }

    static let vocabulary = "parakeet_vocab.json"
    private static let v3Parts = ["Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc", "JointDecisionv3.mlmodelc"]
    private static let v2Parts = ["Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc", "JointDecision.mlmodelc"]
    private static let fusedParts = ["Preprocessor.mlmodelc", "Decoder.mlmodelc", "JointDecision.mlmodelc"]
    private static let japaneseParts = ["Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoderv2.mlmodelc", "Jointerv2.mlmodelc"]

    /// The family member in a repo FluidAudio publishes, by "owner/repo" or "owner/repo/folder" in lower case.
    private static let known: [String: String] = [
        "fluidinference/parakeet-ultra-coreml": "ultra",
        "fluidinference/parakeet-redux-coreml": "redux",
        "fluidinference/phonon-2-coreml": "phonon2",
        "fluidinference/bark-3.0-coreml/bark-3.0": "bark3",
        "fluidinference/bark-3.0-coreml/bark-3.0-clean": "bark3Clean",
        "fluidinference/parakeet-tdt-0.6b-v2-coreml": "v2",
        "fluidinference/parakeet-tdt-ctc-110m-coreml": "tdtCtc110m",
        "fluidinference/parakeet-0.6b-ja-coreml": "tdtJa",
    ]

    /// Repos that are never offered: Parakeet v3 is already built into Hushkeys (a download would be a second
    /// copy), and Phonon-2.5's encoder only runs on the graphics chip, which iOS refuses while Hushkeys is in
    /// the background, where dictation runs.
    private static let leftOut: Set<String> = [
        "fluidinference/parakeet-tdt-0.6b-v3-coreml",
        "muesli-hq/phonon-2.5-coreml",
    ]

    /// The spec a stored flavor stands for. Unknown names load as v3, the family's base contract.
    static func spec(for flavor: String?) -> Spec {
        let name = flavor ?? "v3"
        switch name {
        case "v2": return Spec(flavor: name, parts: v2Parts, vocabulary: vocabulary)
        case "tdtCtc110m": return Spec(flavor: name, parts: fusedParts, vocabulary: vocabulary)
        case "tdtJa": return Spec(flavor: name, parts: japaneseParts, vocabulary: "vocab.json")
        default: return Spec(flavor: name, parts: v3Parts, vocabulary: vocabulary)
        }
    }

    /// The Parakeet model in one folder of a repo, or nil when the folder doesn't hold one Hushkeys can load.
    /// `parts` are the folder's .mlmodelc names, `files` the names of the plain files right inside it.
    static func detect(repo: String, folder: String, parts: Set<String>, files: Set<String>) -> Spec? {
        let repoKey = repo.lowercased()
        guard !leftOut.contains(repoKey) else { return nil }
        let key = folder.isEmpty ? repoKey : repoKey + "/" + folder.lowercased()
        func has(_ names: [String]) -> Bool { names.allSatisfy(parts.contains) }

        if has(japaneseParts), files.contains("vocab.json") {
            return spec(for: "tdtJa")
        }
        guard files.contains(vocabulary) else { return nil }
        if has(v3Parts) {
            // A repo FluidAudio doesn't name loads by the family's base contract.
            let flavor = known[key] ?? "v3"
            let named = spec(for: flavor)
            return has(named.parts) ? named : spec(for: "v3")
        }
        if has(v2Parts) {
            return spec(for: "v2")
        }
        if has(fusedParts), !parts.contains("Encoder.mlmodelc") {
            return spec(for: "tdtCtc110m")
        }
        return nil
    }
}

/// Where downloaded speech models live, and what's on disk. Safe to call from any thread.
///
/// Layout, under the app's own Library/Application Support (kept across app updates, never purged by iOS
/// like Caches or tmp, and left out of iCloud and computer backups):
///
///     Hushkeys/SpeechModels/
///         <owner>~<repo>~<variant>/
///             info.json      written last, once the model loaded on this iPhone
///             model/         the Core ML files from the repo (WhisperKit's or FluidAudio's model folder)
///             tokenizer/     Whisper's tokenizer, fetched while checking a Whisper model after download
///         .partial-<...>/    a download in progress; removed if the app stops before it finishes
enum SpeechModelFiles {
    static let requiredParts = ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"]

    /// The folder all downloaded speech models live in. Created on first use and kept out of backups.
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Hushkeys", isDirectory: true)
            .appendingPathComponent("SpeechModels", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        excludeFromBackup(url)
        return url
    }

    static func folderName(for id: String) -> String {
        id.replacingOccurrences(of: "/", with: "~")
    }

    static func folder(for id: String) -> URL {
        root.appendingPathComponent(folderName(for: id), isDirectory: true)
    }

    static func partialFolder(for id: String) -> URL {
        root.appendingPathComponent(".partial-" + folderName(for: id), isDirectory: true)
    }

    static func modelFolder(in folder: URL) -> URL { folder.appendingPathComponent("model", isDirectory: true) }
    static func tokenizerFolder(in folder: URL) -> URL { folder.appendingPathComponent("tokenizer", isDirectory: true) }
    static func infoFile(in folder: URL) -> URL { folder.appendingPathComponent("info.json") }

    /// Large files that are easy to download again don't belong in backups.
    static func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Every model that finished downloading and passed its check, newest first.
    static func installed() -> [DownloadedSpeechModel] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var models: [DownloadedSpeechModel] = []
        for name in names where !name.hasPrefix(".") {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            guard let data = try? Data(contentsOf: infoFile(in: folder)),
                  let model = try? decoder.decode(DownloadedSpeechModel.self, from: data) else { continue }
            models.append(model)
        }
        return models.sorted { $0.downloadedAt > $1.downloadedAt }
    }

    static func model(id: String) -> DownloadedSpeechModel? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: infoFile(in: folder(for: id))) else { return nil }
        return try? decoder.decode(DownloadedSpeechModel.self, from: data)
    }

    static func writeInfo(_ model: DownloadedSpeechModel, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(model).write(to: infoFile(in: folder), options: .atomic)
    }

    /// True when the three Core ML parts WhisperKit needs are on disk.
    static func hasModelFiles(in folder: URL) -> Bool {
        let model = modelFolder(in: folder)
        return requiredParts.allSatisfy { FileManager.default.fileExists(atPath: model.appendingPathComponent($0).path) }
    }

    /// True when every file the model's engine needs is on disk.
    static func hasModelFiles(for saved: DownloadedSpeechModel, in folder: URL) -> Bool {
        switch saved.kind {
        case .whisper:
            return hasModelFiles(in: folder)
        case .parakeet:
            let model = modelFolder(in: folder)
            let spec = ParakeetLayout.spec(for: saved.flavor)
            return (spec.parts + [spec.vocabulary])
                .allSatisfy { FileManager.default.fileExists(atPath: model.appendingPathComponent($0).path) }
        }
    }

    /// True when Whisper's tokenizer is on disk, so loading the model needs no network at all.
    static func hasTokenizer(in folder: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: modelFolder(in: folder).appendingPathComponent("tokenizer.json").path) { return true }
        let tokenizer = tokenizerFolder(in: folder)
        guard let walker = fm.enumerator(at: tokenizer, includingPropertiesForKeys: nil) else { return false }
        while let url = walker.nextObject() as? URL {
            if url.lastPathComponent == "tokenizer.json" { return true }
        }
        return false
    }

    /// Bytes used on disk by a folder and everything in it.
    static func size(of folder: URL) -> Int64 {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        while let url = walker.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    static func delete(id: String) {
        try? FileManager.default.removeItem(at: folder(for: id))
    }

    /// Removes what an interrupted download left: partial folders, and model folders that never passed their
    /// check. `keeping` is a download still running.
    static func cleanUp(keeping activeID: String?) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        let active = activeID.map(folderName(for:))
        for name in names {
            if let active, name == active || name == ".partial-" + active { continue }
            let folder = root.appendingPathComponent(name, isDirectory: true)
            if name.hasPrefix(".partial-") {
                try? fm.removeItem(at: folder)
            } else if !name.hasPrefix("."), !fm.fileExists(atPath: infoFile(in: folder).path) {
                try? fm.removeItem(at: folder)
            }
        }
    }

    // MARK: Which engine dictation uses

    struct Resolved {
        let engine: SpeechEngineChoice
        let model: DownloadedSpeechModel?
        /// Why the engine you picked isn't the one used, or nil.
        let note: String?
    }

    /// The engine dictation should use now. A picked model whose files are gone falls back to Parakeet,
    /// with the reason.
    static func resolve() -> Resolved {
        switch SpeechModelPrefs.engine {
        case .parakeet:
            return Resolved(engine: .parakeet, model: nil, note: nil)
        case .apple:
            return Resolved(engine: .apple, model: nil, note: nil)
        case .downloaded:
            guard let id = SpeechModelPrefs.downloadedModelID else {
                return Resolved(engine: .parakeet, model: nil,
                                note: "No downloaded model is picked, so Parakeet is writing your text.")
            }
            let dir = Self.folder(for: id)
            guard let saved = Self.model(id: id) else {
                return Resolved(engine: .parakeet, model: nil,
                                note: "The model \(id) isn't on this iPhone any more, so Parakeet is writing your text. "
                                    + "Download it again or pick another engine.")
            }
            guard Self.hasModelFiles(for: saved, in: dir) else {
                return Resolved(engine: .parakeet, model: nil,
                                note: "Some files of \(saved.displayName) are missing, so Parakeet is writing your text. "
                                    + "Delete it and download it again, or pick another engine.")
            }
            guard saved.kind != .whisper || Self.hasTokenizer(in: dir) else {
                return Resolved(engine: .parakeet, model: nil,
                                note: "The tokenizer for \(saved.displayName) is missing, so Parakeet is writing your text. "
                                    + "Delete it and download it again, or pick another engine.")
            }
            return Resolved(engine: .downloaded, model: saved, note: nil)
        }
    }
}
