import Foundation

/// Small style preferences learned from how you react to Claude's spoken replies ("too long",
/// "be serious", a laugh), kept as three numbers and short labels in parlar's `style.json`, which
/// parlar adds to every delivery on top of the personality. Only the derived preference is kept,
/// never what you said. "Forget that" undoes the last change; "reset my style" clears it all.
///
/// A reaction counts only when it is the whole utterance (fillers and "Nova" aside), in the same
/// HassIL-style templates as `LocalCommand`, so "make the report shorter" stays a task for Claude.
public struct StyleProfile: Codable, Equatable, Sendable {
    public var humor = 0
    public var length = 0
    public var formality = 0
    /// What was learned, newest last ("asked for shorter replies"): labels, never speech.
    public var learned: [String] = []
    /// Changes that can be undone, newest last.
    public var history: [Change] = []
    /// When a laugh last raised humour: laughs are frequent, so at most one step per half hour.
    public var lastLaugh: Date?

    public struct Change: Codable, Equatable, Sendable {
        public var key: Key
        public var delta: Int
        public var label: String
    }

    public enum Key: String, Codable, Sendable { case humor, length, formality }

    public init() {}

    public static let limit = 2
    public static let keepLabels = 10
    public static let laughEvery: TimeInterval = 30 * 60

    /// Reactions, each a template set and the change it makes.
    static let reactions: [(templates: [String], change: Change)] = [
        (["[that's|that was|it's|that is] too long", "(shorter|be shorter|less talking|talk less) [please]", "get to the point", "too much (detail|talking)"],
         Change(key: .length, delta: -1, label: "asked for shorter replies")),
        (["more detail[s] [please]", "explain (more|that more)", "tell me more", "(elaborate|go deeper) [please]", "that was too short"],
         Change(key: .length, delta: 1, label: "asked for more detail")),
        (["be serious", "no [more] jokes [please]", "(that's|that is|it's) not funny", "stop joking", "less jokes", "fewer jokes"],
         Change(key: .humor, delta: -1, label: "asked for fewer jokes")),
        (["(haha|hahaha|ha ha|ha ha ha|lol)", "(that's|that is) (funny|hilarious)", "good one", "you're funny", "more jokes [please]"],
         Change(key: .humor, delta: 1, label: "enjoyed a joke")),
        (["(be|sound) less formal", "(don't|do not) be so formal", "(be|talk) more casual"],
         Change(key: .formality, delta: -1, label: "asked for a more casual tone")),
        (["be more formal", "be (professional|more professional)", "(talk|sound) more formal"],
         Change(key: .formality, delta: 1, label: "asked for a more formal tone")),
    ]

    private static let sentences: [String: Change] = {
        var out: [String: Change] = [:]
        for (templates, change) in reactions { for t in templates { for s in Template.expand(t) { out[s] = change } } }
        return out
    }()

    /// The change this utterance asks for, or nil.
    public static func reaction(_ text: String) -> Change? {
        var words = Template.words(text)
        while let f = words.first, LocalCommand.around.contains(f) { words.removeFirst() }
        while let l = words.last, LocalCommand.around.contains(l) { words.removeLast() }
        guard !words.isEmpty else { return nil }
        return sentences[words.joined(separator: " ")]
    }

    /// Learn from an utterance. Returns the label of what changed, or nil when nothing did.
    @discardableResult
    public mutating func learn(from text: String, now: Date = Date()) -> String? {
        guard let change = Self.reaction(text) else { return nil }
        if change.key == .humor, change.delta > 0, change.label == "enjoyed a joke" {
            if let last = lastLaugh, now.timeIntervalSince(last) < Self.laughEvery { return nil }
            lastLaugh = now
        }
        let before = value(change.key)
        let after = max(-Self.limit, min(Self.limit, before + change.delta))
        guard after != before else { return nil }
        set(change.key, after)
        history.append(Change(key: change.key, delta: after - before, label: change.label))
        learned.append(change.label)
        if learned.count > Self.keepLabels { learned.removeFirst(learned.count - Self.keepLabels) }
        if history.count > Self.keepLabels { history.removeFirst(history.count - Self.keepLabels) }
        return change.label
    }

    /// "Forget that": undo the last change. Returns its label.
    @discardableResult
    public mutating func forgetLast() -> String? {
        guard let last = history.popLast() else { return nil }
        set(last.key, value(last.key) - last.delta)
        if let i = learned.lastIndex(of: last.label) { learned.remove(at: i) }
        return last.label
    }

    public var isEmpty: Bool { humor == 0 && length == 0 && formality == 0 }

    /// "shorter replies, more humour": the profile for menus, empty when there is none.
    public var summary: String {
        var parts: [String] = []
        switch length { case ..<(-1): parts.append("very short replies"); case -1: parts.append("shorter replies")
        case 1: parts.append("more detail"); case 2...: parts.append("fuller explanations"); default: break }
        switch humor { case ..<(-1): parts.append("no jokes"); case -1: parts.append("fewer jokes")
        case 1: parts.append("more humour"); case 2...: parts.append("lots of humour"); default: break }
        switch formality { case ..<0: parts.append("casual"); case 1...: parts.append("formal"); default: break }
        return parts.joined(separator: ", ")
    }

    private func value(_ k: Key) -> Int { k == .humor ? humor : k == .length ? length : formality }
    private mutating func set(_ k: Key, _ v: Int) {
        switch k { case .humor: humor = v; case .length: length = v; case .formality: formality = v }
    }

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// Which personality to write back to parlar's config at launch: the one saved in Nova's settings,
/// only when the config has none (rewritten or new). A preset in the config always wins.
public enum PersonaRestore {
    public static func toWrite(config: String, saved: String) -> String? {
        guard LocalCommand.personas.contains(saved), saved != "neutral" else { return nil }
        let hasLine = config.components(separatedBy: "\n").contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("persona") }
        return hasLine ? nil : saved
    }
}
