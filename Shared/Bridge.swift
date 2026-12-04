import Foundation

/// What the app and the keyboard share. The app does the listening and runs the speech model; the keyboard
/// asks for it through Darwin notifications and reads the text back from the App Group container.
/// Apple documents keyboards as having no microphone, and a keyboard is too small to hold the model.
enum Bridge {
    static let appGroup = "group.com.coralcoder.hushkeys"
    static let urlScheme = "hushkeys"

    enum Signal: String {
        case start = "com.coralcoder.hushkeys.start"   // keyboard -> app: start listening
        case stop = "com.coralcoder.hushkeys.stop"     // keyboard -> app: stop and transcribe
        case cancel = "com.coralcoder.hushkeys.cancel" // keyboard -> app: drop this take
        case text = "com.coralcoder.hushkeys.text"     // app -> keyboard: transcript is ready
        case state = "com.coralcoder.hushkeys.state"   // app -> keyboard: listening/working changed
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
