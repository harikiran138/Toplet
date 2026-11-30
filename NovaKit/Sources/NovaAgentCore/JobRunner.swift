import Foundation

/// Drives jobs: asks `JobMachine.next` what to do, does it through Claude, the workspace and the checks, writes the
/// resulting event to the journal, and repeats until the job waits for the owner or is finished.
///
/// One job runs at a time. Others wait in a first-in, first-out line: a new job stays `queued` until the running one
/// finishes or stops to wait for the owner; an approved or allowed job continues when the slot is free.
public actor JobRunner {
    /// `claude -p` refuses a budget below one cent; a call is never made with less.
    static let minimumCallBudget = 0.01
    /// Marks a blocked reason that is the lead's question for the owner.
    static let questionPrefix = "Question for you: "
    static let leadTools = ["Read", "Grep", "Glob"]

    private let journal: JobJournal
    private let claude: ClaudeRunning
    private let workspace: Workspace
    private let checks: CheckRunning
    private let paths: AgentPaths
    private let onChange: @Sendable (Job) -> Void

    /// Prepared workspaces, per job id. Re-prepared (the worktree reused) after a restart.
    private var prepared: [String: PreparedWorkspace] = [:]
    /// The job whose loop is running, the jobs waiting for the slot, and the running loop.
    private var active: String?
    private var line: [String] = []
    private var loop: Task<Void, Never>?

    public init(journal: JobJournal, claude: ClaudeRunning, workspace: Workspace, checks: CheckRunning, paths: AgentPaths,
                onChange: @Sendable @escaping (Job) -> Void = { _ in }) {
        self.journal = journal
        self.claude = claude
        self.workspace = workspace
        self.checks = checks
        self.paths = paths
        self.onChange = onChange
    }

    // MARK: - Owner actions

    /// Prepares the job's workspace, records the job, and starts it now or queues it behind the running job.
    public func start(request: String, folder: URL, settings: JobSettings) async throws -> Job {
        let now = Date()
        var id = Job.newID(now: now)
        var tries = 0
        while FileManager.default.fileExists(atPath: paths.job(id).path) {
            tries += 1
            if tries > 20 { throw JobJournalError.alreadyExists(id) }
            id = Job.newID(now: now)
        }
        let ws = try await workspace.prepare(jobID: id, folder: folder, paths: paths)
        let job = Job(id: id, request: request, folder: folder.path, settings: settings, readOnly: ws.readOnly,
                      createdAt: now, updatedAt: now)
        try journal.create(job)
        prepared[id] = ws
        onChange(job)
        enqueue(id)
        return (try? journal.load(id)) ?? job
    }

    public func approve(_ id: String) async -> Job? {
        guard let job = existing(id) else { return nil }
        guard job.state == .awaitingApproval, let after = record(id, .approved) else { return job }
        enqueue(id)
        return after
    }

    /// Allows the commands the worker was refused; the step then continues in the same Claude session.
    public func allow(_ id: String) async -> Job? {
        guard let job = existing(id) else { return nil }
        guard !job.pendingRules.isEmpty, !Self.isFinal(job.state),
              let after = record(id, .rulesApproved(job.pendingRules)) else { return job }
        enqueue(id)
        return after
    }

    /// Stops the job at once. A Claude call already running ends within its own timeout; what it reports is ignored,
    /// except its cost.
    public func cancel(_ id: String) async -> Job? {
        guard let job = existing(id) else { return nil }
        guard !Self.isFinal(job.state), let after = record(id, .cancelled) else { return job }
        line.removeAll { $0 == id }
        // The running loop writes its own job's report; any other job gets it here.
        if active == id { return after }
        return await writeReport(after) ?? after
    }

    /// After a restart: continues every job that is not finished. A step found running is run again.
    public func resumeAll() async {
        for job in journal.all() {
            switch JobMachine.next(job) {
            case .finished: continue
            case .waitForOwner where job.state != .queued: continue
            default: enqueue(job.id)
            }
        }
    }

    public func job(_ id: String) -> Job? { existing(id) }

    public func list() -> [Job] { journal.all() }

    /// Returns when no loop is running and none is waiting for the slot. For tests.
    func waitUntilIdle() async {
        while let task = loop { await task.value }
    }

    // MARK: - Scheduling

    private func enqueue(_ id: String) {
        if !line.contains(id) { line.append(id) }
        schedule()
    }

    private func schedule() {
        guard active == nil, !line.isEmpty else { return }
        let id = line.removeFirst()
        active = id
        if let job = try? journal.load(id), job.state == .queued { _ = record(id, .started) }
        loop = Task { await self.drive(id) }
    }

    private func drive(_ id: String) async {
        var current = try? journal.load(id)
        while let job = current {
            let next: Job?
            switch JobMachine.next(job) {
            case .waitForOwner, .finished: next = nil
            case .plan: next = await plan(job)
            case .runStep(let n): next = await runStep(job, n)
            case .verifyStep(let n): next = await verifyStep(job, n)
            case .decideFix(let n): next = await decideFix(job, n)
            case .writeReport: next = await writeReport(job)
            }
            if let next, next == job {
                // An action whose event changed nothing would repeat forever; end the job with a reason instead.
                let stuck = !Self.isFinal(job.state)
                current = stuck ? record(id, .failed("Nova stopped making progress on this job.")) : nil
                if current == job { current = nil }
            } else {
                current = next
            }
        }
        active = nil
        loop = nil
        schedule()
    }

    // MARK: - Actions

    private func plan(_ job: Job) async -> Job? {
        guard let ws = await workspace(for: job) else { return try? journal.load(job.id) }
        guard let budget = callBudget(job) else { return record(job.id, .spent(0)) }
        let prompt = LeadProtocol.planPrompt(request: job.request, folder: ws.folder.path, readOnly: ws.readOnly,
                                             dirtyNote: ws.dirtyNote, projectNotes: ws.projectNotes)
        let answer = await claude.run(lead(prompt, schema: LeadProtocol.planSchema, job: job, ws: ws, budget: budget))
        guard let after = record(job.id, .spent(answer.costUSD)) else { return nil }
        guard !Self.isFinal(after.state) else { return after }
        guard answer.ok else { return record(job.id, .planRejected(answer.error ?? LeadError.empty.reason)) }
        switch LeadProtocol.decodePlan(answer.structured ?? "") {
        case .failure(let error):
            return record(job.id, .planRejected(error.reason))
        case .success(var plan):
            if let note = ws.dirtyNote, !note.isEmpty { plan.assumptions.insert(note, at: 0) }
            if let question = plan.question { plan.question = Self.questionPrefix + question }
            return record(job.id, .planned(plan))
        }
    }

    private func runStep(_ job: Job, _ n: Int) async -> Job? {
        guard let ws = await workspace(for: job) else { return try? journal.load(job.id) }
        guard let step = job.plan?.steps.first(where: { $0.id == n }) else {
            return record(job.id, .failed("Nova lost track of step \(n)."))
        }
        guard let budget = callBudget(job) else { return record(job.id, .spent(0)) }
        // Continue the same session only after an allow; a retry starts fresh with the failure in its prompt.
        let resume = step.lastFailure == nil ? step.workerSession : nil
        guard let running = record(job.id, .stepStarted(n, session: resume)) else { return nil }
        var view = running
        view.folder = ws.folder.path   // the worker is told to stay inside its own copy
        let rules = ws.allowlist + running.approvedRules.filter { !ws.allowlist.contains($0) }
        let request = ClaudeRequest(prompt: LeadProtocol.workerPrompt(job: view, step: step), folder: ws.folder,
                                    model: job.settings.workerModel, budgetUSD: budget, schema: nil, allowedTools: rules,
                                    permissionMode: ws.readOnly ? "default" : "acceptEdits", resume: resume, role: "worker")
        let answer = await claude.run(request)
        guard let after = record(job.id, .spent(answer.costUSD)) else { return nil }
        guard !Self.isFinal(after.state) else { return after }
        if let session = answer.sessionID, session != resume {
            guard record(job.id, .stepStarted(n, session: session)) != nil else { return nil }
        }
        if !answer.ok, answer.denials.isEmpty {
            return record(job.id, .failed(answer.error ?? "The worker stopped without saying why."))
        }
        return record(job.id, .stepFinished(n, denials: answer.denials))
    }

    private func verifyStep(_ job: Job, _ n: Int) async -> Job? {
        guard let ws = await workspace(for: job) else { return try? journal.load(job.id) }
        guard let step = job.plan?.steps.first(where: { $0.id == n }) else {
            return record(job.id, .failed("Nova lost track of step \(n)."))
        }
        let left = max(0, job.settings.budgetUSD - job.spentUSD)
        let (results, cost) = await checks.run(step.checks, step: step, in: ws.folder, model: job.settings.verifierModel,
                                               budgetUSD: left)
        guard let after = record(job.id, .spent(cost)) else { return nil }
        guard !Self.isFinal(after.state) else { return after }
        return record(job.id, .checked(n, results))
    }

    private func decideFix(_ job: Job, _ n: Int) async -> Job? {
        guard let ws = await workspace(for: job) else { return try? journal.load(job.id) }
        guard let step = job.plan?.steps.first(where: { $0.id == n }) else {
            return record(job.id, .failed("Nova lost track of step \(n)."))
        }
        guard let budget = callBudget(job) else { return record(job.id, .spent(0)) }
        var failures = (step.checkResults ?? []).filter { $0.verdict != .pass }
        if failures.isEmpty {
            let check = step.checks.first ?? Check(kind: .review, value: step.title)
            failures = [CheckResult(check: check, verdict: .fail, evidence: step.lastFailure ?? "unknown")]
        }
        let prompt = LeadProtocol.fixPrompt(job: job, step: step, failures: failures)
        let answer = await claude.run(lead(prompt, schema: LeadProtocol.fixSchema, job: job, ws: ws, budget: budget))
        guard let after = record(job.id, .spent(answer.costUSD)) else { return nil }
        guard !Self.isFinal(after.state) else { return after }
        var decision = FixDecision.block
        if answer.ok, case .success(let (choice, _)) = LeadProtocol.decodeFix(answer.structured ?? "") { decision = choice }
        return record(job.id, .fixDecision(n, decision))
    }

    private func writeReport(_ job: Job) async -> Job? {
        var stat: String?
        if !job.readOnly {
            let worktree = paths.worktree(job.id)
            let folder = prepared[job.id]?.folder
                ?? (FileManager.default.fileExists(atPath: worktree.path) ? worktree : nil)
            if let folder { stat = await workspace.diffStat(folder: folder) }
        }
        // Read again: the job may have changed while git ran.
        guard let fresh = try? journal.load(job.id) else { return nil }
        guard fresh.report == nil else { return fresh }
        // Render the job as the report will leave it (a working job with every step passed becomes done).
        let after = JobMachine.apply(.reported(""), to: fresh, now: Date())
        let done = record(job.id, .reported(Self.report(for: after, diffStat: stat)))
        if let done, Self.isFinal(done.state) { prepared[job.id] = nil }
        return done
    }

    // MARK: - Helpers

    private func lead(_ prompt: String, schema: String, job: Job, ws: PreparedWorkspace, budget: Double) -> ClaudeRequest {
        ClaudeRequest(prompt: prompt, folder: ws.folder, model: job.settings.leadModel, budgetUSD: budget, schema: schema,
                      allowedTools: Self.leadTools, permissionMode: "default", resume: nil, role: "lead")
    }

    /// What is left of the budget for one call (never under a cent), or nil when the machine counts the budget as
    /// spent. The test is the machine's own, so appending `.spent(0)` then always blocks the job with reason "budget".
    private func callBudget(_ job: Job) -> Double? {
        if job.spentUSD >= job.settings.budgetUSD - Self.minimumCallBudget { return nil }
        return max(job.settings.budgetUSD - job.spentUSD, Self.minimumCallBudget)
    }

    /// The job's prepared workspace; prepared again after a restart. A failure fails the job.
    private func workspace(for job: Job) async -> PreparedWorkspace? {
        if let ws = prepared[job.id] { return ws }
        do {
            let ws = try await workspace.prepare(jobID: job.id, folder: URL(fileURLWithPath: job.folder), paths: paths)
            prepared[job.id] = ws
            return ws
        } catch {
            _ = record(job.id, .failed(Self.describe(error)))
            return nil
        }
    }

    static func describe(_ error: Error) -> String {
        switch error as? WorkspaceError {
        case .pathInUse(let path)?:
            return "Nova could not set up its copy of the folder: \(path) is already used by something else."
        case .gitFailed(let message)?:
            return "Nova could not set up its copy of the folder: git said \(message.isEmpty ? "nothing" : message)"
        case nil:
            return "Nova could not set up its copy of the folder: \(error.localizedDescription)"
        }
    }

    private func record(_ id: String, _ event: JobEvent) -> Job? {
        guard let job = try? journal.append(id, event, at: Date()) else { return nil }
        onChange(job)
        return job
    }

    private func existing(_ id: String) -> Job? {
        guard Self.isValidID(id) else { return nil }
        return try? journal.load(id)
    }

    static func isValidID(_ id: String) -> Bool {
        id.range(of: #"^j[0-9]{8}-[0-9]{6}-[0-9a-f]{4}\z"#, options: .regularExpression) != nil
    }

    static func isFinal(_ state: JobState) -> Bool {
        switch state {
        case .done, .blocked, .failed, .stopped: return true
        case .queued, .planning, .awaitingApproval, .working, .verifying: return false
        }
    }

    // MARK: - Report

    /// The owner's summary of a job, in plain English: goal, result, one line per step, files changed, spend, branch,
    /// assumptions, notes, and for a job that is not done, what is needed from the owner.
    public static func report(for job: Job, diffStat: String?) -> String {
        var lines = ["Goal: \(job.plan?.goal ?? job.request)", "Result: \(result(job))"]
        if let steps = job.plan?.steps, !steps.isEmpty {
            lines.append("Steps:")
            for step in steps.sorted(by: { $0.id < $1.id }) { lines.append(stepLine(step)) }
        }
        lines.append("Files changed: " + (job.readOnly ? "none (this job was read-only)" : diffStat ?? "not known"))
        lines.append("Spent: \(money(job.spentUSD)) of \(money(job.settings.budgetUSD))")
        lines.append(job.readOnly ? "Branch: none, because this job was read-only." : "Branch: nova/\(job.id)")
        if let assumptions = job.plan?.assumptions, !assumptions.isEmpty {
            lines.append("Assumptions:")
            lines += assumptions.map { "- \($0)" }
        }
        if !job.notices.isEmpty {
            lines.append("Notes:")
            lines += job.notices.map { "- \($0)" }
        }
        if let need = needed(job) { lines.append("Needed from you: \(need)") }
        return lines.joined(separator: "\n")
    }

    private static func money(_ amount: Double) -> String { String(format: "$%.2f", amount) }

    private static func firstLine(_ text: String?) -> String? {
        guard let line = text?.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty }) else { return nil }
        return line.count > 200 ? String(line.prefix(200)) + "…" : line
    }

    private static func isQuestion(_ job: Job) -> Bool { job.reason?.hasPrefix(questionPrefix) == true }

    private static func result(_ job: Job) -> String {
        switch job.state {
        case .done: return "Done. Every step passed its checks."
        case .stopped: return "Stopped. You stopped this job."
        case .failed: return "Failed: \(job.reason ?? "an unknown error")"
        case .blocked:
            if job.reason == "budget" { return "Blocked: the budget ran out." }
            if isQuestion(job) { return "Blocked: Claude needs an answer. \(job.reason ?? "")" }
            return "Blocked: \(job.reason ?? "an unknown reason")"
        case .queued: return "Waiting for another job to finish first."
        case .planning: return "Planning."
        case .awaitingApproval: return "Planned. Waiting for your approval."
        case .working, .verifying:
            return job.pendingRules.isEmpty ? "Working." : "Paused: the worker asked to run commands that are not allowed yet."
        }
    }

    private static func stepLine(_ step: Step) -> String {
        switch step.status {
        case .passed:
            let evidence = firstLine(step.checkResults?.first?.evidence) ?? "checks passed"
            return "✓ \(step.id). \(step.title): \(evidence)"
        case .failed:
            let failing = step.checkResults?.first { $0.verdict != .pass }?.evidence
            return "✗ \(step.id). \(step.title): \(firstLine(failing ?? step.lastFailure) ?? "checks failed")"
        case .pending, .running, .verifying:
            return "– \(step.id). \(step.title): not finished"
        }
    }

    private static func needed(_ job: Job) -> String? {
        if !isFinal(job.state), !job.pendingRules.isEmpty {
            return "allow these commands, or stop the job: \(job.pendingRules.joined(separator: ", "))."
        }
        switch job.state {
        case .done, .queued, .planning, .working, .verifying: return nil
        case .awaitingApproval: return "approve the plan, or stop the job."
        case .stopped: return "nothing. Start a new job to try again."
        case .failed: return "look at the error above, then start the job again."
        case .blocked:
            if job.reason == "budget" {
                return "raise the budget (\(money(job.spentUSD)) of \(money(job.settings.budgetUSD)) spent), then run the job again."
            }
            if isQuestion(job) { return "answer the question, then start the job again with your answer in the request." }
            if job.plan != nil { return "look at the failed check above, then change the request or fix it by hand." }
            return "make the request clearer, then start the job again."
        }
    }
}
