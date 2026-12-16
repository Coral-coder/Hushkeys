import Foundation

/// An Objective-C exception that iOS raised inside the keyboard, caught instead of crashing.
struct CaughtException: Error {
    let step: String
    let reason: String
}

/// Runs an Apple call that might raise an Objective-C exception (iOS does this for features it doesn't allow
/// in keyboards) and turns the exception into an ordinary error, so the keyboard shows a message instead of
/// closing. The exception is also written to MicTrace.
func guarded<T>(_ step: String, _ work: () throws -> T) throws -> T {
    var result: Result<T, Error>?
    if let exception = HKCatchException({ result = Result { try work() } }) {
        let reason = "\(exception.name.rawValue): \(exception.reason ?? "")"
        MicTrace.step("\(step) refused: \(reason)")
        throw CaughtException(step: step, reason: reason)
    }
    guard let result else { throw CaughtException(step: step, reason: "no result") }
    return try result.get()
}
