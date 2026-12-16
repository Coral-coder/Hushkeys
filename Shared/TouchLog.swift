import Foundation

/// Touch diagnostics written down: one line for every press the keyboard handled while the diagnostics switch
/// is on, so you can type normally and read, copy or share the whole log in the app afterwards.
/// A file in the app group on this iPhone, never sent anywhere. Nothing from password fields goes in.
enum TouchLog {
    /// Lines kept: the newest ones, enough for a long typing session.
    static let keep = 4000
    static let queue = DispatchQueue(label: "hushkeys.touchlog", qos: .utility)

    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Bridge.appGroup)?
            .appendingPathComponent("touch-log.txt")
    }

    /// Adds lines at the end, dropping the oldest past `keep`. Call on `queue`.
    static func append(_ lines: [String]) {
        guard !lines.isEmpty, let url else { return }
        var all = (try? String(contentsOf: url, encoding: .utf8))?
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init) ?? []
        all.append(contentsOf: lines)
        if all.count > keep { all.removeFirst(all.count - keep) }
        try? (all.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    static func read() -> String {
        guard let url else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func clear() {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func stamp(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.month, .day, .hour, .minute, .second, .nanosecond], from: date)
        return String(format: "%02d/%02d %02d:%02d:%02d.%03d", c.month ?? 0, c.day ?? 0, c.hour ?? 0,
                      c.minute ?? 0, c.second ?? 0, (c.nanosecond ?? 0) / 1_000_000)
    }
}
