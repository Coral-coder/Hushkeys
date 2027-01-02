import Foundation

/// Read-only, anonymous access to Hugging Face's public API: search for speech models in the formats
/// Hushkeys can load and list a repo's files. Used only while you browse models, and to download the one
/// you tap. Nothing about you or your dictation is ever sent: no token, no cookies, no audio, no text.
enum HuggingFaceHub {
    static let host = "huggingface.co"

    /// WhisperKit's library tag on the Hub (huggingface.js model-libraries.ts names it "whisperkit").
    static let libraryTag = "whisperkit"

    /// The two searches the model list is built from. Each is sorted by downloads on the Hub's side.
    enum Source: CaseIterable {
        /// Repos tagged for WhisperKit: Whisper in the Core ML format WhisperKit loads.
        case whisperKit
        /// Speech-to-text repos tagged Core ML. Parakeet in FluidAudio's format is among them.
        case coreMLSpeech
    }

    /// One page of a search, and where the next page is (nil at the end).
    struct Page {
        let repos: [RepoSummary]
        let next: URL?
    }

    /// No cookies, no cache on disk, no credentials.
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    enum Failure: LocalizedError {
        case badAddress, http(Int), unreadable

        var errorDescription: String? {
            switch self {
            case .badAddress: return "Couldn't make the Hugging Face address."
            case .http(let code): return "Hugging Face answered with error \(code)."
            case .unreadable: return "Couldn't read Hugging Face's answer."
            }
        }
    }

    // MARK: Search

    struct RepoSummary: Decodable, Identifiable, Hashable {
        let id: String
        let downloads: Int
        let likes: Int
        let tags: [String]
        let lastModified: String?
        /// Gated repos need an account, and Hushkeys downloads anonymously, so they're left out.
        let gated: Bool

        var license: String? {
            tags.first(where: { $0.hasPrefix("license:") }).map { String($0.dropFirst("license:".count)) }
        }

        private enum CodingKeys: String, CodingKey { case id, modelId, downloads, likes, tags, lastModified, gated }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let id = try c.decodeIfPresent(String.self, forKey: .id) {
                self.id = id
            } else {
                id = try c.decode(String.self, forKey: .modelId)
            }
            downloads = (try? c.decodeIfPresent(Int.self, forKey: .downloads)) ?? 0
            likes = (try? c.decodeIfPresent(Int.self, forKey: .likes)) ?? 0
            tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
            lastModified = try? c.decodeIfPresent(String.self, forKey: .lastModified)
            // false, or "auto"/"manual" when gated.
            if let flag = try? c.decodeIfPresent(Bool.self, forKey: .gated) {
                gated = flag
            } else if (try? c.decodeIfPresent(String.self, forKey: .gated)) != nil {
                gated = true
            } else {
                gated = false
            }
        }
    }

    /// One page of public repos from a source, most downloaded first. GET /api/models with filter, search,
    /// sort, limit and expand, the parameters huggingface_hub's list_models sends; later pages come from the
    /// Link header's next address (`cursor`).
    static func page(_ source: Source, text: String, after cursor: URL? = nil) async throws -> Page {
        let url: URL
        if let cursor {
            url = cursor
        } else {
            var parts = URLComponents()
            parts.scheme = "https"
            parts.host = host
            parts.path = "/api/models"
            var items: [URLQueryItem] = []
            switch source {
            case .whisperKit:
                items.append(URLQueryItem(name: "filter", value: libraryTag))
            case .coreMLSpeech:
                items.append(URLQueryItem(name: "pipeline_tag", value: "automatic-speech-recognition"))
                items.append(URLQueryItem(name: "filter", value: "coreml"))
            }
            items.append(URLQueryItem(name: "sort", value: "downloads"))
            items.append(URLQueryItem(name: "limit", value: "50"))
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { items.append(URLQueryItem(name: "search", value: trimmed)) }
            for field in ["downloads", "likes", "tags", "lastModified", "gated"] {
                items.append(URLQueryItem(name: "expand", value: field))
            }
            parts.queryItems = items
            guard let built = parts.url else { throw Failure.badAddress }
            url = built
        }
        let (data, response) = try await get(url)
        guard let repos = try? JSONDecoder().decode([RepoSummary].self, from: data) else { throw Failure.unreadable }
        // Gated repos need an account. The tag check keeps the WhisperKit search honest if a name-only
        // match slips in.
        let kept = repos.filter { repo in
            guard !repo.gated else { return false }
            switch source {
            case .whisperKit: return repo.tags.contains(libraryTag)
            case .coreMLSpeech: return true
            }
        }
        return Page(repos: kept, next: nextPage(response))
    }

    // MARK: Files

    struct TreeEntry: Decodable, Hashable {
        /// "file" or "directory".
        let type: String
        let path: String
        /// Bytes; for LFS and Xet files this is the real file size, not the pointer's.
        let size: Int64?
    }

    /// Every file and folder in the repo's main branch. GET /api/models/{repo}/tree/main?recursive=true,
    /// following the Link header's next page (the Hub sends up to 1000 entries per page).
    static func files(in repo: String) async throws -> [TreeEntry] {
        guard let start = URL(string: "https://\(host)/api/models/\(escapedPath(repo))/tree/main?recursive=true&expand=false")
        else { throw Failure.badAddress }
        var entries: [TreeEntry] = []
        var next: URL? = start
        var pages = 0
        while let url = next, pages < 40 {
            pages += 1
            let (data, response) = try await get(url)
            guard let page = try? JSONDecoder().decode([TreeEntry].self, from: data) else { throw Failure.unreadable }
            entries += page
            next = nextPage(response)
        }
        return entries
    }

    /// The download address of one file: https://huggingface.co/{repo}/resolve/main/{path}.
    static func fileURL(repo: String, path: String) -> URL? {
        URL(string: "https://\(host)/\(escapedPath(repo))/resolve/main/\(escapedPath(path))")
    }

    /// A small file's contents, or nil if it isn't there.
    static func smallFile(repo: String, path: String) async -> Data? {
        guard let url = fileURL(repo: repo, path: path) else { return nil }
        do {
            let (data, _) = try await get(url)
            return data
        } catch {
            return nil
        }
    }

    // MARK: Plumbing

    private static func get(_ url: URL) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw Failure.http(http.statusCode)
        }
        return (data, response)
    }

    /// Escapes each part of a slash-separated path, keeping the slashes.
    static func escapedPath(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        return path.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
            .joined(separator: "/")
    }

    /// `Link: <https://huggingface.co/api/...&cursor=...>; rel="next"`. Only followed on huggingface.co.
    private static func nextPage(_ response: URLResponse) -> URL? {
        guard let link = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Link") else { return nil }
        for part in link.components(separatedBy: ",") where part.contains("rel=\"next\"") {
            guard let open = part.firstIndex(of: "<"), let close = part.firstIndex(of: ">"), open < close else { continue }
            let address = String(part[part.index(after: open)..<close])
            if let url = URL(string: address), url.scheme == "https", url.host == host { return url }
        }
        return nil
    }
}

// MARK: Models inside a repo

/// One model Hushkeys can load: a folder holding the compiled Core ML models (.mlmodelc) its engine needs.
/// Whisper needs WhisperKit's AudioEncoder, TextDecoder and MelSpectrogram; Parakeet needs FluidAudio's
/// parts and vocabulary (ParakeetLayout). Uncompiled .mlpackage models aren't offered.
struct HubModelVariant: Identifiable, Hashable {
    let repo: String
    /// The folder in the repo, "" when the model is at the top.
    let folder: String
    /// The files to download, with their paths in the repo.
    let files: [HuggingFaceHub.TreeEntry]
    let kind: SpeechModelKind
    /// For Parakeet, the family member (ParakeetLayout's flavor names).
    let flavor: String?

    var id: String { DownloadedSpeechModel.makeID(repo: repo, variant: folder) }
    var name: String { folder.isEmpty ? repo : folder }
    var bytes: Int64 { files.reduce(0) { $0 + ($1.size ?? 0) } }

    /// Path of a file relative to the variant folder.
    func relativePath(_ entry: HuggingFaceHub.TreeEntry) -> String {
        folder.isEmpty ? entry.path : String(entry.path.dropFirst(folder.count + 1))
    }

    /// Finds every loadable model folder in a repo's file list. A Whisper model's files are its .mlmodelc
    /// folders and the JSON files beside them (config, generation config, and a tokenizer if the repo ships
    /// one). A Parakeet model's files are the parts its family member needs and its vocabulary.
    static func find(in repo: String, entries: [HuggingFaceHub.TreeEntry]) -> [HubModelVariant] {
        let files = entries.filter { $0.type == "file" }
        // For every folder: the .mlmodelc folders right inside it, and the plain files right inside it.
        var partsByFolder: [String: Set<String>] = [:]
        var plainByFolder: [String: Set<String>] = [:]
        for file in files {
            let components = file.path.split(separator: "/").map(String.init)
            guard let last = components.last else { continue }
            plainByFolder[components.dropLast().joined(separator: "/"), default: []].insert(last)
            guard components.count >= 2 else { continue }
            for index in 0..<(components.count - 1) where components[index].hasSuffix(".mlmodelc") {
                let folder = components[0..<index].joined(separator: "/")
                partsByFolder[folder, default: []].insert(components[index])
                break
            }
        }
        var variants: [HubModelVariant] = []
        for (folder, parts) in partsByFolder {
            let prefix = folder.isEmpty ? "" : folder + "/"
            if SpeechModelFiles.requiredParts.allSatisfy(parts.contains) {
                let mine = files.filter { file in
                    guard file.path.hasPrefix(prefix) else { return false }
                    let rest = file.path.dropFirst(prefix.count)
                    let first = rest.split(separator: "/").first.map(String.init) ?? ""
                    if first.hasSuffix(".mlmodelc") && rest.contains("/") { return true }
                    return !rest.contains("/") && rest.hasSuffix(".json")
                }
                variants.append(HubModelVariant(repo: repo, folder: folder, files: mine, kind: .whisper, flavor: nil))
            } else if let spec = ParakeetLayout.detect(repo: repo, folder: folder, parts: parts,
                                                       files: plainByFolder[folder] ?? []) {
                let wanted = Set(spec.parts)
                let mine = files.filter { file in
                    guard file.path.hasPrefix(prefix) else { return false }
                    let rest = file.path.dropFirst(prefix.count)
                    let first = rest.split(separator: "/").first.map(String.init) ?? ""
                    if rest.contains("/") { return wanted.contains(first) }
                    return rest == spec.vocabulary || rest == "config.json"
                }
                variants.append(HubModelVariant(repo: repo, folder: folder, files: mine, kind: .parakeet,
                                                flavor: spec.flavor))
            }
        }
        return variants.sorted { $0.bytes < $1.bytes }
    }
}
