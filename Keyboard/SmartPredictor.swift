import Foundation
import FoundationModels

/// Next-word guesses from Apple's on-device language model (the one behind Apple Intelligence), so
/// predictions follow what you're writing about, not just the word before. It runs on the phone: the
/// text goes to the system's own model process, never off the device. When the phone doesn't have
/// Apple Intelligence, or the keyboard isn't allowed to reach the model, this quietly does nothing.
@MainActor
final class SmartPredictor {
    /// Called when new guesses are ready for the text you're on.
    var onUpdate: (() -> Void)?

    private var latest: (context: String, words: [String])?
    private var pending: String?
    private var task: Task<Void, Never>?
    /// Set after the model refuses to run here, so the keyboard stops asking for this session.
    private var unavailable = false

    private static let instructions = """
        You predict the next word someone will type on a phone keyboard. Read their text and reply with \
        the three most likely next words, most likely first, separated by commas. Reply with the three \
        words only.
        """

    private var usable: Bool {
        guard Prefs.smartPredictions, !unavailable, ModelMemory.roomy else { return false }
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// Guesses for exactly this text, if they're ready.
    func words(for context: String) -> [String]? {
        guard let latest, latest.context == context else { return nil }
        return latest.words
    }

    /// Asks for guesses once you've paused on this text. Typing on cancels the request.
    func request(context: String) {
        guard usable, pending != context else { return }
        task?.cancel()
        pending = context
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            let words = await ModelMemory.measure("Apple Intelligence word guess") { await Self.guess(context) }
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            guard let words else {
                self.unavailable = true
                return
            }
            self.latest = (context, words)
            self.onUpdate?()
        }
    }

    /// Nil when the model can't be used here at all; an empty list when it had nothing useful.
    private static func guess(_ context: String) async -> [String]? {
        let session = LanguageModelSession(instructions: instructions)
        let options = GenerationOptions(sampling: .greedy, temperature: nil, maximumResponseTokens: 16)
        do {
            let response = try await session.respond(to: "Text so far: \(context)", options: options)
            return parse(response.content)
        } catch is CancellationError {
            return []
        } catch is LanguageModelSession.GenerationError {
            // Guardrails or a busy model: skip this one, try again on the next pause.
            return []
        } catch {
            // Anything else (the keyboard not being allowed to reach the model): stop asking.
            return Task.isCancelled ? [] : nil
        }
    }

    private static func parse(_ text: String) -> [String] {
        var result: [String] = []
        for part in text.split(whereSeparator: { ",\n;".contains($0) }) {
            let word = part.trimmingCharacters(in: CharacterSet.letters.union(CharacterSet(charactersIn: "'’")).inverted)
                .replacingOccurrences(of: "’", with: "'")
            guard !word.isEmpty, !word.contains(" "), word.count < 30, !result.contains(word) else { continue }
            result.append(word)
            if result.count == 3 { break }
        }
        return result
    }
}
