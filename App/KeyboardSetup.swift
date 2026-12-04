import AVFoundation
import Speech
import SwiftUI

/// Gets the keyboard ready to dictate on its own: the mic permission (a keyboard can't ask for it, the app
/// must) and Apple's on-device speech model for your language (kept by the system, not in the keyboard).
@MainActor
final class KeyboardSetup: ObservableObject {
    @Published private(set) var micAllowed = AVAudioApplication.shared.recordPermission == .granted
    @Published private(set) var modelStatus = "Checking…"

    func prepare() async {
        micAllowed = await AVAudioApplication.requestRecordPermission()
        await installSpeechModel()
    }

    private func installSpeechModel() async {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else {
            modelStatus = "Your language isn't supported for keyboard dictation"
            return
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveLiveTranscription)
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                modelStatus = "Downloading…"
                try await request.downloadAndInstall()
            }
            modelStatus = "Ready (\(locale.identifier))"
        } catch {
            modelStatus = "Download failed: \(error.localizedDescription)"
        }
    }
}
