import SwiftUI
import UIKit

/// Voice-first keyboard. By default it's a thin strip: a big mic, the globe, delete, return and a small
/// bars handle. Tapping the bars opens a compact typing keyboard; tapping them again folds it away.
final class KeyboardViewController: UIInputViewController {
    private let model = KeyboardModel()
    private let listener = SignalListener()
    private var heightConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
        model.proxy = { [weak self] in self?.textDocumentProxy }
        model.advance = { [weak self] in self?.advanceToNextInputMode() }
        model.openApp = { [weak self] url in self?.openContainingApp(url) }
        model.onResize = { [weak self] in self?.updateHeight() }

        let host = UIHostingController(rootView: KeyboardView(model: model))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)

        let height = view.heightAnchor.constraint(equalToConstant: model.height)
        height.priority = .defaultHigh
        height.isActive = true
        heightConstraint = height

        listener.on(.text) { [weak self] in self?.model.insertPendingTranscript() }
        listener.on(.state) { [weak self] in self?.model.syncPhase() }
        listener.on(.partial) { [weak self] in self?.model.partialArrived() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        model.keyboardAppeared()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        model.stopIfListening()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.showsGlobe = needsInputModeSwitchKey
        model.hasFullAccess = hasFullAccess
        model.syncPhase()
        model.insertPendingTranscript()
    }

    private func updateHeight() {
        heightConstraint?.constant = model.height
        view.setNeedsLayout()
    }

    /// Fallback only. Apple DTS's suggested way for a keyboard to open its containing app (needs Full Access on iOS 26).
    private func openContainingApp(_ url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
    }
}

@MainActor
final class KeyboardModel: ObservableObject {
    enum MicState { case idle, waitingForApp, listening, transcribing }

    /// Dictation runs in the keyboard when it can (Full Access, mic allowed, speech model installed);
    /// otherwise it falls back to opening the Hushkeys app to listen.
    private let local = InKeyboardDictation()
    private var listeningLocally = false

    /// Live words this take has typed into the text field, so each update only rewrites what changed.
    private var shown = ""
    private var previouslyShown = ""
    private var spacer = ""
    /// Set when the cursor isn't right after the live words any more (you tapped elsewhere in the text):
    /// live typing stops and only the words after the ones already typed go in at the end.
    private var liveLost = false

    @Published var expanded = false { didSet { onResize?() } }
    @Published var shifted = false
    @Published var mic: MicState = .idle
    @Published var showsGlobe = true
    @Published var hasFullAccess = false

    var proxy: () -> UITextDocumentProxy? = { nil }
    var advance: () -> Void = {}
    var openApp: (URL) -> Void = { _ in }
    var onResize: (() -> Void)?

    var height: CGFloat { expanded ? 216 : 52 }

    /// The keyboard just came up: start listening right away, without a tap, when that can happen here.
    func keyboardAppeared() {
        guard Bridge.autoListen, hasFullAccess, mic == .idle else { return }
        if InKeyboardDictation.micGranted {
            startLocal(automatic: true)
        } else if Bridge.sessionAlive {
            startThroughApp()
        }
    }

    func micTapped() {
        switch mic {
        case .idle, .waitingForApp:
            if hasFullAccess && InKeyboardDictation.micGranted {
                startLocal(automatic: false)
            } else {
                startThroughApp()
            }
        case .listening:
            if listeningLocally { stopLocal() } else { Bridge.post(.stop); mic = .transcribing }
        case .transcribing:
            break
        }
    }

    private func startLocal(automatic: Bool) {
        beginLive()
        local.onLiveText = { [weak self] text in self?.showLive(text) }
        mic = .listening
        listeningLocally = true
        Task {
            do {
                try await local.start()
            } catch {
                // Model not downloaded yet, or iOS refused the mic here. On a tap, let the app do it; when the
                // keyboard just opened, only use the app if its session is already on, so it never jumps apps.
                await local.cancel()
                listeningLocally = false
                if !automatic || Bridge.sessionAlive { startThroughApp() } else { mic = .idle }
            }
        }
    }

    private func stopLocal(then action: (() -> Void)? = nil) {
        mic = .transcribing
        Task {
            let text = await local.stop()
            listeningLocally = false
            finishLive(text)
            mic = .idle
            action?()
        }
    }

    private func startThroughApp() {
        if Bridge.sessionAlive {
            beginLive()
            Bridge.post(.start)
            mic = .listening
        } else if let url = URL(string: "\(Bridge.urlScheme)://start") {
            mic = .waitingForApp
            openApp(url)
        }
    }

    /// The keyboard is going away. Live words already typed stay where they are.
    func stopIfListening() {
        if listeningLocally {
            listeningLocally = false
            mic = .idle
            Task { await local.cancel() }
        } else if mic == .listening {
            Bridge.post(.cancel)
            mic = .idle
        }
        beginLive()
    }

    func syncPhase() {
        guard !listeningLocally else { return }
        guard Bridge.sessionAlive else { if mic != .waitingForApp { mic = .idle }; return }
        switch Bridge.phase {
        case .idle: mic = .idle
        case .listening:
            if mic != .listening { beginLive() }
            mic = .listening
        case .transcribing: mic = .transcribing
        }
    }

    /// Live words from the app's take.
    func partialArrived() {
        guard mic == .listening, !listeningLocally else { return }
        showLive(Bridge.partial)
    }

    func insertPendingTranscript() {
        guard let text = Bridge.takeTranscript() else { return }
        finishLive(text)
        mic = .idle
    }

    // MARK: Live text in the field

    private func beginLive() {
        shown = ""
        previouslyShown = ""
        liveLost = false
    }

    /// Makes the take's words in the field read `text`, deleting and typing only the part that changed.
    private func showLive(_ text: String) {
        guard !liveLost, let proxy = proxy() else { return }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if shown.isEmpty {
            let before = proxy.documentContextBeforeInput ?? ""
            spacer = (before.isEmpty || before.last?.isWhitespace == true) ? "" : " "
        } else if !cursorIsAfterLiveWords(proxy) {
            liveLost = true
            return
        }
        let target = words.isEmpty ? "" : spacer + words
        let keep = zip(shown, target).prefix(while: { $0 == $1 }).count
        for _ in 0..<(shown.count - keep) { proxy.deleteBackward() }
        let added = String(target.dropFirst(keep))
        if !added.isEmpty { proxy.insertText(added) }
        previouslyShown = shown
        shown = target
    }

    /// Some apps update the text before the cursor a moment late, so the previous live words count too.
    private func cursorIsAfterLiveWords(_ proxy: UITextDocumentProxy) -> Bool {
        let before = proxy.documentContextBeforeInput ?? ""
        func ends(with words: String) -> Bool {
            before.count >= words.count ? before.hasSuffix(words) : words.hasSuffix(before)
        }
        return ends(with: shown) || ends(with: previouslyShown)
    }

    /// The take is over: swap the live words for the final transcript.
    private func finishLive(_ text: String) {
        defer { beginLive() }
        if shown.isEmpty {
            insert(text)
        } else if liveLost {
            let typed = shown.trimmingCharacters(in: .whitespaces)
            insert(text.hasPrefix(typed) ? String(text.dropFirst(typed.count)).trimmingCharacters(in: .whitespaces) : "")
        } else if !text.isEmpty {
            showLive(text)
        }
    }

    private func insert(_ text: String) {
        guard !text.isEmpty, let proxy = proxy() else { return }
        let before = proxy.documentContextBeforeInput ?? ""
        let needsSpace = !(before.isEmpty || before.last?.isWhitespace == true)
        proxy.insertText((needsSpace ? " " : "") + text)
    }

    // MARK: Keys. Touching a key while listening ends the take first, so the live words stay put.

    private func afterListening(_ action: @escaping () -> Void) {
        guard mic == .listening else { action(); return }
        if listeningLocally {
            stopLocal(then: action)
        } else {
            Bridge.post(.cancel)
            mic = .idle
            beginLive()
            action()
        }
    }

    func type(_ key: String) {
        afterListening { [weak self] in
            guard let self else { return }
            self.proxy()?.insertText(self.shifted ? key.uppercased() : key)
            self.shifted = false
        }
    }

    func delete() { afterListening { [weak self] in self?.proxy()?.deleteBackward() } }
    func newline() { afterListening { [weak self] in self?.proxy()?.insertText("\n") } }
    func space() { afterListening { [weak self] in self?.proxy()?.insertText(" ") } }
}
