import Foundation

/// Matches a line Claude Code received to the spoken turns it came from, by their words.
///
/// Nova only reads the transcript of the session it follows, so a turn that went to another session
/// (or was lost) is never seen delivered. Matching the next delivery to "the oldest turn still waiting"
/// credited that delivery to the lost turn, which made delivery look up to 180 s slow and marked the
/// wrong words as delivered. Words are kept in memory only, while a turn is open; nothing is stored.
enum SpokenMatch {
    /// Sounds parlar drops when it tidies a turn before handing it over.
    private static let fillers: Set<String> = ["uh", "um", "uhm", "er", "erm", "hmm", "mm", "ah"]

    /// Lowercased words without punctuation or fillers.
    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !fillers.contains($0) }
    }

    /// The waiting turns a delivered line belongs to, oldest first. A turn matches when most of its
    /// words are in the line; its words are then used up, so one line delivers several turns only
    /// when parlar folded them together, and a repeated phrase delivers one turn, not every copy.
    static func match(delivered text: String, waiting: [(index: Int, words: [String])]) -> [Int] {
        var left: [String: Int] = [:]
        for w in words(text) { left[w, default: 0] += 1 }
        var out: [Int] = []
        for turn in waiting where !turn.words.isEmpty {
            guard left.values.contains(where: { $0 > 0 }) else { break }
            var pool = left
            var hits = 0
            for w in turn.words where (pool[w] ?? 0) > 0 {
                pool[w]! -= 1
                hits += 1
            }
            guard hits * 2 > turn.words.count else { continue }
            left = pool
            out.append(turn.index)
        }
        return out
    }
}
