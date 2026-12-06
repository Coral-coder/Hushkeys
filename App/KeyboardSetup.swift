import AVFoundation
import Speech
import SwiftUI

/// Gets the keyboard ready to dictate on its own: the mic and speech recognition permissions (a keyboard
/// can't ask for them, the app must), and whether Apple's on-device recognizer covers your language.
@MainActor
final class KeyboardSetup: ObservableObject {
    @Published private(set) var micAllowed = AVAudioApplication.shared.recordPermission == .granted
    @Published private(set) var speechAllowed = SFSpeechRecognizer.authorizationStatus() == .authorized
    @Published private(set) var modelStatus = "Checking…"

    func prepare() async {
        micAllowed = await AVAudioApplication.requestRecordPermission()
        let status = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        speechAllowed = status == .authorized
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
