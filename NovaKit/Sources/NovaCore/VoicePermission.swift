import Foundation

/// Permission tiers for tool calls that a spoken request started, and the "taint" that outside
/// content leaves on the rest of a turn. Pure rules, no I/O: Nova's approval dialog and Toplet's
/// ApprovalBroker both call them. Starts in shadow mode: decisions are logged, nothing is blocked.
///
/// Adapted from jarvis-assistant-vocal by sosoj92 (https://github.com/sosoj92/jarvis-assistant-vocal,
/// MIT License, Copyright (c) 2026 sosoj92): `core/registre.py` (tiers N1/N2/N3, external-content
/// taint, `confirmation_requise`) and `core/confirmation_vocale.py` (`interpreter_confirmation`,
/// strict mode), moved from that project's own tools to Claude Code's and from French to English.
public enum VoicePermission {
    public enum Tier: String, Codable, Sendable, Comparable {
        /// Reads and bookkeeping: never asked.
        case safe
        /// Changes something that can be undone (edit a file in the project, run a build).
        case sensitive
        /// Leaves the machine or cannot be undone: always a spoken, strict yes.
        case critical

        private var rank: Int { [.safe: 0, .sensitive: 1, .critical: 2][self] ?? 1 }
        public static func < (a: Tier, b: Tier) -> Bool { a.rank < b.rank }
    }

    public enum Origin: String, Codable, Sendable { case voice, typed }

    public enum Decision: String, Codable, Sendable {
        case allow
        /// An ordinary yes (tap, or "yes").
        case ask
        /// A spoken yes read in strict mode: no conditions, no questions, no hedges.
        case askStrictSpoken
    }

    public struct Verdict: Equatable, Sendable {
        public var tier: Tier
        public var decision: Decision
        public var reason: String
    }

    /// Tools whose result is text written by others (pages, search results, mail, chat): reading
    /// one taints the rest of the turn. Lowercased name fragments; MCP tools match by fragment.
    static let externalSources = ["webfetch", "websearch", "get_page_text", "read_page", "read_network_requests",
                                  "web_fetch", "fetch", "search", "email", "gmail", "slack", "inbox", "messages", "mail"]
    /// Reads with no effect: allowed even after outside content.
    static let safeReads: Set<String> = ["read", "grep", "glob", "ls", "notebookread", "todowrite", "todoread", "update_plan",
                                         "toolsearch", "bashoutput", "taskoutput", "tasklist", "taskget", "listmcpresourcestool"]
    /// Name fragments of tools that send, publish, pay or delete.
    static let criticalTools = ["send", "post", "publish", "delete", "remove", "purchase", "pay", "transfer", "deploy",
                                "merge", "push", "submit", "approve", "invite", "create_pr", "rollback", "promote"]
    /// Shell commands that leave the machine or cannot be undone.
    static let criticalCommands: [String] = [
        #"\brm\s+-[a-z]*[rf]"#, #"\bgit\s+push\b"#, #"\bgit\s+reset\s+--hard\b"#, #"\bgit\s+clean\s+-[a-z]*f"#,
        #"\bgit\s+branch\s+-D\b"#, #"\bsudo\b"#, #"\b(curl|wget)\b[^|]*\|\s*(sh|bash|zsh)\b"#, #"\bdrop\s+(table|database)\b"#,
        #"\btruncate\s+table\b"#, #"\bkubectl\s+delete\b"#, #"\bterraform\s+(apply|destroy)\b"#, #"\bnpm\s+publish\b"#,
        #"\bgh\s+(pr\s+(create|merge)|release\s+create|repo\s+delete)\b"#, #"\bssh\b"#, #"\bscp\b"#, #"\brsync\b.*:"#,
        #"\blaunchctl\b"#, #"\bkillall\b"#, #"\bshutdown\b"#, #"\bdiskutil\s+erase"#, #"\bmkfs\b"#, #">\s*/dev/"#,
    ]

    /// The tier of one call. `command` is the shell command for Bash, else the call's short summary.
    public static func tier(tool: String, command: String = "") -> Tier {
        let name = tool.lowercased()
        let bare = name.split(separator: "_").last.map(String.init) ?? name
        if safeReads.contains(name) || safeReads.contains(bare) { return .safe }
        if name == "bash" {
            let c = command.lowercased()
            if criticalCommands.contains(where: { c.range(of: $0, options: .regularExpression) != nil }) { return .critical }
            return .sensitive
        }
        if isExternalSource(tool) { return .safe }  // reading it is harmless; the taint is what matters
        if name.hasPrefix("mcp__"), criticalTools.contains(where: { name.contains($0) }) { return .critical }
        return .sensitive
    }

    public static func isExternalSource(_ tool: String) -> Bool {
        let name = tool.lowercased()
        if name == "webfetch" || name == "websearch" { return true }
        return name.hasPrefix("mcp__") && externalSources.contains(where: { name.contains($0) })
            && !criticalTools.contains(where: { name.contains($0) })
    }

    /// What a call needs. `tainted`: outside content was read earlier in this turn.
    public static func decide(tool: String, command: String = "", origin: Origin, tainted: Bool) -> Verdict {
        let t = tier(tool: tool, command: command)
        // a safe read is allowed even after outside content (as LECTURES_SURES)
        if t == .safe { return Verdict(tier: t, decision: .allow, reason: "a read") }
        if t == .critical {
            return origin == .voice || tainted
                ? Verdict(tier: t, decision: .askStrictSpoken, reason: tainted ? "cannot be undone, after outside content" : "cannot be undone, started by voice")
                : Verdict(tier: t, decision: .ask, reason: "cannot be undone")
        }
        if tainted { return Verdict(tier: t, decision: .ask, reason: "changes something after outside content was read") }
        return Verdict(tier: t, decision: .allow, reason: "an ordinary change")
    }

    // MARK: Strict spoken yes (from confirmation_vocale.py)

    public enum Answer: String, Sendable { case yes, no }

    static let agreements: Set<String> = ["yes", "yeah", "yep", "yup", "ok", "okay", "confirm", "confirmed", "sure", "go", "approve", "approved", "proceed", "correct"]
    static let agreementPhrases = ["go ahead", "do it", "of course", "that's fine", "sounds good"]
    static let negations: Set<String> = ["no", "nope", "nah", "not", "don't", "dont", "never", "cancel", "stop", "wait", "abort", "nothing"]
    static let negationPhrases = ["hold on", "not yet", "later", "never mind", "i don't know", "not sure"]
    /// Strict mode: a condition or a delay is not a plain yes ("yes, but cc Mary").
    static let restrictions: Set<String> = ["but", "except", "unless", "instead", "first", "after", "before", "if", "only", "and"]
    static let questions: Set<String> = ["what", "how", "why", "which", "who"]
    /// Strict mode: only these words may surround a yes; any other word may carry a request.
    static let strictVocabulary: Set<String> = agreements.union(["go", "ahead", "do", "it", "please", "nova", "jarvis", "atlas",
                                                                 "thanks", "thank", "you", "now", "absolutely", "definitely",
                                                                 "exactly", "fine", "that's", "sounds", "good", "of", "course", "i"])
    /// Words weak enough to be a yes normally but not for a critical action.
    static let weakAgreements: Set<String> = ["go", "sure", "ok", "okay"]

    /// A spoken answer to "shall I?". Empty or doubtful answers are no. `strict` for critical calls.
    public static func interpret(_ text: String, strict: Bool) -> Answer {
        let plain = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let words = plain.split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
        guard !words.isEmpty else { return .no }
        let joined = " " + words.joined(separator: " ") + " "
        let set = Set(words)
        if !set.isDisjoint(with: negations) || negationPhrases.contains(where: { joined.contains(" \($0) ") }) { return .no }
        if strict {
            if !set.isDisjoint(with: restrictions) { return .no }
            if plain.trimmingCharacters(in: .whitespaces).hasSuffix("?") || !set.isDisjoint(with: questions) { return .no }
            if !set.subtracting(strictVocabulary).isEmpty { return .no }
            let strong = agreements.subtracting(weakAgreements)
            let yes = !set.isDisjoint(with: strong) || ["go ahead", "do it"].contains(where: { joined.contains(" \($0) ") })
            return yes ? .yes : .no
        }
        let yes = !set.isDisjoint(with: agreements) || agreementPhrases.contains(where: { joined.contains(" \($0) ") })
        return yes ? .yes : .no
    }
}
