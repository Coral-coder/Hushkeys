import Foundation
enum Bridge { static let appGroup = "group.test" }
enum WhisperEngine {
    struct DeviceFit { let supported: Set<String>; let disabled: Set<String>; let fromRepo: Bool }
    static func deviceFit(repoConfig: Data?) -> DeviceFit { DeviceFit(supported: ["openai_whisper-base"], disabled: ["openai_whisper-large-v3"], fromRepo: false) }
}
