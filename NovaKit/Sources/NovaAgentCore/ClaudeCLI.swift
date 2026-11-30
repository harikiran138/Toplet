import Foundation
import NovaCore
import NovaClaudeConnector

/// One question or piece of work for Claude Code, run headless with `claude -p`.
public struct ClaudeRequest: Sendable {
    public var prompt: String
    public var folder: URL
    public var model: String
    public var budgetUSD: Double
    /// A JSON Schema: Claude Code then answers with a document that matches it.
    public var schema: String?
    public var allowedTools: [String]
    /// "acceptEdits" or "default".
    public var permissionMode: String
    public var resume: String?
    /// lead, worker or verifier.
    public var role: String

    public init(prompt: String, folder: URL, model: String, budgetUSD: Double, schema: String?, allowedTools: [String],
                permissionMode: String, resume: String?, role: String) {
        self.prompt = prompt
        self.folder = folder
        self.model = model
        self.budgetUSD = budgetUSD
        self.schema = schema
        self.allowedTools = allowedTools
        self.permissionMode = permissionMode
        self.resume = resume
        self.role = role
    }
}

public struct ClaudeResult: Sendable, Equatable {
    public var ok: Bool
    /// The JSON text of the schema answer, when the request had a schema and Claude Code gave one.
    public var structured: String?
    public var text: String
    public var sessionID: String?
    public var costUSD: Double
    /// The narrowest `--allowedTools` rule for each refused call (`ManagedSession.rule`); a call with no safe rule has none.
    public var denials: [String]
    public var error: String?

    public init(ok: Bool, structured: String? = nil, text: String = "", sessionID: String? = nil, costUSD: Double = 0,
                denials: [String] = [], error: String? = nil) {
        self.ok = ok
        self.structured = structured
        self.text = text
        self.sessionID = sessionID
        self.costUSD = costUSD
        self.denials = denials
        self.error = error
    }
}

/// What the rest of Nova Agent calls, so tests can stand in for Claude Code.
public protocol ClaudeRunning: Sendable {
    func run(_ request: ClaudeRequest) async -> ClaudeResult
}

/// Runs `claude -p` once per call and reads its `stream-json` output with `StreamParser`.
public struct ClaudeCLI: ClaudeRunning {
    public static let notFound = "Claude Code was not found"
    public static let timeoutMessage = "Claude Code did not finish in 15 minutes"

    let executable: URL?
    let metrics: RunMetrics?
    let timeout: TimeInterval

    public init(executable: URL? = ClaudeLocator.locate(), metrics: RunMetrics? = RunMetrics(storeURL: RunMetrics.defaultStoreURL)) {
        self.init(executable: executable, metrics: metrics, timeout: 15 * 60)
    }

    init(executable: URL?, metrics: RunMetrics?, timeout: TimeInterval) {
        self.executable = executable
        self.metrics = metrics
        self.timeout = timeout
    }

    /// The command line for one request. The prompt goes through `SecretRedactor` first, so a key or password
    /// in it never leaves this Mac. No settings files and no MCP servers: the job's own rules decide what runs.
    public static func arguments(for request: ClaudeRequest) -> [String] {
        var args = ["-p", SecretRedactor.redact(request.prompt).text, "--output-format", "stream-json", "--verbose",
                    "--model", request.model, "--max-budget-usd", String(format: "%.2f", request.budgetUSD),
                    "--setting-sources", "", "--strict-mcp-config", "--permission-mode", request.permissionMode]
        if let schema = request.schema { args += ["--json-schema", schema] }
        if let resume = request.resume { args += ["--resume", resume] }
        if !request.allowedTools.isEmpty { args += ["--allowedTools"] + request.allowedTools }
        return args
    }

    /// What one run's output says, beyond the `ClaudeResult`: what the run record needs.
    struct Parsed {
        var result: ClaudeResult
        var model: String?
        var stats: ResultStats?
        var toolCalls = 0
        var denialCount = 0
        var finished = false
    }

    /// The result of the output lines of one run. `ok` here means a `result` line was seen; `run` adds the exit status.
    public static func parse(lines: [String], folder: URL) -> ClaudeResult {
        parsed(lines: lines, folder: folder).result
    }

    static func parsed(lines: [String], folder: URL) -> Parsed {
        var out = Parsed(result: ClaudeResult(ok: false))
        var texts: [String] = []
        for line in lines {
            for event in StreamParser.parse(line: line, folder: folder) {
                switch event {
                case let .started(id, model):
                    out.result.sessionID = id
                    out.model = model.isEmpty ? nil : model
                case let .text(text): texts.append(text)
                case .tool: out.toolCalls += 1
                case .toolFailed: break
                case let .stats(stats): out.stats = stats
                case let .structured(json): out.result.structured = json
                case let .finished(cost, denials):
                    out.finished = true
                    out.result.costUSD += cost
                    out.denialCount += denials.count
                    out.result.denials += denials.compactMap(\.rule)
                }
            }
            // The result line repeats the session id, so a run whose first line was lost still resumes.
            if out.result.sessionID == nil, line.contains("\"session_id\""),
               let data = line.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               o["type"] as? String == "result" {
                out.result.sessionID = o["session_id"] as? String
            }
        }
        out.result.ok = out.finished
        // A result that says it is an error (a budget stop, an API error) is not a success, but what it cost still counts.
        if out.finished, out.stats?.isError == true {
            out.result.ok = false
            out.result.error = out.stats?.subtype.map { "Claude stopped: \($0)" } ?? "Claude stopped with an error."
        }
        out.result.text = texts.joined(separator: "\n")
        return out
    }

    public func run(_ request: ClaudeRequest) async -> ClaudeResult {
        guard let executable else { return ClaudeResult(ok: false, error: Self.notFound) }
        let startedAt = Date()
        let p = Process()
        p.executableURL = executable
        p.arguments = Self.arguments(for: request)
        p.currentDirectoryURL = request.folder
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
        do { try p.run() } catch {
            errPipe.fileHandleForReading.readabilityHandler = nil
            return ClaudeResult(ok: false, error: "Could not start Claude Code: \(error.localizedDescription)")
        }

        let timedOut = Flag()
        let handle = ProcessHandle(p)
        let watchdog = DispatchWorkItem { timedOut.set(); handle.terminate() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)

        var buffer = Data()
        var lines: [String] = []
        var status: Int32 = -1
        for await event in PipeStream.events(of: p, pipe: out) {
            switch event {
            case let .data(chunk):
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: 0x0A) {
                    lines.append(String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self))
                    buffer.removeSubrange(buffer.startIndex...newline)
                }
            case let .exited(code): status = code
            }
        }
        watchdog.cancel()
        errPipe.fileHandleForReading.readabilityHandler = nil
        if !buffer.isEmpty { lines.append(String(decoding: buffer, as: UTF8.self)) }

        var parsed = Self.parsed(lines: lines, folder: request.folder)
        let finished = parsed.finished
        parsed.result.ok = parsed.result.ok && status == 0 && !timedOut.value
        if timedOut.value {
            parsed.result.error = Self.timeoutMessage
        } else if status != 0 {
            let stderr = tail.text
            parsed.result.error = stderr.isEmpty ? "Claude Code stopped with exit code \(status)." : stderr
        } else if !finished {
            parsed.result.error = "Claude Code ended without a result."
        }
        metrics?.append(RunRecord.of(startedAt: startedAt, endedAt: Date(), model: parsed.model ?? request.model,
                                     cost: parsed.result.costUSD, stats: parsed.stats, toolCalls: parsed.toolCalls,
                                     denials: parsed.denialCount, exitStatus: status))
        return parsed.result
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    func set() { lock.lock(); on = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return on }
}

private final class ProcessHandle: @unchecked Sendable {
    private let process: Process
    init(_ process: Process) { self.process = process }
    func terminate() { if process.isRunning { process.terminate() } }
}

/// The last 400 bytes of a child's stderr, so a failed run can say why.
private final class StderrTail: @unchecked Sendable {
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
