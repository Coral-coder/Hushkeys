import Foundation

/// Apple's on-device language model (word guesses, quick replies, tone check) is reached from inside the
/// keyboard, and asking it costs the keyboard memory of its own. Typing comes first, so the automatic uses
/// only run while there's plenty of room, and the first few calls note in the health log what they cost.
enum ModelMemory {
    /// The automatic helpers pause below this much free memory.
    static let floorMB = 70

    /// True when there's room to ask the model without risking the keyboard.
    static var roomy: Bool { MicTrace.availableMB() >= floorMB }

    nonisolated(unsafe) private static var noted = 0

    /// Runs `body` and, for the first two calls each time the keyboard starts, notes what it cost.
    @MainActor
    static func measure<T>(_ what: String, _ body: () async -> T) async -> T {
        let before = MicTrace.footprintMB()
        let result = await body()
        if noted < 2 {
            noted += 1
            let change = MicTrace.footprintMB() - before
            KeyboardHealth.appendNow("\(what) cost \(change >= 0 ? "+" : "")\(change) MB")
        }
        return result
    }
}
