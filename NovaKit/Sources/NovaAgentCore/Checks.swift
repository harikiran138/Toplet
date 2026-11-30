import Foundation
import NovaCore

/// Runs a step's checks after its worker has finished.
public protocol CheckRunning: Sendable {
    /// Every check runs, in order, so the fix step sees all failures. `budgetUSD` is what is left of the job's budget.
    func run(_ checks: [Check], step: Step, in folder: URL, model: String, budgetUSD: Double) async -> (results: [CheckResult], costUSD: Double)
}

/// `command` and `file_exists` checks are run by Nova itself; only `review` checks go to a verifier Claude.
public struct CheckRunner: CheckRunning {
    static let commandTimeout: TimeInterval = 10 * 60
    static let minimumReviewBudget = 0.01
    static let evidenceLimit = 1_500

    let claude: ClaudeRunning
    let timeout: TimeInterval

    public init(claude: ClaudeRunning) {
        self.init(claude: claude, timeout: Self.commandTimeout)
    }

    init(claude: ClaudeRunning, timeout: TimeInterval) {
        self.claude = claude
        self.timeout = timeout
    }

    public func run(_ checks: [Check], step: Step, in folder: URL, model: String, budgetUSD: Double) async -> (results: [CheckResult], costUSD: Double) {
        var results: [CheckResult] = []
        var cost = 0.0
        for check in checks {
            if check.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                results.append(CheckResult(check: check, verdict: .fail, evidence: "This check is empty."))
                continue
            }
            switch check.kind {
            case .command:
                results.append(await runCommand(check, in: folder))
            case .fileExists:
                results.append(fileExists(check, in: folder))
            case .review:
                let (result, spent) = await review(check, step: step, in: folder, model: model, budgetUSD: budgetUSD - cost)
                results.append(result)
                cost += spent
            }
        }
        return (results, cost)
    }

    // MARK: command

    private func runCommand(_ check: Check, in folder: URL) async -> CheckResult {
        // The script closes stdin first, so a command that reads input ends instead of waiting for it.
        let r = await ProcessRunner.run(URL(fileURLWithPath: "/bin/zsh"), ["-lc", "exec </dev/null\n" + check.value],
                                        timeout: timeout, in: folder)
        if !r.ok, r.status == 0, r.out.isEmpty, r.err == "timed out" {
            return CheckResult(check: check, verdict: .fail, evidence: "The check did not finish in 10 minutes.")
        }
        let output = [r.out, r.err].filter { !$0.isEmpty }.joined(separator: r.out.hasSuffix("\n") ? "" : "\n")
        let tail = String(output.suffix(Self.evidenceLimit))
        let evidence = (tail.isEmpty || tail.hasSuffix("\n") ? tail : tail + "\n") + "exit \(r.status)"
        var passed = r.ok
        if passed, let expect = check.expect, !expect.isEmpty { passed = output.contains(expect) }
        return CheckResult(check: check, verdict: passed ? .pass : .fail, evidence: evidence)
    }

    // MARK: file_exists

    private func fileExists(_ check: Check, in folder: URL) -> CheckResult {
        let outside = CheckResult(check: check, verdict: .fail, evidence: "The path is outside the job folder.")
        let path = check.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.hasPrefix("/") || path.hasPrefix("~") { return outside }
        let root = folder.resolvingSymlinksInPath().standardizedFileURL
        let target = root.appendingPathComponent(path).standardizedFileURL
        // Resolve symlinks of whatever part exists, so a link that points out is caught.
        let resolved = target.resolvingSymlinksInPath()
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard target.path.hasPrefix(prefix) || target.path == root.path,
              resolved.path.hasPrefix(prefix) || resolved.path == root.path else { return outside }
        let exists = FileManager.default.fileExists(atPath: resolved.path)
        return CheckResult(check: check, verdict: exists ? .pass : .fail,
                           evidence: exists ? "\(path) exists." : "\(path) does not exist.")
    }

    // MARK: review

    private func review(_ check: Check, step: Step, in folder: URL, model: String, budgetUSD: Double) async -> (CheckResult, Double) {
        guard budgetUSD >= Self.minimumReviewBudget else {
            return (CheckResult(check: check, verdict: .cannotCheck, evidence: "No budget left to run this review."), 0)
        }
        let request = ClaudeRequest(prompt: LeadProtocol.reviewPrompt(step: step, criterion: check.value), folder: folder,
                                    model: model, budgetUSD: budgetUSD, schema: LeadProtocol.reviewSchema,
                                    allowedTools: ["Read", "Grep", "Glob"], permissionMode: "default", resume: nil, role: "verifier")
        let answer = await claude.run(request)
        let unreadable = "The verifier's answer could not be read."
        guard answer.ok else {
            return (CheckResult(check: check, verdict: .cannotCheck, evidence: answer.error ?? unreadable), answer.costUSD)
        }
        guard let json = answer.structured, case let .success((verdict, evidence)) = LeadProtocol.decodeReview(json) else {
            return (CheckResult(check: check, verdict: .cannotCheck, evidence: unreadable), answer.costUSD)
        }
        return (CheckResult(check: check, verdict: verdict, evidence: evidence), answer.costUSD)
    }
}
