import SwiftUI
import UIKit

/// Voice-first keyboard with a full typing keyboard behind it. It comes back the way you left it:
/// keys or the voice strip, and the mic on or off.
final class KeyboardViewController: UIInputViewController {
    /// Dec 27: every setting goes back to its default once (languages kept), before the keyboard reads any.
    private let settingsReset: Void = TypingProfile.resetSettingsOnce()
    private let model = KeyboardModel()
    private let listener = SignalListener()
    private var heightConstraint: NSLayoutConstraint?
    private let shake = ShakeDetector()
    private weak var hostingView: UIView?

    override func viewDidLoad() {
        super.viewDidLoad()
        model.proxy = { [weak self] in self?.typingProxy }
        model.rawContext = { [weak self] in self?.textDocumentProxy.documentContextBeforeInput }
        model.advance = { [weak self] in self?.advanceToNextInputMode() }
        model.inputModeList = { [weak self] view, event in
            guard let self else { return }
            if let event { self.handleInputModeList(from: view, with: event) } else { self.advanceToNextInputMode() }
        }
        model.openApp = { [weak self] url in self?.openContainingApp(url) }
        model.onResize = { [weak self] in self?.updateHeight() }
        model.micHost = view
        // iOS gives a keyboard no crash report it can read; keep the reason if it's an exception.
        NSSetUncaughtExceptionHandler { exception in
            let addresses = exception.callStackReturnAddresses
            let frames = HKNameFrames(addresses).joined(separator: "\n")
            var text = "\(exception.name.rawValue): \(exception.reason ?? "")\n\(frames)"
            // iOS refused a UIKit call in a keyboard: patch that method out from the next launch on.
            if let blocked = HKBlockedCaller(addresses) {
                MicTrace.addPatch(blocked)
                text += "\nWill patch out: \(blocked)"
            }
            MicTrace.noteException(text)
        }
        KeyboardModel.applyPatches()

        let host = UIHostingController(rootView: KeyboardView(model: model))
        hostingView = host.view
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

        model.loadWords()
        requestSupplementaryLexicon { [weak self] lexicon in
            DispatchQueue.main.async { self?.model.corrector.useSystemLexicon(lexicon) }
        }
    }

    /// The text proxy the typing code uses: keeps up with fast typing in apps that report changes late.
    private lazy var typingProxy = TypingProxy { [unowned self] in self.textDocumentProxy }

    /// When this open began and whether the process had just started, for the slow-open note.
    private var openBegan: CFTimeInterval = 0
    private var opensSoFar = 0

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        openBegan = CACurrentMediaTime()
        typingProxy.forget()
        // The Duo: no globe key (Hushkeys is the only keyboard there, so it had nothing to switch to). Other
        // iPhones follow iOS, as before.
        model.showsGlobe = DuoScreen.isDuo ? false : readNeedsGlobe()
        model.hasFullAccess = hasFullAccess
        if hasFullAccess { Prefs.noteKeyboardHasFullAccess() }
        model.isLandscape = traitCollection.verticalSizeClass == .compact
        model.hostApp = hostBundleID
        applyAppearance()
        if Theme.reload() { model.themeVersion += 1 }
        model.keyboardWillAppear()
        model.syncPhase()
        model.insertPendingTranscript()
        updateHeight()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        opensSoFar += 1
        let openMS = Int((CACurrentMediaTime() - openBegan) * 1000)
        if openBegan > 0, openMS > 400 {
            KeyboardHealth.appendNow("slow open: \(openMS) ms\(opensSoFar == 1 ? " (first open since it started)" : ""), \(model.healthDetail)")
        }
        // Hushkeys has its own mic, so iOS leaves its dictation mic off the strip under the keyboard. It only
        // takes once the keyboard is connected to a text field, which is why it's set here.
        hasDictationKey = true
        // iOS holds touches near the screen edges for its own gestures; keys there should react at once.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        model.keyboardAppeared()
        if Prefs.shakeToUndo { shake.start { [weak self] in self?.model.undoLast(byShake: true) } }
        model.edgeToEdge = Prefs.edgeToEdge
        model.blendEdges = Prefs.blendEdges
        model.vignette = Prefs.vignette
        model.vignetteStrength = Prefs.vignetteStrength
        // After the keyboard is on screen, so the window and the views above ours exist.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            EdgeToEdge.apply(controller: self, hosting: self.hostingView, themeColor: nil)
        }
    }

    /// iOS's warning is only noted, at most every 30 seconds and off the main thread. Build 35 to 39 also
    /// dropped drawn themes and asked the heap to hand pages back here, on the main thread, on every warning:
    /// that held up touches and made the theme redraw, so near the limit it ran again and again.
    private var lastWarningNote: CFTimeInterval = 0
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        let now = CACurrentMediaTime()
        guard now - lastWarningNote > 30 else { return }
        lastWarningNote = now
        let detail = model.healthDetail
        KeyboardHealth.queue.async { KeyboardHealth.appendNow("iOS warned it's short of memory, \(detail)") }
        model.diagNoteAlways("--- iOS warned the keyboard it's short of memory, \(MicTrace.availableMB()) MB free")
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        model.keyboardWillDisappear()
        shake.stop()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        model.isLandscape = traitCollection.verticalSizeClass == .compact
        // The Duo's inner screen gives the keyboard about 655 pt upright and 801 pt sideways; the cover screen
        // and other iPhones give 440 or less upright. iOS tells keyboards nothing about the fold, so the width
        // is what decides the layout.
        // Only on the Duo: every other iPhone keeps its older layout exactly (wideScreen stays false there).
        if DuoScreen.isDuo {
            let width = view.bounds.width
            let wide = width >= DuoScreen.wideWidth
            if width > 0, abs(width - model.keyboardWidth) >= 1 { model.keyboardWidth = width }
            if width > 0, wide != model.wideScreen {
                model.wideScreen = wide
                KeyboardHealth.appendNow("keyboard is \(Int(width)) pt wide: \(wide ? "big-screen layout" : "phone layout")")
                model.reloadKeyWarp()
                model.diagNoteAlways("--- keyboard is \(Int(width)) pt wide: \(wide ? "big-screen layout" : "phone layout")")
            }
        }
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        applyAppearance()
        model.textDidChange()
    }

    private func applyAppearance() {
        var dark = false
        if let exception = HKCatchException({ dark = self.textDocumentProxy.keyboardAppearance == .dark }) {
            KeyboardHealth.appendNow("iOS failed to say the field's appearance: \(exception.name.rawValue) \(exception.reason ?? "")")
        }
        // Runs after every key (textDidChange): only set it when it changes, so the trait update never repeats.
        let style: UIUserInterfaceStyle = dark ? .dark : .unspecified
        if view.overrideUserInterfaceStyle != style { view.overrideUserInterfaceStyle = style }
    }

    /// Whether iOS wants a globe key. On Dec 12 iOS threw inside this question as the keyboard opened on the
    /// Duo and the exception took the keyboard down. Now it's caught, noted in the health log, and the globe shows.
    private func readNeedsGlobe() -> Bool {
        var needs = true
        if let exception = HKCatchException({ needs = self.needsInputModeSwitchKey }) {
            KeyboardHealth.appendNow("iOS failed to say whether to show the globe key: \(exception.name.rawValue) \(exception.reason ?? ""); showing it")
            needs = true
        }
        return needs
    }

    /// The app this keyboard is typing into. Private and empty since iOS 26.4; the app has its own way then.
    private var hostBundleID: String? {
        // Older iOS answers to the first name, iOS 16 to 26.3 to the second; iOS 26.4 and later answer nil.
        for key in [["_host", "Bundle", "ID"].joined(), ["_host", "Application", "Bundle", "Identifier"].joined()] {
            for object in [parent as NSObject?, self as NSObject?] {
                guard let object, object.responds(to: NSSelectorFromString(key)),
                      let value = object.value(forKey: key) as? String,
                      !value.isEmpty, value != "<null>" else { continue }
                return value
            }
        }
        return nil
    }

    private func updateHeight() {
        heightConstraint?.constant = model.height
        view.setNeedsLayout()
    }

    /// Fallback only. Apple DTS's suggested way for a keyboard to open its containing app (needs Full Access on iOS 26).
    private func openContainingApp(_ url: URL) {
        var url = url
        // Tell the app where to send you back to, when iOS still says (before iOS 26.4).
        if let host = hostBundleID, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: "host", value: host)]
            url = parts.url ?? url
        }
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

struct Suggestion: Equatable {
    /// `candidate`: a Chinese or Japanese word for what's being composed (see Languages/LanguageInput.swift).
    /// `reply`: a short reply to the message you just copied, from Apple's on-device model.
    /// `t9`: a word for the number keys pressed so far.
    enum Kind { case typed, fix, word, prediction, swipe, replacement, emoji, candidate, reply, t9 }
    var text: String
    var kind: Kind
    var isDefault = false
    /// For a candidate: how much of the composing input it uses up.
    var consumed = 0
}

@MainActor
final class KeyboardModel: ObservableObject {
    /// Which keyboard this is since its process started, for the touch log: iOS sometimes makes a second
    /// keyboard while the first is still up, and the log tells them apart.
    nonisolated(unsafe) private static var made = 0
    private(set) lazy var number: Int = {
        KeyboardModel.made += 1
        return KeyboardModel.made
    }()
    /// Set at each open when the keyboard before never closed normally (a crash, iOS ending it, or a second one).
    private var previousEndedOpen = false
    enum MicState { case idle, waitingForApp, listening, transcribing }

    /// Dictation runs in the keyboard when it can (Full Access, mic allowed, speech model installed);
    /// otherwise it falls back to opening the Hushkeys app to listen.
    /// The keyboard records through a hidden web view (see WebMicCapture), because iOS won't let a keyboard
    /// record by itself. Nothing exists or runs until you tap the mic.
    private let local = InKeyboardDictation()
    /// The keyboard's view, where the hidden web view that records the mic goes.
    var micHost: UIView? {
        get { local.host }
        set { local.host = newValue }
    }
    /// A short line shown in place of suggestions when the mic couldn't start.
    @Published var micNotice: String?
    private var noticeClear: Task<Void, Never>?
    private var listeningLocally = false
    /// True from the tap until the mic is open or has failed, so a second tap can't start a second one.
    private var startingLocally = false
    private var memoryWatch: Task<Void, Never>?

    let corrector = Corrector()
    let feedback = Feedback()

    /// Live words this take has typed into the text field, so each update only rewrites what changed.
    private var shown = ""
    private var previouslyShown = ""
    private var spacer = ""
    /// Set when the cursor isn't right after the live words any more (you tapped elsewhere in the text):
    /// live typing stops and only the words after the ones already typed go in at the end.
    private var liveLost = false
    /// The take's words as they only ever grow: typed once, never deleted or retyped, and a pause keeps
    /// everything said before it.
    private var live = LiveWords()
    /// The take's newest transcript as heard, every word including the newest, which waits for the next word.
    private var lastLive = ""
    /// Characters of `live.text` already left where you typed while the take listened. Only what's said
    /// after them goes in, at the cursor.
    private var placed = 0
    /// Where the words being typed now start in `live.text`.
    private var partStart = 0
    /// Live words wait until a moment after your last key, so they never land in the middle of what you type.
    private var liveHoldUntil: CFTimeInterval = 0
    /// Types the newest word once you go quiet, so the last word never waits for a word after it.
    private var settleTask: Task<Void, Never>?
    /// Bumped at each live result and each reset, so a settle only acts on the words it was armed for.
    private var liveVersion = 0
    private var heldLive: String?
    private var heldFinish: String?
    private var holdTask: Task<Void, Never>?
    /// Bumped whenever a take is cut off (a second mic tap, or the message was sent), so the old take's
    /// last steps don't type anything.
    private var takeID = 0
    /// When you tapped the mic to stop a take the Hushkeys app is listening to, so the app's late "still
    /// listening" doesn't turn the mic back on.
    private var appStopAskedAt: CFTimeInterval = 0
    /// The message was sent while the app was listening: whatever it sends back is dropped.
    private var dropAppTranscript = false
    /// The field had text the last time we looked, so it emptying means the app cleared it.
    var fieldHadText = false

    /// Keyboard mode (keys showing) or dictation mode (the voice strip). Remembered between opens.
    @Published var expanded = Prefs.lastExpanded { didSet { onResize?() } }
    @Published var mic: MicState = .idle
    @Published var showsGlobe = true
    @Published var hasFullAccess = false
    @Published var isLandscape = false { didSet { if isLandscape != oldValue { onResize?() } } }
    /// The keyboard is on a big screen (the iPhone Duo open): keys split under each thumb, tools in the middle.
    @Published var wideScreen = false
    /// The keyboard's own width, for the big screen's middle tools.
    @Published var keyboardWidth: CGFloat = 0
    /// Loudness of the mic, 0...1, while the keyboard listens by itself.
    @Published var level: Float = 0
    /// Bumped when the theme changes so every view repaints.
    @Published var themeVersion = 0

    // Typing state (see Typing.swift).
    @Published var layer: KeyLayer = .letters
    /// The key rows last built and what they were built from. SwiftUI asks for the grid's settings on every
    /// change to the model (several times per keystroke); the rows are made again only when one of these changes.
    var rowsCache: (key: [String], rows: [RowSpec])?
    @Published var shift: ShiftState = .off
    @Published var suggestions: [Suggestion] = []
    @Published var keyboardType: UIKeyboardType = .default {
        didSet { if Self.numeric(keyboardType) != Self.numeric(oldValue) { onResize?() } }
    }
    @Published var returnLabel: String?
    @Published var returnIsAction = false
    @Published var swipeEnabled = Prefs.swipeTyping
    @Published var swipeSensitivity = Prefs.swipeSensitivity
    @Published var t9On = Prefs.t9Keypad
    /// Writing letters one stroke at a time (Tools > Write).
    @Published var writingOn = Prefs.strokeWriting
    /// 0 standard, 1 bigger, 2 biggest (Tools > Keys).
    @Published var keySize = Prefs.keySize { didSet { if keySize != oldValue { onResize?() } } }
    /// T9: the keys pressed for the word in progress, what's shown for it, its words and which is shown.
    var t9Digits = ""
    var t9Shown = ""
    var t9Choices: [String] = []
    var t9Choice = 0
    var t9Caps: ShiftState = .off
    var t9Around: TypingContext?

    // Build 25 switches, read when the keyboard comes up (see KeyboardPrefs.swift).
    @Published var heatOverlay = Prefs.heatOverlay
    /// Matrix rain holding still while you type, when you've turned that on in the app.
    @Published var rainHeld = false
    var rainPauses = Prefs.rainPausesWhileTyping
    var rainHoldTask: Task<Void, Never>?
    /// Memory is running low: caches have been let go once, until memory comes back. The effects keep going.
    var lastHealthNote: CFTimeInterval = 0
    var lastSlowNote: CFTimeInterval = 0
    @Published var aimOverlay = Prefs.aimOverlay
    @Published var heatAtFinger = Prefs.heatAtFinger
    /// Touch correction from Typing settings: 0 off, 1 light, 2 strong (see KeyGridView.Config).
    @Published var touchCorrection = Prefs.touchCorrection
    /// Keys that warp to how you type (KeyWarp), and the letter widths showing now (empty: all normal).
    var adaptiveKeys = Prefs.adaptiveKeys
    /// Goo keys (Typing settings): the likely next letter swells; missed keys grow.
    var gooNextLetter = Prefs.gooNextLetter
    var gooMisses = Prefs.gooMisses
    var gooMelt = Prefs.gooMelt
    var gooRound = Prefs.gooRound
    /// Touch areas shown as shadows under the keys (Typing settings).
    var touchShadows = Prefs.touchAreaShadows
    let keyWarp = KeyWarp()
    /// The master switch (Typing settings): Hushkeys tunes its own settings from your typing (AutoTune).
    var autoTuneOn = Prefs.autoTune
    let autoTune = AutoTune()
    /// The last typing-profile reset this keyboard saw, so one made in the app clears what's held in memory.
    var profileStamp = TypingProfile.resetStamp
    @Published var keyWeights: [String: CGFloat] = [:]
    /// The swell you see: keyWeights, without the next letter's part when "Likely next letter swells" is off.
    @Published var gooLook: [String: CGFloat] = [:]
    /// How far each likely next letter's touch area moves toward where you land on it, in key sizes.
    @Published var keyShifts: [String: CGVector] = [:]
    /// Strong touch correction: likely next letters reach past their edges, and words are read from where the
    /// fingers landed.
    var likelyKeys = Prefs.touchCorrection >= 2
    /// The next-letter odds for the word being typed, worked out once per word so far (see `letterOdds`).
    var letterOddsCache: (word: String, odds: [Float]?)?
    /// Touch diagnostics: a live line about every press above the keys, in place of suggestions (see TouchDiagnostics.swift).
    @Published var diagnosticsOn = Prefs.touchDiagnostics
    /// Every press goes in the touch log: with the live strip on, or with the touch log switch on (the default).
    @Published var touchLogOn = Prefs.touchDiagnostics || Prefs.touchLog
    let touchDiag = TouchDiagnostics()
    /// The app's own text before the cursor, without the keyboard's look-ahead (for diagnostics).
    var rawContext: () -> String? = { nil }
    @Published var splitLandscape = Prefs.splitWanted
    @Published var oneHanded = Prefs.oneHanded
    @Published var size: KeyboardSize = .full { didSet { if size != oldValue { onResize?() } } }
    /// Bumped each time the keyboard comes up, so the key overlays read the saved counts again.
    @Published var overlayStamp = 0
    /// The pull-up panel (replies, clipboard, tone, translate, tools) is showing in place of the keys.
    @Published var panelOpen = false
    /// The emoji, sticker and GIF section (EmojiPanel) is showing in place of the keys.
    @Published var emojiOpen = false
    /// The theme's background is drawn past the keyboard's edges (see EdgeToEdge).
    @Published var edgeToEdge = Prefs.edgeToEdge
    @Published var blendEdges = Prefs.blendEdges
    @Published var vignette = Prefs.vignette
    @Published var vignetteStrength = Prefs.vignetteStrength
    /// A short tone warning for the text so far, with a softer version, when tone check is on.
    @Published var toneFlag: ToneResult?
    /// The app being typed into, when iOS still says (not since iOS 26.4).
    var hostApp: String?
    var emojiOn = Prefs.emojiSuggestions

    // Typing languages (see Languages/LanguageInput.swift). English alone until you pick others in the app.
    @Published var language: KeyboardLanguage = KeyboardLanguages.english
    @Published var enabledLanguages: [KeyboardLanguage] = [KeyboardLanguages.english]
    /// The new language's name, on the space bar for a moment after a switch.
    @Published var spaceFlash: String?
    var spaceFlashTask: Task<Void, Never>?
    /// Korean syllables and Chinese or Japanese readings being composed.
    let composition = CompositionState()
    var toneOn = Prefs.toneCheck
    /// What the text looked like at the start of each recent word, for shake to undo and the Undo button.
    var undoPoints: [String] = []
    let tone = ToneChecker()
    var toneTask: Task<Void, Never>?

    var autoShifted = false
    /// A suggestion update is waiting (see `refresh()`).
    var suggestionsQueued = false
    var lastRefreshCall: CFTimeInterval = 0
    var firstQueuedAt: CFTimeInterval = 0
    var suggestionGeneration = 0
    var lastTopicRead: CFTimeInterval = 0
    /// Autocorrect strength from Typing settings (0 off, 1 light, 2 strong), read when the keyboard comes up
    /// rather than on every key.
    var autocorrectLevel = Prefs.autocorrectStrength
    var autocorrectPref = Prefs.autocorrectStrength > 0
    var secure = false
    var autocorrectOn = true
    var autoCapitalizeOn = true
    var doubleSpaceOn = true
    var lastCorrection: (original: String, replacement: String, separator: String)?
    /// The last word, left as typed, waiting for the word after it (see mendHeldWord).
    var heldWord: (word: String, before: String?, before2: String?, taps: [[Character: Float]]?, at: Date)?
    /// Fixes made lately (typed -> fix), so backing up into one counts as undoing it (see noteBackingIntoFix).
    var recentFixes: [(original: String, fix: String)] = []
    /// A word just put back after a fix, kept as yours if it's finished as typed (see commitWord).
    var pendingKeep: String?
    /// The letter right above the last period press, when it landed in the top half of the period key.
    var periodUnder: (letter: Character, at: Date)?
    /// Seconds without typing before the word being typed is fixed in place, 0 for never (Typing settings).
    var pauseFixSeconds = Prefs.pauseFixSeconds
    /// The wait for that pause, started by each letter typed.
    var pauseFixTask: Task<Void, Never>?
    var lastSwipe: (word: String, options: [String])?
    /// The last word of a sentence still being swiped without lifting: as typed, its readings with their costs,
    /// and the two words before it. The next word can still change it (see `swiped`).
    var sentenceSwipe: (word: String, options: [SwipeDecoder.Scored], after: String?, before: String?)?
    var lastInsertWasSwipe = false
    /// The text before the cursor just before the last swipe went in, for apps that report the new text late.
    var swipeContextBefore: String?
    /// Short replies to the message you copied last, for the empty field (from Apple's on-device model).
    var quickReplies: (source: UUID, replies: [String])?
    var quickReplyAsked: UUID?
    let quickReplier = ReplySuggester()
    var lastSpaceWasAuto = false
    var lastSpaceAt: Date?
    /// Where each letter of the word being typed was tapped (see KeyGridHost.typeLetter).
    var wordTaps: [[Character: Float]]?
    /// Where each letter of the word being typed was tapped, for touch calibration (see `TouchCalibration`).
    var wordTapOffsets: [[Character: CGVector]]?
    var pendingTapOffsets: [Character: CGVector] = [:]
    /// A word autocorrect fixed, with its taps, learned for calibration once the next word shows you kept the fix.
    var pendingCalibration: (word: String, taps: [(dx: Double, dy: Double)?], typed: String)?
    /// The last press on a key other than a letter, learned for calibration once the next press shows it stood.
    var pendingKeyTap: (name: String, dx: Double, dy: Double)?
    /// Words just ended with a space, fast, in a row: the pieces a stray space may have split ("b uh ild").
    var fragmentRun: [String] = []
    var fragmentRunAt: Date?
    /// The letter whose key sits right above where the space after the last word in `fragmentRun` landed, when
    /// it landed in the top half of the space bar: "a d" with that space under n was most likely "and".
    var fragmentGapLetter: Character?
    /// Set by the keys just before a space: the letter above where that space landed (see `noteSpaceUnder`).
    var spaceUnder: Character?
    /// Next-word guesses from Apple's on-device model, when the phone has Apple Intelligence.
    let smart = SmartPredictor()

    var proxy: () -> UITextDocumentProxy? = { nil }
    var advance: () -> Void = {}
    var inputModeList: (UIView, UIEvent?) -> Void = { _, _ in }
    var openApp: (URL) -> Void = { _ in }
    var onResize: (() -> Void)?

    static func numeric(_ type: UIKeyboardType) -> Bool {
        switch type {
        case .numberPad, .decimalPad, .phonePad, .asciiCapableNumberPad: return true
        default: return false
        }
    }

    var isNumeric: Bool { Self.numeric(keyboardType) }

    /// Number fields always show keys; otherwise it's whichever mode you left it in.
    var showsKeys: Bool { expanded || isNumeric }

    // Slimmed Dec 7 (build 22), and again in build 24: a shorter top bar and less space under the last row.
    var toolbarHeight: CGFloat { isLandscape ? 30 : 34 }
    /// Taken off under the bottom row (the keys stay the same size; only the gap below them shrinks).
    var bottomTrim: CGFloat { 4 }
    var rowHeight: CGFloat { ((isLandscape ? 38 : 49) * keyScale).rounded() }
    var numberRowHeight: CGFloat { ((isLandscape ? 32 : 38) * keyScale).rounded() }
    /// Bigger keys: taller rows, and narrower gaps so each key is wider too.
    var keyScale: CGFloat { [1, 1.12, 1.24][keySize] }
    var keyGap: CGFloat { [6, 4, 3][keySize] }
    /// Extra height for the space bar row only. Zero: a taller space bar looked taller, which isn't wanted.
    var bottomRowExtra: CGFloat { 0 }

    /// The number row shows unless this app or kind of field is set to slim.
    var showsNumberRow: Bool { size == .full }

    var gridHeight: CGFloat {
        if isNumeric { return rowHeight * 4 + bottomRowExtra - bottomTrim }
        return (showsNumberRow ? numberRowHeight : 0) + rowHeight * 4 + bottomRowExtra - bottomTrim
    }

    var height: CGFloat {
        guard showsKeys else { return 58 }
        return toolbarHeight + gridHeight
    }

    func toggleExpanded() {
        expanded.toggle()
        Prefs.lastExpanded = expanded
    }

    func loadWords() {
        Task {
            let lexicon = await Task.detached(priority: .userInitiated) { Lexicon.load() }.value
            corrector.lexicon = lexicon
            refresh()
        }
    }

    // MARK: Showing and hiding

    /// Below this much memory left, the keyboard lets go of its caches. The rain and live heat always keep going.
    /// Below this much free memory a take ends early, keeping its words, instead of iOS closing the keyboard.
    static let stopListeningMB = 9
    /// The mic doesn't start with less than this left: starting it then is what closed the keyboard.
    static let micMinimumMB = 25
    /// Below this much left, the mic listens with one speech model instead of two. Typing comes first, so the
    /// second model only joins when there's lots of room.
    static let blendMinimumMB = 90
    /// Below this much left on opening, the health notes say so.
    static let heavyOpenMB = 60

    /// Notes where memory stands once each time the keyboard's process starts, and whenever it opens heavy.
    private var reportedStart = false
    private func noteMemoryOnOpen() {
        let left = MicTrace.availableMB()
        guard !reportedStart || left < Self.heavyOpenMB else { return }
        let first = !reportedStart
        reportedStart = true
        let used = MicTrace.footprintMB()
        KeyboardHealth.queue.async {
            KeyboardHealth.appendNow("\(first ? "started" : "opened heavy"): using \(used) MB, \(left) MB left; \(MemoryReport.summary)")
        }
    }

    /// What the health notes say about the keyboard's state, in a few words.
    var healthDetail: String {
        "theme \(Theme.spec.name)\(Theme.rain ? ", rain" : "")\(Theme.glass ? ", glass" : "")\(heatOverlay ? ", heat map" : ""), \(language.id)"
    }

    /// A finger went down on a key.
    func keyTouched(_ what: String) {
        let now = CACurrentMediaTime()
        if now - lastHealthNote > 2 {
            lastHealthNote = now
            // Written off the main thread, so a finger going down never waits on the log.
            let line = "typing (\(what)), \(healthDetail)"
            KeyboardHealth.queue.async { KeyboardHealth.note(line) }
        }
        guard rainPauses, Theme.rain else { return }
        if !rainHeld { rainHeld = true }
        rainHoldTask?.cancel()
        rainHoldTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.rainHeld = false
        }
    }

    func keyboardWillAppear() {
        NotificationCenter.default.post(name: AnimatedBackground.keyboardAppeared, object: nil)
        _ = (proxy() as? TypingProxy)?.takeWrote()
        fieldHadText = proxy()?.hasText ?? false
        rainHeld = false
        rainPauses = Prefs.rainPausesWhileTyping
        previousEndedOpen = KeyboardHealth.opened(healthDetail)
        Bridge.post(.keyboardShown)
        feedback.reload()
        corrector.learned.reload()
        TouchCalibration.shared.reload()
        swipeEnabled = Prefs.swipeTyping
        swipeSensitivity = Prefs.swipeSensitivity
        t9On = Prefs.t9Keypad
        writingOn = Prefs.strokeWriting
        keySize = Prefs.keySize
        if t9On, let lexicon = corrector.lexicon { T9Index.shared.prepare(lexicon) {} }
        autoCapitalizeOn = Prefs.autoCapitalize
        doubleSpaceOn = Prefs.doubleSpacePeriod
        autocorrectLevel = Prefs.autocorrectStrength
        autocorrectPref = autocorrectLevel > 0
        pauseFixSeconds = Prefs.pauseFixSeconds
        corrector.typoCutoff = Float(Prefs.typoCutoff)
        corrector.realWordBar = Float(Prefs.realWordFixBar)
        corrector.squareWeight = Float(Prefs.squareHitWeight)
        corrector.aimWeight = Float(Prefs.aimWeight)
        autoTuneOn = Prefs.autoTune
        if TypingProfile.resetStamp != profileStamp {
            // Reset in the app: drop the recent typing and the self-tuning's counts held here too (calibration,
            // learned words and key sizes are read again from their emptied files on this same appear).
            profileStamp = TypingProfile.resetStamp
            corrector.topic.clear()
            autoTune.forget()
        }
        corrector.learned.ownAfter = Prefs.ownWordUses
        corrector.digitInWord = Prefs.fixDigitInWord
        corrector.topic.keepHours = Prefs.contextHours
        corrector.topic.restore()
        heatOverlay = Prefs.heatOverlay
        aimOverlay = Prefs.aimOverlay
        heatAtFinger = Prefs.heatAtFinger
        let touchLevel = Prefs.touchCorrection
        if touchCorrection != touchLevel { touchCorrection = touchLevel }
        likelyKeys = touchLevel >= 2
        adaptiveKeys = Prefs.adaptiveKeys
        gooNextLetter = Prefs.gooNextLetter
        gooMisses = Prefs.gooMisses
        gooMelt = Prefs.gooMelt
        gooRound = Prefs.gooRound
        touchShadows = Prefs.touchAreaShadows
        reloadKeyWarp()
        letterOddsCache = nil
        diagnosticsOn = Prefs.touchDiagnostics
        touchLogOn = diagnosticsOn || Prefs.touchLog
        if touchLogOn {
            touchDiag.reset()
            if previousEndedOpen {
                touchDiag.log("--- the keyboard before never closed normally (it crashed, iOS ended it, or iOS opened a second one)")
            }
            touchDiag.log("--- keyboard \(number) opened, build \(KeyboardHealth.build), \(MicTrace.availableMB()) MB free"
                          + (Self.patchedMethods.isEmpty ? "" : ", patched: " + Self.patchedMethods.joined(separator: ", ")))
            // What decides the layout, so a log from any phone says which keys it had.
            var setup: [String] = [DuoScreen.isDuo ? "\(DuoScreen.modelName) (Duo)" : DuoScreen.modelName]
            let languages: String = Prefs.enabledLanguages.joined(separator: " ")
            setup.append("languages \(languages), on \(Prefs.currentLanguage)")
            if t9On { setup.append("T9 keypad on") }
            if writingOn { setup.append("Write on") }
            if Prefs.splitWanted { setup.append("split on") }
            setup.append("touch correction \(["off", "light", "strong"][touchLevel]), autocorrect \(["off", "light", "strong"][autocorrectLevel])")
            touchDiag.log("--- " + setup.joined(separator: ", "))
        }
        splitLandscape = Prefs.splitWanted
        oneHanded = Prefs.oneHanded
        emojiOn = Prefs.emojiSuggestions
        if emojiOn { EmojiNameIndex.shared.prepare() }
        toneOn = Prefs.toneCheck
        overlayStamp += 1
        panelOpen = false
        emojiOpen = false
        toneFlag = nil
        undoPoints = []
        // A number-key word left half done when the keyboard closed belongs to that field: kept, the next
        // circle or delete key would delete that many letters of whatever is before the cursor now.
        t9Reset()
        reloadLanguages()
        readTraits()
        size = savedSize()
        readTopic()
        refresh()
    }

    /// The keyboard just came up: turn the mic on if that's how you left it (or if you chose Always).
    func keyboardAppeared() {
        // A moment later, once the keys and background are drawn.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            self?.noteMemoryOnOpen()
        }
        let wanted: Bool
        switch Prefs.startListening {
        case .always: wanted = true
        case .never: wanted = false
        case .asLeft: wanted = Prefs.micWasOn
        }
        // Never opens the app: the keyboard records by itself.
        guard wanted, hasFullAccess, mic == .idle, !secure else { return }
        if InKeyboardDictation.micGranted { startLocal(automatic: true) } else if Bridge.sessionAlive { startThroughApp() }
    }

    func keyboardWillDisappear() {
        rainHoldTask?.cancel()
        pauseFixTask?.cancel()
        corrector.topic.save()
        autoTune.save()
        // The session ends with the keyboard: fixes backed out of may be made again next time.
        corrector.clearUndone()
        recentFixes = []
        pendingKeep = nil
        quickReplies = nil
        quickReplyAsked = nil
        if touchLogOn {
            // iOS or the app closed the keyboard while a word was half typed: the next letter may land nowhere.
            if !secure, !currentWord.isEmpty { touchDiag.log("      closed in the middle of \"\(currentWord)\"") }
            touchDiag.log("--- keyboard \(number) closed, \(MicTrace.availableMB()) MB free: "
                          + (KeyGridView.tally.summary ?? "no presses"))
            touchDiag.flush()
        }
        if let taps = KeyGridView.tally.summary {
            KeyGridView.tally = KeyGridView.TapTally()
            KeyboardHealth.queue.async { KeyboardHealth.appendNow(taps) }
        }
        KeyboardHealth.closed()
        Prefs.micWasOn = mic == .listening || mic == .waitingForApp
        // Tell the app to turn the mic off, unless the keyboard is going away because it just opened the app.
        if mic != .waitingForApp { Bridge.post(.keyboardHidden) }
        stopIfListening()
        toneTask?.cancel()
        corrector.learned.save()
        TypingStats.shared.flush()
        TouchCalibration.shared.flush()
        finishComposition()
        Prefs.currentLanguage = language.id
    }

    // MARK: Dictation

    func micTapped() {
        switch mic {
        case .idle, .waitingForApp:
            if !hasFullAccess {
                showNotice("Turn on Allow Full Access for Hushkeys in Settings.")
            } else if InKeyboardDictation.micGranted {
                startLocal(automatic: false)
            } else if Bridge.sessionAlive {
                startThroughApp()
            } else {
                showNotice("Open Hushkeys once to allow the microphone.")
            }
        case .listening:
            if startingLocally {
                // Still opening the mic: a tap calls it off.
                cutTakeShort(note: "mic tapped while starting")
            } else if listeningLocally {
                stopLocal()
            } else {
                Bridge.post(.stop)
                appStopAskedAt = CACurrentMediaTime()
                mic = .transcribing
            }
        case .transcribing:
            // Already stopping: a second tap ends it now. Words already in the field stay, and the newest word
            // heard goes in too: it waits for the word after it, so ending here used to drop it every time.
            if listeningLocally, !lastLive.isEmpty {
                releaseHeldNow()
                showLive(lastLive, final: true)
            }
            cutTakeShort(note: "mic tapped again while finishing")
        }
        refresh()
    }

    /// Ends the take at once, keeping every word it has heard so far and typing no more after that.
    private func cutTakeShort(note: String) {
        takeID += 1
        memoryWatch?.cancel()
        releaseHeldNow()
        flushTyping()
        if listeningLocally || startingLocally {
            listeningLocally = false
            startingLocally = false
            MicTrace.end(note)
            Task { await local.cancel() }
        } else if mic == .listening || mic == .transcribing {
            Bridge.cancelledAt = Date()
            Bridge.post(.cancel)
            dropAppTranscript = true
        }
        mic = .idle
        level = 0
        endHold()
        shown = ""
        previouslyShown = ""
        typingTarget = ""
        liveLost = false
        resetLiveWords()
    }

    /// The app cleared the field (the message was sent): dictation stops, its words still on the way are
    /// dropped, and nothing of this message carries into the next one. Learned words, heat and calibration stay.
    func messageSent() {
        let wasDictating = mic != .idle
        // Nothing from the sent message can be undone back into the field.
        undoPoints = []
        // A take the Hushkeys app is still finishing belongs to the sent message, even if the keyboard is
        // closed and opened again before it's done.
        Bridge.cancelledAt = Date()
        takeID += 1
        memoryWatch?.cancel()
        typingTask?.cancel()
        typingTask = nil
        afterTyping = nil
        if listeningLocally || startingLocally {
            listeningLocally = false
            startingLocally = false
            MicTrace.end("message sent")
            Task { await local.cancel() }
        } else if mic == .listening || mic == .transcribing {
            Bridge.cancelledAt = Date()
            Bridge.post(.cancel)
            dropAppTranscript = true
        }
        _ = Bridge.takeTranscript()
        if mic != .waitingForApp { mic = .idle }
        level = 0
        endHold()
        shown = ""
        previouslyShown = ""
        typingTarget = ""
        liveLost = false
        resetLiveWords()
        sentenceSwipe = nil
        letterOddsCache = nil
        quickReplies = nil
        clearWordState()
        dropComposition()
        if wasDictating, touchLogOn { touchDiag.log("--- message sent: dictation stopped and cleared") }
    }

    /// UIKit calls iOS refuses inside a keyboard, replaced in this process with ones that do nothing.
    /// Remote control events would also make the keyboard try to take over Now Playing from your music.
    private static let alwaysPatched = ["UIApplication|beginReceivingRemoteControlEvents|0",
                                        "UIApplication|endReceivingRemoteControlEvents|0"]
    private static var patchedMethods: [String] = []

    static func applyPatches() {
        guard patchedMethods.isEmpty else { return }
        var methods = alwaysPatched
        methods.append(contentsOf: MicTrace.patches.filter { !methods.contains($0) })
        patchedMethods = HKPatchMethods(methods)
    }

    private func startLocal(automatic: Bool) {
        markUndoPoint()
        guard !startingLocally else { return }
        // If the mic took the keyboard down last time, say where instead of trying again straight away,
        // so it never crashes twice in a row. The next tap tries again.
        if let stopped = MicTrace.takeSilentEnd() {
            // If that crash was a UIKit call that's now patched out, try again straight away.
            if !MicTrace.takeNewPatch() {
                showNotice("Last time the mic closed the keyboard at: \(stopped). Tap to try again.", seconds: 12)
                return
            }
        }
        // Never start the mic without enough memory to finish starting it (starting it then closed the keyboard).
        let left = MicTrace.availableMB()
        if left < Self.micMinimumMB {
            KeyboardHealth.appendNow("mic not started, only \(left) MB left: \(MemoryReport.summary)")
            if !automatic {
                showNotice("Not enough memory to start the mic safely right now. Typing still works.", seconds: 10)
            }
            return
        }
        MicTrace.begin()
        if !Self.patchedMethods.isEmpty { MicTrace.step("patched: " + Self.patchedMethods.joined(separator: ", ")) }
        MicTrace.step("memory before the mic: \(left) MB left; \(MemoryReport.summary)")
        local.singleModel = left < Self.blendMinimumMB
        lastLive = ""
        beginLive()
        takeID += 1
        let take = takeID
        // A take that was called off (a tap, or the message was sent) types nothing more.
        local.onLiveText = { [weak self] text in
            guard let self, self.takeID == take else { return }
            self.lastLive = text
            self.showLive(text)
        }
        local.score = { [weak self] word, previous in
            self?.corrector.score(word, TypingContext(previous: previous)) ?? 0
        }
        local.onLevel = { [weak self] value in self?.level = value }
        mic = .listening
        listeningLocally = true
        startingLocally = true
        dropAppTranscript = false
        Task {
            do {
                try await local.start()
                guard take == takeID else {
                    // Called off while the mic was opening (a tap, a sent message, the keyboard closing). That
                    // cancel can land before the recorder exists, so the mic may have opened after it: close it
                    // again, unless a newer take has started and owns it now.
                    if !listeningLocally && !startingLocally { await local.cancel() }
                    return
                }
                startingLocally = false
                // Still open: if the keyboard dies while listening, the next tap says so.
                MicTrace.step("listening")
                Prefs.clearKeyboardMicProblem()
                watchMemoryWhileListening()
            } catch {
                // Called off by a tap or a sent message: not a problem, and nothing else to start.
                guard take == takeID else { return }
                startingLocally = false
                MicTrace.end("didn't start: \(Self.describe(error))")
                Prefs.noteKeyboardMicProblem(Self.describe(error))
                // iOS refused the mic or speech recognition here. Never jump to the app: use it only if
                // it's already listening in the background (started from the Action Button or Control Center).
                await local.cancel()
                // Called off while that ran (a tap, a sent message, the keyboard closing): that already settled
                // the mic, so don't hand a take to the app or touch a newer take's state.
                guard take == takeID else { return }
                listeningLocally = false
                level = 0
                if Bridge.sessionAlive {
                    startThroughApp()
                } else {
                    mic = .idle
                    clearLive()
                    if !automatic { showNotice(Self.shortReason(error)) }
                }
            }
        }
    }

    /// While a take runs: notes the memory every few seconds (so a closed keyboard says where it stood), lets go of
    /// caches when memory runs low, and ends the take cleanly, keeping its words, before iOS would have to
    /// close the keyboard.
    private func watchMemoryWhileListening() {
        memoryWatch?.cancel()
        memoryWatch = Task { @MainActor [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.listeningLocally, self.mic == .listening else { return }
                ticks += 1
                let free = MicTrace.availableMB()
                if ticks % 5 == 0 { MicTrace.step("listening") }
                if free < Self.stopListeningMB {
                    KeyboardHealth.appendNow("memory nearly gone while listening (\(free) MB left), finished the take early")
                    self.stopLocal()
                    self.showNotice("Memory ran low, so I finished listening early and kept your words.", seconds: 8)
                    return
                }
            }
        }
    }

    private func showNotice(_ text: String, seconds: Double = 5) {
        micNotice = text
        noticeClear?.cancel()
        noticeClear = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.micNotice = nil
        }
    }

    private static func shortReason(_ error: Error) -> String {
        switch error {
        case KeyboardRecognizer.Failure.notAuthorized: return "Open Hushkeys once to allow speech recognition."
        case KeyboardRecognizer.Failure.notOnDevice: return "On-device dictation isn't available for your language."
        case WebMicCapture.Failure.micRefused: return "iOS wouldn't give the keyboard the mic."
        case let caught as CaughtException: return "iOS refused \(caught.step) in the keyboard."
        default: return "The mic didn't start. Tap to try again."
        }
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case InKeyboardDictation.Failure.noMicPermission:
            return "The keyboard doesn't have microphone permission yet. Open Hushkeys once to allow it."
        case WebMicCapture.Failure.micRefused(let reason):
            return "iOS wouldn't let the keyboard record (\(reason))."
        case WebMicCapture.Failure.timedOut, WebMicCapture.Failure.pageFailed, InKeyboardDictation.Failure.noHostView:
            return "The keyboard's recorder didn't start."
        case let caught as CaughtException:
            return "iOS refused \(caught.step) inside the keyboard (\(caught.reason))."
        case KeyboardRecognizer.Failure.notAuthorized:
            return "Speech recognition isn't allowed yet. Open Hushkeys once to allow it."
        case KeyboardRecognizer.Failure.unavailable:
            return "Apple's speech recognition isn't available right now."
        case KeyboardRecognizer.Failure.notOnDevice:
            return "Apple's on-device speech recognition isn't available for your language, and Hushkeys won't send audio off the phone."
        default:
            return "iOS wouldn't let the keyboard use the microphone: \(error.localizedDescription)"
        }
    }

    private func stopLocal(then action: (() -> Void)? = nil) {
        memoryWatch?.cancel()
        mic = .transcribing
        MicTrace.step("stopping")
        let take = takeID
        Task {
            let text = await local.stop()
            guard take == takeID else { return }
            MicTrace.end("stopped")
            listeningLocally = false
            level = 0
            finishLive(text)
            mic = .idle
            if action != nil { flushTyping() }
            action?()
        }
    }

    private func startThroughApp() {
        dropAppTranscript = false
        appStopAskedAt = 0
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
        takeID += 1
        memoryWatch?.cancel()
        if listeningLocally {
            listeningLocally = false
            startingLocally = false
            MicTrace.end("keyboard closed")
            mic = .idle
            level = 0
            Task { await local.cancel() }
        } else if mic == .listening {
            Bridge.post(.cancel)
            mic = .idle
        }
        beginLive()
    }

    func syncPhase() {
        guard !listeningLocally else { return }
        // The app is alive but iOS wouldn't let it open the mic from the background: hop through it.
        if mic == .listening, let at = Bridge.hopNeededAt, Date().timeIntervalSince(at) < 3,
           let url = URL(string: "\(Bridge.urlScheme)://start") {
            Bridge.hopNeededAt = nil
            mic = .waitingForApp
            openApp(url)
            return
        }
        guard Bridge.sessionAlive else { if mic != .waitingForApp { mic = .idle }; return }
        switch Bridge.phase {
        case .idle: mic = .idle
        case .listening:
            // You just tapped stop and the app hasn't caught up yet.
            if mic == .transcribing, CACurrentMediaTime() - appStopAskedAt < 3 { return }
            if mic == .idle, dropAppTranscript { return }
            if mic != .listening { beginLive() }
            mic = .listening
        case .transcribing: if mic != .idle { mic = .transcribing }
        }
    }

    /// Live words from the app's take.
    func partialArrived() {
        guard mic == .listening, !listeningLocally, !dropAppTranscript else { return }
        showLive(Bridge.partial)
    }

    func insertPendingTranscript() {
        guard let text = Bridge.takeTranscript() else { return }
        // Sent or called off while the app was still finishing: those words belonged to the old message.
        if dropAppTranscript { dropAppTranscript = false; return }
        // Empty means the app heard only other people: nothing more goes in, and words already typed stay.
        if text.isEmpty { clearLive() } else { finishLive(text) }
        mic = .idle
    }

    // MARK: Live text in the field

    private func beginLive() {
        releaseHeldNow()
        flushTyping()
        endHold()
        shown = ""
        previouslyShown = ""
        liveLost = false
        resetLiveWords()
    }

    private func resetLiveWords() {
        liveVersion += 1
        settleTask?.cancel()
        settleTask = nil
        live = LiveWords()
        placed = 0
        partStart = 0
    }

    /// The part of the take's words not yet in the field: after what was left where you typed, without the
    /// space (or the period that closed a sentence) that joined it to them.
    private func pendingPart(_ all: String) -> (start: Int, text: String) {
        var start = min(placed, all.count)
        var index = all.index(all.startIndex, offsetBy: start)
        while index < all.endIndex, all[index].isWhitespace || (placed > 0 && all[index] == ".") {
            index = all.index(after: index)
            start += 1
        }
        return (start, String(all[index...]))
    }

    /// Characters of `live.text` that are in the field.
    private var coveredChars: Int {
        guard !shown.isEmpty else { return placed }
        return partStart + max(0, shown.count - spacer.count)
    }

    /// Holds live words until a moment after your last key.
    private func holdLive() {
        liveHoldUntil = CACurrentMediaTime() + Self.liveHoldSeconds
        guard holdTask == nil else { return }
        holdTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                let wait = self.liveHoldUntil - CACurrentMediaTime()
                if wait <= 0 { break }
                try? await Task.sleep(for: .milliseconds(Int(wait * 1000) + 10))
            }
            guard let self, !Task.isCancelled else { return }
            self.holdTask = nil
            self.releaseHeld()
        }
    }

    private static let liveHoldSeconds: CFTimeInterval = 0.9

    private func releaseHeld() {
        if let text = heldFinish {
            heldFinish = nil
            heldLive = nil
            finishLive(text)
        } else if let text = heldLive {
            heldLive = nil
            showLive(text)
        }
    }

    /// Puts words held back while you typed in now (a new take, or the take was ended).
    private func releaseHeldNow() {
        holdTask?.cancel()
        holdTask = nil
        liveHoldUntil = 0
        releaseHeld()
    }

    private func endHold() {
        holdTask?.cancel()
        holdTask = nil
        liveHoldUntil = 0
        heldLive = nil
        heldFinish = nil
    }

    // MARK: Typing the words out

    /// What the take's words in the field should read once the typing catches up.
    private var typingTarget = ""
    private var typingTask: Task<Void, Never>?
    /// Run once the typing reaches the target (the end of a take).
    private var afterTyping: (() -> Void)?

    /// Types the take's new words out a letter at a time. Words already typed are never deleted or retyped:
    /// the text only grows, and after a pause the new sentence goes after the earlier ones.
    private func showLive(_ text: String, final: Bool = false) {
        let all = live.take(text, final: final)
        liveVersion += 1
        settleTask?.cancel()
        settleTask = nil
        // Held while you type: releasing it shows these words again and arms the settle then.
        if CACurrentMediaTime() < liveHoldUntil { heldLive = text; return }
        if !final, mic == .listening { armSettle() }
        typeOut(all)
    }

    /// The newest word waits for the next one in case the recognizer changes it. When no new words come for a
    /// moment (you paused or stopped talking), it goes in as heard.
    private func armSettle() {
        let version = liveVersion
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.settleMilliseconds))
            guard let self, !Task.isCancelled, self.liveVersion == version, self.mic == .listening else { return }
            self.settleTask = nil
            // You started typing meanwhile: the held words come back through showLive, which arms this again.
            guard CACurrentMediaTime() >= self.liveHoldUntil else { return }
            self.typeOut(self.live.settle())
        }
    }

    private static let settleMilliseconds = 700

    /// Types the part of the take's words (`all`, from LiveWords) that isn't in the field yet.
    private func typeOut(_ all: String) {
        guard !liveLost, let proxy = proxy() else { return }
        let part = pendingPart(all)
        if shown.isEmpty && typingTarget.isEmpty {
            guard !part.text.isEmpty else { return }
            // Words resuming after you typed: what you typed is its own now.
            if placed > 0 { clearWordState() }
            let before = proxy.documentContextBeforeInput ?? ""
            spacer = (before.isEmpty || before.last?.isWhitespace == true) ? "" : " "
            partStart = part.start
        } else if !shown.isEmpty && !cursorIsAfterLiveWords(proxy) {
            liveLost = true
            typingTask?.cancel()
            typingTask = nil
            return
        }
        typingTarget = spacer + String(all.dropFirst(partStart))
        startTyping()
    }

    private func startTyping() {
        guard typingTask == nil else { return }
        typingTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.typeStep() {
                try? await Task.sleep(for: .milliseconds(16))
            }
            guard let self, !Task.isCancelled else { return }
            self.typingTask = nil
            let done = self.afterTyping
            self.afterTyping = nil
            done?()
        }
    }

    /// One step toward the target: deletes or types a letter, or a few when it has fallen behind so the
    /// words never lag much behind your voice. Returns false once the field matches the target.
    private func typeStep() -> Bool {
        guard let proxy = proxy() else { return false }
        let keep = zip(shown, typingTarget).prefix(while: { $0 == $1 }).count
        let extra = shown.count - keep
        let missing = typingTarget.count - keep
        guard extra > 0 || missing > 0 else { return false }
        let batch = max(1, (extra + missing) / 24)
        previouslyShown = shown
        if extra > 0 {
            let n = min(batch, extra)
            for _ in 0..<n { proxy.deleteBackward() }
            shown = String(shown.dropLast(n))
        } else {
            let next = String(typingTarget.dropFirst(keep).prefix(batch))
            proxy.insertText(next)
            shown += next
        }
        return true
    }

    /// Puts the rest of the words in at once, for when a key is touched or a new take starts mid-typing.
    private func flushTyping() {
        guard typingTask != nil else { return }
        typingTask?.cancel()
        typingTask = nil
        if !liveLost, let proxy = proxy() {
            let keep = zip(shown, typingTarget).prefix(while: { $0 == $1 }).count
            for _ in 0..<(shown.count - keep) { proxy.deleteBackward() }
            let added = String(typingTarget.dropFirst(keep))
            if !added.isEmpty { proxy.insertText(added) }
            shown = typingTarget
        }
        let done = afterTyping
        afterTyping = nil
        done?()
    }

    /// Some apps update the text before the cursor a moment late, so the previous live words count too.
    private func cursorIsAfterLiveWords(_ proxy: UITextDocumentProxy) -> Bool {
        let before = proxy.documentContextBeforeInput ?? ""
        func ends(with words: String) -> Bool {
            before.count >= words.count ? before.hasSuffix(words) : words.hasSuffix(before)
        }
        return ends(with: shown) || ends(with: previouslyShown)
    }

    /// Ends the take's live words without typing more. Words already typed stay: nothing deletes them.
    private func clearLive() {
        flushTyping()
        shown = ""
        previouslyShown = ""
        typingTarget = ""
        liveLost = false
        resetLiveWords()
        refresh()
    }

    /// The take is over: types the final words that aren't in yet, after the ones already typed.
    private func finishLive(_ text: String) {
        if CACurrentMediaTime() < liveHoldUntil { heldFinish = text; return }
        if !text.isEmpty { TypingStats.shared.dictated(text, secure: secure) }
        let wrapUp: () -> Void = { [weak self] in
            guard let self else { return }
            self.shown = ""
            self.previouslyShown = ""
            self.typingTarget = ""
            self.liveLost = false
            self.resetLiveWords()
            self.refresh()
        }
        // The cursor moved away: the words not typed yet go in at the cursor, the rest stay where they are.
        let lostTail = { [weak self] in
            guard let self else { return }
            let all = self.live.take(text, final: true)
            let covered = self.coveredChars
            self.insert(all.count > covered ? String(all.dropFirst(covered)).trimmingCharacters(in: .whitespaces) : "")
            wrapUp()
        }
        if liveLost { lostTail(); return }
        afterTyping = wrapUp
        showLive(text, final: true)
        if liveLost {
            afterTyping = nil
            lostTail()
        } else if typingTask == nil {
            afterTyping = nil
            wrapUp()
        }
    }

    private func insert(_ text: String) {
        guard !text.isEmpty, let proxy = proxy() else { return }
        markUndoPoint()
        let before = proxy.documentContextBeforeInput ?? ""
        let needsSpace = !(before.isEmpty || before.last?.isWhitespace == true)
        proxy.insertText((needsSpace ? " " : "") + text)
    }

    /// Typing while the mic listens: the take keeps going. The words it has typed so far stay where they are,
    /// your key goes in, and what you say next comes in at the cursor a moment after your last key.
    func afterListening(_ action: @escaping () -> Void) {
        flushTyping()
        guard mic == .listening || mic == .transcribing else { action(); return }
        if !shown.isEmpty {
            // The words typed so far stay where they are, as typed.
            placed = coveredChars
            shown = ""
            previouslyShown = ""
            typingTarget = ""
        }
        // Words that arrive while you type wait (as heard) until a moment after your last key.
        liveLost = false
        holdLive()
        action()
    }
}
