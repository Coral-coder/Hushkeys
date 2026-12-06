import ActivityKit
import Foundation

/// The Live Activity shown while the Hushkeys mic is ready. iOS requires one while an app records
/// audio after an `AudioRecordingIntent`, and it gives a visible way to turn the mic off.
struct ListeningAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// When the mic turns itself off if nothing is said. `nil`: it turns off when the keyboard closes.
        var endsAt: Date?
    }
}
