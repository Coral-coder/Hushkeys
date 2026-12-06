import UIKit

/// Typing: keys, shift, autocorrect, suggestions, swipe words and the space-bar cursor.
extension KeyboardModel: KeyGridHost {
    var gridConfig: KeyGridView.Config {
        KeyGridView.Config(
            rows: Layouts.rows(layer: layer, keyboardType: keyboardType, showsGlobe: showsGlobe),
            shift: shift,
            returnLabel: returnLabel,
            returnIsAction: returnIsAction,
            swipeEnabled: swipeEnabled && layer == .letters,
            numberRowHeight: numberRowHeight,
            rowHeight: rowHeight,
            themeVersion: themeVersion)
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
    private var learning: Bool {
        !secure && !isNumeric && ![.emailAddress, .URL, .webSearch].contains(keyboardType)
    }

    func readTraits() {
        guard let proxy = proxy() else { return }
        keyboardType = proxy.keyboardType ?? .default
        secure = proxy.isSecureTextEntry ?? false
        let wantsCorrection = (proxy.autocorrectionType ?? .default) != .no
        autocorrectOn = Prefs.autocorrect && wantsCorrection && learning
        (returnLabel, returnIsAction) = Self.returnKey(proxy.returnKeyType ?? .default)
        if isNumeric {
            layer = .numberPad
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
        readTraits()
        readTopic()
        refresh()
    }

    // MARK: Shift

    func updateAutoShift() {
        guard shift != .locked, layer == .letters else { return }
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
        autoShifted = false
        if double {
            shift = .locked
        } else {
            shift = shift == .off ? .on : .off
        }
    }

    func switchLayer(_ new: KeyLayer) {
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
            if before.isEmpty {
                self.wordTaps = [near]
            } else if var taps = self.wordTaps, taps.count == before.count {
                taps.append(near)
                self.wordTaps = taps
            } else {
                self.wordTaps = nil
            }
            proxy.insertText(self.shift == .off ? letter : letter.uppercased())
            if self.shift == .on { self.shift = .off; self.autoShifted = false }
            self.clearWordState()
            self.refresh()
        }
    }

    func typeText(_ text: String) {
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy() else { return }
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
        }
    }

    func typeReturn() {
        afterListening { [weak self] in
            guard let self else { return }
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
            // Backspace right after an autocorrect puts back what you typed, and remembers it.
            if !word, let fix = self.lastCorrection, self.context.hasSuffix(fix.replacement + fix.separator) {
                for _ in 0..<(fix.replacement.count + fix.separator.count) { proxy.deleteBackward() }
                proxy.insertText(fix.original)
                self.corrector.learned.approve(fix.original)
                self.lastCorrection = nil
                self.refresh()
                return
            }
            if word {
                for _ in 0..<self.wordDeleteCount() { proxy.deleteBackward() }
                self.wordTaps = nil
            } else {
                proxy.deleteBackward()
                if var taps = self.wordTaps, taps.count == self.currentWord.count + 1 {
                    taps.removeLast()
                    self.wordTaps = taps
                }
            }
            self.clearWordState()
            self.lastSpaceAt = nil
            self.refresh()
        }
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
        proxy()?.adjustTextPosition(byCharacterOffset: offset)
        clearWordState()
        wordTaps = nil
    }

    private func clearWordState() {
        lastCorrection = nil
        lastSwipe = nil
        lastInsertWasSwipe = false
        lastSpaceWasAuto = false
    }

    /// Ends the word being typed with `separator`, fixing it first when autocorrect is sure.
    private func commitWord(separator: String) {
        guard let proxy = proxy() else { return }
        let word = currentWord
        let around = typingContext()
        let previous = around.previous
        var kept = word
        lastCorrection = nil
        wordTaps = nil
        if !word.isEmpty, autocorrectOn, let fix = corrector.autocorrection(for: word, around), fix != word {
            for _ in 0..<word.count { proxy.deleteBackward() }
            proxy.insertText(fix + separator)
            lastCorrection = (word, fix, separator)
            kept = fix
        } else {
            proxy.insertText(separator)
        }
        if !kept.isEmpty, learning {
            corrector.learned.note(kept, after: previous, before: around.previous2)
            corrector.topic.add(kept, lexicon: corrector.lexicon)
        }
        lastSwipe = nil
        lastInsertWasSwipe = false
        lastSpaceWasAuto = false
    }

    // MARK: Swipe

    func swiped(_ path: [CGPoint], decoder: SwipeDecoder) {
        afterListening { [weak self] in
            guard let self, let proxy = self.proxy(), let lexicon = self.corrector.lexicon else { return }
            let words = decoder.decode(path, lexicon: lexicon, learned: self.corrector.learned.knownWords)
            guard let best = words.first else { return }
            let text = self.context
            let around = self.typingContext(skippingCurrent: false)
            let previous = around.previous
            let needsSpace = !(text.isEmpty || text.last?.isWhitespace == true || "([{\"'“‘/@#".contains(text.last!))
            let cased = self.swipeCase(best)
            proxy.insertText((needsSpace ? " " : "") + cased)
            if self.shift == .on { self.shift = .off; self.autoShifted = false }
            self.lastCorrection = nil
            self.lastSpaceAt = nil
            self.lastSpaceWasAuto = false
            self.lastSwipe = (cased, words.map(self.swipeCase))
            self.lastInsertWasSwipe = true
            self.wordTaps = nil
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

    func refresh() {
        updateAutoShift()
        guard !secure, !isNumeric, mic != .listening, corrector.lexicon != nil else {
            if !suggestions.isEmpty { suggestions = [] }
            return
        }
        let text = context
        if lastInsertWasSwipe, let swipe = lastSwipe, text.hasSuffix(swipe.word) {
            let others = swipe.options.filter { $0 != swipe.word }
            var slots = [Suggestion(text: swipe.word, kind: .swipe, isDefault: true)]
            if let first = others.first { slots.insert(Suggestion(text: first, kind: .swipe), at: 0) }
            if others.count > 1 { slots.append(Suggestion(text: others[1], kind: .swipe)) }
            suggestions = slots
            return
        }
        let word = currentWord
        if word.isEmpty {
            guard learning, text.isEmpty || text.last?.isWhitespace == true else {
                suggestions = []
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
            suggestions = ordered.map {
                Suggestion(text: shift == .on ? $0.prefix(1).uppercased() + $0.dropFirst() : $0, kind: .prediction,
                           isDefault: $0 == words.first && words.count == 3)
            }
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
        suggestions = Array(slots.prefix(3))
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
            switch suggestion.kind {
            case .swipe:
                guard let swipe = self.lastSwipe, self.context.hasSuffix(swipe.word) else { return }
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
            self.wordTaps = nil
            self.lastSpaceAt = nil
            self.refresh()
        }
    }
}
