import CoreMotion
import UIKit

/// Build 25 additions to the keyboard: full or slim per app, undo, emoji for words, tone check, and
/// putting text from the pull-up panel into the field.
extension KeyboardModel {
    // MARK: Full or slim, per app

    /// What the size choice is remembered under: the app, when iOS still says which one (before iOS 26.4),
    /// otherwise the kind of text field (its keyboard type, return key and content type).
    var sizeKey: String {
        if let hostApp { return "app:" + hostApp }
        guard let proxy = proxy() else { return "field:default" }
        var content = "-"
        if let type = proxy.textContentType ?? nil { content = type.rawValue }
        return "field:\(proxy.keyboardType?.rawValue ?? 0)-\(proxy.returnKeyType?.rawValue ?? 0)-\(content)"
    }

    /// Plain words for where the size choice applies, shown in the panel.
    var sizePlace: String {
        if let hostApp {
            let name = hostApp.split(separator: ".").last.map(String.init) ?? hostApp
            return "in \(name.capitalized)"
        }
        return "in fields like this one"
    }

    func savedSize() -> KeyboardSize {
        KeyboardSize(rawValue: Prefs.keyboardSizes[sizeKey] ?? "") ?? .full
    }

    func setSize(_ new: KeyboardSize) {
        var all = Prefs.keyboardSizes
        if new == .full { all.removeValue(forKey: sizeKey) } else { all[sizeKey] = new.rawValue }
        Prefs.keyboardSizes = all
        size = new
    }

    /// Sideways, or on the Duo's big screen: the keys part in the middle, half under each thumb.
    var splitOn: Bool { (isLandscape || wideScreen) && splitLandscape && !isNumeric && oneHanded == .off }

    /// The big screen's middle tools sit in the gap between the halves.
    var showsMiddleTools: Bool { wideScreen && splitOn && layer == .letters && !t9On }

    func setWriting(_ on: Bool) {
        Prefs.strokeWriting = on
        writingOn = on
    }

    /// Standard, bigger, biggest, then back to standard.
    func cycleKeySize() {
        let next = (keySize + 1) % 3
        Prefs.keySize = next
        keySize = next
    }

    var keySizeName: String { ["Keys -", "Keys", "Keys +"][keySize] }

    func setSplit(_ on: Bool) {
        Prefs.splitWanted = on
        splitLandscape = on
    }

    func setOneHanded(_ new: OneHanded) {
        Prefs.oneHanded = new
        oneHanded = new
    }

    // MARK: Undo (shake, or the Undo button in the panel)

    /// Called as a new word starts and before anything bigger goes in (a suggestion, dictation, the panel).
    func markUndoPoint() {
        guard learning else { undoPoints = []; return }
        let now = proxy()?.documentContextBeforeInput ?? ""
        if undoPoints.last == now { return }
        undoPoints.append(now)
        if undoPoints.count > 30 { undoPoints.removeFirst(undoPoints.count - 30) }
    }

    var canUndo: Bool { !undoPoints.isEmpty }

    /// Puts the text before the cursor back the way it was at the last undo point: deletes what changed
    /// since then and types back what was there.
    func undoLast(byShake: Bool = false) {
        guard let proxy = proxy() else { return }
        let now = proxy.documentContextBeforeInput ?? ""
        // An empty field that the app emptied (a message sent, a field cleared) has nothing to undo:
        // typing the old text back would bring back a message that's already gone.
        let ownEmpty = ((proxy as? TypingProxy)?.lastEditLeftEmpty ?? false)
        if !proxy.hasText, !ownEmpty {
            undoPoints = []
            if touchLogOn, learning { touchDiag.log("      undo ignored (\(byShake ? "shake" : "button")): the app emptied the field") }
            return
        }
        while let last = undoPoints.last, last == now { undoPoints.removeLast() }
        guard let target = undoPoints.popLast() else { return }
        let shared = zip(now, target).prefix(while: { $0 == $1 }).count
        let remove = now.count - shared
        // Only undo what Hushkeys can see; a big jump means the cursor moved, so leave the text alone.
        guard remove <= 400 else { undoPoints = []; return }
        for _ in 0..<remove { proxy.deleteBackward() }
        let back = String(target.dropFirst(shared))
        if !back.isEmpty { proxy.insertText(back) }
        if touchLogOn, learning { touchDiag.log("      undo (\(byShake ? "shake" : "button")): removed \(remove) letters, typed back \(back.count)") }
        lastCorrection = nil
        lastSwipe = nil
        lastInsertWasSwipe = false
        clearWordState()
        feedback.keyDown(.delete)
        refresh()
    }

    // MARK: Emoji for words

    /// Up to `limit` emoji suggestions for the current/finished word, considering trailing 2-3 word phrases,
    /// autocorrect/completion fallbacks, the user's saved skin tones, and recents personalization.
    func emojiSuggestions(for word: String, previousWords: [String] = [], fallbackWord: String? = nil,
                          limit: Int = 2) -> [Suggestion] {
        guard emojiOn, limit > 0 else { return [] }
        let cleanWord = EmojiWords.normalize(word)
        let cleanFallback = fallbackWord.map(EmojiWords.normalize)
        guard cleanWord.count >= 2 || (cleanFallback?.count ?? 0) >= 2 else { return [] }

        var raw: [String] = []
        var seen = Set<String>()
        func add(_ list: [String]) {
            for e in list where seen.insert(e).inserted { raw.append(e) }
        }

        // 1. Multi-word phrase matches ("good morning", "happy birthday", "on my way", "ice cream", "polar bear").
        if !previousWords.isEmpty {
            if !cleanWord.isEmpty {
                let seq = previousWords + [cleanWord]
                add(EmojiWords.emoji(forPhrase: seq))
                add(EmojiNameIndex.shared.emojis(forPhrase: seq, limit: 2))
            }
            if let fb = cleanFallback, !fb.isEmpty, fb != cleanWord {
                let seq = previousWords + [fb]
                add(EmojiWords.emoji(forPhrase: seq))
                add(EmojiNameIndex.shared.emojis(forPhrase: seq, limit: 2))
            }
        }

        // 2. Single-word matches (curated slang/synonyms first, then Unicode name index with full stemming).
        if cleanWord.count >= 2 {
            add(EmojiWords.emoji(for: cleanWord))
            if cleanWord.count >= 3 { add(EmojiNameIndex.shared.emojis(for: cleanWord, limit: 3)) }
        }

        // 3. Fallback word (autocorrect fix like "piza" -> "pizza" or completion like "birthd" -> "birthday").
        if raw.count < limit, let fb = cleanFallback, fb.count >= 2, fb != cleanWord {
            add(EmojiWords.emoji(for: fb))
            if fb.count >= 3 { add(EmojiNameIndex.shared.emojis(for: fb, limit: 2)) }
        }

        guard !raw.isEmpty else { return [] }

        // Apply the user's chosen skin tones and deduplicate again in case two base entries map to the same tone.
        let tones = Prefs.emojiTones
        var toned: [String] = []
        var seenToned = Set<String>()
        for glyph in raw {
            let applied = tones[glyph] ?? glyph
            if seenToned.insert(applied).inserted { toned.append(applied) }
        }

        // Personalize: if the user recently used one of the matching emoji, float their favorite to slot #1.
        let recents = Prefs.emojiRecents
        if !recents.isEmpty, toned.count > 1 {
            var rankByEmoji: [String: Int] = [:]
            for (i, r) in recents.enumerated() where rankByEmoji[r] == nil { rankByEmoji[r] = i }
            if toned.contains(where: { rankByEmoji[$0] != nil }) {
                toned = toned.enumerated().sorted { a, b in
                    let ra = rankByEmoji[a.element] ?? Int.max
                    let rb = rankByEmoji[b.element] ?? Int.max
                    if ra != rb { return ra < rb }
                    return a.offset < b.offset
                }.map(\.element)
            }
        }

        return toned.prefix(limit).map { Suggestion(text: $0, kind: .emoji) }
    }

    func emojiSuggestion(for word: String) -> Suggestion? {
        emojiSuggestions(for: word, limit: 1).first
    }

    // MARK: Tone check

    /// After you pause on a finished sentence, Apple's on-device model looks at the message. Nothing leaves
    /// the phone, and nothing runs while you're typing.
    func scheduleToneCheck() {
        toneTask?.cancel()
        guard toneOn, learning, !secure, ToneChecker.available, ModelMemory.roomy else {
            if toneFlag != nil { toneFlag = nil }
            return
        }
        let text = (proxy()?.documentContextBeforeInput ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.split(separator: " ").count >= 3, let last = text.last, ".!?".contains(last) || text.count > 40 else {
            if toneFlag != nil { toneFlag = nil }
            return
        }
        toneTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, !Task.isCancelled else { return }
            let result = await self.tone.check(text)
            guard !Task.isCancelled else { return }
            let still = (self.proxy()?.documentContextBeforeInput ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            self.toneFlag = still == text ? result : nil
        }
    }

    /// Swaps the checked message for the softer one (only the text Hushkeys can see before the cursor).
    func useSofter() {
        guard let flag = toneFlag, let proxy = proxy() else { return }
        let before = proxy.documentContextBeforeInput ?? ""
        let trimmed = before.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, before.count <= 800 else { toneFlag = nil; return }
        markUndoPoint()
        for _ in 0..<before.count { proxy.deleteBackward() }
        proxy.insertText(flag.softer)
        toneFlag = nil
        clearWordState()
        refresh()
    }

    // MARK: From the panel

    /// Types a reply, clipboard item or translation where the cursor is.
    func insertFromPanel(_ text: String, replacingAll: Bool = false) {
        guard let proxy = proxy(), !text.isEmpty else { return }
        markUndoPoint()
        if replacingAll {
            let before = proxy.documentContextBeforeInput ?? ""
            let after = proxy.documentContextAfterInput ?? ""
            if !after.isEmpty { proxy.adjustTextPosition(byCharacterOffset: after.count) }
            for _ in 0..<(before.count + after.count) { proxy.deleteBackward() }
        } else if let last = beforeCursor(), !last.isEmpty, last.last?.isWhitespace == false, text.first?.isLetter == true {
            proxy.insertText(" ")
        }
        proxy.insertText(text)
        clearWordState()
        panelOpen = false
        refresh()
    }

    /// The whole message Hushkeys can see, for translate and replies.
    var fieldText: String {
        guard let proxy = proxy() else { return "" }
        return (proxy.documentContextBeforeInput ?? "") + (proxy.documentContextAfterInput ?? "")
    }

    private func beforeCursor() -> String? { proxy()?.documentContextBeforeInput }
}

/// Shake to undo. A keyboard can't receive the system's shake gesture (it's never the first responder),
/// so this reads the accelerometer, only while the keyboard is on screen and the switch is on.
final class ShakeDetector {
    private let motion = CMMotionManager()
    private var lastShake = Date.distantPast
    private var strong: [Date] = []

    func start(_ onShake: @escaping @MainActor () -> Void) {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        motion.accelerometerUpdateInterval = 1.0 / 30
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self, let a = data?.acceleration else { return }
            let force = sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
            let now = Date()
            // Two hard jolts within half a second; ignores bumps, walking and setting the phone down.
            guard force > 2.3 else { return }
            self.strong = self.strong.filter { now.timeIntervalSince($0) < 0.5 } + [now]
            guard self.strong.count >= 2, now.timeIntervalSince(self.lastShake) > 1.2 else { return }
            self.lastShake = now
            self.strong = []
            MainActor.assumeIsolated { onShake() }
        }
    }

    func stop() {
        if motion.isAccelerometerActive { motion.stopAccelerometerUpdates() }
        strong = []
    }
}
