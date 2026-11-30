import CryptoKit
import Foundation
import NovaCore

/// Managed mode: a Claude Code session Nova starts and drives itself, through Claude Code's
/// official headless mode (`claude -p --output-format stream-json`). Unlike an observed session,
/// Nova owns this one, so it can show Claude's permission requests as approval dialogs.
///
/// How approvals work: in headless mode Claude Code refuses any tool call that would need a
/// prompt and lists the refusals in its final `result` message (`permission_denials`). Nova
/// shows them; when you allow them, Nova resumes the same session (`--resume`) with exactly
/// those calls permitted (`--allowedTools`; a shell command is allowed as that exact command
/// only) and asks Claude to carry on. Nothing is allowed that you did not see.
///
/// Managed sessions load no settings files by default (`--setting-sources ""`) and no MCP
/// servers (`--strict-mcp-config`): your personal hooks wait for a terminal and would hang a
/// headless session, and a folder's own `.claude/settings*.json` or `.mcp.json` can run
/// commands. A folder's settings load only after you agree to what they contain.
@MainActor
public final class ManagedSession: ObservableObject {
    public struct Line: Identifiable, Equatable, Sendable {
        public enum Kind: Sendable { case you, claude, tool, toolFailed, note, error }
        public let id = UUID()
        public let kind: Kind
        public let text: String
    }

    /// One tool call Claude Code refused, waiting for your decision.
    public struct Denial: Identifiable, Equatable, Sendable {
        public let id: String
        public let tool: String
        public let detail: String
        /// The narrowest `--allowedTools` rule for this call; nil when it cannot be narrowed safely
        /// (then it is not offered for approval).
        public let rule: String?
        /// True when the rule allows the whole tool for the next turn, not just this call.
        public let isWholeTool: Bool
        /// What the rule covers when that is wider than this one call (shown in the dialog).
        public let scopeNote: String?

        public init(id: String, tool: String, detail: String, rule: String?, isWholeTool: Bool = false, scopeNote: String? = nil) {
            self.id = id
            self.tool = tool
            self.detail = detail
            self.rule = rule
            self.isWholeTool = isWholeTool
            self.scopeNote = scopeNote
        }
    }

    /// What a folder's own Claude configuration would do, shown before it is loaded.
    public struct FolderConfig: Equatable, Sendable {
        public var files: [String] = []
        public var hookCount = 0
        public var allowRules: [String] = []
        public var mcpServers: [String] = []
        /// Settings keys outside the known-safe list (they can run code or change permissions).
        public var otherKeys: [String] = []
        /// A fingerprint of the files' contents, to notice a change after you agreed.
        public var fingerprint = ""
        public var isEmpty: Bool { files.isEmpty }
    }

    /// Settings keys that cannot run code or widen permissions. Everything else is listed for you.
    nonisolated static let safeSettingsKeys: Set<String> = ["$schema", "model", "theme", "outputStyle", "includeCoAuthoredBy", "cleanupPeriodDays", "language", "spinnerTipsEnabled"]

    @Published public private(set) var folder: URL?
    @Published public var model: String = "" // "" = the account's default
    @Published public private(set) var sessionID: String?
    @Published public private(set) var isRunning = false
    @Published public private(set) var lines: [Line] = []
    @Published public internal(set) var pending: [Denial] = []
    @Published public private(set) var totalCost: Double = 0
    @Published public internal(set) var claudeBinary: URL? // internal(set): the self-test points it at a fake claude
    /// The chosen folder's own Claude configuration, if it has any.
    @Published public private(set) var folderConfig = FolderConfig()
    /// Load the folder's settings and MCP servers. Off until you agree.
    @Published public var trustFolderConfig = false
    /// The fingerprint you agreed to; trust lapses if the files change.
    private var trustedFingerprint: String?
    /// Called when the folder's settings changed after you agreed, so the app can ask again.
    public var onFolderConfigChanged: () -> Void = {}

    /// Records your decision about the folder's settings as they are now.
    public func setTrust(_ trusted: Bool) {
        trustFolderConfig = trusted
        trustedFingerprint = trusted ? folderConfig.fingerprint : nil
    }

    /// How a run of the session ended, for whoever tracks it.
    public struct RunEnd: Equatable, Sendable {
        public let status: Int32
        public let sessionID: String?
        /// What Claude said last, if anything.
        public let lastText: String?
        /// Calls Claude Code refused and is waiting on you for.
        public let denials: [Denial]
    }
    /// Called when Claude's session id is known, at the start of every run (including after an approval).
    public var onSessionStarted: (String) -> Void = { _ in }
    /// Called when a run ends: finished, failed, or stopped by you. Not called for a run that was replaced.
    public var onRunEnded: (RunEnd) -> Void = { _ in }

    public static let lineLimit = 300
    public static let models = ["", "haiku", "sonnet", "opus"]

    private var process: Process?
    private var buffer = Data()
    private var heardSinceStart = false

    /// Where each finished run's timings and cost are appended (never any words); nil records nothing.
    public var metrics: RunMetrics? = RunMetrics(storeURL: RunMetrics.defaultStoreURL)
    /// What the current run has seen so far, for its metrics line.
    struct RunTally {
        var startedAt: Date
        var model = ""
        var toolCalls = 0
        var cost: Double = 0
        var stats: ResultStats?
    }
    var tally: RunTally?

    public init() {
        claudeBinary = ClaudeLocator.locate()
    }

    /// A session set aside so a spoken question could be answered in Nova's own folder. Kept in memory only, and
    /// picked up again when its folder is chosen, so answering a question never costs you a project conversation.
    private var parked: (folder: URL, sessionID: String?, lines: [Line], totalCost: Double)?

    /// Switches folder. `parkingCurrent` sets the session being left aside instead of dropping it;
    /// `resumeParked` (the default) picks a set-aside session up again when its folder is chosen. Trust is never
    /// carried over: a resumed session asks about the folder's settings again.
    public func use(folder: URL, parkingCurrent: Bool = false, resumeParked: Bool = true) {
        guard folder != self.folder else { return }
        stop()
        if parkingCurrent, let leaving = self.folder, sessionID != nil || !lines.isEmpty {
            parked = (leaving, sessionID, lines, totalCost)
        }
        self.folder = folder
        folderConfig = Self.inspect(folder: folder)
        trustFolderConfig = false
        trustedFingerprint = nil
        sessionID = nil
        lines = []
        pending = []
        totalCost = 0
        if let kept = parked, kept.folder.standardizedFileURL == folder.standardizedFileURL {
            parked = nil
            if resumeParked {
                sessionID = kept.sessionID
                lines = kept.lines
                totalCost = kept.totalCost
                note("Back in \(folder.path.folderName). Your earlier session continues with your next message.")
                return
            }
        }
        note("New session in \(folder.path.folderName). Nova starts it when you send the first message.")
    }

    /// Starts a brand-new session with this request. It never resumes an earlier session, so new
    /// work cannot slip into old context. Does nothing while a session is running.
    public func startNew(in folder: URL, prompt: String) {
        guard !isRunning else { return }
        prepareNew(in: folder)
        send(prompt)
    }

    /// A session nobody clicked to start never loads the folder's settings or MCP servers, even when
    /// you trusted them earlier for a session you started yourself.
    func prepareNew(in folder: URL) {
        // Brand-new work never continues a set-aside session.
        if folder != self.folder { use(folder: folder, resumeParked: false) } else { resetSession() }
        setTrust(false)
    }

    func resetSession() {
        sessionID = nil
        lines = []
        pending = []
        totalCost = 0
    }

    /// Sends a message, starting the session on the first one. "switch to Haiku" (or Sonnet,
    /// Opus) changes the model for the following turns instead of going to Claude.
    public func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let asked = ModelSwitch.requested(in: trimmed) {
            model = asked
            note("Model for the next turns: \(asked.capitalized).")
            return
        }
        lines.append(Line(kind: .you, text: trimmed))
        run(prompt: trimmed, allowed: [])
    }

    /// Allows the calls only if they are still exactly the ones the dialog showed. The list can change while a
    /// dialog is open (a voice-opened session ends with its own requests); then nothing is allowed and the
    /// caller shows the new list. Returns whether the shown calls were allowed.
    @discardableResult
    public func approvePending(shown: [Denial]) -> Bool {
        guard !shown.isEmpty, pending == shown else { return false }
        approvePending()
        return true
    }

    /// Refuses the shown calls; a list that changed meanwhile stays pending for its own dialog.
    public func denyPending(shown: [Denial]) {
        guard pending == shown else { return }
        denyPending()
    }

    /// Allows the pending calls that can be allowed narrowly, and asks Claude to continue.
    /// Calls with no safe rule are not allowed; Claude is told to find another way.
    public func approvePending() {
        let all = pending
        guard !all.isEmpty else { return }
        pending = []
        let granted = all.filter { $0.rule != nil }
        let refused = all.filter { $0.rule == nil }
        if !granted.isEmpty { note("Allowed: " + granted.map { "\($0.tool) \($0.detail)" }.joined(separator: "; ")) }
        if !refused.isEmpty { note("Could not be allowed safely: " + refused.map { "\($0.tool) \($0.detail)" }.joined(separator: "; ")) }
        guard !granted.isEmpty else { return }
        var prompt = "The user approved these tool calls you were refused: " + granted.map { "\($0.tool) \($0.detail)" }.joined(separator: "; ") + ". Please retry exactly those and continue the task."
        if !refused.isEmpty { prompt += " These were not approved because they cannot be allowed narrowly; do them another way or ask: " + refused.map(\.detail).joined(separator: "; ") }
        let rules = granted.compactMap(\.rule)
        // The requests are shown when the `result` line is read, a moment before the process exits. An Allow given
        // in that moment waits for the exit and is carried out then (see `finished`), never dropped.
        if isRunning {
            approvedWhileExiting = ApprovedTurn(prompt: prompt, allowed: rules, denials: all.count)
            return
        }
        run(prompt: prompt, allowed: rules)
    }

    /// An approval given while the process that asked was still exiting: the turn to start once it has.
    struct ApprovedTurn: Equatable {
        var prompt: String
        var allowed: [String]
        /// How many calls the exiting run was refused, for its metrics line (`pending` is already empty).
        var denials: Int
    }
    private(set) var approvedWhileExiting: ApprovedTurn?

    /// Reads the folder's `.claude/settings.json`, `.claude/settings.local.json` and `.mcp.json`:
    /// hooks, pre-approved permissions, MCP servers, every other non-safe key, and a fingerprint.
    nonisolated static func inspect(folder: URL) -> FolderConfig {
        var config = FolderConfig()
        var hasher = SHA256()
        func json(_ name: String) -> [String: Any]? {
            let url = folder.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url) else { return nil }
            config.files.append(name)
            hasher.update(data: Data(name.utf8))
            hasher.update(data: data)
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? ["(unreadable JSON)": true]
        }
        for name in [".claude/settings.json", ".claude/settings.local.json"] {
            guard let s = json(name) else { continue }
            if let hooks = s["hooks"] as? [String: Any] {
                config.hookCount += hooks.values.compactMap { $0 as? [[String: Any]] }.flatMap { $0 }.reduce(0) { $0 + (($1["hooks"] as? [Any])?.count ?? 1) }
            }
            config.allowRules += ((s["permissions"] as? [String: Any])?["allow"] as? [String]) ?? []
            for key in s.keys.sorted() where key != "hooks" && !safeSettingsKeys.contains(key) {
                if key == "permissions", let perms = s[key] as? [String: Any] {
                    config.otherKeys += perms.keys.filter { $0 != "allow" }.sorted().map { "permissions.\($0)" }
                } else if !config.otherKeys.contains(key) {
                    config.otherKeys.append(key)
                }
            }
        }
        if let mcp = json(".mcp.json") { config.mcpServers = ((mcp["mcpServers"] as? [String: Any]) ?? [:]).keys.sorted() }
        config.fingerprint = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return config
    }

    public func denyPending() {
        guard !pending.isEmpty else { return }
        note("Not allowed: " + pending.map(\.tool).joined(separator: ", "))
        pending = []
    }

    public func stop() {
        let wasRunning = isRunning
        generation += 1 // anything the old process still reports is ignored
        defer { if wasRunning { onRunEnded(RunEnd(status: 15, sessionID: sessionID, lastText: lastClaudeText, denials: pending)) } }
        if let process, process.isRunning {
            process.terminate()
            // SIGTERM can be ignored; never leave a headless session running unseen.
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        }
        process = nil
        approvedWhileExiting = nil // stopping also cancels an approval that was waiting for the exit
        isRunning = false
        tally = nil // a run you stopped has no result line; it is not recorded
    }

    /// Counts runs, so a late report from a stopped process cannot touch the run that replaced it.
    private var generation = 0

    // MARK: Running claude

    private func run(prompt: String, allowed: [String]) {
        guard !isRunning else { return }
        start(prompt: prompt, allowed: allowed)
    }

    /// Starts one `claude` process for this turn. Returns whether it started; a failure is shown as an error line.
    @discardableResult
    private func start(prompt: String, allowed: [String]) -> Bool {
        guard let folder, let claude = claudeBinary else {
            if claudeBinary == nil { error("Claude Code was not found. Install it, or check ~/.local/bin/claude.") }
            return false
        }
        // Trust covers the settings as you saw them. If they changed since, stop trusting them.
        if trustFolderConfig {
            let now = Self.inspect(folder: folder)
            if now.fingerprint != trustedFingerprint {
                folderConfig = now
                trustFolderConfig = false
                trustedFingerprint = nil
                note("This folder's Claude settings changed since you allowed them, so this turn runs without them.")
                onFolderConfigChanged()
            }
        }
        let built = Self.arguments(prompt: prompt, trustFolder: trustFolderConfig, model: model, sessionID: sessionID, allowed: allowed)
        if built.redactions > 0 {
            note("Nova hid \(built.redactions) secret\(built.redactions == 1 ? "" : "s") (keys, tokens or passwords) before sending this to Claude.")
        }
        let args = built.args

        let p = Process()
        p.executableURL = claude
        p.arguments = args
        p.currentDirectoryURL = folder
        p.standardInput = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        // An app opened from Finder has a bare PATH; Claude's own tools need the usual one.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin", env["PATH"] ?? ""].joined(separator: ":")
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        let errPipe = Pipe()
        p.standardError = errPipe
        let tail = StderrTail()
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil } else { tail.append(chunk) }
        }
        buffer = Data()
        generation += 1
        let mine = generation
        do {
            try p.run()
            process = p
            if !isRunning { isRunning = true }
            heardSinceStart = false
            tally = RunTally(startedAt: Date())
            // One reader, in order, to the end of the pipe. The old handler pair could drop the
            // last line, and the last line is the `result` that carries the permission requests.
            let events = PipeStream.events(of: p, pipe: out)
            Task { @MainActor [weak self] in
                for await event in events {
                    guard let self, self.generation == mine else { return }
                    switch event {
                    case let .data(chunk): self.consume(chunk)
                    case let .exited(status): self.finished(status: status, stderr: tail.text)
                    }
                }
            }
            // A session that says nothing for 45 s is usually held by a macOS prompt.
            DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self, weak p] in
                guard let self, let p, p === self.process, p.isRunning, !self.heardSinceStart else { return }
                self.note("Still waiting for Claude Code. If macOS is showing a permission prompt (files, keychain), answer it.")
            }
            return true
        } catch {
            self.error("Could not start Claude Code: \(error.localizedDescription)")
            return false
        }
    }

    /// Sent with every turn: count repeated work first; past about ten items, split it across helpers
    /// that only read, and keep every edit in the parent, so approvals stay on Nova's own path.
    /// Checked live on 2026-11-17: 30 notes went to three helpers, and the parent merged all 30.
    nonisolated static let workloadHint = "Before work that repeats over many items, count them. Up to about 10 items: do them yourself. "
        + "More than that: split into batches and give each batch to a helper agent (Task tool) that only reads and reports, in one message; "
        + "then merge the reports and check the item count yourself. Make all edits yourself."

    /// The `claude` arguments for one turn. The prompt goes through `SecretRedactor` first, so a key or
    /// password you said or pasted never leaves this Mac; `--allowedTools` rules stay exact.
    nonisolated static func arguments(prompt: String, trustFolder: Bool, model: String, sessionID: String?, allowed: [String]) -> (args: [String], redactions: Int) {
        let safe = SecretRedactor.redact(prompt)
        var args = ["-p", safe.text, "--output-format", "stream-json", "--verbose"]
        // No settings files and no MCP servers unless you agreed to the folder's own.
        args += trustFolder ? ["--setting-sources", "project,local"] : ["--setting-sources", "", "--strict-mcp-config"]
        if !model.isEmpty { args += ["--model", model] }
        // Nova's sessions skip the user's own instruction files, so the size check rides along here.
        args += ["--append-system-prompt", workloadHint]
        if let sessionID { args += ["--resume", sessionID] }
        if !allowed.isEmpty { args += ["--allowedTools"] + allowed }
        return (args, safe.count)
    }

    func finished(status: Int32, stderr: String = "", at now: Date = Date()) {
        process = nil
        let approved = approvedWhileExiting
        approvedWhileExiting = nil
        if let t = tally {
            tally = nil
            metrics?.append(RunRecord.of(startedAt: t.startedAt, endedAt: now, model: t.model.isEmpty ? model : t.model,
                                         cost: t.cost, stats: t.stats, toolCalls: t.toolCalls,
                                         denials: pending.count + (approved?.denials ?? 0), exitStatus: status))
        }
        if status != 0 && status != 15 {
            error("Claude Code stopped with exit code \(status)." + (stderr.isEmpty ? "" : " " + stderr))
        }
        // You already allowed what this run asked for: the same turn carries on, so no end is reported in between
        // and `isRunning` stays true. If the next process cannot start, the turn ends here after all.
        if let approved, start(prompt: approved.prompt, allowed: approved.allowed) { return }
        isRunning = false
        onRunEnded(RunEnd(status: status, sessionID: sessionID, lastText: lastClaudeText, denials: pending))
    }

    private var lastClaudeText: String? { lines.last(where: { $0.kind == .claude })?.text }

    private func consume(_ chunk: Data) {
        heardSinceStart = true
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            for event in StreamParser.parse(line: line, folder: folder) { apply(event) }
        }
    }

    func apply(_ event: StreamParser.Event) {
        switch event {
        case let .started(id, model):
            tally?.model = model
            sessionID = id
            onSessionStarted(id)
            if lines.count <= 2 { note("Claude \(model) is working in \(folder?.path.folderName ?? "the folder").") }
        case let .text(text): append(.claude, text)
        case let .tool(name, detail):
            tally?.toolCalls += 1
            append(.tool, "\(name) \(detail)")
        case let .toolFailed(text): append(.toolFailed, text)
        case let .stats(stats):
            tally?.stats = stats
        case .structured: break // only the agent runner reads the schema answer
        case let .finished(cost, denials):
            tally?.cost += cost
            totalCost += cost
            pending = denials
            if !denials.isEmpty { note("Claude needs your permission for \(denials.count) call\(denials.count == 1 ? "" : "s").") }
        }
    }

    private func append(_ kind: Line.Kind, _ text: String) {
        lines.append(Line(kind: kind, text: text))
        if lines.count > Self.lineLimit { lines.removeFirst(lines.count - Self.lineLimit) }
    }

    private func note(_ text: String) { append(.note, text) }
    private func error(_ text: String) { append(.error, text) }
}

/// Reads Claude Code's `stream-json` output: only the parts Nova shows.
public enum StreamParser {
    public enum Event: Equatable, Sendable {
        case started(sessionID: String, model: String)
        case text(String)
        case tool(name: String, detail: String)
        case toolFailed(String)
        case finished(cost: Double, denials: [ManagedSession.Denial])
        /// Timings and token counts from the same `result` line, just before `finished`.
        case stats(ResultStats)
        /// The answer to a `--json-schema` run, as JSON text, from the `structured_output` field of the `result` line
        /// (checked live on 2026-11-30). Only emitted when the line carries one, just before `finished`.
        case structured(String)
    }

    public static func parse(line: String, folder: URL? = nil) -> [Event] {
        guard let data = line.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        // A line from a helper agent carries its parent call's id. Its tool calls are shown; its own
        // words and failed attempts are not Claude's answer, so they stay out of the conversation.
        let fromHelper = o["parent_tool_use_id"] is String
        switch o["type"] as? String {
        case "system":
            guard o["subtype"] as? String == "init", let id = o["session_id"] as? String else { return [] }
            return [.started(sessionID: id, model: o["model"] as? String ?? "")]
        case "assistant":
            let content = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            return content.compactMap { block in
                switch block["type"] as? String {
                case "text":
                    let text = (block["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty || fromHelper ? nil : .text(text)
                case "tool_use":
                    let name = block["name"] as? String ?? "tool"
                    return .tool(name: TranscriptParser.displayName(name), detail: describe(tool: name, input: block["input"] as? [String: Any] ?? [:]))
                default: return nil
                }
            }
        case "user":
            if fromHelper { return [] }
            let content = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            return content.compactMap { block in
                guard block["type"] as? String == "tool_result", block["is_error"] as? Bool == true else { return nil }
                let text = (block["content"] as? String) ?? ((block["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: " ") ?? "")
                return .toolFailed(String(text.prefix(200)))
            }
        case "result":
            let denials = (o["permission_denials"] as? [[String: Any]] ?? []).compactMap { d -> ManagedSession.Denial? in
                guard let tool = d["tool_name"] as? String, let id = d["tool_use_id"] as? String else { return nil }
                let input = d["tool_input"] as? [String: Any] ?? [:]
                let r = rule(tool: tool, input: input, folder: folder)
                return ManagedSession.Denial(id: id, tool: tool, detail: describe(tool: tool, input: input), rule: r?.rule, isWholeTool: r?.isWholeTool ?? false, scopeNote: r?.scopeNote)
            }
            var events: [Event] = [.stats(ResultStats.from(o))]
            if let answer = o["structured_output"], JSONSerialization.isValidJSONObject(answer),
               let data = try? JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys]) {
                events.append(.structured(String(decoding: data, as: UTF8.self)))
            }
            events.append(.finished(cost: o["total_cost_usd"] as? Double ?? 0, denials: denials))
            return events
        default:
            return []
        }
    }

    /// What a call does, in full where it matters for a decision (a shell command is shown whole).
    static func describe(tool: String, input: [String: Any]) -> String {
        if tool == "Bash", let command = input["command"] as? String { return command }
        if let path = (input["file_path"] ?? input["notebook_path"] ?? input["path"]) as? String { return path }
        if let url = input["url"] as? String { return url }
        if let pattern = input["pattern"] as? String { return pattern }
        // a helper agent has no path or command: show what it was asked to do
        if let task = input["description"] as? String { return task }
        return ""
    }

    /// The narrowest `--allowedTools` rule for one call, or nil if none is safe:
    /// - a shell command exactly as asked, never with characters a rule would read as a pattern;
    /// - a file edit or read by one exact path inside the session's folder (never a folder, a
    ///   symlink, or a control file such as .claude, .git, .mcp.json or .claude.json);
    /// - a web fetch by its domain, with a note that the whole domain is allowed;
    /// - anything else by tool name, flagged so the dialog says the whole tool is allowed.
    static func rule(tool: String, input: [String: Any], folder: URL? = nil) -> (rule: String, isWholeTool: Bool, scopeNote: String?)? {
        switch tool {
        case "Bash":
            guard let command = input["command"] as? String, !command.isEmpty,
                  command.rangeOfCharacter(from: CharacterSet(charactersIn: "*()\n")) == nil else { return nil }
            return ("Bash(\(command))", false, nil)
        case "Write", "Edit", "MultiEdit", "NotebookEdit":
            guard let path = safeFilePath(input["file_path"] ?? input["notebook_path"], mustExist: tool != "Write", inside: folder) else { return nil }
            return ("Edit(/\(path))", false, nil)
        case "Read":
            guard let path = safeFilePath(input["file_path"], mustExist: true, inside: folder) else { return nil }
            return ("Read(/\(path))", false, nil)
        case "WebFetch":
            guard let url = (input["url"] as? String).flatMap(URL.init(string:)), let host = url.host?.lowercased(),
                  host.range(of: "^[a-z0-9.-]+$", options: .regularExpression) != nil else { return nil }
            return ("WebFetch(domain:\(host))", false, "Allows fetching any page on \(host) for the next turn, not only this one.")
        default:
            guard !tool.contains("("), !tool.contains("*") else { return nil }
            return (tool, true, "Allows every \(tool) call for the next turn, not only this one.")
        }
    }

    /// The canonical path from the system (`realpath`). Foundation's resolvingSymlinksInPath
    /// strips a leading /private, which would make /private/tmp paths look different.
    static func realPath(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    /// Control files: anything named like these (any case) is never offered, because changing it
    /// would widen what Claude may do.
    nonisolated static let controlNames: Set<String> = [".claude", ".git", ".mcp.json", ".claude.json", ".envrc"]

    /// The path, if it is safe to allow on its own. An allowlist: the file must be inside the
    /// session's folder once symlinks are resolved, must not be a symlink or a folder, must not
    /// pass through a control file or folder (compared by path component, ignoring case), and
    /// must be spelled exactly as it resolves (so the rule matches only that file).
    static func safeFilePath(_ raw: Any?, mustExist: Bool, inside folder: URL?) -> String? {
        guard let folder, let path = raw as? String, path.hasPrefix("/"), !path.hasSuffix("/") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard !parts.contains(where: { $0 == "." || $0 == ".." || $0.isEmpty }) else { return nil }
        guard path.rangeOfCharacter(from: CharacterSet(charactersIn: "*?[]()!\\{}#")) == nil else { return nil }
        let fm = FileManager.default
        let url = URL(fileURLWithPath: path)
        let resolved: String
        if let attrs = try? fm.attributesOfItem(atPath: path) {
            let type = attrs[.type] as? FileAttributeType
            guard type == .typeRegular else { return nil } // not a folder, not a symlink
            // A hard link is the same file under another name, maybe outside the folder: editing it here would
            // change that file too, and no path check can tell.
            guard ((attrs[.referenceCount] as? NSNumber)?.intValue ?? 1) <= 1 else { return nil }
            guard let real = realPath(path) else { return nil }
            resolved = real
        } else {
            guard !mustExist else { return nil }
            var parentIsDir: ObjCBool = false
            let parent = url.deletingLastPathComponent()
            guard fm.fileExists(atPath: parent.path, isDirectory: &parentIsDir), parentIsDir.boolValue else { return nil }
            guard let realParent = realPath(parent.path) else { return nil }
            resolved = (realParent as NSString).appendingPathComponent(url.lastPathComponent)
        }
        guard resolved == path else { return nil }
        guard let root = realPath(folder.path) else { return nil }
        guard resolved.lowercased().hasPrefix(root.lowercased() + "/") else { return nil }
        let inner = resolved.dropFirst(root.count + 1).split(separator: "/").map { $0.lowercased() }
        guard !inner.contains(where: { controlNames.contains($0) }) else { return nil }
        return resolved
    }
}

/// "switch to Haiku", "use sonnet", "change the model to opus": the model asked for, if any.
/// Only an explicit request counts; a passing mention ("we could use Sonnet") does not.
public enum ModelSwitch {
    public static func requested(in text: String) -> String? {
        let said = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let named = "(haiku|hiku|sonnet|sonet|opus)\\b"
        let patterns = [
            "\\b(?:switch|change|set|go)\\b(?:\\s+\\w+){0,4}?\\s+to\\s+(?:the\\s+)?\(named)",
            "^(?:please\\s+)?use\\s+(?:the\\s+)?\(named)",
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: said, range: NSRange(said.startIndex..., in: said)),
                  let r = Range(m.range(at: 1), in: said) else { continue }
            let word = String(said[r])
            return word.hasPrefix("h") ? "haiku" : word.hasPrefix("s") ? "sonnet" : "opus"
        }
        return nil
    }
}

/// Finds the `claude` command for an app that does not get the shell's PATH.
public enum ClaudeLocator {
    public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var dirs = (environment["PATH"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        dirs += [home.appendingPathComponent(".local/bin"), home.appendingPathComponent(".claude/local")]
        dirs += ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) }
        for dir in dirs {
            let candidate = dir.appendingPathComponent("claude")
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }
}

/// The last few hundred bytes of a child's stderr, so a failed start can say why.
final class StderrTail: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ chunk: Data) {
        lock.lock(); defer { lock.unlock() }
        data.append(chunk)
        if data.count > 400 { data = data.suffix(400) }
    }
    var text: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
