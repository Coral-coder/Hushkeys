import Foundation
import Speech

/// A model download in progress.
struct SpeechModelDownload: Equatable {
    enum Stage: Equatable { case downloading, checking, stopping }

    let variantID: String
    let name: String
    let totalBytes: Int64
    var doneBytes: Int64
    var stage: Stage

    var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, Double(doneBytes) / Double(totalBytes))
    }
}

/// The speech engine you picked, the models on this iPhone, and the one download that may be running.
/// Downloads happen only when you tap Download, one at a time.
@MainActor
final class SpeechModelStore: ObservableObject {
    static let shared = SpeechModelStore()

    @Published private(set) var installed: [DownloadedSpeechModel] = []
    @Published private(set) var engine: SpeechEngineChoice = .parakeet
    @Published private(set) var selectedModelID: String?
    /// Why dictation isn't using your pick, or nil.
    @Published private(set) var fallbackNote: String?
    @Published private(set) var download: SpeechModelDownload?
    /// The latest result or problem, shown until the next one.
    @Published var message: String?

    private var downloadTask: Task<Void, Never>?
    private var fetcher: HubFileFetcher?

    private init() {
        SpeechModelFiles.cleanUp(keeping: nil)
        refresh()
    }

    func refresh() {
        installed = SpeechModelFiles.installed()
        engine = SpeechModelPrefs.engine
        selectedModelID = SpeechModelPrefs.downloadedModelID
        let resolved = SpeechModelFiles.resolve()
        fallbackNote = resolved.note ?? SpeechModelPrefs.fallbackNote
    }

    // MARK: Picking an engine

    func useParakeet() {
        SpeechModelPrefs.engine = .parakeet
        SpeechModelPrefs.fallbackNote = nil
        refresh()
    }

    func useApple() async {
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            _ = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
                SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
            }
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            message = "Speech Recognition is off for Hushkeys. Turn it on in Settings > Hushkeys to use Apple's speech."
            return
        }
        SpeechModelPrefs.engine = .apple
        SpeechModelPrefs.fallbackNote = nil
        refresh()
    }

    func use(_ model: DownloadedSpeechModel) {
        SpeechModelPrefs.downloadedModelID = model.id
        SpeechModelPrefs.engine = .downloaded
        SpeechModelPrefs.fallbackNote = nil
        refresh()
    }

    func isInstalled(_ id: String) -> Bool { installed.contains { $0.id == id } }

    // MARK: Deleting

    func delete(_ model: DownloadedSpeechModel) {
        let wasInUse = engine == .downloaded && selectedModelID == model.id
        SpeechModelFiles.delete(id: model.id)
        if wasInUse {
            SpeechModelPrefs.engine = .parakeet
            SpeechModelPrefs.downloadedModelID = nil
            SpeechModelPrefs.fallbackNote = nil
            message = "Deleted \(model.displayName). Dictation is back on Parakeet."
        } else {
            message = "Deleted \(model.displayName)."
        }
        refresh()
    }

    // MARK: Downloading

    /// Downloads a model's files, then loads it once to make sure it runs on this iPhone (for Whisper,
    /// fetching the tokenizer from the matching openai/whisper repo if the model doesn't ship one). Only a
    /// model that passes is listed.
    func startDownload(_ variant: HubModelVariant, license: String?) {
        guard download == nil else {
            message = "One download at a time. Wait for \(download?.name ?? "the current one") or cancel it."
            return
        }
        guard !isInstalled(variant.id) else {
            message = "\(variant.name) is already on this iPhone."
            return
        }
        message = nil
        download = SpeechModelDownload(variantID: variant.id, name: variant.name, totalBytes: variant.bytes,
                                       doneBytes: 0, stage: .downloading)
        downloadTask = Task { [weak self] in
            await self?.runDownload(variant, license: license)
        }
    }

    func cancelDownload() {
        guard download != nil else { return }
        download?.stage = .stopping
        downloadTask?.cancel()
        fetcher?.cancel()
    }

    private func progress(_ bytes: Int64, for id: String) {
        guard download?.variantID == id, download?.stage == .downloading else { return }
        download?.doneBytes = bytes
    }

    private func runDownload(_ variant: HubModelVariant, license: String?) async {
        let id = variant.id
        let fm = FileManager.default
        let partial = SpeechModelFiles.partialFolder(for: id)
        let finished = SpeechModelFiles.folder(for: id)
        let counter = ByteCounter()
        let fetcher = HubFileFetcher { [weak self] written in
            let total = counter.base + written
            Task { @MainActor in self?.progress(total, for: id) }
        }
        self.fetcher = fetcher
        defer {
            fetcher.invalidate()
            self.fetcher = nil
            downloadTask = nil
            download = nil
        }

        do {
            try? fm.removeItem(at: partial)
            let modelFolder = SpeechModelFiles.modelFolder(in: partial)
            try fm.createDirectory(at: modelFolder, withIntermediateDirectories: true)
            for file in variant.files {
                try Task.checkCancellation()
                guard let url = HuggingFaceHub.fileURL(repo: variant.repo, path: file.path) else {
                    throw HuggingFaceHub.Failure.badAddress
                }
                let destination = modelFolder.appendingPathComponent(variant.relativePath(file))
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await fetcher.fetch(url, to: destination)
                counter.add(file.size ?? 0)
            }
            try Task.checkCancellation()

            try? fm.removeItem(at: finished)
            try fm.moveItem(at: partial, to: finished)
            download?.stage = .checking

            switch variant.kind {
            case .whisper:
                let engine = WhisperEngine(folder: finished)
                try await engine.load(prewarm: true, allowTokenizerDownload: true)
                await engine.unload()
                try Task.checkCancellation()
                guard SpeechModelFiles.hasTokenizer(in: finished) else { throw StoreFailure.noTokenizer }
            case .parakeet:
                try await LocalParakeet.check(folder: finished, flavor: variant.flavor)
                try Task.checkCancellation()
            }

            let model = DownloadedSpeechModel(id: id, repo: variant.repo, variant: variant.folder, license: license,
                                              bytes: SpeechModelFiles.size(of: finished), downloadedAt: Date(),
                                              kind: variant.kind, flavor: variant.flavor)
            try SpeechModelFiles.writeInfo(model, in: finished)
            message = "\(variant.name) downloaded and runs on this iPhone. Tap it under Dictation in the app to use it."
        } catch {
            try? fm.removeItem(at: partial)
            try? fm.removeItem(at: finished)
            if error is CancellationError || Task.isCancelled || (error as? URLError)?.code == .cancelled {
                message = "Stopped downloading \(variant.name)."
            } else {
                message = "\(variant.name) wasn't added: \(error.localizedDescription)"
            }
        }
        refresh()
    }

    enum StoreFailure: LocalizedError {
        case noTokenizer
        var errorDescription: String? {
            switch self {
            case .noTokenizer: return "Whisper's tokenizer didn't download, so the model can't run offline."
            }
        }
    }
}

/// Bytes of the files already finished, read from the download delegate's queue.
final class ByteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var done: Int64 = 0
    var base: Int64 { lock.withLock { done } }
    func add(_ bytes: Int64) { lock.withLock { done += bytes } }
}

/// Downloads one file at a time with progress, and can be cancelled. No cookies, no credentials.
final class HubFileFetcher: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Failure: LocalizedError {
        case http(Int)
        var errorDescription: String? {
            switch self {
            case .http(let code): return "Hugging Face answered with error \(code)."
            }
        }
    }

    private let lock = NSLock()
    private let onProgress: @Sendable (Int64) -> Void
    private var session: URLSession?
    private var continuation: CheckedContinuation<Void, Error>?
    private var destination: URL?
    private var task: URLSessionDownloadTask?
    private var finishError: Error?
    private var cancelled = false

    /// `onProgress` gets the bytes written so far of the current file.
    init(onProgress: @escaping @Sendable (Int64) -> Void) {
        self.onProgress = onProgress
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 60
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }

    func fetch(_ url: URL, to destination: URL) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let started: Bool = lock.withLock {
                guard !self.cancelled, let session = self.session else { return false }
                let task = session.downloadTask(with: url)
                self.continuation = cont
                self.destination = destination
                self.finishError = nil
                self.task = task
                task.resume()
                return true
            }
            if !started { cont.resume(throwing: CancellationError()) }
        }
    }

    func cancel() {
        let running: URLSessionDownloadTask? = lock.withLock {
            cancelled = true
            return task
        }
        running?.cancel()
    }

    /// Breaks the session's hold on this object. Call once when done.
    func invalidate() {
        let old: URLSession? = lock.withLock {
            let old = session
            session = nil
            return old
        }
        old?.invalidateAndCancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file at `location` is gone once this returns, so it's moved now.
        let target: URL? = lock.withLock { destination }
        var problem: Error?
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            problem = Failure.http(http.statusCode)
        } else if let target {
            do {
                if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                try FileManager.default.moveItem(at: location, to: target)
            } catch {
                problem = error
            }
        }
        lock.withLock { finishError = problem }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (cont, problem, wasCancelled): (CheckedContinuation<Void, Error>?, Error?, Bool) = lock.withLock {
            let cont = continuation
            continuation = nil
            self.task = nil
            return (cont, error ?? finishError, cancelled)
        }
        guard let cont else { return }
        if wasCancelled {
            cont.resume(throwing: CancellationError())
        } else if let problem {
            cont.resume(throwing: problem)
        } else {
            cont.resume()
        }
    }
}
