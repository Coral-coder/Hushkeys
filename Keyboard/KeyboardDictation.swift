import UIKit

/// Dictation lifecycle, live-word streaming, app-bridge fallback, and UIKit exception patches for `KeyboardModel`.
extension KeyboardModel {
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
    static var patchedMethods: [String] = []

    static func applyPatches() {
        guard patchedMethods.isEmpty else { return }
        var methods = alwaysPatched
        methods.append(contentsOf: MicTrace.patches.filter { !methods.contains($0) })
        patchedMethods = HKPatchMethods(methods)
    }

    func startLocal(automatic: Bool) {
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
        let spoken = dictationLanguage
        let keyboardLanguage = language
        Task {
            do {
                try await local.start(language: spoken)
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
                // The keyboard's language has no dictation on this iPhone: the mic is open in the iPhone's
                // own language, and this says so and where to get the model.
                if let fallback = local.languageFallback {
                    showNotice(Self.languageNotice(fallback, for: keyboardLanguage), seconds: 8, whileListening: true)
                }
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

    /// `whileListening`: the notice shows above the keys during a take too, in place of "Listening".
    private func showNotice(_ text: String, seconds: Double = 5, whileListening: Bool = false) {
        micNotice = text
        micNoticeWhileListening = whileListening
        noticeClear?.cancel()
        noticeClear = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.micNotice = nil
            self?.micNoticeWhileListening = false
        }
    }

    /// The keyboard's language for dictation when it isn't the iPhone's own, so the mic listens in the
    /// language the keyboard is on; nil on the iPhone's language, where dictation starts as it always has.
    var dictationLanguage: String? {
        DictationLocales.isPhoneLanguage(language.id) ? nil : language.id
    }

    private static func languageNotice(_ fallback: InKeyboardDictation.LanguageFallback,
                                       for language: KeyboardLanguage) -> String {
        let name = DictationLanguage.plainName(language.name)
        switch fallback {
        case .needsDownload:
            return "\(name) dictation needs a model download: open Hushkeys > Languages. Listening in your iPhone's language for now."
        case .noModel:
            return "Apple has no \(name) dictation for this iPhone. Listening in your iPhone's language. See Hushkeys > Languages."
        }
    }

    /// The language key was used: dictation follows the keyboard. A take that's listening ends, keeping its
    /// words, and a new one starts in the new language.
    func dictationLanguageChanged() {
        guard listeningLocally, mic == .listening else { return }
        if startingLocally {
            // Still opening the mic in the old language: call that off and open it in the new one.
            takeID += 1
            let take = takeID
            memoryWatch?.cancel()
            listeningLocally = false
            startingLocally = false
            MicTrace.end("language changed while starting")
            mic = .idle
            level = 0
            Task {
                await local.cancel()
                // A tap, a sent message or the keyboard closing meanwhile decides instead.
                guard take == takeID, mic == .idle else { return }
                startLocal(automatic: true)
            }
        } else {
            stopLocal { [weak self] in self?.startLocal(automatic: true) }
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

    func startThroughApp() {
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
