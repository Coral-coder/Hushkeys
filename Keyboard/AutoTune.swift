import Foundation

/// The master switch (Dec 27, her words: "The weights and the toggles should be changed based on the typing...
/// Over time... The toggles should be automatic if we allow it to with a master toggle", "Have it make
/// incremental changes... the backspacing and corrections add to the model weight on what isn't the right
/// thing"). Only while "Tune itself as I type" is on. It counts what you do (letters typed, fixes of a key that
/// was predicted, fixes of a key that wasn't, autocorrect fixes made and backed out of) and, every 300 letters,
/// takes at most one small step on one setting, the way those numbers point, then starts counting again. Every
/// step changes the setting itself, so the Typing screen always shows what's in use, and the last step is shown
/// there and written to the touch log. Nothing leaves the phone.
@MainActor
final class AutoTune {
    /// Letters between looks.
    static let window = 300

    private var counts: [String: Int] = [:]
    private var loaded = false

    private func load() {
        guard !loaded else { return }
        counts = Prefs.autoTuneCounts
        loaded = true
    }

    /// Something to count: "letters", "predictedFixes", "misses", "fixes", "undone".
    func count(_ what: String) {
        load()
        counts[what, default: 0] += 1
    }

    /// Saves the counts (the keyboard calls this when it goes away).
    func save() {
        guard loaded else { return }
        Prefs.autoTuneCounts = counts
    }

    /// Drops what was counted (a profile reset).
    func forget() {
        counts = [:]
        loaded = true
    }

    /// After each letter: once a window is full, one step on one setting, or none. Returns what changed, in
    /// words, so the keyboard can reload and log it.
    func step() -> String? {
        load()
        let letters = counts["letters"] ?? 0
        guard letters >= Self.window else { return nil }
        let rate = { (key: String) in Double(self.counts[key] ?? 0) / Double(letters) }
        let predicted = rate("predictedFixes"), missed = rate("misses")
        let fixes = counts["fixes"] ?? 0, undone = counts["undone"] ?? 0
        // Reset per-window letter/miss counts, but carry over fixes/undone until enough fixes accumulate
        // so quiet typing doesn't throw away autocorrect signal.
        counts = fixes < 10 ? ["fixes": fixes, "undone": undone] : [:]
        Prefs.autoTuneCounts = counts
        var change: String?
        var undo: [String: String] = [:]
        func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
        if fixes >= 10, Double(undone) / Double(fixes) > 0.25, Prefs.autocorrectStrength > 0 {
            // You back out of more than a quarter of its fixes: autocorrect is too strong for you.
            let was = Prefs.autocorrectStrength
            Prefs.autocorrectStrength = was - 1
            undo = ["key": "autocorrectStrength", "value": "\(was)", "kind": "int"]
            change = "autocorrect \(Self.level(was)) to \(Self.level(was - 1)): \(undone) of \(fixes) fixes backed out"
        } else if predicted > 0.01 {
            // More than 1 in 100 letters was a predicted key you then fixed: the prediction is reaching too far.
            if Prefs.gooLimit > 0.15 {
                let was = Prefs.gooLimit
                Prefs.gooLimit = ((was - 0.05) * 100).rounded() / 100
                undo = ["key": "gooLimit", "value": "\(was)", "kind": "double"]
                change = "growth \(percent(was)) to \(percent(Prefs.gooLimit)): predicted keys fixed in \(percent(predicted)) of letters"
            } else if Prefs.aimShiftShare > 0 {
                let was = Prefs.aimShiftShare
                Prefs.aimShiftShare = max(0, ((was - 0.1) * 10).rounded() / 10)
                undo = ["key": "aimShiftShare", "value": "\(was)", "kind": "double"]
                change = "likely key move \(percent(was)) to \(percent(Prefs.aimShiftShare)): predicted keys fixed in \(percent(predicted)) of letters"
            }
        } else if missed > 0.02 {
            // More than 2 in 100 letters missed and fixed with the key beside it: lean harder on where you land.
            if Prefs.touchCorrection < 2 {
                let was = Prefs.touchCorrection
                Prefs.touchCorrection = was + 1
                undo = ["key": "touchCorrection", "value": "\(was)", "kind": "int"]
                change = "touch correction \(Self.level(was)) to \(Self.level(was + 1)): keys missed in \(percent(missed)) of letters"
            } else if Prefs.aimWeight < 2 {
                let was = Prefs.aimWeight
                Prefs.aimWeight = min(2, was + 0.25)
                undo = ["key": "aimWeight", "value": "\(was)", "kind": "double"]
                change = "usual spot weight \(was) to \(Prefs.aimWeight): keys missed in \(percent(missed)) of letters"
            } else if fixes >= 10, Double(undone) / Double(fixes) < 0.05, Prefs.autocorrectStrength == 1 {
                // Light autocorrect is almost never undone while misses stay high: step up to Strong.
                Prefs.autocorrectStrength = 2
                undo = ["key": "autocorrectStrength", "value": "1", "kind": "int"]
                change = "autocorrect light to strong: few fixes undone and keys missed in \(percent(missed)) of letters"
            } else if Prefs.gooLimit < 0.9, predicted < 0.002 {
                let was = Prefs.gooLimit
                Prefs.gooLimit = ((was + 0.05) * 100).rounded() / 100
                undo = ["key": "gooLimit", "value": "\(was)", "kind": "double"]
                change = "growth \(percent(was)) to \(percent(Prefs.gooLimit)): keys missed in \(percent(missed)) of letters"
            }
        } else if predicted < 0.002, missed > 0.005, Prefs.gooLimit < 0.3 {
            // Predictions almost never wrong while some keys still get missed: give growth back, up to the default 30%.
            let was = Prefs.gooLimit
            Prefs.gooLimit = min(0.3, ((was + 0.05) * 100).rounded() / 100)
            undo = ["key": "gooLimit", "value": "\(was)", "kind": "double"]
            change = "growth \(percent(was)) to \(percent(Prefs.gooLimit)): predicted keys rarely fixed"
        }
        if let change {
            let when = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short)
            let entry = "\(when): \(change)"
            Prefs.autoTuneLast = entry
            Prefs.autoTuneHistory = [entry] + Prefs.autoTuneHistory
            Prefs.autoTuneUndo = undo
        }
        return change
    }

    private static func level(_ n: Int) -> String { ["off", "light", "strong"][min(2, max(0, n))] }
}

extension KeyboardModel {
    /// Counts something for the self-tuning, while the master switch is on and never in a password field.
    func noteTune(_ what: String) {
        guard autoTuneOn, learning else { return }
        autoTune.count(what)
    }

    /// After a letter: the self-tuning's step, if a window just filled. The changed setting is in use at once.
    func tuneAfterLetter() {
        guard autoTuneOn, learning, let change = autoTune.step() else { return }
        diagNoteAlways("self-tuning: " + change)
        autocorrectLevel = Prefs.autocorrectStrength
        autocorrectPref = autocorrectLevel > 0
        let touchLevel = Prefs.touchCorrection
        if touchCorrection != touchLevel { touchCorrection = touchLevel }
        likelyKeys = touchLevel >= 2
        corrector.aimWeight = Float(Prefs.aimWeight)
        reloadKeyWarp()
    }
}
