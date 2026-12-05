import Foundation

/// The fallback path. Normally the keyboard records and transcribes by itself (InKeyboardDictation). When it
/// can't, the app listens instead (with Parakeet) and the keyboard drives it through Darwin notifications,
/// reading the text back from the App Group container.
enum Bridge {
    static let appGroup = "group.com.lightwave.hush"
    static let urlScheme = "hushkeys"

    enum Signal: String {
        case start = "com.lightwave.hush.start"   // keyboard -> app: start listening
        case stop = "com.lightwave.hush.stop"     // keyboard -> app: stop and transcribe
        case cancel = "com.lightwave.hush.cancel" // keyboard -> app: drop this take
        case text = "com.lightwave.hush.text"     // app -> keyboard: transcript is ready
        case state = "com.lightwave.hush.state"   // app -> keyboard: listening/working changed
        case partial = "com.lightwave.hush.partial" // app -> keyboard: live words so far
    }

    enum Phase: String { case idle, listening, transcribing }

    private static var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }

    /// The app writes this every second while its listening session is alive.
    static var heartbeat: Date? {
        get { defaults.object(forKey: "heartbeat") as? Date }
        set { defaults.set(newValue, forKey: "heartbeat") }
    }

    /// True when the app is alive in the background with the mic open, so the keyboard needn't open it.
    static var sessionAlive: Bool {
        guard let beat = heartbeat else { return false }
        return Date().timeIntervalSince(beat) < 3
    }

    static var phase: Phase {
        get { Phase(rawValue: defaults.string(forKey: "phase") ?? "") ?? .idle }
        set { defaults.set(newValue.rawValue, forKey: "phase") }
    }

    /// Start listening as soon as the keyboard opens (on unless turned off in the Hushkeys app).
    static var autoListen: Bool {
        get { defaults.object(forKey: "autoListen") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "autoListen") }
    }

    /// Words heard so far in the app's take, for the keyboard to type live.
    static var partial: String { defaults.string(forKey: "partial") ?? "" }

    static func publishPartial(_ text: String) {
        defaults.set(text, forKey: "partial")
        post(.partial)
    }

    /// The newest transcript, with an id so the keyboard inserts each one once.
    static func publish(_ text: String) {
        defaults.set(text, forKey: "transcript")
        defaults.set(UUID().uuidString, forKey: "transcriptID")
        post(.text)
    }

    static func takeTranscript() -> String? {
        guard let id = defaults.string(forKey: "transcriptID"),
              id != defaults.string(forKey: "consumedID"),
              let text = defaults.string(forKey: "transcript") else { return nil }
        defaults.set(id, forKey: "consumedID")
        return text
    }

    // MARK: Darwin notifications

    static func post(_ signal: Signal) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(signal.rawValue as CFString), nil, nil, true)
    }
}

/// Listens for Darwin notifications and calls back on the main queue.
final class SignalListener {
    private var handlers: [String: () -> Void] = [:]

    func on(_ signal: Bridge.Signal, _ handler: @escaping () -> Void) {
        handlers[signal.rawValue] = handler
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(center, observer, { _, observer, name, _, _ in
            guard let observer, let name else { return }
            let listener = Unmanaged<SignalListener>.fromOpaque(observer).takeUnretainedValue()
            let key = name.rawValue as String
            DispatchQueue.main.async { listener.handlers[key]?() }
        }, signal.rawValue as CFString, nil, .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                                Unmanaged.passUnretained(self).toOpaque())
    }
}
