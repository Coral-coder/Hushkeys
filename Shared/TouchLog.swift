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

    /// Past this size the file is cut back to the newest `keep` lines (a line is well under 200 bytes).
    private static let trimAtBytes = keep * 200

    /// Adds lines at the end, dropping the oldest past `keep` once the file grows large. Call on `queue`.
    /// Appends to the file as it is instead of reading and rewriting all of it every couple of seconds.
    static func append(_ lines: [String]) {
        guard !lines.isEmpty, let url else { return }
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            if (try? handle.seekToEnd()) != nil, (try? handle.write(contentsOf: data)) != nil {
                if let size = try? handle.offset(), size > UInt64(trimAtBytes) { trim(url) }
                return
            }
        }
        // No file yet (or it couldn't be opened): start it.
        try? data.write(to: url, options: .atomic)
    }

    private static func trim(_ url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let all = text.split(separator: "\n", omittingEmptySubsequences: true)
        guard all.count > keep else { return }
        try? (all.suffix(keep).joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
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
