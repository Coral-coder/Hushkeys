import Darwin
import Foundation

/// Where the keyboard's memory goes, in a few words for the health log: how much is Swift and Objective-C
/// objects (heap), how much is pictures and layers (graphics), and the rest (code, fonts, system frameworks).
/// iOS closes a keyboard when the total ("using") reaches its limit, so this says which part to cut.
enum MemoryReport {
    struct Snapshot {
        var footprint = 0, peak = 0, heap = 0, graphics = 0, media = 0, neural = 0, compressed = 0, left = 0
    }

    static func snapshot() -> Snapshot {
        var s = Snapshot()
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            s.footprint = mb(info.phys_footprint)
            s.peak = mb(info.ledger_phys_footprint_peak)
            s.graphics = mb(info.ledger_tag_graphics_footprint)
            s.media = mb(info.ledger_tag_media_footprint)
            s.neural = mb(info.ledger_tag_neural_footprint)
            s.compressed = mb(info.compressed)
        }
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        s.heap = mb(stats.size_in_use)
        s.left = Int(os_proc_available_memory() / 1_048_576)
        return s
    }

    /// "objects 40, pictures 30, sound 0, speech 0, other 60, most so far 150 MB"
    static var summary: String {
        let s = snapshot()
        let other = max(s.footprint - s.heap - s.graphics - s.media - s.neural, 0)
        var parts = ["objects \(s.heap)", "pictures \(s.graphics)"]
        if s.media > 0 { parts.append("sound \(s.media)") }
        if s.neural > 0 { parts.append("speech \(s.neural)") }
        parts.append("other \(other)")
        return parts.joined(separator: ", ") + " MB (most so far \(s.peak) MB)"
    }

    /// Hands freed heap pages back to iOS, so memory let go of stops counting against the keyboard.
    @discardableResult
    static func relieve() -> Int {
        let before = MicTrace.footprintMB()
        _ = malloc_zone_pressure_relief(nil, 0)
        return max(before - MicTrace.footprintMB(), 0)
    }

    private static func mb<T: BinaryInteger>(_ bytes: T) -> Int { Int(Int64(bytes) / 1_048_576) }
}
