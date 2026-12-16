import Foundation

/// A Whisper model downloaded from Hugging Face, as written to its folder's info.json once it was checked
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

    var displayName: String {
        variant.isEmpty ? repo : variant
    }

    static func makeID(repo: String, variant: String) -> String {
        variant.isEmpty ? repo : repo + "/" + variant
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
///             model/         the Core ML files from the repo (WhisperKit's model folder)
///             tokenizer/     Whisper's tokenizer, fetched while checking the model after download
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
            guard Self.hasModelFiles(in: dir) else {
                return Resolved(engine: .parakeet, model: nil,
                                note: "Some files of \(saved.displayName) are missing, so Parakeet is writing your text. "
                                    + "Delete it and download it again, or pick another engine.")
            }
            guard Self.hasTokenizer(in: dir) else {
                return Resolved(engine: .parakeet, model: nil,
                                note: "The tokenizer for \(saved.displayName) is missing, so Parakeet is writing your text. "
                                    + "Delete it and download it again, or pick another engine.")
            }
            return Resolved(engine: .downloaded, model: saved, note: nil)
        }
    }
}
