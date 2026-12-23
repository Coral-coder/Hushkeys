import UIKit

/// The iPhone Duo. iOS gives keyboards no hinge state and no fold region (both come back empty in a keyboard
/// on iOS 27.1 and 27.2), so the keyboard goes by its own width: the inner screen gives about 655 pt upright
/// and 801 pt sideways, the cover screen 452 pt upright.
enum DuoScreen {
    /// On the Duo only, at or above this the keyboard uses the big-screen layout. Other iPhones never do.
    static let wideWidth: CGFloat = 560

    /// The phone's model name, such as iPhone19,4 (the simulator's when run there). Written in the touch log.
    static let modelName: String = {
        var name = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
        if name.isEmpty {
            var info = utsname()
            uname(&info)
            name = withUnsafeBytes(of: &info.machine) { raw in
                String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
        }
        return name
    }()

    /// iPhone19,4 is the Duo's model name (the name it reports in its own and in the simulator's builds).
    static let isDuo: Bool = modelName == "iPhone19,4"
}
