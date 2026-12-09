import UIKit

/// Typing: keys, shift, autocorrect, suggestions, swipe words and the space-bar cursor.
extension KeyboardModel: KeyGridHost {
    var gridConfig: KeyGridView.Config {
        KeyGridView.Config(
            rows: Layouts.rows(layer: layer, keyboardType: keyboardType, showsGlobe: showsGlobe,
                               numberRow: showsNumberRow, language: language, languageKey: showsLanguageKey),
            shift: shift,
            returnLabel: returnLabel,
            returnIsAction: returnIsAction,
            swipeEnabled: swipeEnabled && layer == .letters && language.allowsSwipe,
            swipeSensitivity: swipeSensitivity,
            numberRowHeight: numberRowHeight,
            rowHeight: rowHeight,
            bottomTrim: bottomTrim,
            bottomRowExtra: bottomRowExtra,
            split: isLandscape && splitLandscape && !isNumeric && oneHanded == .off,
            heatOverlay: (heatOverlay || Theme.thermal) && !lowMemory,
            aimOverlay: aimOverlay,
            thermalColors: Theme.thermal,
            overlayStamp: overlayStamp,
            themeVersion: themeVersion,
            language: language,
            languageLabel: language.shortLabel,
            languageChoices: enabledLanguages.map(\.shortLabel),
            spaceLabel: spaceFlash)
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
        return TypingContext(previous: before.last, previous2: before.count == 2 ? before.first : nil, taps: taps)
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
        // The app emptied the field (a message sent): nothing is being composed any more.
        if proxy()?.hasText == false { dropComposition() }
        readTraits()
        readTopic()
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
            self.clearWordState()
            self.refresh()
        }
    }

    func typeText(_ text: String) {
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
            if ending && self.layer != .numberPad {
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
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy() else { return }
            TypingStats.shared.keystroke(secure: self.statsOff)
            self.heat("space")
            if self.composeSpace() {
                self.lastSpaceAt = nil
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
                self.commitWord(separator: " ")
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
            self.markUndoPoint()
            self.commitWord(separator: "\n")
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
            TypingStats.shared.backspace(secure: self.statsOff)
            self.heat("delete")
            if self.composeDelete() {
                self.lastSpaceAt = nil
                self.refresh()
                return
            }
            self.fragmentRun = []
            // Backspace right after an autocorrect puts back what you typed, and remembers it.
            if !word, let fix = self.lastCorrection, self.context.hasSuffix(fix.replacement + fix.separator) {
                for _ in 0..<(fix.replacement.count + fix.separator.count) { proxy.deleteBackward() }
                proxy.insertText(fix.original)
                // A single word goes on the "leave it alone" list; a joined or split fix just goes back.
                if !fix.original.contains(" ") { self.corrector.learned.approve(fix.original) }
                self.lastCorrection = nil
                self.pendingCalibration = nil
                TypingStats.shared.autocorrectUndone(secure: self.statsOff)
                self.refresh()
                return
            }
            // Backspace right after a swiped word takes the whole word, like it went in. The space before it
            // stays, so the next swipe or tap carries straight on.
            if !word, self.lastInsertWasSwipe, let swipe = self.lastSwipe, !swipe.word.isEmpty,
               self.swipedWordIsBeforeCursor(swipe.word) {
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
        // Late: the app still shows the text from before the swipe.
        if let before = swipeContextBefore, text == before { return true }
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
        lastSpaceWasAuto = false
    }

    /// Ends the word being typed with `separator`, fixing it first when autocorrect is sure.
    /// Besides single-word fixes, it mends the two messes fast typing makes: a stray space inside a word
    /// ("b uh ild" -> "build") and words run together ("shiwubgmy" -> "showing my"). Backspace right after
    /// puts back exactly what you typed.
    private func commitWord(separator: String) {
        guard let proxy = proxy() else { return }
        let word = currentWord
        let around = typingContext()
        let previous = around.previous
        var kept = word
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

        if !word.isEmpty, autocorrectOn, corrector.isEnglish, runFresh, !run.isEmpty,
           let join = joinedFix(word, run: run, around) {
            // A stray space split a word: take the pieces back out and type the whole word.
            let span = join.pieces.joined(separator: " ")
            for _ in 0..<span.count { proxy.deleteBackward() }
            proxy.insertText(join.word + separator)
            lastCorrection = (span, join.word, separator)
            kept = join.word
            TypingStats.shared.autocorrected(secure: statsOff)
        } else if !word.isEmpty, autocorrectOn, corrector.isEnglish, runFresh, let last = run.last,
                  let moved = apostropheShift(last, word, around) {
            // "He son" meant "He's on": the apostrophe was skipped and the space landed one letter early.
            let span = last + " " + word
            for _ in 0..<span.count { proxy.deleteBackward() }
            let both = moved.left + " " + moved.right
            proxy.insertText(both + separator)
            lastCorrection = (span, both, separator)
            kept = moved.right
            TypingStats.shared.autocorrected(secure: statsOff)
        } else if !word.isEmpty, autocorrectOn, let fix = corrector.autocorrection(for: word, around), fix != word,
                  !splitBeats(fix) {
            for _ in 0..<word.count { proxy.deleteBackward() }
            proxy.insertText(fix + separator)
            lastCorrection = (word, fix, separator)
            kept = fix
            TypingStats.shared.autocorrected(secure: statsOff)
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
        if !kept.isEmpty, learning {
            corrector.learned.note(kept, after: previous, before: around.previous2)
            corrector.topic.add(kept, lexicon: corrector.lexicon)
        }
        if !kept.isEmpty { TypingStats.shared.wordCommitted(kept, secure: statsOff, swiped: false) }
        // Keep the run of quickly typed words going only across plain spaces.
        if separator == " ", !word.isEmpty {
            fragmentRun = lastCorrection == nil ? Array((run + [word]).suffix(2)) : []
            fragmentRunAt = Date()
        } else {
            fragmentRun = []
        }
        lastSwipe = nil
        lastInsertWasSwipe = false
        lastSpaceWasAuto = false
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
    private func joinedFix(_ word: String, run: [String], _ around: TypingContext) -> (word: String, pieces: [String])? {
        guard context.hasSuffix(word) else { return nil }
        let deadline = CFAbsoluteTimeGetCurrent() + Self.fixBudget
        var best: (word: String, pieces: [String], score: Float)?
        for count in 1...min(2, run.count) {
            if CFAbsoluteTimeGetCurrent() > deadline { break }
            let pieces = Array(run.suffix(count)) + [word]
            let span = pieces.joined(separator: " ")
            // Only when a piece is no word at all: a rarer real word, a name or one of yours stays as typed.
            guard context.hasSuffix(span), pieces.contains(where: { !isWholeWord($0) && !corrector.isKnown($0) }) else { continue }
            let joined = pieces.joined()
            guard joined.count >= 3, joined.count <= 24 else { continue }
            // The text before the pieces is what the joined word follows.
            let before = String(context.dropLast(span.count)).split(whereSeparator: { !$0.isLetter && $0 != "'" })
            let ctx = TypingContext(previous: before.last.map { String($0) }, previous2: before.dropLast().last.map { String($0) })
            let candidate: String
            var score: Float
            if isWholeWord(joined), commonness(joined.lowercased()) >= 3 {
                candidate = joined
                score = corrector.score(joined.lowercased(), ctx)
            } else if let fix = corrector.autocorrection(for: joined, ctx), abs(fix.count - joined.count) <= 1,
                      !fix.contains(" ") {
                candidate = fix
                score = corrector.score(fix.lowercased(), ctx) - 1.5
            } else {
                continue
            }
            if score >= 3, score > (best?.score ?? -.infinity) {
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
            if item.leftOK {
                if let fix = corrector.autocorrection(for: right, TypingContext(previous: left.lowercased())),
                   !fix.contains(" "), isWholeWord(fix) {
                    consider(left, fix, left: left, penalty: 1.5)
                }
            } else if let fix = corrector.autocorrection(for: left, around), !fix.contains(" "), isWholeWord(fix) {
                consider(fix, right, left: left, penalty: 1.5)
            }
        }
        return best.map { ($0.left, $0.right) }
    }

    // MARK: Swipe

    func swiped(_ path: [CGPoint], decoder: SwipeDecoder) {
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy(), let lexicon = self.corrector.lexicon else { return }
            // The words before decide close calls, like they do for predictions.
            let around = self.typingContext(skippingCurrent: false)
            let ctx = TypingContext(previous: around.previous, previous2: around.previous2)
            let corrector = self.corrector
            let words = decoder.decode(path, lexicon: lexicon, learned: corrector.learned.knownWords,
                                       contextScore: { corrector.score($0.lowercased(), ctx) })
            guard let best = words.first else { return }
            let text = self.context
            let previous = around.previous
            let needsSpace = !(text.isEmpty || text.last?.isWhitespace == true || "([{\"'“‘/@#".contains(text.last!))
            let cased = self.swipeCase(best)
            self.swipeContextBefore = text
            proxy.insertText((needsSpace ? " " : "") + cased)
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
            if self.learning {
                self.corrector.learned.note(best, after: previous, before: around.previous2)
                self.corrector.topic.add(best, lexicon: lexicon)
            }
            self.refresh()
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
    func refresh() {
        updateAutoShift()
        guard !suggestionsQueued else { return }
        suggestionsQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self else { return }
            self.suggestionsQueued = false
            self.refreshSuggestions()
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
        let text = context
        if lastInsertWasSwipe, let swipe = lastSwipe, text.hasSuffix(swipe.word) {
            let others = swipe.options.filter { $0 != swipe.word }
            var slots = [Suggestion(text: swipe.word, kind: .swipe, isDefault: true)]
            if let first = others.first { slots.insert(Suggestion(text: first, kind: .swipe), at: 0) }
            if others.count > 1 { slots.append(Suggestion(text: others[1], kind: .swipe)) }
            // An emoji for the swiped word too, like typed words get.
            if let emoji = emojiSuggestion(for: swipe.word) {
                if slots.count == 3 { slots[2] = emoji } else { slots.append(emoji) }
            }
            setSuggestions(slots)
            return
        }
        let word = currentWord
        if word.isEmpty {
            guard learning, text.isEmpty || text.last?.isWhitespace == true else {
                setSuggestions([])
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
            // Right after one space, the word just finished keeps its emoji: tapping it adds the emoji
            // after the word ("pizza " becomes "pizza 🍕 "). A second space or a new word moves on.
            if let emoji = emojiAfterSpace(text) {
                if slots.count == 3 { slots[2] = emoji } else { slots.append(emoji) }
            }
            setSuggestions(slots)
            return
        }
        let around = typingContext()
        var slots: [Suggestion] = []
        let known = corrector.isKnown(word)
        let fix = autocorrectOn ? corrector.autocorrection(for: word, around) : nil
        if let fix, fix != word {
            slots.append(Suggestion(text: "“\(word)”", kind: .typed))
            let kind: Suggestion.Kind = corrector.replacement(for: word) != nil ? .replacement : .fix
            slots.append(Suggestion(text: fix, kind: kind, isDefault: true))
            let more = corrector.corrections(for: word, limit: 3, around) + corrector.completions(for: word, limit: 2, around)
            if let other = more.first(where: { $0 != fix && $0 != word }) { slots.append(Suggestion(text: other, kind: .word)) }
        } else if known {
            slots.append(Suggestion(text: "“\(word)”", kind: .typed))
            for completion in corrector.completions(for: word, limit: 2, around) {
                slots.append(Suggestion(text: completion, kind: .word))
            }
        } else {
            slots.append(Suggestion(text: "“\(word)”", kind: .typed))
            let more = corrector.completions(for: word, limit: 1, around) + corrector.corrections(for: word, limit: 2, around)
            for other in more where !slots.contains(where: { $0.text == other }) && slots.count < 3 {
                slots.append(Suggestion(text: other, kind: .word))
            }
        }
        var shown = Array(slots.prefix(3))
        if let emoji = emojiSuggestion(for: word) {
            if shown.count == 3 { shown[2] = emoji } else { shown.append(emoji) }
        }
        setSuggestions(shown)
    }

    /// Replies for the bar when the message is empty and you copied something in the last five minutes.
    /// Asks Apple's on-device model once per copy; nil until the replies are ready (or when there are none).
    private func quickReplySlots() -> [Suggestion]? {
        guard Prefs.replySuggestions, Prefs.clipboardTray, hasFullAccess, ReplySuggester.available,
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

    /// The emoji for the word before the cursor, when the text ends in that word and exactly one space.
    private func emojiAfterSpace(_ text: String) -> Suggestion? {
        guard text.hasSuffix(" "), !text.hasSuffix("  ") else { return nil }
        let body = text.dropLast()
        let word = String(body.reversed().prefix(while: { $0.isLetter || $0 == "'" || $0 == "’" }).reversed())
        guard !word.isEmpty, word.count == body.count || body.dropLast(word.count).last?.isLetter == false else { return nil }
        return emojiSuggestion(for: word)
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
                // "lol" becomes 😂: the word goes and the emoji takes its place.
                let word = self.currentWord
                for _ in 0..<word.count { proxy.deleteBackward() }
                proxy.insertText(suggestion.text + " ")
                self.clearWordState()
                self.lastSpaceWasAuto = true
            case .reply:
                proxy.insertText(suggestion.text)
                self.clearWordState()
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
