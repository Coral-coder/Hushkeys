import AVFoundation
import Speech
import SwiftUI
import UIKit

/// Gets the keyboard ready: whether it's turned on in Settings, whether Full Access is on, and the mic and
/// speech recognition permissions (a keyboard can't ask for them, the app must). Nothing is asked for at
/// launch; the setup card asks when you tap its button.
@MainActor
final class KeyboardSetup: ObservableObject {
    @Published private(set) var micAllowed = AVAudioApplication.shared.recordPermission == .granted
    @Published private(set) var speechAllowed = SFSpeechRecognizer.authorizationStatus() == .authorized
    @Published private(set) var modelStatus = "Checking…"
    @Published private(set) var keyboardAdded = false
    @Published private(set) var fullAccessOn = false

    static let keyboardBundleID = "com.lightwave.hush.keyboard"

    /// Everything the keyboard needs is in place.
    var ready: Bool { keyboardAdded && fullAccessOn && micAllowed && speechAllowed }

    /// Permissions have been asked for already (answered either way).
    var permissionsAsked: Bool {
        AVAudioApplication.shared.recordPermission != .undetermined
            && SFSpeechRecognizer.authorizationStatus() != .notDetermined
    }

    func prepare() async {
        refresh()
        checkOnDevice()
    }

    /// Re-reads what's turned on. Called whenever the app comes back to the front, for example from Settings.
    func refresh() {
        micAllowed = AVAudioApplication.shared.recordPermission == .granted
        speechAllowed = SFSpeechRecognizer.authorizationStatus() == .authorized
        // The keyboards you've turned on. Ours shows up here once it's on in Settings.
        keyboardAdded = UITextInputMode.activeInputModes.contains { mode in
            guard mode.responds(to: NSSelectorFromString("identifier")) else { return false }
            return ((mode.value(forKey: "identifier") as? String) ?? "").contains(Self.keyboardBundleID)
        }
        fullAccessOn = Prefs.keyboardFullAccessSeenAt != nil
        share()
    }

    /// The keyboard can't safely ask iOS about these, so the app tells it.
    private func share() {
        Prefs.appSawMicAllowed = AVAudioApplication.shared.recordPermission == .granted
        Prefs.appSawSpeechAllowed = SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    /// Opens Hushkeys' own page in Settings, where Keyboards has the Hushkeys and Allow Full Access switches.
    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func askPermissions() async {
        micAllowed = await AVAudioApplication.requestRecordPermission()
        let status = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        speechAllowed = status == .authorized
        share()
        checkOnDevice()
    }

    private func checkOnDevice() {
        let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        if let recognizer, recognizer.supportsOnDeviceRecognition {
            modelStatus = "On this iPhone (\(recognizer.locale.identifier))"
        } else {
            modelStatus = "Not available on this iPhone for your language"
        }
    }
}
