import UIKit

/// Stands between the keyboard and iOS's text proxy, so fast typing never works from old text.
///
/// Many apps tell a keyboard about a change a moment after it happens. Typed quickly, the next key can arrive
/// before the app has caught up, and the text before the cursor still reads as it was a key or two earlier.
/// Autocorrect then fixes a word that's missing its last letters, deletes the wrong number of characters and
/// a letter goes missing. This keeps the text as it will be once the app catches up, and reports that until
/// the app does. If the app shows anything else (the cursor was moved, the app changed the text), the app's
/// own text wins straight away, exactly as before.
@MainActor
final class TypingProxy: NSObject, UITextDocumentProxy {
    private let source: () -> UITextDocumentProxy

    /// The text before the cursor as the app last showed it, then as it will read after each of our edits
    /// that the app hasn't shown yet. Empty when the app is up to date.
    private var states: [String] = []
    private var lastEdit: CFTimeInterval = 0
    /// Our own last edit left the field empty (backspacing everything, or live dictation rewriting its words),
    /// so an empty field right after it isn't the app clearing it.
    private(set) var lastEditLeftEmpty = false
    /// Something was typed into the field since `takeWrote()` last asked.
    private var wrote = false
    /// Characters this keyboard has put into fields since it started. The touch log compares it before and after
    /// a backspace, to tell text Hushkeys typed from text that came from somewhere else.
    private(set) static var insertedCharacters = 0
    /// An app that never catches up within this long is trusted again, so nothing old lingers.
    private static let patience: CFTimeInterval = 2.5

    init(source: @escaping () -> UITextDocumentProxy) {
        self.source = source
    }

    private var base: UITextDocumentProxy { source() }

    /// Forget what's pending and go by the app's own text.
    func forget() { states = [] }

    /// Seconds since this keyboard last typed or deleted anything.
    var sinceLastEdit: CFTimeInterval { CACurrentMediaTime() - lastEdit }

    /// Whether anything was typed into the field since the last ask, and starts counting again.
    func takeWrote() -> Bool {
        defer { wrote = false }
        return wrote
    }

    // MARK: Text before the cursor

    var documentContextBeforeInput: String? {
        let live = base.documentContextBeforeInput
        guard states.count > 1 else { states = []; return live }
        let shown = live ?? ""
        // The newest of our states the app has caught up to. An exact match comes first: in text that repeats
        // ("hahahahahahaha"), a newer state's tail can equal what the app still shows, which would take the
        // app's old text for caught up.
        if let i = states.lastIndex(of: shown) ?? states.lastIndex(where: { Self.same($0, shown) }) {
            if i == states.count - 1 { states = []; return live }
            if i > 0 { states.removeFirst(i) }
            if CACurrentMediaTime() - lastEdit > Self.patience { states = []; return live }
            return states.last
        }
        // Something else changed the text: the app knows best.
        states = []
        return live
    }

    /// The same text, allowing for the app showing a shorter stretch of it.
    private static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        // Compared as bytes: counting characters walks the whole text, and this runs for every pending
        // state on every read, several times per keystroke.
        let n = min(a.utf8.count, b.utf8.count)
        guard n >= 12 else { return false }
        return a.utf8.suffix(n).elementsEqual(b.utf8.suffix(n))
    }

    private func record(_ next: String) {
        if states.isEmpty { states = [base.documentContextBeforeInput ?? ""] }
        states.append(next)
        if states.count > 60 { states.removeFirst(states.count - 60) }
        lastEdit = CACurrentMediaTime()
        lastEditLeftEmpty = next.isEmpty && (base.documentContextAfterInput ?? "").isEmpty
    }

    // MARK: Editing

    func insertText(_ text: String) {
        let before = documentContextBeforeInput ?? ""
        base.insertText(text)
        Self.insertedCharacters += text.count
        record(before + text)
        if !text.isEmpty { wrote = true }
    }

    func deleteBackward() {
        let before = documentContextBeforeInput ?? ""
        // With text selected, delete takes the selection and the text before it stays as it was. Only while
        // the app is up to date: until it shows our last edit, its selection is from before that edit.
        let selected = states.isEmpty && !(base.selectedText ?? "").isEmpty
        base.deleteBackward()
        record(selected ? before : String(before.dropLast()))
    }

    var hasText: Bool { base.hasText }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        forget()
        base.adjustTextPosition(byCharacterOffset: offset)
    }

    func setMarkedText(_ markedText: String, selectedRange: NSRange) {
        forget()
        Self.insertedCharacters += markedText.count
        base.setMarkedText(markedText, selectedRange: selectedRange)
    }

    func unmarkText() {
        forget()
        base.unmarkText()
    }

    // MARK: Passed straight through

    var documentContextAfterInput: String? { base.documentContextAfterInput }
    var selectedText: String? { base.selectedText }
    var documentInputMode: UITextInputMode? { base.documentInputMode }
    var documentIdentifier: UUID { base.documentIdentifier }

    var keyboardType: UIKeyboardType {
        get { base.keyboardType ?? .default }
        set {}
    }
    var returnKeyType: UIReturnKeyType {
        get { base.returnKeyType ?? .default }
        set {}
    }
    var autocorrectionType: UITextAutocorrectionType {
        get { base.autocorrectionType ?? .default }
        set {}
    }
    var autocapitalizationType: UITextAutocapitalizationType {
        get { base.autocapitalizationType ?? .sentences }
        set {}
    }
    var keyboardAppearance: UIKeyboardAppearance {
        get { base.keyboardAppearance ?? .default }
        set {}
    }
    var spellCheckingType: UITextSpellCheckingType {
        get { base.spellCheckingType ?? .default }
        set {}
    }
    var isSecureTextEntry: Bool {
        get { base.isSecureTextEntry ?? false }
        set {}
    }
    var textContentType: UITextContentType! {
        get { base.textContentType ?? nil }
        set {}
    }
}
