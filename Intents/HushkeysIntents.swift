import AppIntents
import Foundation

/// Turns on the Hushkeys mic without bringing the app to the screen, so the keyboard's Talk button
/// works with no app switch. Runs from the Control Center button, the Action Button, Siri or Shortcuts.
///
/// It is both an `AudioRecordingIntent` (tells iOS the app records audio) and a `LiveActivityIntent`
/// (iOS runs it in the app's own process, in the background, and lets it start the Live Activity
/// that recording requires). The body only exists in the app; the widget extension just shows the button.
struct StartListeningIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Hushkeys"
    static let description = IntentDescription(
        "Turns on the Hushkeys microphone so the keyboard can dictate without opening the app.")
    static let openAppWhenRun = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if HUSHKEYS_APP
        try await DictationSession.shared.startFromIntent()
        #endif
        return .result()
    }
}

/// Turns the Hushkeys mic off. Used by the Stop button on the Live Activity, Siri and Shortcuts.
struct StopListeningIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Hushkeys"
    static let description = IntentDescription("Turns the Hushkeys microphone off.")
    static let openAppWhenRun = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if HUSHKEYS_APP
        DictationSession.shared.endSession()
        #endif
        return .result()
    }
}
