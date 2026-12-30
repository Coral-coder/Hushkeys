import UIKit

/// Typing: keys, shift, autocorrect, suggestions, swipe words and the space-bar cursor.
extension KeyboardModel: KeyGridHost {
    var gridConfig: KeyGridView.Config {
        KeyGridView.Config(
            rows: currentRows,
            shift: shift,
            returnLabel: returnLabel,
            returnIsAction: returnIsAction,
            swipeEnabled: swipeEnabled && !t9On && !writingOn && layer == .letters && language.allowsSwipe,
            swipeSensitivity: swipeSensitivity,
            numberRowHeight: numberRowHeight,
            rowHeight: rowHeight,
            keyGap: keyGap,
            bottomTrim: bottomTrim,
            bottomRowExtra: bottomRowExtra,
            split: splitOn,
            heatOverlay: heatOverlay || Theme.thermal,
            aimOverlay: aimOverlay,
            heatAtFinger: heatAtFinger,
            thermalColors: Theme.thermal,
            overlayStamp: overlayStamp,
            themeVersion: themeVersion,
            language: language,
            languageLabel: language.shortLabel,
            languageChoices: enabledLanguages.map(\.shortLabel),
            spaceLabel: spaceFlash,
            diagnostics: touchLogOn,
            writing: writingOn && layer == .letters && !t9On && !isNumeric && language.allowsSwipe,
            touchCorrection: touchCorrection,
            keyWeights: keyWeights,
            gooLook: gooLook,
            keyShifts: keyShifts,
            gooMelt: adaptiveKeys && gooMelt,
            gooRound: adaptiveKeys && gooRound,
            gooLimit: CGFloat(keyWarp.limit),
            touchShadows: adaptiveKeys && touchShadows)
    }

    /// The key rows for the current layer, built once per change of what they depend on.
    private var currentRows: [RowSpec] {
        let t9 = layer == .letters && t9On && !isNumeric
        let key = ["\(layer)", "\(t9)", "\(keyboardType.rawValue)", "\(showsGlobe)", "\(showsNumberRow)",
                   language.id, "\(showsLanguageKey)"]
        if let cached = rowsCache, cached.key == key { return cached.rows }
        let rows = t9
            ? Layouts.t9Rows(keyboardType: keyboardType, showsGlobe: showsGlobe, language: language,
                             languageKey: showsLanguageKey)
            : Layouts.rows(layer: layer, keyboardType: keyboardType, showsGlobe: showsGlobe,
                           numberRow: showsNumberRow, language: language, languageKey: showsLanguageKey)
        rowsCache = (key, rows)
        return rows
    }

    // MARK: Reading the text field

    private var context: String { proxy()?.documentContextBeforeInput ?? "" }

    /// The word being typed: the letters right before the cursor.
    var currentWord: String {
        String(context.reversed().prefix(while: { $0.isLetter || $0 == "'" || $0 == "’" }).reversed())
    }

    /// The words before the one being typed (or before the cursor, after a space), nearest last,
    /// up to two, within the same sentence.
    private func wordsBefore(skippingCurrent: Bool = true) -> [String] {
        var text = Substring(context)
        if skippingCurrent { text = text.dropLast(currentWord.count) }
        // Only within the same sentence.
        if let end = text.lastIndex(where: { ".!?\n".contains($0) }) { text = text[text.index(after: end)...] }
        let words = text.split(whereSeparator: { !($0.isLetter || $0 == "'" || $0 == "’") })
        return words.suffix(2).map { $0.replacingOccurrences(of: "’", with: "'") }
    }

    /// What's around the word being typed, for autocorrect, completions and predictions.
    private func typingContext(skippingCurrent: Bool = true) -> TypingContext {
        let before = wordsBefore(skippingCurrent: skippingCurrent)
        let word = currentWord
        let taps = skippingCurrent && wordTaps?.count == word.count && !word.isEmpty ? wordTaps : nil
        return TypingContext(previous: before.last, previous2: before.count == 2 ? before.first : nil, taps: taps,
                             readTouches: likelyKeys, light: autocorrectLevel < 2)
    }

    /// Reads the text around the cursor so suggestions lean towards what you're writing about.
    func readTopic() {
        guard learning, let proxy = proxy() else { return }
        let text = (proxy.documentContextBeforeInput ?? "") + " " + (proxy.documentContextAfterInput ?? "")
        corrector.topic.read(text, lexicon: corrector.lexicon)
    }

    /// Learning stays off in passwords, email addresses, links and number fields.
    var learning: Bool {
        !secure && !isNumeric && ![.emailAddress, .URL, .webSearch].contains(keyboardType)
    }

    /// Typing stats skip the same fields learning does: nothing typed there is counted.
    private var statsOff: Bool { !learning }

    func noteTap(_ offsets: [Character: CGVector]) { pendingTapOffsets = offsets }

    /// How likely each letter is to come next in the word being typed, from the words that start that way and
    /// how common they are. Worked out once per word so far (a few hundred words after two letters), so a tap
    /// on a key's edge asks for nothing new. Nil in passwords, links, number fields and other languages.
    func letterOdds() -> [Float]? {
        guard likelyKeys, learning, layer == .letters, !t9On, corrector.isEnglish,
              let lexicon = corrector.lexicon else { return nil }
        // Right after a swiped word, the next tap starts a new word.
        let word = lastInsertWasSwipe ? "" : currentWord.replacingOccurrences(of: "’", with: "'").lowercased()
        if let cached = letterOddsCache, cached.word == word { return cached.odds }
        let odds = word.count > 24 ? nil : lexicon.nextLetterOdds(after: word)
        letterOddsCache = (word, odds)
        return odds
    }

    /// How likely the word typed so far is to be the whole word, on `letterOdds`' scale: its frequency when it's
    /// in the word list, 0 when no word is spelled this way. Nil with no word in progress, wherever `letterOdds`
    /// is nil, and for a word of yours or a contact the list doesn't have (those stay as typed).
    func wordEndOdds() -> Float? {
        guard !lastInsertWasSwipe, letterOdds() != nil, let lexicon = corrector.lexicon else { return nil }
        let word = currentWord.replacingOccurrences(of: "’", with: "'").lowercased()
        guard !word.isEmpty else { return nil }
        if let zipf = lexicon.frequency(of: word) { return zipf }
        return corrector.isListed(word) ? nil : 0
    }

    func followsSpace() -> Bool {
        !lastInsertWasSwipe && currentWord.isEmpty && context.last == " "
    }

    func noteSpaceUnder(_ letter: String?) {
        spaceUnder = letter.flatMap { $0.lowercased().first }
    }

    func notePeriodUnder(_ letter: String?) {
        periodUnder = letter.flatMap { $0.lowercased().first }.map { (letter: $0, at: Date()) }
    }

    /// Calibration for keys other than letters. Each press waits for the next one: if the next press is delete
    /// and this one typed something (a digit, a symbol, space or return), it was a slip and isn't learned.
    func noteKeyTap(_ name: String, dx: Double, dy: Double, isLetter: Bool) {
        let before = pendingKeyTap
        pendingKeyTap = nil
        guard learning, Prefs.tuneAllKeys else { return }
        if let before {
            let undone = name == "delete" && !["delete", "shift", "123", "abc", "#+="].contains(before.name)
            if !undone { TouchCalibration.shared.learnKey(before.name, dx: before.dx, dy: before.dy) }
        }
        if !isLetter { pendingKeyTap = (name, dx, dy) }
    }

    /// Counts a key press for the heat map in the app. Skipped where learning is off (passwords and the like).
    private func heat(_ key: String) {
        guard learning else { return }
        TouchCalibration.shared.noteKeyPress(key)
    }

    func readTraits() {
        guard let proxy = proxy() else { return }
        // Only touch what changed: each change redraws the keyboard, and this runs after every key.
        let type = proxy.keyboardType ?? .default
        if keyboardType != type { keyboardType = type }
        secure = proxy.isSecureTextEntry ?? false
        let wantsCorrection = (proxy.autocorrectionType ?? .default) != .no
        autocorrectOn = autocorrectPref && wantsCorrection && learning && corrector.correctsSpelling
        let (label, isAction) = Self.returnKey(proxy.returnKeyType ?? .default)
        if returnLabel != label { returnLabel = label }
        if returnIsAction != isAction { returnIsAction = isAction }
        if isNumeric {
            if layer != .numberPad { layer = .numberPad }
        } else if layer == .numberPad {
            layer = .letters
        }
    }

    private static func returnKey(_ type: UIReturnKeyType) -> (String?, Bool) {
        switch type {
        case .go: return ("go", true)
        case .google, .yahoo, .search: return ("search", true)
        case .join: return ("join", true)
        case .next: return ("next", false)
        case .route: return ("route", true)
        case .send: return ("send", true)
        case .done: return ("done", true)
        case .emergencyCall: return ("SOS", true)
        case .continue: return ("continue", true)
        default: return (nil, false)
        }
    }

    func textDidChange() {
        // The app emptied the field (a message sent): dictation stops, and nothing of it carries over.
        // An empty field right after our own delete (you backspaced it all) isn't a send.
        let typing = proxy() as? TypingProxy
        let wrote = typing?.takeWrote() ?? false
        if let proxy = proxy() {
            if !proxy.hasText {
                let ours = (typing?.lastEditLeftEmpty ?? false) && (typing?.sinceLastEdit ?? 99) < 1.5
                if (fieldHadText || wrote) && !ours { messageSent() }
                // Emptied by the app, sent or not: the old undo steps belong to text that's gone.
                if !ours { undoPoints = [] }
                dropComposition()
                fieldHadText = false
            } else {
                fieldHadText = true
            }
        }
        readTraits()
        // Many apps report a change after every key: the topic (read from the whole message) only needs a
        // fresh look now and then, not between each pair of fast keys.
        let now = CACurrentMediaTime()
        if now - lastTopicRead > 1.5 {
            lastTopicRead = now
            readTopic()
        }
        refresh()
    }

    // MARK: Shift

    func updateAutoShift() {
        guard shift != .locked, layer == .letters else { return }
        // No capitals in this script (or shift is a second page of keys): never shift by itself.
        guard language.autoCapitalizes else {
            if autoShifted && shift == .on { shift = .off }
            autoShifted = false
            return
        }
        let type = proxy()?.autocapitalizationType ?? .sentences
        let text = context
        var capital: Bool
        switch type {
        case .none:
            capital = false
        case .allCharacters:
            capital = true
        case .words:
            capital = text.isEmpty || text.last?.isWhitespace == true
        default:
            if text.isEmpty || text.last == "\n" {
                capital = true
            } else if text.last?.isWhitespace == true {
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                capital = trimmed.isEmpty || trimmed.last.map { ".!?\n".contains($0) } == true
            } else {
                capital = false
            }
        }
        if !autoCapitalizeOn && type != .allCharacters { capital = false }
        if capital {
            if shift == .off { shift = .on; autoShifted = true }
        } else if autoShifted && shift == .on {
            shift = .off
            autoShifted = false
        }
    }

    func shiftTapped(double: Bool) {
        heat("shift")
        autoShifted = false
        if double {
            shift = .locked
        } else {
            shift = shift == .off ? .on : .off
        }
    }

    func switchLayer(_ new: KeyLayer) {
        if let name = KeyGridView.calibrationName(.layer(new)) { heat(name) }
        layer = new
        if new == .letters { refresh() }
    }

    // MARK: Keys

    func keyDown(_ kind: KeyKind) { feedback.keyDown(kind) }
    func cursorStep() { feedback.step() }
    func globe(from view: UIView, with event: UIEvent?) { inputModeList(view, event) }

    func typeLetter(_ letter: String, near: [Character: Float]) {
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy() else { return }
            // After a swiped word, a tapped letter starts a new word.
            if self.lastInsertWasSwipe, self.context.last?.isLetter == true { proxy.insertText(" ") }
            let before = self.currentWord
            let offsets = self.pendingTapOffsets
            self.pendingTapOffsets = [:]
            if before.isEmpty { self.markUndoPoint() }
            if self.toneFlag != nil { self.toneFlag = nil; self.toneTask?.cancel() }
            if before.isEmpty {
                self.wordTaps = [near]
                self.wordTapOffsets = [offsets]
            } else if var taps = self.wordTaps, taps.count == before.count {
                taps.append(near)
                self.wordTaps = taps
                if var spots = self.wordTapOffsets, spots.count == before.count {
                    spots.append(offsets)
                    self.wordTapOffsets = spots
                } else {
                    self.wordTapOffsets = nil
                }
            } else {
                self.wordTaps = nil
                self.wordTapOffsets = nil
            }
            TypingStats.shared.keystroke(secure: self.statsOff)
            self.heat(letter.lowercased())
            // Korean, Japanese and Chinese build syllables or readings instead of typing the letter.
            if self.composeLetter(letter) {
                if self.shift == .on { self.shift = .off; self.autoShifted = false }
                self.refresh()
                return
            }
            proxy.insertText(self.shift == .off ? letter : self.language.shifted(letter))
            if self.shift == .on { self.shift = .off; self.autoShifted = false }
            self.noteWarpTyped(letter)
            self.clearWordState()
            self.refresh()
            self.schedulePauseFix()
        }
    }

    /// Fix while typing: once you stop for the pause set in Typing settings (1 second unless changed), the word
    /// being typed takes the fix autocorrect would make on the space, in place, with no space added, at the same
    /// strength and with the same rules (real words, your words, names and anything with a number stay as typed
    /// on Light). Backspace right after puts it back as typed.
    private func schedulePauseFix() {
        pauseFixTask?.cancel()
        pauseFixTask = nil
        let wait = pauseFixSeconds
        guard wait > 0, autocorrectOn, learning, corrector.isEnglish, !t9On, !writingOn, layer == .letters,
              !lastInsertWasSwipe else { return }
        let word = currentWord
        guard word.count >= 2 else { return }
        pauseFixTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.fixOnPause(word)
        }
    }

    private func fixOnPause(_ word: String) {
        pauseFixTask = nil
        // Only the word that was being typed, still right before the cursor, with nothing typed since.
        guard let proxy = proxy(), currentWord == word, context.hasSuffix(word) else { return }
        let around = typingContext()
        guard let fix = corrector.autocorrection(for: word, around), fix != word, !fix.contains(" ") else { return }
        for _ in 0..<word.count { proxy.deleteBackward() }
        proxy.insertText(fix)
        lastCorrection = (word, fix, "")
        noteFix(word, fix)
        TypingStats.shared.autocorrected(secure: statsOff)
        noteTune("fixes")
        diagNote("a pause changed \"\(word)\" to \"\(fix)\"")
        refresh()
    }

    func typeText(_ text: String) {
        keyWarp.forget()
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy() else { return }
            TypingStats.shared.keystroke(secure: self.statsOff)
            self.heat(text.lowercased())
            if self.composeText(text) {
                if self.shift == .on { self.shift = .off; self.autoShifted = false }
                self.lastSpaceAt = nil
                self.refresh()
                return
            }
            let ending = [".", ",", "!", "?", ";", ":"].contains(text)
            if self.t9Active {
                // T9: the word shown is done as it is (like space does), and the mark goes after it. Left going,
                // the next number key or backspace would swap the word back in over the mark.
                self.t9Finish()
                proxy.insertText(text)
                self.clearWordState()
                self.fragmentRun = []
            } else if ending && self.layer != .numberPad {
                let autoSpace = self.lastSpaceWasAuto
                // "word ." -> "word." when the space was put in for you.
                if autoSpace, self.context.hasSuffix(" ") { proxy.deleteBackward() }
                self.commitWord(separator: text + (autoSpace ? " " : ""))
            } else {
                if self.lastInsertWasSwipe, text.first?.isLetter == true || text.first?.isNumber == true,
                   self.context.last?.isLetter == true {
                    proxy.insertText(" ")
                }
                proxy.insertText(text)
                self.clearWordState()
                self.fragmentRun = []
            }
            if self.shift == .on { self.shift = .off; self.autoShifted = false }
            if text == "'" && self.layer != .letters && self.layer != .numberPad { self.layer = .letters }
            self.lastSpaceAt = nil
            self.refresh()
        }
    }

    func typeSpace() {
        keyWarp.forget()
        let under = spaceUnder
        spaceUnder = nil
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy() else { return }
            TypingStats.shared.keystroke(secure: self.statsOff)
            self.heat("space")
            if self.composeSpace() {
                self.lastSpaceAt = nil
                self.refresh()
                return
            }
            if self.t9Active {
                self.t9Finish()
                proxy.insertText(" ")
                self.lastSpaceAt = Date()
                self.lastSpaceWasAuto = false
                self.refresh()
                return
            }
            let text = self.context
            // Two quick spaces after a word make a full stop.
            if self.doubleSpaceOn, let at = self.lastSpaceAt, Date().timeIntervalSince(at) < 0.9,
               text.hasSuffix(" "), let before = text.dropLast().last, before.isLetter || before.isNumber {
                proxy.deleteBackward()
                proxy.insertText(". ")
                self.lastSpaceAt = nil
                self.lastCorrection = nil
                self.lastSpaceWasAuto = false
                self.refresh()
                return
            }
            if self.lastInsertWasSwipe {
                proxy.insertText(" ")
                self.lastCorrection = nil
                self.fragmentRun = []
            } else {
                self.commitWord(separator: " ", spaceUnder: under)
            }
            self.lastSwipe = nil
            self.lastInsertWasSwipe = false
            self.lastSpaceWasAuto = false
            self.lastSpaceAt = Date()
            if self.layer == .symbols || self.layer == .moreSymbols { self.layer = .letters }
            if self.shift == .on && !self.autoShifted { self.shift = .off }
            self.refresh()
            self.scheduleToneCheck()
        }
    }

    func typeReturn() {
        afterListening { [weak self] in
            guard let self else { return }
            TypingStats.shared.keystroke(secure: self.statsOff)
            self.heat("return")
            if self.composeReturn() {
                self.lastSpaceAt = nil
                self.refresh()
                return
            }
            // A T9 word is already learned and counted by t9Finish, and kept as chosen (like space does): it
            // isn't committed a second time.
            let wasT9 = self.t9Active
            self.t9Finish()
            self.markUndoPoint()
            if wasT9 {
                self.proxy()?.insertText("\n")
                self.lastCorrection = nil
                self.fragmentRun = []
            } else {
                self.commitWord(separator: "\n")
            }
            self.lastSpaceAt = nil
            self.lastSwipe = nil
            self.lastInsertWasSwipe = false
            self.lastSpaceWasAuto = false
            self.refresh()
        }
    }

    func deleteBackward(word: Bool) {
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy() else { return }
            // Which way this backspace went, for the touch log's check that the text got shorter.
            var path = word ? "word" : "letter"
            let logStart = self.touchLogOn ? (self.rawContext() ?? "") : ""
            let typedStart = TypingProxy.insertedCharacters
            defer { if self.touchLogOn { self.diagDelete(path, before: logStart, typedBefore: typedStart) } }
            TypingStats.shared.backspace(secure: self.statsOff)
            self.heat("delete")
            if self.composeDelete() {
                path = "composing"
                self.lastSpaceAt = nil
                self.refresh()
                return
            }
            self.fragmentRun = []
            self.noteBackingIntoFix()
            self.t9DropIfMoved()
            // T9: backspace takes back the last key press, and the word follows.
            if self.t9Active {
                path = "T9"
                if !word, self.t9Digits.count > 1, self.t9Digits != "1" {
                    self.t9Digits.removeLast()
                    self.t9Choices = self.t9Words(self.t9Digits)
                    self.t9Choice = 0
                    self.t9Show(self.t9Choices.first ?? "")
                    self.refresh()
                    return
                }
                let shown = self.t9Shown.count
                self.t9Reset()
                if !word {
                    for _ in 0..<shown { proxy.deleteBackward() }
                    self.clearWordState()
                    self.refresh()
                    return
                }
            }
            // Backspace right after an autocorrect puts back what you typed, and remembers it.
            if !word, let fix = self.lastCorrection, self.context.hasSuffix(fix.replacement + fix.separator) {
                path = "undo autocorrect"
                for _ in 0..<(fix.replacement.count + fix.separator.count) { proxy.deleteBackward() }
                proxy.insertText(fix.original)
                self.diagNote("backspace undid autocorrect: \"\(fix.replacement)\" back to \"\(fix.original)\"")
                self.rejectFixes(fix.original, fix.replacement)
                // A single word goes on the "leave it alone" list once it's finished as typed: backing up further
                // to change it ("hushkemyz", put back and then deleted) keeps nothing.
                self.pendingKeep = fix.original.contains(" ") ? nil : fix.original
                self.lastCorrection = nil
                self.pendingCalibration = nil
                TypingStats.shared.autocorrectUndone(secure: self.statsOff)
                self.noteTune("undone")
                self.refresh()
                return
            }
            // Backspace right after a swiped word takes the whole word, like it went in. The space before it
            // stays, so the next swipe or tap carries straight on.
            if !word, self.lastInsertWasSwipe, let swipe = self.lastSwipe, !swipe.word.isEmpty,
               self.swipedWordIsBeforeCursor(swipe.word) {
                path = "swiped word"
                for _ in 0..<swipe.word.count { proxy.deleteBackward() }
                self.wordTaps = nil
                self.wordTapOffsets = nil
                self.clearWordState()
                self.lastSpaceAt = nil
                self.refresh()
                return
            }
            if word {
                for _ in 0..<self.wordDeleteCount() { proxy.deleteBackward() }
                self.wordTaps = nil
                self.wordTapOffsets = nil
            } else {
                // A letter typed and deleted straight away may be a miss its neighbour should catch (KeyWarp).
                self.keyWarp.deleting(self.context.last)
                proxy.deleteBackward()
                if var taps = self.wordTaps, taps.count == self.currentWord.count + 1 {
                    taps.removeLast()
                    self.wordTaps = taps
                }
                if var spots = self.wordTapOffsets, spots.count == self.currentWord.count + 1 {
                    spots.removeLast()
                    self.wordTapOffsets = spots
                } else {
                    self.wordTapOffsets = nil
                }
            }
            self.clearWordState()
            self.lastSpaceAt = nil
            self.refresh()
        }
    }

    /// Whether the swiped word is still right before the cursor. Some apps report the text before the cursor
    /// late or cut short, so that counts too when nothing else was typed since the swipe.
    private func swipedWordIsBeforeCursor(_ swiped: String) -> Bool {
        let text = context
        if text.hasSuffix(swiped) { return true }
        // Cut short: what the app shows is the end of the swiped word.
        if !text.isEmpty, text.count < swiped.count, swiped.hasSuffix(text) { return true }
        // Late: the app still shows the text from before the swipe. Not when the swiped word comes right after
        // the cursor: the cursor was moved back to where the swipe began, and what's before it isn't the swipe.
        if let before = swipeContextBefore, text == before {
            let after = proxy()?.documentContextAfterInput ?? ""
            return !after.drop(while: { $0 == " " }).hasPrefix(swiped)
        }
        return false
    }

    /// Characters to remove for a whole-word delete: spaces, then the word (or one other character).
    private func wordDeleteCount() -> Int {
        let reversed = Array(context.reversed())
        var count = 0
        while count < reversed.count, reversed[count].isWhitespace { count += 1 }
        let start = count
        while count < reversed.count, reversed[count].isLetter || reversed[count].isNumber || reversed[count] == "'" {
            count += 1
        }
        if count == start { count += 1 }
        return max(1, count)
    }

    func moveCursor(by offset: Int) {
        finishComposition()
        proxy()?.adjustTextPosition(byCharacterOffset: offset)
        clearWordState()
        wordTaps = nil
        wordTapOffsets = nil
        fragmentRun = []
    }

    func clearWordState() {
        lastCorrection = nil
        lastSwipe = nil
        lastInsertWasSwipe = false
        swipeContextBefore = nil
        t9Reset()
        lastSpaceWasAuto = false
    }

    /// The word before the one being finished was left as typed (no fix was clearly ahead, or it's a real word):
    /// now that the word after it is in, it takes the fix that word makes clearly the likeliest ("I dont mund
    /// them": "mund" becomes "mind"; "fir correction": "for"). See Corrector.followOnFix for when. Returns what
    /// was typed and its fix.
    private func mendHeldWord(_ word: String) -> (typed: String, fix: String)? {
        guard let held = heldWord else { return nil }
        heldWord = nil
        guard !word.isEmpty, autocorrectOn, learning, corrector.isEnglish,
              word.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }), Date().timeIntervalSince(held.at) < 30,
              let proxy = proxy(), context.hasSuffix(held.word + " " + word) else { return nil }
        let around = typingContext()
        // A stray space inside a word is mended by joining the pieces instead (commitWord does that).
        if let at = fragmentRunAt, Date().timeIntervalSince(at) < 4, !fragmentRun.isEmpty,
           joinedFix(word, run: fragmentRun, gapLetter: fragmentGapLetter, around) != nil { return nil }
        // The word after it as it will stand: its own fix, when it gets one.
        let next = (corrector.isListed(word.lowercased()) ? nil : corrector.autocorrection(for: word, around)) ?? word
        // Where each letter's tap landed against where you usually hit that key (touch calibration) goes with it.
        guard let fix = corrector.followOnFix(for: held.word, TypingContext(previous: held.before, previous2: held.before2,
                                                                            taps: held.taps, light: around.light),
                                              next: next.lowercased()), fix != held.word else { return nil }
        for _ in 0..<(word.count + 1 + held.word.count) { proxy.deleteBackward() }
        proxy.insertText(fix + " " + word)
        // The slip was counted as a word of yours when it went in: count the fix instead.
        corrector.learned.unnote(held.word, after: held.before, before: held.before2)
        corrector.learned.note(fix, after: held.before, before: held.before2)
        return (held.word, fix)
    }

    /// A fix autocorrect just made (what you typed -> what it became). The last 8 are kept until the keyboard
    /// closes, so backing up into one of them counts as undoing it.
    private func noteFix(_ original: String, _ fix: String) {
        guard !original.contains(" "), !fix.contains(" "), original.lowercased() != fix.lowercased() else { return }
        recentFixes.append((original, fix))
        if recentFixes.count > 8 { recentFixes.removeFirst() }
    }

    /// Backing up into a word autocorrect changed: you're changing it, so that change isn't made again for the
    /// rest of the session (until the keyboard closes).
    private func noteBackingIntoFix() {
        guard !recentFixes.isEmpty else { return }
        let lastWord = String(context.reversed().prefix(while: { $0.isLetter || $0 == "'" || $0 == "’" }).reversed())
        guard !lastWord.isEmpty,
              let hit = recentFixes.lastIndex(where: { $0.fix.lowercased() == lastWord.lowercased() }) else { return }
        let undone = recentFixes.remove(at: hit)
        rejectFixes(undone.original, undone.fix)
    }

    /// Records an undone fix, word by word where a fix spans two words ("fir correction" -> "for correction").
    private func rejectFixes(_ original: String, _ fix: String) {
        let typed = original.split(separator: " "), fixed = fix.split(separator: " ")
        guard typed.count == fixed.count else { return }
        for (t, f) in zip(typed, fixed) where t.lowercased() != f.lowercased() {
            corrector.rejectFix(typed: String(t), fix: String(f))
            diagNote("won't change \"\(t)\" to \"\(f)\" again until the keyboard closes")
        }
        let pairs = zip(typed, fixed).map { (String($0.0).lowercased(), String($0.1).lowercased()) }
        recentFixes.removeAll { pair in
            pairs.contains { $0.0 == pair.original.lowercased() && $0.1 == pair.fix.lowercased() }
        }
    }

    /// Ends the word being typed with `separator`, fixing it first when autocorrect is sure.
    /// Besides single-word fixes, it mends the two messes fast typing makes: a stray space inside a word
    /// ("b uh ild" -> "build") and words run together ("shiwubgmy" -> "showing my"). Backspace right after
    /// puts back exactly what you typed.
    private func commitWord(separator: String, spaceUnder: Character? = nil) {
        guard let proxy = proxy() else { return }
        let word = currentWord
        // A word put back after a fix and then finished as it was: yours from now on.
        if let keep = pendingKeep {
            pendingKeep = nil
            if !word.isEmpty, word == keep, learning { corrector.learned.approve(word) }
        }
        // The word before, left as typed, may be fixed now from this one (before anything
        // else reads the text, so the rest of this works on the fixed text).
        let mended = mendHeldWord(word)
        let around = typingContext()
        let previous = around.previous
        var kept = word
        var fromTouches = false
        lastCorrection = nil
        // The last word's fix stood (you didn't backspace it), so its taps can teach calibration now.
        if let pending = pendingCalibration {
            TouchCalibration.shared.learn(word: pending.word, taps: pending.taps, typed: pending.typed)
        }
        pendingCalibration = nil
        let spots = wordTapOffsets?.count == word.count ? wordTapOffsets : nil
        wordTaps = nil
        wordTapOffsets = nil
        let run = fragmentRun
        let gapLetter = fragmentGapLetter
        fragmentGapLetter = nil
        let runFresh = fragmentRunAt.map { Date().timeIntervalSince($0) < 4 } ?? false

        // A long run of letters that a single fix only reaches by changing two or more letters is more likely
        // two or three words with the spaces missed: work that out once, only when it can matter.
        var presplit: (left: String, right: String)?? = nil
        func twoOrThree() -> (left: String, right: String)? {
            if presplit == nil { presplit = .some(splitFix(word, around)) }
            return presplit ?? nil
        }
        func splitBeats(_ fix: String) -> Bool {
            corrector.isEnglish && word.count >= 7 && Corrector.distance(fix, word) >= 2 && twoOrThree() != nil
        }

        if !word.isEmpty, autocorrectOn, corrector.isEnglish, let token = digitToken(word),
           let fix = corrector.digitSlip(token) {
            // A digit hit for the letter under it on the number row, inside a word ("b3cause").
            for _ in 0..<token.count { proxy.deleteBackward() }
            proxy.insertText(fix + separator)
            lastCorrection = (token, fix, separator)
            kept = fix
            TypingStats.shared.autocorrected(secure: statsOff)
            noteTune("fixes")
        } else if !word.isEmpty, autocorrectOn, corrector.isEnglish, let mend = periodGapFix(word) {
            // A period hit for the letter right above it, inside a word ("So.e" for "Some").
            for _ in 0..<mend.span.count { proxy.deleteBackward() }
            proxy.insertText(mend.word + separator)
            lastCorrection = (mend.span, mend.word, separator)
            kept = mend.word
            TypingStats.shared.autocorrected(secure: statsOff)
            noteTune("fixes")
        } else if !word.isEmpty, autocorrectOn, corrector.isEnglish, runFresh, !run.isEmpty,
           let join = joinedFix(word, run: run, gapLetter: gapLetter, around) {
            // A stray space split a word: take the pieces back out and type the whole word.
            let span = join.pieces.joined(separator: " ")
            for _ in 0..<span.count { proxy.deleteBackward() }
            proxy.insertText(join.word + separator)
            lastCorrection = (span, join.word, separator)
            kept = join.word
            TypingStats.shared.autocorrected(secure: statsOff)
            noteTune("fixes")
        } else if !word.isEmpty, autocorrectOn, !around.light, corrector.isEnglish, runFresh, let last = run.last,
                  let moved = apostropheShift(last, word, around) {
            // "He son" meant "He's on": the apostrophe was skipped and the space landed one letter early.
            let span = last + " " + word
            for _ in 0..<span.count { proxy.deleteBackward() }
            let both = moved.left + " " + moved.right
            proxy.insertText(both + separator)
            lastCorrection = (span, both, separator)
            kept = moved.right
            TypingStats.shared.autocorrected(secure: statsOff)
            noteTune("fixes")
        } else if !word.isEmpty, autocorrectOn, let fix = corrector.autocorrection(for: word, around), fix != word,
                  !splitBeats(fix) {
            fromTouches = corrector.lastFixFromTouches
            for _ in 0..<word.count { proxy.deleteBackward() }
            proxy.insertText(fix + separator)
            lastCorrection = (word, fix, separator)
            kept = fix
            TypingStats.shared.autocorrected(secure: statsOff)
            noteTune("fixes")
            if learning, let spots, fix.count == word.count { pendingCalibration = (fix, Self.aims(fix, spots), word) }
        } else if !word.isEmpty, autocorrectOn, corrector.isEnglish, let split = twoOrThree() {
            // Two or three words with no space between them.
            for _ in 0..<word.count { proxy.deleteBackward() }
            let both = split.left + " " + split.right
            proxy.insertText(both + separator)
            lastCorrection = (word, both, separator)
            let tail = split.right.split(separator: " ").map(String.init)
            kept = tail.last ?? split.right
            TypingStats.shared.autocorrected(secure: statsOff)
            noteTune("fixes")
            if learning {
                corrector.learned.note(split.left, after: previous, before: around.previous2)
                if tail.count == 2 { corrector.learned.note(tail[0], after: split.left.lowercased(), before: previous) }
            }
        } else {
            proxy.insertText(separator)
            // Typed right with no help: where you touched shows how you aim.
            if learning, let spots, !word.isEmpty, corrector.isKnown(word) {
                TouchCalibration.shared.learn(word: word, taps: Self.aims(word, spots))
            }
        }
        if let mended {
            diagNote("the word after it changed \"\(mended.typed)\" to \"\(mended.fix)\"")
            TypingStats.shared.autocorrected(secure: statsOff)
            noteTune("fixes")
            // Backspace right after puts back both words as typed. A joined fix already took the fixed word in.
            let after = lastCorrection ?? (original: word, replacement: word, separator: separator)
            if !after.original.contains(" ") {
                lastCorrection = (mended.typed + " " + after.original, mended.fix + " " + after.replacement, after.separator)
            }
        }
        if let mended { noteFix(mended.typed, mended.fix) }
        if let fix = lastCorrection, !fix.original.contains(" ") { noteFix(fix.original, fix.replacement) }
        if let fix = lastCorrection {
            let why = fromTouches ? "where your fingers landed" : "autocorrect"
            diagNote("\(why) changed \"\(fix.original)\" to \"\(fix.replacement)\"")
        }
        if !kept.isEmpty, learning {
            corrector.learned.note(kept, after: previous, before: around.previous2)
            corrector.topic.add(kept, lexicon: corrector.lexicon)
        }
        if !kept.isEmpty { TypingStats.shared.wordCommitted(kept, secure: statsOff, swiped: false) }
        // Keep the run of quickly typed words going only across plain spaces.
        if separator == " ", !word.isEmpty {
            fragmentRun = lastCorrection == nil ? Array((run + [word]).suffix(2)) : []
            fragmentGapLetter = lastCorrection == nil ? spaceUnder : nil
            fragmentRunAt = Date()
        } else {
            fragmentRun = []
        }
        // A word left as typed waits for the word after it (see mendHeldWord).
        if separator == " ", lastCorrection == nil, !word.isEmpty, autocorrectOn, corrector.isEnglish {
            heldWord = (word: word, before: previous, before2: around.previous2, taps: around.taps, at: Date())
        } else {
            heldWord = nil
        }
        lastSwipe = nil
        lastInsertWasSwipe = false
        lastSpaceWasAuto = false
    }

    /// "So.e" for "Some": the period went in right after letters, with no space, its press landed in the top half
    /// of the period key under a letter, the word after it isn't a word on its own, and the letters with that
    /// letter in the period's place make a common word.
    private func periodGapFix(_ word: String) -> (span: String, word: String)? {
        guard let under = periodUnder, Date().timeIntervalSince(under.at) < 4, !isWholeWord(word),
              context.hasSuffix("." + word) else { return nil }
        let before = context.dropLast(word.count + 1)
        let head = String(before.reversed().prefix(while: { $0.isLetter || $0 == "'" }).reversed())
        guard !head.isEmpty, head.count + word.count >= 2 else { return nil }
        let joined = head + String(under.letter) + word
        guard isWholeWord(joined), commonness(joined.lowercased()) >= 3 else { return nil }
        periodUnder = nil
        return (head + "." + word, corrector.matchCase(joined.lowercased(), like: head))
    }

    /// The word being finished with the letters and one digit right before it, when there's a digit there
    /// ("b3cause" while `word` reads "cause"); nil for a word with none.
    private func digitToken(_ word: String) -> String? {
        let token = String(context.reversed().prefix(while: { $0.isLetter || $0.isNumber || $0 == "'" }).reversed())
        guard token.count > word.count, token.hasSuffix(word), token.filter({ $0.isNumber }).count == 1 else { return nil }
        return token
    }

    /// For each letter of `word`, where that letter's tap landed from the middle of its key.
    private static func aims(_ word: String, _ spots: [[Character: CGVector]]) -> [(dx: Double, dy: Double)?] {
        zip(Array(word.lowercased()), spots).map { letter, near in
            near[letter].map { (Double($0.dx), Double($0.dy)) }
        }
    }

    /// How common a word is on its own (Zipf scale: 7 is "the", 3 is rare), from the bundled list and your words.
    private func commonness(_ lower: String) -> Float { corrector.score(lower, TypingContext()) }

    /// A piece that is a real word on its own (single letters only "a" and "I").
    private func isWholeWord(_ piece: String) -> Bool {
        let lower = piece.lowercased()
        if lower.count == 1 { return lower == "a" || lower == "i" }
        // Word list only (no spell checker): this runs many times per space, so it has to be quick.
        return corrector.isListed(lower) && commonness(lower) >= 2.5
    }

    /// The mess fixes get a few milliseconds per space at most, so a long run of letters can't stall typing.
    private static let fixBudget: CFAbsoluteTime = 0.006
    /// The slower split tries (a full autocorrect on one half) get a little more, still well under a frame.
    private static let splitBudget: CFAbsoluteTime = 0.012
    /// Letters on the row just above the space bar, where a thumb aiming for space often lands.
    private static let aboveSpace: Set<Character> = ["x", "c", "v", "b", "n", "m"]
    /// Words that take 's ("he" -> "he's"), for a space that landed one letter early.
    private static let takesS: [String: String] = [
        "he": "he's", "she": "she's", "it": "it's", "that": "that's", "what": "what's", "there": "there's",
        "here": "here's", "who": "who's", "where": "where's", "let": "let's"
    ]

    /// "He son" for "He's on": the word before takes 's, this word starts with s, and the rest of it is a
    /// word that fits after the contraction far better than this word fits after the plain one.
    private func apostropheShift(_ left: String, _ right: String, _ around: TypingContext) -> (left: String, right: String)? {
        guard let joined = Self.takesS[left.lowercased()], right.count >= 3, right.lowercased().first == "s",
              right.allSatisfy({ $0.isLetter }), context.hasSuffix(left + " " + right) else { return nil }
        let rest = String(right.dropFirst())
        guard isWholeWord(rest) else { return nil }
        let before = around.previous2
        let asTyped = corrector.score(right.lowercased(), TypingContext(previous: left.lowercased(), previous2: before))
        let shifted = corrector.score(rest.lowercased(), TypingContext(previous: joined, previous2: before))
            + corrector.score(joined, TypingContext(previous: before)) - corrector.score(left.lowercased(), TypingContext(previous: before))
        guard shifted - asTyped >= 3 else { return nil }
        return (corrector.matchCase(joined, like: left), rest)
    }

    /// The word the last one or two space-separated pieces plus `word` were meant to be, when at least one
    /// piece isn't a word and the joined letters are one (or one slip away from one).
    /// `gapLetter`: the letter right above where the space before `word` landed, when it landed high on the
    /// space bar. Then that letter, not the space, may be what was meant: "a d" -> "and".
    private func joinedFix(_ word: String, run: [String], gapLetter: Character?,
                           _ around: TypingContext) -> (word: String, pieces: [String])? {
        guard context.hasSuffix(word) else { return nil }
        let deadline = CFAbsoluteTimeGetCurrent() + Self.fixBudget
        var best: (word: String, pieces: [String], score: Float)?
        for count in 1...min(2, run.count) {
            if CFAbsoluteTimeGetCurrent() > deadline { break }
            let pieces = Array(run.suffix(count)) + [word]
            let span = pieces.joined(separator: " ")
            // Only when a piece is no word at all: a rarer real word, a name or one of yours stays as typed.
            // With a letter under the space, a piece that isn't in the word list is enough ("d" in "a d": the
            // spell checker may take a lone letter).
            guard context.hasSuffix(span) else { continue }
            // A lone letter other than a and I is no word, whatever the spell checker takes ("poi t").
            let noWord = pieces.contains(where: { !isWholeWord($0) && ($0.count == 1 || !corrector.isKnown($0)) })
            let underLetter = count == 1 && gapLetter != nil && pieces.contains(where: { !isWholeWord($0) })
            guard noWord || underLetter else { continue }
            let joined = pieces.joined()
            guard joined.count >= 2, joined.count <= 24 else { continue }
            // The text before the pieces is what the joined word follows.
            let before = String(context.dropLast(span.count)).split(whereSeparator: { !$0.isLetter && $0 != "'" })
            let ctx = TypingContext(previous: before.last.map { String($0) }, previous2: before.dropLast().last.map { String($0) },
                                    light: autocorrectLevel < 2)
            var candidate = ""
            var score = -Float.infinity
            if !noWord || joined.count < 3 {
                // Only the letter under the space can mend this one (below).
            } else if isWholeWord(joined), commonness(joined.lowercased()) >= 3 {
                candidate = joined
                score = corrector.score(joined.lowercased(), ctx)
            } else if let fix = corrector.autocorrection(for: joined, ctx), abs(fix.count - joined.count) <= 1,
                      !fix.contains(" ") {
                candidate = fix
                score = corrector.score(fix.lowercased(), ctx) - 1.5
            }
            // A space where a letter belongs ("poi t" for "point"): one of the letters over the space bar in its
            // place, when that makes a common word.
            if count == 1, noWord, gapLetter == nil {
                for letter in Self.aboveSpace {
                    let filled = pieces[0] + String(letter) + pieces[1]
                    guard isWholeWord(filled), commonness(filled.lowercased()) >= 3 else { continue }
                    let filledScore = corrector.score(filled.lowercased(), ctx) - 0.5
                    if filledScore > score { candidate = filled; score = filledScore }
                }
            }
            // The space landed high on the bar right under a letter: that letter in its place. Where the finger
            // landed backs this reading, so it gets a small lift over the pieces simply joined.
            if underLetter, let letter = gapLetter {
                let filled = pieces[0] + String(letter) + pieces[1]
                if isWholeWord(filled), commonness(filled.lowercased()) >= 3 {
                    let filledScore = corrector.score(filled.lowercased(), ctx) + 0.5
                    if filledScore > score { candidate = filled; score = filledScore }
                }
            }
            if !candidate.isEmpty, score >= 3, score > (best?.score ?? -.infinity) {
                best = (corrector.matchCase(candidate, like: pieces[0]), pieces, score)
            }
        }
        return best.map { ($0.word, $0.pieces) }
    }

    /// Two words typed with no space between them: the best split where one side is a word and the other is a
    /// word or one fix away from one. Names (capitalised mid-sentence) and ALL CAPS are left alone.
    private func splitFix(_ word: String, _ around: TypingContext) -> (left: String, right: String)? {
        let letters = Array(word)
        guard letters.count >= 5, letters.count <= 24, letters.allSatisfy({ $0.isLetter }),
              !corrector.isKnown(word) else { return nil }
        if word == word.uppercased() { return nil }
        if letters[0].isUppercase, around.previous != nil { return nil }
        if letters.dropFirst().contains(where: { $0.isUppercase }) { return nil }
        let deadline = CFAbsoluteTimeGetCurrent() + Self.fixBudget
        var best: (left: String, right: String, score: Float)?
        func consider(_ l: String, _ r: String, left: String, penalty: Float) {
            let first = corrector.score(l.lowercased(), around)
            let second = corrector.score(r.lowercased(), TypingContext(previous: l.lowercased(), previous2: around.previous))
            guard min(first, second) >= 2.5 else { return }
            let score = first + second - penalty
            if score >= 7, score > (best?.score ?? -.infinity) {
                best = (corrector.matchCase(l, like: left), r, score)
            }
        }
        // First pass, cheap: both sides are words as typed.
        var halfWords: [(cut: Int, leftOK: Bool, common: Float)] = []
        for cut in 1..<letters.count {
            let left = String(letters[..<cut]), right = String(letters[cut...])
            guard left.count >= 2 || isWholeWord(left), right.count >= 2 || isWholeWord(right) else { continue }
            let leftOK = isWholeWord(left), rightOK = isWholeWord(right)
            if leftOK && rightOK {
                consider(left, right, left: left, penalty: 0)
            } else if leftOK, right.count >= 3 {
                halfWords.append((cut, true, commonness(left.lowercased())))
            } else if rightOK, left.count >= 3 {
                halfWords.append((cut, false, commonness(right.lowercased())))
            }
        }
        // A letter just above the space bar typed where the space should be ("makingvbig" for "making big").
        for cut in 2..<max(2, letters.count - 1) where Self.aboveSpace.contains(Character(letters[cut].lowercased())) {
            let left = String(letters[..<cut]), right = String(letters[(cut + 1)...])
            guard left.count >= 2, right.count >= 2, isWholeWord(left), isWholeWord(right) else { continue }
            consider(left, right, left: left, penalty: 0.8)
        }
        if best != nil { return best.map { ($0.left, $0.right) } }
        // Three words run together ("ksepsmakingbig"), each a word as typed.
        if letters.count >= 7 {
            var three: (left: String, right: String, score: Float)?
            outer: for i in 2..<(letters.count - 3) {
                let first = String(letters[..<i])
                guard isWholeWord(first) else { continue }
                for j in (i + 2)..<(letters.count - 1) {
                    if CFAbsoluteTimeGetCurrent() > deadline { break outer }
                    let second = String(letters[i..<j]), third = String(letters[j...])
                    guard isWholeWord(second), isWholeWord(third) else { continue }
                    let a = corrector.score(first.lowercased(), around)
                    let b = corrector.score(second.lowercased(), TypingContext(previous: first.lowercased(), previous2: around.previous))
                    let c = corrector.score(third.lowercased(), TypingContext(previous: second.lowercased(), previous2: first.lowercased()))
                    guard min(a, b, c) >= 2.5 else { continue }
                    let total = a + b + c
                    if total >= 11, total > (three?.score ?? -.infinity) {
                        three = (first, second + " " + third, total)
                    }
                }
            }
            if let three { return (three.left, three.right) }
        }
        // Second pass, costly (a full autocorrect per try): only the likeliest few cuts, inside a longer budget.
        // Cuts whose real-word side is longer come first: "arw|floating" tells more than "a|rwfloating".
        let slowDeadline = CFAbsoluteTimeGetCurrent() + Self.splitBudget
        let ordered = halfWords.sorted { a, b in
            let aLen = a.leftOK ? a.cut : letters.count - a.cut, bLen = b.leftOK ? b.cut : letters.count - b.cut
            return a.common + Float(aLen) * 0.6 > b.common + Float(bLen) * 0.6
        }
        for item in ordered.prefix(3) {
            if CFAbsoluteTimeGetCurrent() > slowDeadline { break }
            let left = String(letters[..<item.cut]), right = String(letters[item.cut...])
            // The fixed side has to be one slip from what was typed there, as the doc above says. A fix that
            // reached further could take letters from the other side again ("absoletly" split as "a" and
            // "bsoletly", then "bsoletly" fixed to "absolutely", typed "a absolutely").
            if item.leftOK {
                if let fix = corrector.autocorrection(for: right, TypingContext(previous: left.lowercased())),
                   !fix.contains(" "), isWholeWord(fix), Corrector.distance(fix.lowercased(), right.lowercased()) <= 1 {
                    consider(left, fix, left: left, penalty: 1.5)
                }
            } else if let fix = corrector.autocorrection(for: left, around), !fix.contains(" "), isWholeWord(fix),
                      Corrector.distance(fix.lowercased(), left.lowercased()) <= 1 {
                consider(fix, right, left: left, penalty: 1.5)
            }
        }
        return best.map { ($0.left, $0.right) }
    }

    // MARK: Swipe

    func swiped(_ path: [CGPoint], decoder: SwipeDecoder, openStart: Bool, openEnd: Bool,
                otherwise: @escaping () -> Void) {
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy() else { return }
            guard let lexicon = self.corrector.lexicon else { otherwise(); return }
            // A word in a sentence swiped without lifting: the word before came from the same swipe and is
            // still the last thing typed.
            let earlier = openStart ? self.sentenceSwipe : nil
            self.sentenceSwipe = nil
            let follows = earlier.map { self.context.hasSuffix($0.word) } ?? false
            // The words before decide close calls, like they do for predictions.
            let around = self.typingContext(skippingCurrent: false)
            let ctx = TypingContext(previous: around.previous, previous2: around.previous2)
            let corrector = self.corrector
            let score: (String) -> Float = { corrector.score($0.lowercased(), ctx) }
            let learned = corrector.learned.knownWords
            let scored = openStart || openEnd
                ? decoder.rankedSegment(path, openStart: openStart, openEnd: openEnd, lexicon: lexicon,
                                        learned: learned, contextScore: score)
                : decoder.ranked(path, lexicon: lexicon, learned: learned, contextScore: score)
            guard let top = scored.first else {
                // The word before stays as it was; learn it now, since nothing will come to settle it.
                if let earlier, follows, self.learning { self.corrector.learned.note(earlier.word, after: earlier.after, before: earlier.before) }
                otherwise()
                return
            }
            var best = top.word
            var words = scored.map(\.word)
            // The sentence has to make sense: with this word known, check whether another reading of the word
            // before fits better, judging both words together (how each matched the swipe, and how likely each
            // is after the word before it). Four readings of each, so it costs at most sixteen lookups.
            if let earlier, follows {
                var settled = earlier.word
                if earlier.options.count > 1 || scored.count > 1 {
                    var lowest = CGFloat.infinity
                    for option in earlier.options.prefix(4) {
                        let after = TypingContext(previous: option.word.lowercased(), previous2: earlier.after)
                        for candidate in scored.prefix(4) {
                            let joint = option.cost + candidate.shape
                                - SwipeDecoder.frequencyWeight * CGFloat(corrector.score(candidate.word.lowercased(), after))
                            if joint < lowest { lowest = joint; settled = option.word; best = candidate.word }
                        }
                    }
                }
                let shown = corrector.matchCase(settled, like: earlier.word)
                if shown != earlier.word {
                    for _ in 0..<earlier.word.count { proxy.deleteBackward() }
                    proxy.insertText(shown)
                    if self.touchLogOn {
                        self.diagNote("sentence swipe changed \"\(earlier.word)\" to \"\(shown)\" to fit the next word")
                    }
                }
                if self.learning { self.corrector.learned.note(settled, after: earlier.after, before: earlier.before) }
                if best != top.word { words = [best] + words.filter { $0 != best } }
            }
            let text = self.context
            let previous = self.wordsBefore(skippingCurrent: false).last
            let needsSpace = !(text.isEmpty || text.last?.isWhitespace == true || "([{\"'“‘/@#".contains(text.last!))
            let cased = self.swipeCase(best)
            self.swipeContextBefore = text
            proxy.insertText((needsSpace ? " " : "") + cased)
            if self.touchLogOn {
                self.diagnostic((openStart || openEnd ? "sentence swipe typed " : "swipe typed ") + cased,
                                problem: false, tally: KeyGridView.tally, checkApp: true)
            }
            if self.shift == .on { self.shift = .off; self.autoShifted = false }
            self.lastCorrection = nil
            self.lastSpaceAt = nil
            self.lastSpaceWasAuto = false
            self.lastSwipe = (cased, words.map(self.swipeCase))
            self.lastInsertWasSwipe = true
            self.wordTaps = nil
            self.wordTapOffsets = nil
            self.fragmentRun = []
            TypingStats.shared.wordCommitted(best, secure: self.statsOff, swiped: true)
            let before = around.previous2
            if openEnd {
                // More of the sentence is coming: this word may still change, so it's learned once it settles.
                self.sentenceSwipe = (word: cased, options: Array(scored.prefix(4)), after: previous, before: before)
            } else if self.learning {
                self.corrector.learned.note(best, after: previous, before: before)
            }
            if self.learning { self.corrector.topic.add(best, lexicon: lexicon) }
            self.refresh()
        }
    }

    /// A sentence swipe ended with the finger lifted on the space bar: its last word is settled, so learn it.
    func swipeSentenceEnded() {
        guard let pending = sentenceSwipe else { return }
        sentenceSwipe = nil
        if learning, context.hasSuffix(pending.word) {
            corrector.learned.note(pending.word, after: pending.after, before: pending.before)
        }
    }

    private func swipeCase(_ word: String) -> String {
        switch shift {
        case .locked: return word.uppercased()
        case .on: return word.prefix(1).uppercased() + word.dropFirst()
        case .off: return word
        }
    }

    // MARK: Suggestions

    /// Shift updates now; the suggestion bar a moment later, once a burst of fast taps has landed, so working
    /// out suggestions never sits between one key and the next.
    ///
    /// Typing fast, the bar waits for a short pause (and never more than about a third of a second) instead of
    /// working between every pair of keys, so the next key is never kept waiting behind it.
    func refresh() {
        updateAutoShift()
        refreshGooKeys()
        let now = CACurrentMediaTime()
        let fast = now - lastRefreshCall < 0.15
        lastRefreshCall = now
        if suggestionsQueued {
            // One already waits: in a long burst, let it run on time rather than putting it off again.
            guard now - firstQueuedAt < 0.3 else { return }
        } else {
            suggestionsQueued = true
            firstQueuedAt = now
        }
        suggestionGeneration &+= 1
        let generation = suggestionGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + (fast ? 0.12 : 0.03)) { [weak self] in
            guard let self, self.suggestionGeneration == generation else { return }
            self.suggestionsQueued = false
            let began = CACurrentMediaTime()
            self.refreshSuggestions()
            let ms = Int((CACurrentMediaTime() - began) * 1000)
            // A slow suggestion bar is what makes keys feel late; note it, at most twice a minute.
            if ms > 60, began - self.lastSlowNote > 30 {
                self.lastSlowNote = began
                KeyboardHealth.appendNow("slow suggestions: \(ms) ms for \"\(self.currentWord.isEmpty ? "next word" : "a word being typed")\", \(self.healthDetail)")
            }
        }
    }

    private func setSuggestions(_ new: [Suggestion]) {
        if suggestions != new { suggestions = new }
    }

    private func refreshSuggestions() {
        guard !secure, !isNumeric, mic != .listening else {
            setSuggestions([])
            return
        }
        // Chinese and Japanese: the candidates for what's being composed (empty when nothing is).
        if let candidates = candidateSuggestions() {
            setSuggestions(candidates)
            return
        }
        guard corrector.lexicon != nil else {
            setSuggestions([])
            return
        }
        if t9Active {
            let current = t9Choices.indices.contains(t9Choice) ? t9Choices[t9Choice] : ""
            var shown = Array(t9Choices.prefix(3))
            if !current.isEmpty, !shown.contains(current) { shown[shown.count - 1] = current }
            setSuggestions(shown.map { Suggestion(text: $0, kind: .t9, isDefault: $0 == current) })
            return
        }
        let text = context
        if lastInsertWasSwipe, let swipe = lastSwipe, text.hasSuffix(swipe.word) {
            let others = swipe.options.filter { $0 != swipe.word }
            var slots = [Suggestion(text: swipe.word, kind: .swipe, isDefault: true)]
            if let first = others.first { slots.insert(Suggestion(text: first, kind: .swipe), at: 0) }
            if others.count > 1 { slots.append(Suggestion(text: others[1], kind: .swipe)) }
            let beforeSwipe = String(text.dropLast(swipe.word.count))
            let emojis = emojiSuggestions(for: swipe.word, previousWords: trailingWords(in: beforeSwipe, limit: 5),
                                          allowClauseLookback: true, limit: slots.count <= 1 ? 3 : 2)
            appendEmojis(emojis, to: &slots)
            setSuggestions(slots)
            return
        }
        let word = currentWord
        if word.isEmpty {
            guard learning else {
                setSuggestions([])
                return
            }
            if !text.isEmpty, text.last?.isWhitespace != true {
                // Right after punctuation ("happy birthday!", "love you so much!"): offer up to 4 matching emoji.
                let emojis = emojisAfterText(text, limit: 4)
                setSuggestions(emojis)
                return
            }
            // An empty message right after you copied one: short replies to it, like Apple's smart replies.
            if text.isEmpty, let replies = quickReplySlots() {
                setSuggestions(replies)
                return
            }
            let around = typingContext(skippingCurrent: false)
            // Apple's on-device model, when there is one: asked once you pause, then folded in.
            let recent = String(text.suffix(240))
            if smart.onUpdate == nil { smart.onUpdate = { [weak self] in self?.refresh() } }
            let guesses = smart.words(for: recent)
            if guesses == nil, !recent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                smart.request(context: recent)
            }
            let words = corrector.predictions(around, limit: 3, smart: guesses ?? [])
            // Likeliest in the middle, like Apple's keyboard.
            let ordered = words.count == 3 ? [words[1], words[0], words[2]] : words
            var slots = ordered.map {
                Suggestion(text: shift == .on ? $0.prefix(1).uppercased() + $0.dropFirst() : $0, kind: .prediction,
                           isDefault: $0 == words.first && words.count == 3)
            }
            // Right after a space (or punctuation + space), offer emoji for the finished word, phrase, or clause.
            let emojis = emojisAfterText(text, limit: slots.count <= 1 ? 3 : 2)
            appendEmojis(emojis, to: &slots)
            setSuggestions(slots)
            return
        }
        let around = typingContext()
        var slots: [Suggestion] = []
        let known = corrector.isKnown(word)
        let fix = autocorrectOn ? corrector.autocorrection(for: word, around) : nil
        var completionFallbacks: [String] = []
        if let fix, fix != word {
            slots.append(Suggestion(text: "“\(word)”", kind: .typed))
            let kind: Suggestion.Kind = corrector.replacement(for: word) != nil ? .replacement : .fix
            slots.append(Suggestion(text: fix, kind: kind, isDefault: true))
            let comps = corrector.completions(for: word, limit: 2, around)
            completionFallbacks = comps
            let more = corrector.corrections(for: word, limit: 3, around) + comps
            if let other = more.first(where: { $0 != fix && $0 != word }) { slots.append(Suggestion(text: other, kind: .word)) }
        } else if known {
            slots.append(Suggestion(text: "“\(word)”", kind: .typed))
            let completions = corrector.completions(for: word, limit: 2, around)
            completionFallbacks = completions
            for completion in completions {
                slots.append(Suggestion(text: completion, kind: .word))
            }
        } else {
            slots.append(Suggestion(text: "“\(word)”", kind: .typed))
            let completions = corrector.completions(for: word, limit: 2, around)
            completionFallbacks = completions
            let more = completions + corrector.corrections(for: word, limit: 2, around)
            for other in more where !slots.contains(where: { $0.text == other }) && slots.count < 3 {
                slots.append(Suggestion(text: other, kind: .word))
            }
        }
        var shown = Array(slots.prefix(3))
        var fallbacks: [String] = []
        if let fix, fix != word { fallbacks.append(fix) }
        if word.count >= 3 { fallbacks.append(contentsOf: completionFallbacks) }
        let beforeWord = String(text.dropLast(word.count))
        let emojiLimit = shown.count <= 1 ? 3 : 2
        let emojis = emojiSuggestions(for: word, previousWords: trailingWords(in: beforeWord, limit: 2),
                                      fallbackWords: fallbacks, limit: emojiLimit)
        appendEmojis(emojis, to: &shown)
        setSuggestions(shown)
    }

    // MARK: T9

    /// A word (or punctuation) is being put together from number keys.
    var t9Active: Bool { !t9Digits.isEmpty }

    func t9Key(_ digit: Int) {
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy() else { return }
            TypingStats.shared.keystroke(secure: self.statsOff)
            self.heat("t9-\(digit)")
            self.t9DropIfMoved()
            if digit == 1 {
                // Punctuation: the word before is done; the circle key steps through the other marks.
                self.t9Finish()
                self.clearWordState()
                let mark = T9.punctuation[0]
                proxy.insertText(mark)
                self.t9Digits = "1"
                self.t9Shown = mark
                self.t9Choices = T9.punctuation
                self.t9Choice = 0
                self.refresh()
                return
            }
            if self.t9Digits == "1" { self.t9Finish() }
            if self.t9Digits.isEmpty {
                self.lastCorrection = nil
                self.lastSwipe = nil
                self.lastInsertWasSwipe = false
                self.lastSpaceWasAuto = false
                self.t9Caps = self.shift
                self.t9Around = self.typingContext(skippingCurrent: false)
            }
            self.t9Digits.append(String(digit))
            self.t9Choices = self.t9Words(self.t9Digits)
            self.t9Choice = 0
            self.t9Show(self.t9Choices.first ?? "")
            if self.shift == .on { self.shift = .off; self.autoShifted = false }
            self.refresh()
        }
    }

    /// The circle key: the next word for the same keys (or the next punctuation mark).
    func t9Next() {
        afterListening { [weak self] in
            guard let self else { return }
            self.t9DropIfMoved()
            guard self.t9Active, self.t9Choices.count > 1 else { return }
            self.t9Choice = (self.t9Choice + 1) % self.t9Choices.count
            self.t9Show(self.t9Choices[self.t9Choice])
            self.refresh()
        }
    }

    /// Starts the word in progress over when it isn't right before the cursor any more (the cursor was moved,
    /// another field was tapped, or other text went in after it). Kept, the next key would delete that many
    /// characters of whatever is before the cursor now.
    private func t9DropIfMoved() {
        if t9Active, !t9Shown.isEmpty, !t9StillShown() { t9Reset() }
    }

    /// The word in progress is what's right before the cursor (or, in apps that show only the end of the
    /// text before the cursor, what's shown is the end of it).
    private func t9StillShown() -> Bool {
        let text = context
        if text.hasSuffix(t9Shown) { return true }
        return !text.isEmpty && text.count < t9Shown.count && t9Shown.hasSuffix(text)
    }

    /// Swaps what's shown for the word in progress.
    private func t9Show(_ word: String) {
        guard let proxy = proxy() else { return }
        for _ in 0..<t9Shown.count { proxy.deleteBackward() }
        if !word.isEmpty { proxy.insertText(word) }
        t9Shown = word
    }

    /// The word is done as shown: remember it like a typed word.
    private func t9Finish() {
        guard t9Active else { return }
        if t9Digits != "1", t9Shown.contains(where: \.isLetter) {
            learn(t9Shown, t9Around ?? TypingContext())
            TypingStats.shared.wordCommitted(t9Shown, secure: statsOff, swiped: false)
        }
        t9Reset()
    }

    func t9Reset() {
        t9Digits = ""
        t9Shown = ""
        t9Choices = []
        t9Choice = 0
        t9Around = nil
    }

    /// Words for these keys, likeliest first for what you're writing, cased like the start of the word.
    /// When no word is this short, the start of the likeliest longer one. The digits themselves come last.
    private func t9Words(_ digits: String) -> [String] {
        guard let lexicon = corrector.lexicon else { return [digits] }
        let index = T9Index.shared
        if !index.ready {
            index.prepare(lexicon) { [weak self] in
                guard let self, self.t9Active, self.t9Digits != "1", self.t9StillShown() else { return }
                self.t9Choices = self.t9Words(self.t9Digits)
                self.t9Choice = 0
                self.t9Show(self.t9Choices.first ?? "")
                self.refresh()
            }
        }
        let around = t9Around ?? TypingContext()
        var seen = Set<String>()
        var scored: [(String, Float)] = []
        func add(_ word: String) {
            let lower = word.lowercased()
            guard seen.insert(lower).inserted else { return }
            scored.append((word, corrector.score(lower, around)))
        }
        for id in index.exact(digits, limit: 40) { add(lexicon.words[Int(id)]) }
        for (word, _) in corrector.learned.knownWords where T9.digits(for: word) == digits { add(word) }
        scored.sort { $0.1 > $1.1 }
        var words = scored.map(\.0)
        if words.isEmpty {
            for id in index.longer(digits, limit: 12) {
                var stem = ""
                var letters = 0
                for ch in lexicon.words[Int(id)] where letters < digits.count {
                    stem.append(ch)
                    if ch != "'" && ch != "’" { letters += 1 }
                }
                if !words.contains(where: { $0.lowercased() == stem.lowercased() }) { words.append(stem) }
                if words.count == 4 { break }
            }
        }
        words = words.map(t9Cased)
        words.append(digits)
        return words
    }

    private func t9Cased(_ word: String) -> String {
        switch t9Caps {
        case .locked: return word.uppercased()
        case .on: return word.prefix(1).uppercased() + word.dropFirst()
        case .off: return word
        }
    }

    /// Replies for the bar when the message is empty and you copied something in the last five minutes.
    /// Asks Apple's on-device model once per copy; nil until the replies are ready (or when there are none).
    private func quickReplySlots() -> [Suggestion]? {
        guard Prefs.replySuggestions, Prefs.clipboardTray, hasFullAccess, ReplySuggester.available, ModelMemory.roomy,
              proxy()?.documentContextAfterInput?.isEmpty != false,
              let copied = ClipboardTray.shared.items.first, Date().timeIntervalSince(copied.at) < 300
        else { return nil }
        if let ready = quickReplies, ready.source == copied.id {
            let short = ready.replies.filter { $0.count <= 26 }.prefix(3)
            return short.isEmpty ? nil : short.map { Suggestion(text: $0, kind: .reply) }
        }
        guard quickReplyAsked != copied.id else { return nil }
        quickReplyAsked = copied.id
        Task { [weak self] in
            guard let self else { return }
            let replies = await self.quickReplier.suggest(context: "", copied: copied.text)
            self.quickReplies = (copied.id, replies)
            self.refresh()
        }
        return nil
    }

    /// Places emoji suggestions on the right side of the suggestion bar while keeping up to 2 text slots
    /// (so 2 words + 2 emoji, or 1 word + up to 3 emoji, up to 4 total slots).
    private func appendEmojis(_ emojis: [Suggestion], to slots: inout [Suggestion]) {
        guard !emojis.isEmpty else { return }
        if slots.count > 2 { slots = Array(slots.prefix(2)) }
        let room = max(0, 4 - slots.count)
        slots.append(contentsOf: emojis.prefix(room))
    }

    /// Up to `limit` words right before the end of `text` (stopping at sentence breaks, line breaks, or emoji).
    private func trailingWords(in text: String, limit: Int) -> [String] {
        guard limit > 0, !text.isEmpty else { return [] }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        var words: [String] = []
        var i = trimmed.endIndex
        while i > trimmed.startIndex, words.count < limit {
            while i > trimmed.startIndex {
                let prev = trimmed.index(before: i)
                let ch = trimmed[prev]
                if ch == " " || ch == "\t" {
                    i = prev
                } else {
                    break
                }
            }
            let end = i
            while i > trimmed.startIndex {
                let prev = trimmed.index(before: i)
                let ch = trimmed[prev]
                if ch.isLetter || ch.isNumber || ch == "'" || ch == "\u{2019}" {
                    i = prev
                } else {
                    break
                }
            }
            guard i < end else { break }
            words.append(String(trimmed[i..<end]))
            if i > trimmed.startIndex {
                let sep = trimmed[trimmed.index(before: i)]
                if sep != " " && sep != "\t" { break }
            }
        }
        return words.reversed()
    }

    /// Up to `limit` emoji for the finished word, phrase, or clause before the cursor, right after a single space or punctuation.
    private func emojisAfterText(_ text: String, limit: Int = 2) -> [Suggestion] {
        guard !text.isEmpty, !text.hasSuffix("  "), !text.hasSuffix("\n"), !text.hasSuffix("\r") else { return [] }
        var body = Substring(text)
        if body.hasSuffix(" ") { body = body.dropLast() }
        let trailingPunct = CharacterSet(charactersIn: "!?.,…;:\")”")
        while let last = body.last, last.unicodeScalars.allSatisfy({ trailingPunct.contains($0) }) {
            body = body.dropLast()
        }
        // Only trigger when a real word immediately preceded the space/punctuation (never right after another emoji).
        guard let lastChar = body.last, lastChar.isLetter || lastChar.isNumber else { return [] }
        let words = trailingWords(in: String(body), limit: 6)
        guard let lastWord = words.last else { return [] }
        return emojiSuggestions(for: lastWord, previousWords: Array(words.dropLast()),
                                allowClauseLookback: true, limit: limit)
    }

    /// Remembers a word you finished, for your own predictions and the subject you're writing about.
    private func learn(_ word: String, _ around: TypingContext) {
        guard learning, !word.isEmpty else { return }
        corrector.learned.note(word, after: around.previous, before: around.previous2)
        corrector.topic.add(word, lexicon: corrector.lexicon)
    }

    func pick(_ suggestion: Suggestion) {
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy() else { return }
            self.feedback.keyDown(.text(""))
            self.markUndoPoint()
            switch suggestion.kind {
            case .candidate:
                self.pickCandidate(suggestion)
            case .emoji:
                // While typing a word ("lol"), replace it with the emoji; after space or punctuation, append it cleanly.
                let word = self.currentWord
                if !word.isEmpty {
                    for _ in 0..<word.count { proxy.deleteBackward() }
                    proxy.insertText(suggestion.text + " ")
                } else {
                    let before = proxy.documentContextBeforeInput ?? ""
                    let needsSpace = !(before.isEmpty || before.last?.isWhitespace == true)
                    proxy.insertText((needsSpace ? " " : "") + suggestion.text + " ")
                }
                Prefs.recordEmojiRecent(suggestion.text)
                self.noteEmojiTyped(suggestion.text)
                self.clearWordState()
                self.lastSpaceWasAuto = true
            case .reply:
                proxy.insertText(suggestion.text)
                self.clearWordState()
            case .t9:
                self.t9DropIfMoved()
                let around = self.t9Around ?? TypingContext()
                let isWord = self.t9Digits != "1"
                for _ in 0..<self.t9Shown.count { proxy.deleteBackward() }
                proxy.insertText(suggestion.text + (isWord ? " " : ""))
                if isWord { self.learn(suggestion.text, around) }
                self.t9Reset()
                self.clearWordState()
                self.lastSpaceWasAuto = isWord
            case .swipe:
                guard let swipe = self.lastSwipe, self.swipedWordIsBeforeCursor(swipe.word) else { return }
                for _ in 0..<swipe.word.count { proxy.deleteBackward() }
                proxy.insertText(suggestion.text)
                self.lastSwipe = (suggestion.text, swipe.options)
                self.lastInsertWasSwipe = true
            case .typed:
                let word = self.currentWord
                if !word.isEmpty && !self.corrector.isKnown(word) { self.corrector.learned.approve(word) }
                let around = self.typingContext()
                proxy.insertText(" ")
                self.learn(word, around)
                self.clearWordState()
                self.lastSpaceWasAuto = true
            case .prediction:
                let text = self.context
                let around = self.typingContext(skippingCurrent: false)
                let needsSpace = !(text.isEmpty || text.last?.isWhitespace == true)
                proxy.insertText((needsSpace ? " " : "") + suggestion.text + " ")
                self.learn(suggestion.text, around)
                self.clearWordState()
                self.lastSpaceWasAuto = true
            case .fix, .word, .replacement:
                let word = self.currentWord
                let around = self.typingContext()
                for _ in 0..<word.count { proxy.deleteBackward() }
                proxy.insertText(suggestion.text + " ")
                self.learn(suggestion.text, around)
                self.clearWordState()
                self.lastSpaceWasAuto = true
            }
            if self.shift == .on { self.shift = .off; self.autoShifted = false }
            if suggestion.kind != .swipe && suggestion.kind != .emoji && suggestion.kind != .reply {
                let picked = suggestion.kind == .typed ? suggestion.text.trimmingCharacters(in: CharacterSet(charactersIn: "“”")) : suggestion.text
                TypingStats.shared.wordCommitted(picked, secure: self.statsOff, swiped: false)
            }
            self.wordTaps = nil
            self.wordTapOffsets = nil
            self.fragmentRun = []
            self.lastSpaceAt = nil
            self.refresh()
        }
    }
}
