import Foundation
import NovaCore

/// One question to the signed-in `codex` command (OpenAI Codex CLI), run headless: `codex exec --json`.
/// Read-only sandbox, in Nova's private folder, never the user's projects. Voice has no approval step, so nothing
/// that needs one can run. Follow-up questions resume the same thread.
public enum CodexTurn {
    public struct Reply: Equatable, Sendable {
        public var text: String
        public var threadID: String?
        public var error: String?
    }

    /// Find `codex` for an app that does not get the shell's PATH.
    public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let home = URL(fileURLWithPath: environment["HOME"] ?? NSHomeDirectory())
        var dirs = (environment["PATH"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        dirs += [home.appendingPathComponent(".local/bin"), URL(fileURLWithPath: "/opt/homebrew/bin"), URL(fileURLWithPath: "/usr/local/bin")]
        return dirs.map { $0.appendingPathComponent("codex") }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// The arguments for one turn. The prompt passes `SecretRedactor` first, as Claude's does.
    static func arguments(prompt: String, folder: URL, resume threadID: String?) -> [String] {
        let safe = SecretRedactor.redact(prompt).text
        var args = ["exec"]
        if let threadID { args += ["resume", threadID] }
        // -c, not -s: `codex exec resume` does not take the sandbox flag
        args += ["--json", "--skip-git-repo-check", "-c", "sandbox_mode=\"read-only\""]
        if threadID == nil { args += ["-C", folder.path] }
        args.append(safe)
        return args
    }

    /// Reads Codex's JSON lines: the thread id, the agent's messages, and a failed turn.
    static func parse(_ output: String) -> Reply {
        var messages: [String] = [], thread: String?, error: String?
        for line in output.split(whereSeparator: \.isNewline) {
            guard line.first == "{", let data = line.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            switch o["type"] as? String {
            case "thread.started": thread = o["thread_id"] as? String
            case "item.completed":
                if let item = o["item"] as? [String: Any], item["type"] as? String == "agent_message", let t = item["text"] as? String { messages.append(t) }
            case "turn.failed", "error":
                error = (o["error"] as? [String: Any])?["message"] as? String ?? o["message"] as? String ?? "Codex failed."
            default: break
            }
        }
        return Reply(text: messages.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines), threadID: thread, error: messages.isEmpty ? error : nil)
    }

    /// Run one turn. Gives up after `timeout` seconds and says so.
    public static func ask(_ prompt: String, folder: URL, resume threadID: String? = nil, timeout: TimeInterval = 120) async -> Reply {
        guard let binary = locate() else { return Reply(text: "", threadID: threadID, error: "Codex was not found. Install it, or check ~/.local/bin/codex.") }
        return await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = binary
            p.arguments = arguments(prompt: prompt, folder: folder, resume: threadID)
            p.currentDirectoryURL = folder
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            var env = ProcessInfo.processInfo.environment
            env["USER"] = env["USER"] ?? NSUserName()
            p.environment = env
            let collected = LockedData()
            out.fileHandleForReading.readabilityHandler = { h in collected.append(h.availableData) }
            let timer = DispatchSource.makeTimerSource(queue: .global())
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler { if p.isRunning { p.terminate() } }
            timer.resume()
            p.terminationHandler = { proc in
                timer.cancel()
                out.fileHandleForReading.readabilityHandler = nil
                collected.append(out.fileHandleForReading.readDataToEndOfFile())
                var reply = parse(String(decoding: collected.data, as: UTF8.self))
                if reply.text.isEmpty && reply.error == nil {
                    reply.error = proc.terminationReason == .uncaughtSignal ? "Codex took too long." : "Codex had nothing to say."
                }
                if reply.threadID == nil { reply.threadID = threadID }
                cont.resume(returning: reply)
            }
            do { try p.run() } catch { cont.resume(returning: Reply(text: "", threadID: threadID, error: "Codex would not start.")) }
        }
    }
}

final class LockedData: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    func append(_ d: Data) { lock.lock(); buffer.append(d); lock.unlock() }
    var data: Data { lock.lock(); defer { lock.unlock() }; return buffer }
}
