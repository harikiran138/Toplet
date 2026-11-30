import Foundation

/// Facts the runner records about a job. The journal stores these; replaying them rebuilds the job.
public enum JobEvent: Codable, Equatable, Sendable {
    case started
    case planned(JobPlan)
    case planRejected(String)
    case approved
    case cancelled
    case stepStarted(Int, session: String?)
    /// `denials` are the permission rules the worker was refused; non-empty means the owner must decide first.
    case stepFinished(Int, denials: [String])
    case rulesApproved([String])
    case checked(Int, [CheckResult])
    case fixDecision(Int, FixDecision)
    case spent(Double)
    case failed(String)
    case reported(String)
}

public enum FixDecision: String, Codable, Sendable { case retry, replan, block }

/// What the runner should do next for a job.
public enum AgentAction: Equatable, Sendable {
    case plan
    case waitForOwner(String)
    case runStep(Int)
    case verifyStep(Int)
    case decideFix(Int)
    case writeReport
    case finished
}

/// The job's rules as two pure functions: `apply` folds an event into a job, `next` says what to do.
public enum JobMachine {
    private static func isFinal(_ state: JobState) -> Bool {
        switch state {
        case .done, .blocked, .failed, .stopped: return true
        case .queued, .planning, .awaitingApproval, .working, .verifying: return false
        }
    }

    private static func block(_ job: inout Job, _ reason: String) {
        job.state = .blocked
        job.reason = reason
    }

    private static func firstLine(_ text: String?) -> String {
        text?.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? "unknown"
    }

    private static func blockStep(_ job: inout Job, _ index: Int) {
        block(&job, "step \(job.plan?.steps[index].id ?? 0) failed: \(firstLine(job.plan?.steps[index].lastFailure))")
    }

    private static func stepIndex(_ id: Int, in job: Job) -> Int? {
        job.plan?.steps.firstIndex { $0.id == id }
    }

    public static func apply(_ event: JobEvent, to job: Job, now: Date) -> Job {
        var j = job
        switch event {
        case .started:
            if j.state == .queued { j.state = .planning }

        case .planned(let plan):
            guard j.state == .queued || j.state == .planning else { break }
            if let question = plan.question {
                block(&j, question)
            } else if plan.steps.isEmpty || plan.steps.contains(where: { $0.checks.isEmpty }) {
                block(&j, "the plan had a step with no checks")
            } else {
                j.plan = plan
                j.state = .awaitingApproval
            }

        case .planRejected(let reason):
            if !isFinal(j.state) { block(&j, reason) }

        case .failed(let message):
            if !isFinal(j.state) { j.state = .failed; j.reason = message }

        case .cancelled:
            if !isFinal(j.state) { j.state = .stopped }

        case .approved:
            if j.state == .awaitingApproval { j.state = .working }

        case .stepStarted(let id, let session):
            guard !isFinal(j.state) else { break }
            if let i = stepIndex(id, in: j) {
                j.plan?.steps[i].status = .running
                j.plan?.steps[i].workerSession = session
            }

        case .stepFinished(let id, let denials):
            guard !isFinal(j.state) else { break }
            if let i = stepIndex(id, in: j) {
                if denials.isEmpty {
                    j.plan?.steps[i].status = .verifying
                } else {
                    j.pendingRules = denials
                }
            }

        case .rulesApproved(let rules):
            guard !isFinal(j.state) else { break }
            for rule in rules where !j.approvedRules.contains(rule) { j.approvedRules.append(rule) }
            j.pendingRules = []
            for i in j.plan?.steps.indices ?? 0..<0 where j.plan?.steps[i].status == .running {
                j.plan?.steps[i].status = .pending
            }

        case .checked(let id, let results):
            guard !isFinal(j.state) else { break }
            if let i = stepIndex(id, in: j) {
                j.plan?.steps[i].checkResults = results
                let failing = results.filter { $0.verdict != .pass }
                if results.isEmpty {
                    j.plan?.steps[i].status = .failed
                    j.plan?.steps[i].lastFailure = "no check results"
                } else if failing.isEmpty {
                    j.plan?.steps[i].status = .passed
                } else {
                    j.plan?.steps[i].status = .failed
                    j.plan?.steps[i].lastFailure = failing.map(\.evidence).joined(separator: "\n")
                }
            }

        case .fixDecision(let id, let decision):
            guard !isFinal(j.state), let i = stepIndex(id, in: j), j.plan?.steps[i].status == .failed else { break }
            switch decision {
            case .retry:
                if let attempts = j.plan?.steps[i].attempts, attempts < j.settings.maxRetries {
                    j.plan?.steps[i].attempts = attempts + 1
                    j.plan?.steps[i].status = .pending
                } else {
                    blockStep(&j, i)
                }
            case .replan:
                if j.replans < j.settings.maxReplans {
                    j.replans += 1
                    j.plan = nil
                    j.state = .planning
                } else {
                    blockStep(&j, i)
                }
            case .block:
                blockStep(&j, i)
            }

        case .spent(let amount):
            let cap = j.settings.budgetUSD
            let before = j.spentUSD
            j.spentUSD += amount
            // A hair of tolerance so 2.3 + 0.1 counts as reaching 80% of $3 despite floating-point error.
            let threshold = cap * 0.8 - 1e-9
            if before < threshold, j.spentUSD >= threshold {
                j.notices.append("80% of the $\(String(format: "%g", cap)) budget used")
            }
            // Under a cent left counts as spent: `claude -p` takes no budget below $0.01, and this absorbs float error.
            if j.spentUSD >= cap - 0.01, !isFinal(j.state) { block(&j, "budget") }

        case .reported(let text):
            j.report = text
            if j.state == .working, let steps = j.plan?.steps, !steps.isEmpty, steps.allSatisfy({ $0.status == .passed }) {
                j.state = .done
            }
        }
        if j != job { j.updatedAt = now }
        return j
    }

    public static func next(_ job: Job) -> AgentAction {
        if isFinal(job.state) { return job.report == nil ? .writeReport : .finished }
        if !job.pendingRules.isEmpty { return .waitForOwner("allow: " + job.pendingRules.joined(separator: ", ")) }
        switch job.state {
        case .queued: return .waitForOwner("queued")
        case .awaitingApproval: return .waitForOwner("approve the plan")
        case .planning: return .plan
        case .working, .verifying:
            guard let plan = job.plan else { return .plan }
            guard let step = plan.steps.sorted(by: { $0.id < $1.id }).first(where: { $0.status != .passed }) else {
                return .writeReport
            }
            switch step.status {
            case .failed: return .decideFix(step.id)
            case .verifying: return .verifyStep(step.id)
            case .pending, .running, .passed: return .runStep(step.id)
            }
        case .done, .blocked, .failed, .stopped: return .finished
        }
    }
}
