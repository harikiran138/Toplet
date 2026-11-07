import Foundation

/// What a finished spoken turn is for. Nova uses it only to answer status questions on the spot
/// and to label the timing record; your words still go to Claude through parlar unchanged.
public enum Intent: String, Codable, Sendable, CaseIterable {
    case statusQuestion, cancel, correction, question, instruction, acknowledgement, greeting, fragment, smallTalk

    /// Verbs that start a request for work. "Can you <verb>" and "<verb> ..." are instructions.
    static let actionVerbs = ["fix", "add", "make", "build", "create", "run", "check", "update", "change", "remove", "delete", "write",
                              "open", "move", "rename", "test", "deploy", "commit", "push", "implement", "improve", "install", "set up",
                              "setup", "refactor", "debug", "investigate", "review", "audit", "design", "generate", "convert", "migrate",
                              "clean up", "find", "show", "look into", "start", "stop", "connect", "configure", "upgrade", "optimize",
                              "summarize", "draft", "prepare", "send", "schedule", "back up", "backup", "organize", "analyze", "research"]
    static var verbPattern: String { actionVerbs.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") }

    public static func of(_ raw: String) -> Intent {
        let text = clean(raw)
        let words = text.split(separator: " ")
        guard !words.isEmpty else { return .fragment }
        func starts(_ patterns: [String]) -> Bool { patterns.contains { text.range(of: "^(\($0))\\b", options: .regularExpression) != nil } }
        func has(_ patterns: [String]) -> Bool { patterns.contains { text.range(of: $0, options: .regularExpression) != nil } }

        // Trailing "and", "so", "um": the sentence was not finished.
        if text.range(of: "\\b(and|so|but|or|um|uh|like|because|then|the|a|to)$", options: .regularExpression) != nil, words.count < 25 { return .fragment }
        if starts(["stop", "cancel", "abort", "never ?mind", "forget it", "hold on,? stop"]) || has(["\\bstop (that|it|working|the task)\\b", "\\bcancel (that|it|the task)\\b"]) { return .cancel }
        if has(["what('s| is) (the )?status", "^status\\b", "how('s| is) it going", "how (are|is) (it|things|the work) (going|coming)",
                "what are you (doing|working on|up to)", "what is claude (doing|working on)", "are you (done|finished)", "is it (done|finished|ready)",
                "where are (we|you)( at)?", "how far (along )?(are|is)", "(any )?progress\\b", "what('s| is) happening", "what did you (find|change)",
                "how long (will|is) (it|this)"]) { return .statusQuestion }
        if starts(["no,? i meant", "i meant", "actually,?", "sorry,? i meant", "scratch that", "not that", "no wait", "wait,? no", "i mean"]) { return .correction }
        if starts(["hi", "hello", "hey( nova| claude)?$", "good (morning|afternoon|evening)"]) && words.count <= 4 { return .greeting }
        if words.count <= 3, starts(["ok(ay)?", "thanks?( you)?", "got it", "cool", "great", "nice", "yes", "yeah", "yep", "no", "nope", "sure", "fine", "alright", "right", "perfect", "sounds good"]) { return .acknowledgement }
        if starts(["(can|could|would|will) you (please |also |just )?(\(verbPattern))", "(i|we) (want|need) (you )?to (\(verbPattern))", "(i|we)'?d like (you )?to (\(verbPattern))",
                   "(please |also |now )?(\(verbPattern)) .{8,}"]) { return .instruction }
        if text.hasSuffix("?") || starts(["what", "why", "how", "when", "where", "which", "who", "is", "are", "do", "does", "did", "can", "could", "should", "will", "would", "have", "has"]) { return .question }
        if starts(["please", "\(verbPattern)", "look", "go", "try", "use", "let's", "lets", "i want", "i need", "we need"]) { return .instruction }
        if words.count <= 2 { return .fragment }
        return .smallTalk
    }

    /// Lower case, fillers out ("um", "uh", "you know"), one space between words.
    static func clean(_ raw: String) -> String {
        var t = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let keepQuestion = t.hasSuffix("?")
        t = t.replacingOccurrences(of: "[.!,;:]+$", with: "", options: .regularExpression)
        // Speech recognition mishears the wake word ("no va", "at last"), so those count as Nova too.
        t = t.replacingOccurrences(of: "^((hey|hi|ok|okay) )?(nova|no va|noah|atlas|at last|claude)[, ]+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "^(um+|uh+|er+|hmm+|so|okay so|ok so|well|then|and)[, ]+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\b(um+|uh+|er+|you know)\\b", with: " ", options: .regularExpression)
        // A word said twice in a row ("the the", "right, right") is a stumble, not two words.
        t = t.replacingOccurrences(of: "\\b([a-z']+)[, ]+\\1\\b", with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if keepQuestion && !t.hasSuffix("?") { t += "?" }
        return t
    }

    /// The request in a few clean words, for a task title: politeness and wake words off, first letter up.
    public static func workTitle(of raw: String, limit: Int = 80) -> String {
        var t = clean(raw)
        t = t.replacingOccurrences(of: "^((can|could|would|will) you|(i|we)'?d like you to|(i|we) (want|need) you to|(i|we) (want|need) to|please)( (please|also|just))?[, ]+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "[?.!]+$", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        guard let first = t.first else { return "" }
        t = first.uppercased() + t.dropFirst()
        return t.count > limit ? String(t.prefix(limit - 1)) + "…" : t
    }
}
