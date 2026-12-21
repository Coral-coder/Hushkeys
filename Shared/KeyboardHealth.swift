import Foundation

/// A short record of how the keyboard was doing, kept in the App Group so the Hushkeys app can show it.
///
/// iOS gives a keyboard no crash report of its own and TestFlight rarely gets one, so the keyboard notes what
/// it was doing every few seconds (memory used and left, theme, rain, heat map). If it went away without
/// closing normally, the next time it opens it writes down the last note it had. Nothing here leaves the phone.
enum KeyboardHealth {
    /// Made once: a new UserDefaults for the App Group on every note was work on every few keystrokes.
    private static let defaults: UserDefaults = UserDefaults(suiteName: Bridge.appGroup) ?? .standard
    /// Notes from the keyboard are written here, so typing never waits on the log.
    static let queue = DispatchQueue(label: "hushkeys.health", qos: .utility)
    private static let openKey = "keyboardHealthOpen"
    private static let lastKey = "keyboardHealthLast"
    private static let logKey = "keyboardHealthLog"

    /// The keyboard is on screen. If the last time ended without `closed()`, that's recorded first.
    /// Returns true when the keyboard before this one ended while it was still open (it crashed, or iOS
    /// ended it for memory), without closing the normal way.
    @discardableResult
    static func opened(_ detail: String) -> Bool {
        defaults.set(build, forKey: keyboardBuildKey)
        let endedOpen = defaults.bool(forKey: openKey)
        if endedOpen {
            let last = defaults.string(forKey: lastKey) ?? "no note"
            append("Ended without warning. Last note: \(last)")
        }
        defaults.set(true, forKey: openKey)
        note("opened, build \(build), \(detail)")
        return endedOpen
    }

    private static let keyboardBuildKey = "keyboardHealthBuild"
    /// This program's build number (the TestFlight number).
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }
    /// The build the keyboard was running when it last opened, for the app to show.
    static var keyboardBuild: String? { defaults.string(forKey: keyboardBuildKey) }

    /// The latest state, overwritten each time. Cheap: one small write.
    static func note(_ what: String) {
        defaults.set(line(what), forKey: lastKey)
    }

    static func closed() {
        defaults.set(false, forKey: openKey)
    }

    static func append(_ text: String) {
        var log = defaults.stringArray(forKey: logKey) ?? []
        log.append(text)
        defaults.set(Array(log.suffix(24)), forKey: logKey)
    }

    static func appendNow(_ what: String) { append(line(what)) }

    static var log: [String] { defaults.stringArray(forKey: logKey) ?? [] }

    private static func line(_ what: String) -> String {
        let time = Date().formatted(date: .abbreviated, time: .standard)
        return "\(time): \(what) (using \(MicTrace.footprintMB()) MB, \(MicTrace.availableMB()) MB left)"
    }
}
