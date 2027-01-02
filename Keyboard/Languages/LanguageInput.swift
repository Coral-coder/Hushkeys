import UIKit

/// What's being composed in Korean, Japanese or Chinese, and the engines that turn it into text.
/// Engines load the first time a language needs them; a dictionary that fails to load is not retried, and
/// that language then types its letters (Chinese) or kana (Japanese) as they are.
final class CompositionState {
    /// Korean: the syllable being built, and the text it last put in the field.
    var hangul = HangulComposer()
    var hangulShown = ""
    /// Japanese: romaji turning into kana.
    var romaji = RomajiComposer()
    /// Chinese: pinyin letters and ' marks.
    var pinyin = ""
    /// Chinese: a tone was picked from a held vowel, so the word being typed is pinyin written out (nǐ). Its
    /// other letters go in as letters until the word ends (space, return, punctuation, delete, cursor move).
    var pinyinWritten = false
    /// What the text field shows as marked (underlined) text right now.
    var marked = ""
    var candidates: [CompositionCandidate] = []

    private var simplified: PinyinEngine?
    private var traditional: PinyinEngine?
    private var kana: KanaEngine?
    private var tried = Set<String>()

    /// Anything waiting to be turned into text.
    var isComposing: Bool { !hangul.isEmpty || !romaji.isEmpty || !pinyin.isEmpty }

    func pinyinEngine(traditional wantsTraditional: Bool) -> PinyinEngine? {
        if wantsTraditional {
            if let traditional { return traditional }
            guard tried.insert("zh_hant_pinyin").inserted,
                  let dictionary = CandidateDictionary.load("zh_hant_pinyin") else { return nil }
            let engine = PinyinEngine(dictionary: dictionary)
            traditional = engine
            return engine
        }
        if let simplified { return simplified }
        guard tried.insert("zh_hans_pinyin").inserted,
              let dictionary = CandidateDictionary.load("zh_hans_pinyin") else { return nil }
        let engine = PinyinEngine(dictionary: dictionary)
        simplified = engine
        return engine
    }

    /// Always gives an engine: without its dictionary it still offers hiragana and katakana.
    func kanaEngine() -> KanaEngine {
        if let kana { return kana }
        let dictionary = tried.insert("ja_kana").inserted ? CandidateDictionary.load("ja_kana") : nil
        let engine = KanaEngine(dictionary: dictionary)
        kana = engine
        return engine
    }

    /// Forgets the composition without touching the text field.
    func reset() {
        hangul.clear()
        hangulShown = ""
        romaji.clear()
        pinyin = ""
        pinyinWritten = false
        marked = ""
        candidates = []
    }
}

/// Languages: switching, the language key, and composing Korean, Japanese and Chinese.
extension KeyboardModel {
    /// The language key shows when more than one language is on.
    var showsLanguageKey: Bool { enabledLanguages.count > 1 }

    /// Reads the languages chosen in the app and the one last used.
    func reloadLanguages() {
        let enabled = KeyboardLanguages.enabled
        let wanted = KeyboardLanguages.language(id: Prefs.currentLanguage)
        let current = wanted.flatMap { w in enabled.first { $0.id == w.id } } ?? enabled.first ?? KeyboardLanguages.english
        if enabledLanguages != enabled { enabledLanguages = enabled }
        if current != language {
            composition.reset()
            language = current
        }
        corrector.use(current)
        if !current.autoCapitalizes, shift == .on { shift = .off }
    }

    /// Language key tap: the next language in the list.
    func nextLanguage() {
        guard enabledLanguages.count > 1 else { return }
        let index = enabledLanguages.firstIndex(of: language) ?? -1
        setLanguage(enabledLanguages[(index + 1) % enabledLanguages.count])
    }

    /// Language key hold: the language picked from the list.
    func pickLanguage(at index: Int) {
        guard enabledLanguages.indices.contains(index) else { return }
        setLanguage(enabledLanguages[index])
    }

    func setLanguage(_ new: KeyboardLanguage) {
        finishComposition()
        let switched = new != language
        if switched {
            language = new
            corrector.use(new)
            // Autocorrect follows the language's spell checker.
            readTraits()
            clearWordState()
            if !new.autoCapitalizes { shift = .off; autoShifted = false }
            if layer != .letters && layer != .numberPad { layer = .letters }
        }
        Prefs.currentLanguage = new.id
        // Dictation follows the keyboard's language: a take in progress carries on in the new one.
        if switched { dictationLanguageChanged() }
        // The space bar says which language this is for a moment.
        spaceFlash = new.nativeName
        spaceFlashTask?.cancel()
        spaceFlashTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, !Task.isCancelled else { return }
            self.spaceFlash = nil
        }
        refresh()
    }

    // MARK: Composing

    /// Puts `text` in the field as marked text, the cursor after it.
    private func showMarked(_ text: String) {
        guard let proxy = proxy() else { return }
        proxy.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0))
        composition.marked = text
    }

    /// Replaces the marked text with `text` and ends marking.
    private func commitMarked(_ text: String) {
        guard let proxy = proxy() else { return }
        if composition.marked.isEmpty && text.isEmpty { return }
        proxy.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0))
        proxy.unmarkText()
        composition.marked = ""
    }

    private func updateCandidates() {
        let c = composition
        switch language.input {
        case .kana:
            c.candidates = c.romaji.reading.isEmpty ? [] : c.kanaEngine().candidates(for: c.romaji.reading)
        case .pinyinSimplified, .pinyinTraditional:
            let engine = c.pinyinEngine(traditional: language.input == .pinyinTraditional)
            c.candidates = c.pinyin.isEmpty ? [] : (engine?.candidates(for: c.pinyin) ?? [])
        case .direct, .hangul:
            c.candidates = []
        }
    }

    /// Shows what's being composed, or ends marking when nothing is left.
    private func showComposition() {
        let c = composition
        let display: String
        switch language.input {
        case .kana: display = c.romaji.display
        case .pinyinSimplified, .pinyinTraditional: display = c.pinyin
        case .direct, .hangul: display = ""
        }
        if display.isEmpty {
            commitMarked("")
            c.reset()
        } else {
            showMarked(display)
            updateCandidates()
        }
    }

    /// A letter key. Returns true when the letter went into a composition instead of the text.
    func composeLetter(_ letter: String) -> Bool {
        guard !secure else { return false }
        switch language.input {
        case .direct:
            return false
        case .hangul:
            let key = shift == .off ? letter : language.shifted(letter)
            guard key.count == 1, let jamo = key.first, HangulComposer.isJamo(jamo) else {
                finishComposition()
                return false
            }
            typeHangul(jamo)
            return true
        case .kana:
            let key = letter.lowercased()
            let c = composition
            guard key == "ー" || (key.count == 1 && key.first?.isASCII == true && key.first?.isLetter == true) else {
                finishComposition()
                return false
            }
            // A very long reading: turn what's there into text first, so lookups stay quick.
            if c.romaji.display.count >= 30 { commitAll(best: true) }
            c.romaji.type(key)
            showComposition()
            return true
        case .pinyinSimplified, .pinyinTraditional:
            let key = letter.lowercased()
            guard key.count == 1, let first = key.first, first.isASCII, first.isLetter else {
                finishComposition()
                return false
            }
            // A word that already has a tone mark is pinyin written out: its other letters go in as letters.
            if !composition.isComposing, composition.pinyinWritten || wordHasPinyinTone { return false }
            if composition.pinyin.count >= 40 { commitAll(best: true) }
            composition.pinyin += key
            showComposition()
            return true
        }
    }

    /// Chinese: the letters right before the cursor (with ' marks) already hold a tone mark or ü from a held
    /// vowel, so the word is pinyin written out and not letters waiting to become characters.
    private var wordHasPinyinTone: Bool {
        guard let before = proxy()?.documentContextBeforeInput else { return false }
        for character in before.reversed() {
            if KeyboardLanguages.pinyinToneLetters.contains(String(character)) { return true }
            guard character == "'" || (character.isASCII && character.isLetter) else { return false }
        }
        return false
    }

    /// A key that types text (punctuation, digits, ' or ー). Returns true when it was used by the composition.
    func composeText(_ text: String) -> Bool {
        guard !secure else { return false }
        let c = composition
        switch language.input {
        case .direct:
            return false
        case .hangul:
            // The syllable is done; the text goes in after it as usual.
            c.hangul.clear()
            c.hangulShown = ""
            return false
        case .kana:
            if text == "ー" {
                c.romaji.type("ー")
                showComposition()
                return true
            }
            guard c.isComposing else { return false }
            commitAll(best: true)
            return false
        case .pinyinSimplified, .pinyinTraditional:
            // Held on a key and let go on the key's own letter: the letter, as a tap types it.
            if text.count == 1, let first = text.first, first.isASCII, first.isLetter { return composeLetter(text) }
            // A tone picked from a held vowel (nǐ): this word is pinyin written out. The letters composed so
            // far stay as letters, the toned letter goes in after them, and no characters are offered for it.
            if KeyboardLanguages.pinyinToneLetters.contains(text) {
                guard c.isComposing else {
                    c.pinyinWritten = true
                    return false
                }
                commitMarked(c.pinyin + text)
                c.reset()
                c.pinyinWritten = true
                clearWordState()
                return true
            }
            guard c.isComposing else {
                // Anything but the ' between syllables ends a word written out in pinyin.
                if text != "'" { c.pinyinWritten = false }
                return false
            }
            if text == "'" {
                if c.pinyin.last != "'" {
                    c.pinyin += "'"
                    showComposition()
                }
                return true
            }
            commitAll(best: true)
            return false
        }
    }

    /// Space. Chinese and Japanese: takes the first candidate while composing, and types a plain space
    /// otherwise (no English autocorrect or double-space full stop).
    func composeSpace() -> Bool {
        guard !secure else { return false }
        let c = composition
        switch language.input {
        case .direct:
            return false
        case .hangul:
            c.hangul.clear()
            c.hangulShown = ""
            return false
        case .kana, .pinyinSimplified, .pinyinTraditional:
            if c.isComposing {
                commitAll(best: true)
            } else {
                c.pinyinWritten = false
                proxy()?.insertText(" ")
                clearWordState()
                if layer == .symbols || layer == .moreSymbols { layer = .letters }
            }
            return true
        }
    }

    /// Return. Chinese and Japanese: keeps the letters or kana as typed while composing.
    func composeReturn() -> Bool {
        guard !secure else { return false }
        let c = composition
        switch language.input {
        case .direct:
            return false
        case .hangul:
            c.hangul.clear()
            c.hangulShown = ""
            return false
        case .kana, .pinyinSimplified, .pinyinTraditional:
            guard c.isComposing else {
                c.pinyinWritten = false
                return false
            }
            commitAll(best: false)
            return true
        }
    }

    /// Delete. Takes back the last jamo, kana or letter of a composition.
    func composeDelete() -> Bool {
        guard !secure else { return false }
        let c = composition
        switch language.input {
        case .direct:
            return false
        case .hangul:
            guard !c.hangul.isEmpty, let proxy = proxy() else { return false }
            let before = proxy.documentContextBeforeInput ?? ""
            guard !c.hangulShown.isEmpty, before.hasSuffix(c.hangulShown) else {
                // The text moved on: delete as usual.
                c.hangul.clear()
                c.hangulShown = ""
                return false
            }
            for _ in 0..<c.hangulShown.count { proxy.deleteBackward() }
            c.hangul.deleteBackward()
            let now = c.hangul.text
            if !now.isEmpty { proxy.insertText(now) }
            c.hangulShown = now
            return true
        case .kana:
            guard c.isComposing else { return false }
            c.romaji.deleteBackward()
            showComposition()
            return true
        case .pinyinSimplified, .pinyinTraditional:
            guard c.isComposing else {
                // After a delete, the text before the cursor says whether the word still has a tone mark.
                c.pinyinWritten = false
                return false
            }
            if !c.pinyin.isEmpty { c.pinyin.removeLast() }
            showComposition()
            return true
        }
    }

    private func typeHangul(_ jamo: Character) {
        guard let proxy = proxy() else { return }
        let c = composition
        if !c.hangulShown.isEmpty {
            let before = proxy.documentContextBeforeInput ?? ""
            if before.hasSuffix(c.hangulShown) {
                for _ in 0..<c.hangulShown.count { proxy.deleteBackward() }
            } else {
                // The cursor moved or the text changed: start a new syllable where it is now.
                c.hangul.clear()
                c.hangulShown = ""
            }
        }
        let done = c.hangul.type(jamo)
        let now = c.hangul.text
        let text = done + now
        if !text.isEmpty { proxy.insertText(text) }
        c.hangulShown = now
        clearWordState()
    }

    /// Turns the whole composition into text: the best candidates one after another, or (`best` false, or
    /// when no candidate is left) the kana or letters as typed.
    private func commitAll(best: Bool) {
        let c = composition
        if best {
            var steps = 0
            while c.isComposing, let first = c.candidates.first, steps < 30 {
                commitCandidate(first.text, consumed: first.consumed)
                steps += 1
            }
        }
        if c.isComposing {
            switch language.input {
            case .kana: commitMarked(c.romaji.finished)
            case .pinyinSimplified, .pinyinTraditional: commitMarked(c.pinyin.replacingOccurrences(of: "'", with: ""))
            case .direct, .hangul: break
            }
        }
        c.reset()
        clearWordState()
    }

    /// Types `text` for the first `consumed` of the input and keeps composing the rest.
    private func commitCandidate(_ text: String, consumed: Int) {
        let c = composition
        commitMarked(text)
        switch language.input {
        case .kana:
            c.romaji.consume(max(0, consumed))
        case .pinyinSimplified, .pinyinTraditional:
            var rest = String(c.pinyin.dropFirst(max(0, consumed)))
            while rest.first == "'" { rest.removeFirst() }
            c.pinyin = rest
        case .direct, .hangul:
            break
        }
        if c.isComposing {
            showComposition()
        } else {
            c.reset()
        }
    }

    /// A candidate tapped in the suggestions bar.
    func pickCandidate(_ suggestion: Suggestion) {
        guard language.input.usesCandidates, composition.isComposing else { return }
        commitCandidate(suggestion.text, consumed: suggestion.consumed)
        clearWordState()
        refresh()
    }

    /// Ends composing and leaves what's shown in the text (the cursor is moving, or the keyboard is going).
    func finishComposition() {
        let c = composition
        switch language.input {
        case .kana, .pinyinSimplified, .pinyinTraditional:
            if c.isComposing || !c.marked.isEmpty {
                proxy()?.unmarkText()
            }
        case .direct, .hangul:
            break
        }
        c.reset()
    }

    /// Forgets the composition without touching the text (the app cleared the field).
    func dropComposition() {
        composition.reset()
    }

    /// Chinese and Japanese: candidates for what's being composed (empty when nothing is). Nil for other
    /// languages, which use the usual suggestions.
    func candidateSuggestions() -> [Suggestion]? {
        guard language.input.usesCandidates, !secure else { return nil }
        let c = composition
        guard c.isComposing else { return [] }
        return c.candidates.enumerated().map { index, candidate in
            Suggestion(text: candidate.text, kind: .candidate, isDefault: index == 0, consumed: candidate.consumed)
        }
    }
}
