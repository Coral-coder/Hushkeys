import Foundation

/// T9: words from number-key presses, like the old phone keypads. Each word of the word list is filed under
/// its key sequence ("good" and "home" are both 4663), and the presses so far pick the likeliest words for
/// what you're writing. Everything is worked out on the phone from the bundled list and your own words.
enum T9 {
    static let letters: [Int: String] = [
        2: "abc", 3: "def", 4: "ghi", 5: "jkl", 6: "mno", 7: "pqrs", 8: "tuv", 9: "wxyz",
    ]

    /// What key 1 types, stepped through with the next-word key.
    static let punctuation = [".", ",", "?", "!", "'", "-", ":", ";", "@"]

    private static let digitFor: [Character: Character] = {
        var map: [Character: Character] = [:]
        for (digit, group) in letters {
            for letter in group { map[letter] = Character(String(digit)) }
        }
        return map
    }()

    /// The key sequence for a word, or nil when it has letters the keypad doesn't have. Apostrophes
    /// are skipped, so 3668 gives "don't" as well as "dont".
    static func digits(for word: String) -> String? {
        var out = ""
        for ch in word.lowercased() {
            if ch == "'" || ch == "’" { continue }
            guard let digit = digitFor[ch] else { return nil }
            out.append(digit)
        }
        return out.isEmpty ? nil : out
    }
}

/// The word list filed by key sequence: one sorted list, so a sequence and every longer word that starts
/// with it sit together. Built once, off the main thread, the first time the keypad is used.
final class T9Index: @unchecked Sendable {
    static let shared = T9Index()

    private let lock = NSLock()
    private var keys: [String] = []
    private var ids: [Int32] = []
    private var building = false
    private var isReady = false
    /// Read on the main thread while the index is built in the background, so it's read under the lock.
    var ready: Bool {
        lock.lock(); defer { lock.unlock() }
        return isReady
    }

    func prepare(_ lexicon: Lexicon, then done: @escaping @MainActor @Sendable () -> Void) {
        guard begin() else { return }
        Task.detached(priority: .userInitiated) { [self] in
            store(Self.build(lexicon))
            await done()
        }
    }

    private func begin() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !isReady, !building else { return false }
        building = true
        return true
    }

    private static func build(_ lexicon: Lexicon) -> [(String, Int32)] {
        var pairs: [(String, Int32)] = []
        pairs.reserveCapacity(lexicon.words.count)
        for (index, word) in lexicon.words.enumerated() {
            if let digits = T9.digits(for: word) { pairs.append((digits, Int32(index))) }
        }
        // Same sequence: the more common word (lower index) first.
        pairs.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        return pairs
    }

    private func store(_ pairs: [(String, Int32)]) {
        lock.lock(); defer { lock.unlock() }
        keys = pairs.map(\.0)
        ids = pairs.map(\.1)
        isReady = true
        building = false
    }

    /// Lets the index go when the keypad is off (rebuilt the next time it's turned on).
    func release() {
        lock.lock(); defer { lock.unlock() }
        guard isReady, !building else { return }
        keys = []
        ids = []
        isReady = false
    }

    /// Words whose whole sequence is `digits`, most common first.
    func exact(_ digits: String, limit: Int) -> [Int32] {
        lock.lock(); defer { lock.unlock() }
        var i = lowerBound(digits)
        var found: [Int32] = []
        while i < keys.count, keys[i] == digits, found.count < limit {
            found.append(ids[i])
            i += 1
        }
        return found
    }

    /// Longer words that start with `digits`, most common first (looks at the first few hundred).
    func longer(_ digits: String, limit: Int) -> [Int32] {
        lock.lock(); defer { lock.unlock() }
        var i = lowerBound(digits)
        var found: [Int32] = []
        var looked = 0
        while i < keys.count, keys[i].hasPrefix(digits), looked < 600 {
            if keys[i].count > digits.count { found.append(ids[i]) }
            i += 1
            looked += 1
        }
        return Array(found.sorted().prefix(limit))
    }

    private func lowerBound(_ digits: String) -> Int {
        var low = 0, high = keys.count
        while low < high {
            let mid = (low + high) / 2
            if keys[mid] < digits { low = mid + 1 } else { high = mid }
        }
        return low
    }
}
