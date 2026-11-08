import Foundation
import NovaCore

/// Observer mode: Nova reads a Claude Code session's transcript
/// (`~/.claude/projects/<folder>/<session id>.jsonl`) to show what the session is doing. It is
/// strictly read-only. Reading a transcript gives no control over the session: Nova cannot
/// answer its permission prompts or type into it. The transcript format is internal to Claude
/// Code, so the parser takes only the fields it knows and skips anything else.
public enum TranscriptLocator {
    public static var projectsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
    }

    public static func find(session: String, root: URL = projectsRoot) -> URL? {
        guard isSafeID(session) else { return nil }
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        for folder in folders {
            let candidate = folder.appendingPathComponent("\(session).jsonl")
            if fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    /// Session ids are UUIDs; anything else is refused so an id can never walk out of the folder.
    static func isSafeID(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isHexDigit || $0 == "-" }
    }
}

/// What Nova takes from one transcript line.
public enum TranscriptEvent: Equatable, Sendable {
    case title(String)
    case context(cwd: String?, branch: String?)
    case toolUse(id: String, name: String, summary: String)
    case toolResult(id: String, isError: Bool)
    case plan(PlanUpdate)
    case assistantText(String)
    /// You asked for something: typed, queued while Claude worked, or spoken (`viaVoice`).
    case prompt(text: String, viaVoice: Bool, at: Date?)
    /// The moment Claude Code actually received a spoken utterance (parlar delivers it at a hook).
    case voiceDelivered(text: String, at: Date?)
    /// Claude spoke through parlar's say tool.
    case said(text: String, at: Date?)
    /// The text a tool returned (the first part), for test results and errors.
    case toolOutput(id: String, text: String)
    /// Claude finished its turn (the Stop hook ran).
    case turnEnded(at: Date?)
    /// A tool call started (`started`) or finished, at transcript time: for the reply-time breakdown.
    case toolTimed(id: String, started: Bool, at: Date?)
    /// Claude Code couldn't get an answer from the API (usage limit, network): its own error line.
    case apiError(String)
}

/// One call to a plan tool: the desktop app's `update_plan`, or Claude Code's `TodoWrite`.
public struct PlanUpdate: Equatable, Sendable {
    public var items: [PlanStep]?
    public var advance = false
    public var done: [Int] = []
    public var start: Int?

    public init(items: [PlanStep]? = nil, advance: Bool = false, done: [Int] = [], start: Int? = nil) {
        self.items = items
        self.advance = advance
        self.done = done
        self.start = start
    }

    /// Applies this update to the current steps. `items` replaces the list; `advance`, `done`
    /// and `start` move it along (1-based indexes for done and start).
    public func applied(to previous: [PlanStep]) -> [PlanStep] {
        if let items { return items }
        var list = previous
        func finish(_ i: Int) { if list.indices.contains(i) { list[i].status = .completed } }
        if advance {
            if let current = list.firstIndex(where: { $0.status == .inProgress }) { finish(current) }
            if let next = list.firstIndex(where: { $0.status == .pending }) { list[next].status = .inProgress }
        }
        for n in done { finish(n - 1) }
        if let start, list.indices.contains(start - 1) { list[start - 1].status = .inProgress }
        return list
    }
}

public enum TranscriptParser {
    public static func parse(line: String) -> [TranscriptEvent] {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var events: [TranscriptEvent] = []
        let type = object["type"] as? String

        let at = (object["timestamp"] as? String).flatMap(parseDate)
        if type == "system", object["subtype"] as? String == "stop_hook_summary" { return [.turnEnded(at: at)] }
        if type == "attachment", let a = object["attachment"] as? [String: Any] {
            switch a["type"] as? String {
            case "hook_additional_context":
                // parlar hands a spoken line over as "[voice u12] what was said (Reply out loud …)".
                let lines = (a["content"] as? [String]) ?? []
                return lines.compactMap { line in
                    guard let text = voiceText(line) else { return nil }
                    return .voiceDelivered(text: text, at: at)
                }
            case "queued_command":
                guard let prompt = a["prompt"] as? String, !prompt.hasPrefix("<"),
                      (a["origin"] as? [String: Any])?["kind"] as? String == "human" else { return [] }
                return [.prompt(text: prompt, viaVoice: false, at: at)]
            default:
                return []
            }
        }
        if type == "custom-title", let title = object["customTitle"] as? String, !title.isEmpty {
            return [.title(title)]
        }
        if let cwd = object["cwd"] as? String {
            events.append(.context(cwd: cwd, branch: object["gitBranch"] as? String))
        }
        // A typed prompt: a plain user message that is not tooling or a system note.
        if type == "user", object["isMeta"] as? Bool != true, let message = object["message"] as? [String: Any] {
            let content = message["content"]
            let text = (content as? String) ?? ((content as? [[String: Any]])?.first(where: { $0["type"] as? String == "text" })?["text"] as? String)
            // parlar waking an idle session: a task notification carrying the spoken line.
            if let text, text.contains("spoke to you by voice"), let spoken = voiceText(text) {
                return [.voiceDelivered(text: spoken, at: at)]
            }
            if let text, !text.isEmpty, !text.hasPrefix("<"), !(content is [[String: Any]] && ((content as? [[String: Any]]) ?? []).contains { $0["type"] as? String == "tool_result" }) {
                if let spoken = voiceText(text) { events.append(.prompt(text: spoken, viaVoice: true, at: at)) } else { events.append(.prompt(text: text, viaVoice: false, at: at)) }
            }
        }
        guard type == "assistant" || type == "user",
              let message = object["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]] else { return events }
        // Claude Code writes an API failure as an assistant line marked isApiErrorMessage
        if type == "assistant", object["isApiErrorMessage"] as? Bool == true {
            let text = content.compactMap { $0["text"] as? String }.joined(separator: " ")
            return events + [.apiError(text)]
        }

        for block in content {
            switch block["type"] as? String {
            case "tool_use":
                guard let id = block["id"] as? String, let name = block["name"] as? String else { continue }
                let input = block["input"] as? [String: Any] ?? [:]
                events.append(.toolUse(id: id, name: displayName(name), summary: summary(name: name, input: input)))
                if at != nil { events.append(.toolTimed(id: id, started: true, at: at)) }
                if displayName(name) == "say", let spoken = input["text"] as? String { events.append(.said(text: spoken, at: at)) }
                if let plan = planUpdate(name: name, input: input) { events.append(.plan(plan)) }
            case "tool_result":
                guard let id = block["tool_use_id"] as? String else { continue }
                events.append(.toolResult(id: id, isError: block["is_error"] as? Bool ?? false))
                if at != nil { events.append(.toolTimed(id: id, started: false, at: at)) }
                let output = (block["content"] as? String) ?? ((block["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? "")
                if !output.isEmpty { events.append(.toolOutput(id: id, text: String(output.suffix(600)))) }
            case "text" where type == "assistant":
                if let text = block["text"] as? String, !text.isEmpty { events.append(.assistantText(text)) }
            default:
                continue
            }
        }
        return events
    }

    nonisolated(unsafe) static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) static let isoPlain = ISO8601DateFormatter()

    static func parseDate(_ s: String) -> Date? { isoFractional.date(from: s) ?? isoPlain.date(from: s) }

    /// The spoken line in parlar's hand-over text, wherever "[voice uN]" appears:
    /// "[voice u12] okay what next (Reply out loud …)" or, when parlar wakes an idle session,
    /// "…The user spoke to you by voice: [voice u203] Can you … ?\n(heard: …)" → the words only.
    public static func voiceText(_ line: String) -> String? {
        guard let open = line.range(of: "[voice"), let close = line.range(of: "]", range: open.upperBound..<line.endIndex) else { return nil }
        var text = String(line[close.upperBound...])
        if let end = text.firstIndex(of: "\n") { text = String(text[..<end]) }
        for marker in [" (Reply out loud", " (heard:"] {
            if let note = text.range(of: marker) { text = String(text[..<note.lowerBound]) }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// `mcp__server__tool` reads as `tool`.
    public static func displayName(_ name: String) -> String {
        guard name.hasPrefix("mcp__") else { return name }
        return name.components(separatedBy: "__").last ?? name
    }

    /// A short label for a tool call: what it touched, never its full input.
    static func summary(name: String, input: [String: Any]) -> String {
        if let description = input["description"] as? String, !description.isEmpty { return String(description.prefix(80)) }
        if let path = (input["file_path"] ?? input["notebook_path"] ?? input["path"]) as? String { return (path as NSString).lastPathComponent }
        if let pattern = input["pattern"] as? String { return String(pattern.prefix(60)) }
        if let skill = input["skill"] as? String { return skill }
        return displayName(name)
    }

    static func planUpdate(name: String, input: [String: Any]) -> PlanUpdate? {
        if name == "TodoWrite", let todos = input["todos"] as? [[String: Any]] {
            return PlanUpdate(items: steps(todos))
        }
        guard name.hasSuffix("update_plan") else { return nil }
        return PlanUpdate(
            items: (input["items"] as? [[String: Any]]).map(steps),
            advance: input["advance"] as? Bool ?? false,
            done: input["done"] as? [Int] ?? [],
            start: input["start"] as? Int
        )
    }

    static func steps(_ raw: [[String: Any]]) -> [PlanStep] {
        raw.compactMap { item in
            guard let content = item["content"] as? String else { return nil }
            let status = PlanStep.Status(rawValue: item["status"] as? String ?? "pending") ?? .pending
            return PlanStep(content: content, status: status)
        }
    }
}

/// Reads lines appended to a transcript since the last call. The first read starts near the
/// end (the last 256 KB), so opening a long session does not parse its whole history.
public final class TranscriptTailer {
    public let url: URL
    private var offset: UInt64?
    private var carry = Data()

    public static let initialWindow: UInt64 = 256 * 1024

    public init(url: URL) {
        self.url = url
    }

    public func readNewLines() -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        var start: UInt64
        var skipFirst = false
        if let offset {
            start = offset
            if size < offset { start = 0; carry.removeAll() } // truncated or replaced
        } else {
            start = size > Self.initialWindow ? size - Self.initialWindow : 0
            skipFirst = start > 0 // the window may begin mid-line
        }
        guard size > start else { offset = size; return [] }
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        offset = start + UInt64(data.count)

        var buffer = carry + data
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            if skipFirst { skipFirst = false; continue }
            if !line.isEmpty { lines.append(line) }
        }
        carry = buffer
        return lines
    }
}
