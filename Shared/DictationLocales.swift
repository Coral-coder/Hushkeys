import Foundation
import Speech

/// Apple's speech locales for a keyboard language, asked of iOS. Dictation follows the keyboard's language,
/// so these turn "the keyboard is on German" into the locale Apple's models know it by on this iPhone.
enum DictationLocales {
    /// True when the keyboard is on the iPhone's own language. Dictation then starts exactly as it always
    /// has, from the iPhone's locale.
    static func isPhoneLanguage(_ keyboardID: String) -> Bool {
        DictationLanguage.matches(Locale.current.identifier, keyboardID: keyboardID)
    }

    /// Locales to try for a keyboard language, best first.
    static func candidates(for keyboardID: String) -> [Locale] {
        DictationLanguage.candidates(for: keyboardID, phone: Locale.current.identifier,
                                     preferred: Locale.preferredLanguages)
            .map { Locale(identifier: $0) }
    }

    /// The locale Apple's newer speech model (SpeechTranscriber) has for a keyboard language, or nil when
    /// it has none.
    static func newer(for keyboardID: String) async -> Locale? {
        for candidate in candidates(for: keyboardID) {
            if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: candidate),
               DictationLanguage.matches(locale.identifier(.bcp47), keyboardID: keyboardID) {
                return locale
            }
        }
        return nil
    }

    /// The locale Apple's dictation model (DictationTranscriber) has for a keyboard language, or nil.
    static func dictation(for keyboardID: String) async -> Locale? {
        for candidate in candidates(for: keyboardID) {
            if let locale = await DictationTranscriber.supportedLocale(equivalentTo: candidate),
               DictationLanguage.matches(locale.identifier(.bcp47), keyboardID: keyboardID) {
                return locale
            }
        }
        return nil
    }

    /// True when the newer model's files for `locale` are on this iPhone.
    static func newerInstalled(_ locale: Locale) async -> Bool {
        let installed = await SpeechTranscriber.installedLocales
        return installed.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
    }

    /// Apple's older recognizer for a keyboard language when it can run on this iPhone without a server,
    /// or nil. Not for the keyboard itself, which makes its Speech calls through `guarded`.
    static func onDeviceRecognizer(for keyboardID: String) -> SFSpeechRecognizer? {
        for candidate in candidates(for: keyboardID) {
            if let recognizer = SFSpeechRecognizer(locale: candidate),
               DictationLanguage.matches(recognizer.locale.identifier, keyboardID: keyboardID),
               recognizer.supportsOnDeviceRecognition {
                return recognizer
            }
        }
        return nil
    }
}
