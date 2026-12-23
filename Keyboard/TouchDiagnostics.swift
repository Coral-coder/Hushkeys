import SwiftUI
import UIKit

/// Touch diagnostics: a switch in the app (Touch log and learning) that puts a live line about every press in the
/// strip above the keys, in place of the suggestions. Off, nothing here runs and the keyboard looks as always.
/// Kept apart from the keyboard's model so a press only redraws this strip.
@MainActor
final class TouchDiagnostics: ObservableObject {
    static let ready = "Touch diagnostics on. Every press shows here and goes in the touch log. Tap to reset the counts."
    @Published var line = TouchDiagnostics.ready
    @Published var problem = false
    @Published var counts = ""
    fileprivate var appCheck: Task<Void, Never>?
    /// Log lines not yet written to the file; written together a moment later, off the main thread.
    fileprivate var pending: [String] = []
    fileprivate var flushTask: Task<Void, Never>?

    /// Adds a line to the touch log (in the app: Touch log and learning).
    func log(_ line: String) {
        pending.append(TouchLog.stamp() + "  " + line)
        guard flushTask == nil else { return }
        flushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.flush()
        }
    }

    /// Writes what's waiting now, for instance when the keyboard closes.
    func flush() {
        flushTask?.cancel()
        flushTask = nil
        guard !pending.isEmpty else { return }
        let lines = pending
        pending = []
        TouchLog.queue.async { TouchLog.append(lines) }
    }

    func reset() {
        appCheck?.cancel()
        line = Self.ready
        problem = false
        counts = ""
    }
}

extension KeyboardModel {
    func diagnostic(_ line: String, problem: Bool, tally: KeyGridView.TapTally, checkApp: Bool) {
        guard touchLogOn else { return }
        let d = touchDiag
        // Nothing about a password field is shown or written down.
        if secure {
            if d.line != "Password field: diagnostics hidden" { d.log("      password field: nothing logged") }
            if d.line != "Password field: diagnostics hidden" { d.line = "Password field: diagnostics hidden" }
            // Only set when they change: each set of a published value redraws the strip, on every key press.
            if d.problem { d.problem = false }
            if !d.counts.isEmpty { d.counts = "" }
            return
        }
        d.appCheck?.cancel()
        d.line = line
        d.problem = problem
        d.counts = "down \(tally.down)  typed \(tally.typed)  lost \(tally.iosCancelledLost)  late \(tally.slow)  worst \(tally.maxLagMs)ms"
        d.log((problem ? "MISS? " : "      ") + line)
        guard checkApp else { return }
        // A moment after the last press, check the app shows what the keyboard sent it.
        d.appCheck = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self, self.touchLogOn, !self.secure else { return }
            let sent = self.proxy()?.documentContextBeforeInput ?? ""
            let shown = self.rawContext() ?? ""
            if sent == shown {
                d.line += "  · app has it"
                d.log("      app has it")
            } else {
                d.line = "App hasn't shown the last keys: app ends …\(shown.suffix(6)) but keyboard sent …\(sent.suffix(6))"
                d.problem = true
                // The log gets the lengths, not the text itself.
                d.log("MISS? app hasn't shown the last keys after 0.6 s (app has \(shown.count) characters before the cursor, keyboard sent \(sent.count))")
            }
        }
    }

    /// A line in the touch log about what happened to a word (never in a password field).
    func diagNote(_ text: String) {
        guard touchLogOn, !secure else { return }
        touchDiag.log("      " + text)
    }

    /// After a backspace, 0.6 s on: whether the text before the cursor got shorter. When it got longer instead,
    /// or stayed the same, the log says which way the backspace went, how many characters came in, what kind
    /// (capitals, small letters, other) and how many characters Hushkeys itself typed meanwhile, so text from
    /// somewhere else shows up as such. Counts and kinds only, never the text. A normal backspace adds no line.
    func diagDelete(_ path: String, before: String, typedBefore: Int) {
        guard touchLogOn, !secure else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, self.touchLogOn, !self.secure else { return }
            let now = self.rawContext() ?? ""
            guard !now.isEmpty, now.count >= before.count else { return }
            let ours = TypingProxy.insertedCharacters - typedBefore
            // A key typed after the backspace (the letter that replaced the one deleted) has its own line, and
            // made the counts come out even: only text that came from somewhere else is worth a line here.
            guard ours == 0 else { return }
            let shared = zip(before, now).prefix(while: { $0 == $1 }).count
            var capitals = 0, small = 0, other = 0
            for c in now.dropFirst(shared) {
                if c.isUppercase { capitals += 1 } else if c.isLetter { small += 1 } else { other += 1 }
            }
            let counts = "\(before.count) to \(now.count) characters before the cursor"
            let kinds = "\(capitals) capitals, \(small) small letters and \(other) other new since the press"
            self.touchDiag.log("MISS? backspace (\(path)) didn't shorten the text: \(counts), \(kinds); "
                               + "Hushkeys typed \(ours) characters meanwhile")
            self.touchDiag.flush()
        }
    }

    /// A line in the touch log that isn't about what was typed, so it goes in from password fields too.
    func diagNoteAlways(_ text: String) {
        guard touchLogOn else { return }
        touchDiag.log(text)
        touchDiag.flush()
    }

    func resetDiagnostics() {
        touchDiag.log("--- counts reset")
        KeyGridView.tally = KeyGridView.TapTally()
        touchDiag.reset()
    }
}

/// The two lines above the keys in diagnostics mode: what the last press became (red when it typed nothing,
/// arrived late or went somewhere you might not have meant), then the counts since the keyboard opened.
struct DiagnosticsStrip: View {
    @ObservedObject var diag: TouchDiagnostics
    var reset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(diag.line)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(diag.problem ? Color(uiColor: .systemRed) : Color.hkLabel)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
            if !diag.counts.isEmpty {
                Text(diag.counts)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Color.hkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .onTapGesture { reset() }
    }
}
