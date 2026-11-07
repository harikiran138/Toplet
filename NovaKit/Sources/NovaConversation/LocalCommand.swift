import Foundation

/// Spoken commands Nova handles itself, at once, without waiting for Claude: quiet mode, muting the
/// mic, repeating Claude's last line. A command fires only when the whole utterance is one of its
/// sentences, so a real instruction that merely contains the words never does. parlar still hands
/// the words to Claude as before.
///
/// Sentences are written in the template syntax of HassIL, Home Assistant's intent matcher
/// (https://github.com/OHF-Voice/hassil, Apache-2.0, docs/template_syntax.md): `(a|b)` picks one
/// alternative, `[a]` is optional, and groups nest. Only that subset is ported; HassIL's lists,
/// rules, permutations and in-word groups (`light[s]`) are not needed here. As `hassil.sample`
/// does, each template is expanded into every sentence it allows, and an utterance matches when it
/// is one of them.
public enum LocalCommand: String, CaseIterable, Sendable {
    case quietOn, quietOff, mute, repeatLast
    /// Voice personality presets (parlar's `[voice] persona`).
    case personaConcise, personaButler, personaCoach, personaNeutral, personaFriend, personaWitty
    /// The learned style (`StyleProfile`): undo the last change, or clear it.
    case styleForget, styleReset

    public static let templates: [LocalCommand: [String]] = [
        .quietOn: ["[turn] quiet mode on", "turn on quiet mode", "[switch to] captions only", "(be|go) quiet [mode]"],
        .quietOff: ["[turn] quiet mode off", "turn off quiet mode", "(talk|speak) (to me|out loud) again", "voice on"],
        .mute: ["mute [the] (mic|microphone)", "mute yourself", "mute"],
        .repeatLast: ["what did you (say|just say)", "say that again", "repeat (that|yourself|the last [thing])", "come again"],
        .personaConcise: ["(switch to|use) concise [mode|personality|voice]", "be (more concise|brief|briefer)", "keep it short"],
        .personaButler: ["(switch to|use) butler [mode|personality|voice]", "talk like a butler"],
        .personaCoach: ["(switch to|use) coach [mode|personality|voice]", "talk like a coach"],
        .personaFriend: ["(switch to|use) friend[ly] [mode|personality|voice]", "be (my friend|friendly|more friendly)", "talk like a friend"],
        .personaWitty: ["(switch to|use) (witty|funny) [mode|personality|voice]", "be (witty|funny|funnier)"],
        .styleForget: ["forget that", "forget (the|that) last (thing|change)", "undo that [style] change"],
        .styleReset: ["reset (my|your|the) style", "forget my style", "clear (my|your|the) style"],
        .personaNeutral: ["(switch to|use) (neutral|normal) [mode|personality|voice]", "(talk|speak) normally [again]", "drop the personality"],
    ]

    /// The parlar preset a persona command picks, else nil.
    public var persona: String? {
        switch self {
        case .personaConcise: return "concise"
        case .personaButler: return "butler"
        case .personaCoach: return "coach"
        case .personaNeutral: return "neutral"
        case .personaFriend: return "friend"
        case .personaWitty: return "witty"
        default: return nil
        }
    }

    /// parlar's voice personality presets, in the order the pickers show them.
    public static let personas = ["neutral", "concise", "butler", "coach", "friend", "witty"]

    /// `[voice] persona` in parlar's config.toml text, or "neutral" when it is not set.
    public static func persona(inConfig config: String) -> String {
        var inVoice = false
        for raw in config.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { inVoice = line == "[voice]"; continue }
            guard inVoice, line.hasPrefix("persona"), let eq = line.firstIndex(of: "=") else { continue }
            let value = line[line.index(after: eq)...].split(separator: "#").first.map(String.init) ?? ""
            let name = value.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")).lowercased()
            return personas.contains(name) ? name : "neutral"
        }
        return "neutral"
    }

    /// parlar's config.toml with `[voice] persona` set to `preset`; every other line kept.
    public static func setting(persona preset: String, in config: String) -> String {
        var lines = config.isEmpty ? [] : config.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        let entry = "persona = \"\(preset)\""
        guard let voice = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[voice]" }) else {
            return (lines + (lines.isEmpty ? [] : [""]) + ["[voice]", entry]).joined(separator: "\n") + "\n"
        }
        var end = voice + 1
        while end < lines.count, !lines[end].trimmingCharacters(in: .whitespaces).hasPrefix("[") { end += 1 }
        if let i = (voice + 1 ..< end).first(where: { lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("persona") }) {
            lines[i] = entry
        } else {
            lines.insert(entry, at: voice + 1)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Courtesy words and fillers around a command ("please", "Nova", "um"): dropped before matching.
    static let around: Set<String> = ["please", "nova", "atlas", "jarvis", "hey", "um", "uh", "okay", "ok", "now", "thanks"]

    private static let sentences: [String: LocalCommand] = {
        var out: [String: LocalCommand] = [:]
        for (command, list) in templates {
            for t in list { for s in Template.expand(t) { out[s] = command } }
        }
        return out
    }()

    /// The command this utterance is, or nil.
    public static func match(_ text: String) -> LocalCommand? {
        var words = Template.words(text)
        while let f = words.first, around.contains(f) { words.removeFirst() }
        while let l = words.last, around.contains(l) { words.removeLast() }
        guard !words.isEmpty else { return nil }
        return sentences[words.joined(separator: " ")]
    }
}

/// The ported subset of HassIL's template syntax: alternatives `(a|b)` and optionals `[a]`, nested.
public enum Template {
    /// Every sentence the template allows, normalized as `words` does.
    public static func expand(_ template: String) -> [String] {
        var i = template.startIndex
        let alternatives = parse(template, &i, until: nil)
        return Array(Set(alternatives.map { words($0).joined(separator: " ") })).sorted()
    }

    /// Lowercase words without punctuation; apostrophes stay inside words.
    public static func words(_ text: String) -> [String] {
        text.lowercased()
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    /// The alternatives of a sequence up to `until` (`)` or `]`), each fully expanded.
    private static func parse(_ t: String, _ i: inout String.Index, until close: Character?) -> [String] {
        var alternatives: [String] = []
        var current: [String] = [""]
        while i < t.endIndex {
            let c = t[i]
            if c == close { t.formIndex(after: &i); break }
            t.formIndex(after: &i)
            switch c {
            case "(", "[":
                var inner = parse(t, &i, until: c == "(" ? ")" : "]")
                if c == "[" { inner.append("") }
                current = current.flatMap { head in inner.map { head + " " + $0 + " " } }
            case "|":
                alternatives += current
                current = [""]
            default:
                current = current.map { $0 + String(c) }
            }
        }
        return alternatives + current
    }
}
