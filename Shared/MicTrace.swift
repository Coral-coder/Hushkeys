import Foundation
import Darwin
import os

/// A short record of what the keyboard's mic was doing, kept in the App Group so the app can show it.
///
/// iOS doesn't tell a keyboard why it was killed. If the keyboard dies while starting the mic, the last step
/// written here (with how much memory it was using and how much it had left) is where it stopped. Nothing here
/// leaves the phone.
enum MicTrace {
    private static var defaults: UserDefaults { UserDefaults(suiteName: Bridge.appGroup) ?? .standard }
    private static let stepsKey = "micTraceSteps"
    private static let openKey = "micTraceOpen"
    private static let exceptionKey = "micTraceException"

    /// A new attempt to start the mic. Clears the last one.
    static func begin() {
        defaults.set([line("tap")], forKey: stepsKey)
        defaults.set(true, forKey: openKey)
        defaults.removeObject(forKey: exceptionKey)
    }

    static func step(_ name: String) {
        var steps = defaults.stringArray(forKey: stepsKey) ?? []
        steps.append(line(name))
        defaults.set(Array(steps.suffix(16)), forKey: stepsKey)
    }

    /// The attempt ended normally (listening, stopped, or failed with a reason the keyboard could show).
    static func end(_ name: String) {
        step(name)
        defaults.set(false, forKey: openKey)
    }

    /// If the last attempt ended without saying why (the keyboard was killed), marks it as seen and returns
    /// its last step in a few words, like "opening the web view mic, 61 MB used". Otherwise nil.
    static func takeSilentEnd() -> String? {
        guard endedSilently else { return nil }
        defaults.set(false, forKey: openKey)
        if let exception { return exception.components(separatedBy: "\n").first ?? exception }
        guard let last = steps.last else { return "starting" }
        // "12:01:02 AM  name  (using 61 MB, 40 MB left)" -> "name, 61 MB used"
        let parts = last.components(separatedBy: "  ")
        let name = parts.count > 1 ? parts[1] : last
        let memory = parts.last.flatMap { part -> String? in
            guard let range = part.range(of: #"using (-?\d+) MB"#, options: .regularExpression) else { return nil }
            return part[range].replacingOccurrences(of: "using ", with: "") + " used"
        }
        return memory.map { "\(name), \($0)" } ?? name
    }

    static func noteException(_ text: String) {
        defaults.set(text, forKey: exceptionKey)
    }

    static var steps: [String] { defaults.stringArray(forKey: stepsKey) ?? [] }
    /// True when the keyboard went away in the middle of starting or using the mic, without saying why.
    static var endedSilently: Bool { defaults.bool(forKey: openKey) }
    static var exception: String? { defaults.string(forKey: exceptionKey) }

    private static func line(_ name: String) -> String {
        let time = Date().formatted(date: .omitted, time: .standard)
        return "\(time)  \(name)  (using \(footprintMB()) MB, \(availableMB()) MB left)"
    }

    /// Memory iOS counts against this process.
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }

    /// Memory left before iOS kills this process.
    static func availableMB() -> Int { Int(os_proc_available_memory() / 1_048_576) }
}
