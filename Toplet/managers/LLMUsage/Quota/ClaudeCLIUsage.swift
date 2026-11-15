import Foundation

/// What `claude auth status` reports about the signed-in Claude account (never the token).
struct ClaudeAccountStatus: Decodable, Equatable {
    var loggedIn: Bool
    var authMethod: String?
    var subscriptionType: String?
    var planTier: String?
    var loginExpiresAt: String?

    /// "Max 5x", "Pro", "Max": the plan in plain words.
    var planLabel: String? {
        if let tier = planTier, tier.hasPrefix("max_") { return "Max " + tier.dropFirst(4) }
        return subscriptionType.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    var expiresAt: Date? {
        guard let s = loginExpiresAt else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }
}

/// Talks to Claude through the signed-in `claude` tool only: the supported way for another app to use your Claude
/// account. No token is read or sent by Toplet. Settings files, hooks and MCP servers are not loaded, so these calls
/// never show up as agent sessions or trigger your hooks.
enum ClaudeCLIUsage {
    /// Your plan limits (`claude -p /usage`). nil when `claude` is missing, not signed in, or the output changed.
    /// The Usage tab, the agents dashboard and Settings › Nova all ask for these: callers at the same time share one
    /// `claude` run, and a good reading younger than `maxAge` seconds is reused (pass 0 to always run it afresh).
    static func fetchLimits(maxAge: TimeInterval = limitsReuseWindow) async -> ClaudeCLIUsagePayload? {
        await sharedLimits.value(maxAge: maxAge)
    }

    /// How long a good limits reading is reused before `claude` runs again.
    static let limitsReuseWindow: TimeInterval = 20

    private static let sharedLimits = SharedFetch<ClaudeCLIUsagePayload> {
        guard let out = await run(["-p", "/usage", "--setting-sources", "", "--strict-mcp-config"]) else { return nil }
        return ClaudeCLIUsagePayload.parse(out)
    }

    /// Whether Claude is signed in, and with which plan (`claude auth status`).
    static func accountStatus() async -> ClaudeAccountStatus? {
        guard let out = await run(["auth", "status"]), let data = out.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ClaudeAccountStatus.self, from: data)
    }

    /// Runs `claude` with a GUI-safe environment and a time limit; stdout, or nil on failure.
    static func run(_ args: [String], timeout: TimeInterval = 30) async -> String? {
        guard let path = ExecutableLocator.find("claude") else { return nil }
        return await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = ExecutableLocator.searchDirs().joined(separator: ":")
                env["HOME"] = NSHomeDirectory()
                env["USER"] = NSUserName() // claude needs USER to find its login
                p.environment = env
                p.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
                let out = Pipe()
                p.standardOutput = out
                p.standardError = FileHandle.nullDevice
                p.standardInput = FileHandle.nullDevice
                // Set before run so a fast exit is never missed.
                let exited = DispatchSemaphore(value: 0)
                p.terminationHandler = { _ in exited.signal() }
                do { try p.run() } catch { done.resume(returning: nil); return }
                // Read on its own queue: a child of claude that keeps stdout open would otherwise hold this call
                // (and every later refresh, which waits for it) long after the time limit.
                let read = DispatchGroup()
                var data = Data()
                read.enter()
                DispatchQueue.global(qos: .utility).async { data = out.fileHandleForReading.readDataToEndOfFile(); read.leave() }
                if exited.wait(timeout: .now() + timeout) == .timedOut {
                    p.terminate()
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
                    done.resume(returning: nil)
                    return
                }
                guard read.wait(timeout: .now() + 2) == .success,
                      p.terminationReason == .exit, p.terminationStatus == 0 else { done.resume(returning: nil); return }
                done.resume(returning: String(decoding: data, as: UTF8.self))
            }
        }
    }
}

extension ClaudeCLIUsagePayload {
    /// The same shape the Usage tab already shows (percent of 100, reset time, per-model weekly rows).
    var limits: ClaudeQuotaClient.Limits {
        let session = session.map { UsageLimit(used: $0.usedPercent, limit: 100, resetsAt: $0.resetsAt) }
        let week = week.map { UsageLimit(used: $0.usedPercent, limit: 100, resetsAt: $0.resetsAt) }
        let rows = models.filter { $0.window.usedPercent > 0 || $0.window.resetsAt != nil }.map {
            UsageLimitRow(title: "Weekly · \($0.name) only", shortTitle: $0.name,
                          limit: UsageLimit(used: $0.window.usedPercent, limit: 100, resetsAt: $0.window.resetsAt))
        }
        return (session, week, rows)
    }
}
