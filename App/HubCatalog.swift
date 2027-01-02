import Foundation

/// A model in a repo that can run on this iPhone.
struct HubVariantRow: Identifiable, Hashable {
    let variant: HubModelVariant
    /// True when the repo's maker (or WhisperKit's own list) names it for this iPhone.
    let listedForDevice: Bool
    var id: String { variant.id }
}

/// One repo in the model list. A repo is only listed once its files were read and at least one model in it
/// can be loaded by Hushkeys on this iPhone, so opening one never shows an empty page.
struct HubListing: Identifiable, Hashable {
    let repo: HuggingFaceHub.RepoSummary
    /// The models that run here, smallest first.
    let rows: [HubVariantRow]
    /// Models in the repo left out because they're too big for this iPhone.
    let hidden: Int

    var id: String { repo.id }

    /// "Whisper", "Parakeet" or "Whisper, Parakeet".
    var kinds: String {
        var names: [String] = []
        for row in rows where !names.contains(row.variant.kind.name) {
            names.append(row.variant.kind.name)
        }
        return names.joined(separator: ", ")
    }
}

/// The model list for one search: every public speech model on Hugging Face that Hushkeys can load, most
/// downloaded first, handed out ten at a time.
///
/// Hugging Face is asked for two lists, each already sorted by downloads (repos tagged for WhisperKit, and
/// speech-to-text repos tagged Core ML). They're merged by downloads, and each repo's file list is read
/// before it's shown: a repo with no model an engine can load, or only models too big for this iPhone, is
/// skipped.
actor HubCatalog {
    static let pageSize = 10
    /// File lists read at once.
    private static let batch = 6
    /// The most repos looked at for one page, so a search full of unusable repos still answers.
    private static let scanLimit = 150

    struct PageResult {
        let listings: [HubListing]
        /// True when a later page may hold more.
        let more: Bool
    }

    private struct Feed {
        let source: HuggingFaceHub.Source
        var waiting: [HuggingFaceHub.RepoSummary] = []
        var next: URL?
        var started = false
        var finished = false
    }

    private let text: String
    private var feeds: [Feed]
    private var seen: Set<String> = []
    private var listings: [HubListing] = []
    private var exhausted = false

    init(text: String) {
        self.text = text
        feeds = HuggingFaceHub.Source.allCases.map { Feed(source: $0) }
    }

    /// Page 0 is the ten most downloaded usable repos, page 1 the next ten, and so on.
    func page(_ index: Int) async throws -> PageResult {
        let start = index * Self.pageSize
        let end = start + Self.pageSize
        var scanned = 0
        // One more than the page needs, to know whether there's a next page.
        while listings.count <= end, !exhausted, scanned < Self.scanLimit {
            try Task.checkCancellation()
            var candidates: [HuggingFaceHub.RepoSummary] = []
            while candidates.count < Self.batch, let repo = try await nextCandidate() {
                candidates.append(repo)
            }
            if candidates.isEmpty {
                exhausted = true
                break
            }
            scanned += candidates.count
            let checked = try await Self.check(candidates)
            listings += checked
        }
        let slice = Array(listings.dropFirst(start).prefix(Self.pageSize))
        return PageResult(listings: slice, more: listings.count > end || !exhausted)
    }

    /// The most downloaded repo not handed out yet, across both lists.
    private func nextCandidate() async throws -> HuggingFaceHub.RepoSummary? {
        while true {
            for index in feeds.indices where feeds[index].waiting.isEmpty && !feeds[index].finished {
                let feed = feeds[index]
                if feed.started && feed.next == nil {
                    feeds[index].finished = true
                    continue
                }
                let page = try await HuggingFaceHub.page(feed.source, text: text, after: feed.next)
                feeds[index].started = true
                feeds[index].next = page.next
                // Each list arrives sorted; sorting again keeps the merge right if the Hub's order slips.
                feeds[index].waiting = page.repos.sorted { $0.downloads > $1.downloads }
                if page.repos.isEmpty && page.next == nil { feeds[index].finished = true }
            }
            var best: Int?
            for index in feeds.indices {
                guard let head = feeds[index].waiting.first else { continue }
                if let current = best, let currentHead = feeds[current].waiting.first,
                   currentHead.downloads >= head.downloads {
                    continue
                }
                best = index
            }
            guard let best else {
                // Nothing waiting: either every list is finished, or an empty page has a next page to fetch.
                if feeds.allSatisfy({ $0.finished }) { return nil }
                continue
            }
            let repo = feeds[best].waiting.removeFirst()
            if seen.insert(repo.id).inserted { return repo }
        }
    }

    /// Reads each repo's file list and keeps the repos with at least one model that runs here, in the order
    /// given. A repo whose files can't be read is skipped; if none of them can be read, the error is thrown
    /// (no connection, or Hugging Face is refusing requests).
    private static func check(_ repos: [HuggingFaceHub.RepoSummary]) async throws -> [HubListing] {
        var results: [(Int, HubListing?)] = []
        var failures = 0
        var lastError: Error?
        await withTaskGroup(of: (Int, Result<HubListing?, Error>).self) { group in
            for (index, repo) in repos.enumerated() {
                group.addTask {
                    do {
                        return (index, .success(try await listing(for: repo)))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            for await (index, outcome) in group {
                switch outcome {
                case .success(let listing):
                    results.append((index, listing))
                case .failure(let error):
                    failures += 1
                    lastError = error
                }
            }
        }
        if failures == repos.count, let lastError { throw lastError }
        return results.sorted { $0.0 < $1.0 }.compactMap { $0.1 }
    }

    /// The repo as a list entry, or nil when nothing in it runs on this iPhone with Hushkeys.
    static func listing(for repo: HuggingFaceHub.RepoSummary) async throws -> HubListing? {
        let entries = try await HuggingFaceHub.files(in: repo.id)
        let variants = HubModelVariant.find(in: repo.id, entries: entries)
        guard !variants.isEmpty else { return nil }
        // The repo's own device list, if its top-level config.json is in WhisperKit's format.
        var config: Data?
        if variants.contains(where: { $0.kind == .whisper }),
           entries.contains(where: { $0.type == "file" && $0.path == "config.json" }) {
            config = await HuggingFaceHub.smallFile(repo: repo.id, path: "config.json")
        }
        let fit = WhisperEngine.deviceFit(repoConfig: config)
        // Without the maker's word, a model is offered only if it's at most a quarter of this iPhone's memory.
        let limit = Int64(ProcessInfo.processInfo.physicalMemory / 4)
        var kept: [HubVariantRow] = []
        var left = 0
        for variant in variants {
            let name = variant.folder.isEmpty ? repo.id : variant.folder
            if variant.kind == .whisper, fit.supported.contains(name) {
                kept.append(HubVariantRow(variant: variant, listedForDevice: true))
            } else if variant.kind == .whisper, fit.disabled.contains(name) {
                left += 1
            } else if variant.bytes > 0 && variant.bytes <= limit {
                kept.append(HubVariantRow(variant: variant, listedForDevice: false))
            } else {
                left += 1
            }
        }
        guard !kept.isEmpty else { return nil }
        return HubListing(repo: repo, rows: kept, hidden: left)
    }
}
