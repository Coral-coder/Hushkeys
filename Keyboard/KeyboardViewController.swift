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
    @Published var liveText = ""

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

    func micTapped() {
        switch mic {
        case .idle, .waitingForApp:
            if hasFullAccess && InKeyboardDictation.micGranted {
                startLocal()
            } else {
                startThroughApp()
            }
        case .listening:
            if listeningLocally { stopLocal() } else { Bridge.post(.stop); mic = .transcribing }
        case .transcribing:
            break
        }
    }

    private func startLocal() {
        liveText = ""
        local.onLiveText = { [weak self] text in self?.liveText = text }
        mic = .listening
        listeningLocally = true
        Task {
            do {
                try await local.start()
            } catch {
                // Model not downloaded yet, or iOS refused the mic here: let the app do it.
                await local.cancel()
                listeningLocally = false
                startThroughApp()
            }
        }
    }

    private func stopLocal() {
        mic = .transcribing
        Task {
            let text = await local.stop()
            listeningLocally = false
            liveText = ""
            insert(text)
            mic = .idle
        }
    }

    private func startThroughApp() {
        if Bridge.sessionAlive {
            Bridge.post(.start)
            mic = .listening
        } else if let url = URL(string: "\(Bridge.urlScheme)://start") {
            mic = .waitingForApp
            openApp(url)
        }
    }

    func stopIfListening() {
        guard listeningLocally else { return }
        listeningLocally = false
        mic = .idle
        Task { await local.cancel() }
    }

    func syncPhase() {
        guard !listeningLocally else { return }
        guard Bridge.sessionAlive else { if mic != .waitingForApp { mic = .idle }; return }
        switch Bridge.phase {
        case .idle: mic = .idle
        case .listening: mic = .listening
        case .transcribing: mic = .transcribing
        }
    }

    func insertPendingTranscript() {
        guard let text = Bridge.takeTranscript() else { return }
        insert(text)
        mic = .idle
    }

    private func insert(_ text: String) {
        guard !text.isEmpty, let proxy = proxy() else { return }
        let before = proxy.documentContextBeforeInput ?? ""
        let needsSpace = !(before.isEmpty || before.last?.isWhitespace == true)
        proxy.insertText((needsSpace ? " " : "") + text)
    }

    func type(_ key: String) {
        proxy()?.insertText(shifted ? key.uppercased() : key)
        shifted = false
    }

    func delete() { proxy()?.deleteBackward() }
    func newline() { proxy()?.insertText("\n") }
    func space() { proxy()?.insertText(" ") }
}
