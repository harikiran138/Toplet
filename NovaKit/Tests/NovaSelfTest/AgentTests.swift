import Foundation
import NovaClaudeConnector
@testable import NovaAgentCore

/// Checks for Nova Agent's job model. Later tasks add the state machine, journal, runner and socket checks here.
struct AgentTests {
    func run() {
        current = "AgentTests.jobRoundTripsThroughJSON"; jobRoundTripsThroughJSON()
        current = "AgentTests.machineHappyPath"; machineHappyPath()
        current = "AgentTests.machineRequiresApprovalBeforeWork"; machineRequiresApprovalBeforeWork()
        current = "AgentTests.machineDoubleApproveIsNoOp"; machineDoubleApproveIsNoOp()
        current = "AgentTests.machineRetryThenBlock"; machineRetryThenBlock()
        current = "AgentTests.machineReplanNeedsReapproval"; machineReplanNeedsReapproval()
        current = "AgentTests.machineRejectsBadPlans"; machineRejectsBadPlans()
        current = "AgentTests.machineBudgetStops"; machineBudgetStops()
        current = "AgentTests.machineDenialsWaitForOwner"; machineDenialsWaitForOwner()
        current = "AgentTests.machineFinalStatesAndCheckResults"; machineFinalStatesAndCheckResults()
        current = "AgentTests.machineLateEventsCannotReviveFinishedJob"; machineLateEventsCannotReviveFinishedJob()
        current = "AgentTests.journalReplaysToSameJob"; journalReplaysToSameJob()
        current = "AgentTests.journalIgnoresTornLastLine"; journalIgnoresTornLastLine()
        current = "AgentTests.journalResumeDoesNotDoubleCountSpend"; journalResumeDoesNotDoubleCountSpend()
        current = "AgentTests.journalCreateAndAllRules"; journalCreateAndAllRules()
        current = "AgentTests.journalMiddleBadLineThrows"; journalMiddleBadLineThrows()
        current = "AgentTests.decodesAGoodPlan"; decodesAGoodPlan()
        current = "AgentTests.rejectsPlanStepWithoutChecks"; rejectsPlanStepWithoutChecks()
        current = "AgentTests.rejectsEmptyAndGarbage"; rejectsEmptyAndGarbage()
        current = "AgentTests.decodesFixAndReview"; decodesFixAndReview()
        current = "AgentTests.promptsAreRedacted"; promptsAreRedacted()
        current = "AgentTests.promptsCarryTheRules"; promptsCarryTheRules()
        current = "AgentTests.argumentsAreExact"; argumentsAreExact()
        current = "AgentTests.parsesStructuredResultFixture"; parsesStructuredResultFixture()
        current = "AgentTests.extendedDenialsBecomeRules"; extendedDenialsBecomeRules()
    }

    func runAsync() async {
        current = "AgentTests.missingClaudeFailsClearly"; await missingClaudeFailsClearly()
        current = "AgentTests.runnerReadsAStandInProcess"; await runnerReadsAStandInProcess()
        current = "AgentTests.worktreeIsCutOnItsOwnBranch"; await worktreeIsCutOnItsOwnBranch()
        current = "AgentTests.dirtyFolderIsNamedInTheNote"; await dirtyFolderIsNamedInTheNote()
        current = "AgentTests.nonGitFolderIsReadOnly"; await nonGitFolderIsReadOnly()
        current = "AgentTests.unbornRepoIsReadOnly"; await unbornRepoIsReadOnly()
        current = "AgentTests.allowlistDetectsSwiftAndNpm"; allowlistDetectsSwiftAndNpm()
        current = "AgentTests.subfolderWorktreeKeepsTheRelativePath"; await subfolderWorktreeKeepsTheRelativePath()
        current = "AgentTests.resumeReusesTheWorktree"; await resumeReusesTheWorktree()
        current = "AgentTests.claudeMdSymlinkOutsideTheRepoIsIgnored"; await claudeMdSymlinkOutsideTheRepoIsIgnored()
        current = "AgentTests.emptyCheckFailsWithoutRunning"; await emptyCheckFailsWithoutRunning()
        current = "AgentTests.commandCheckPassAndFail"; await commandCheckPassAndFail()
        current = "AgentTests.commandCheckExpectMismatchFails"; await commandCheckExpectMismatchFails()
        current = "AgentTests.commandCheckTimesOut"; await commandCheckTimesOut()
        current = "AgentTests.commandCheckEvidenceIsTheTail"; await commandCheckEvidenceIsTheTail()
        current = "AgentTests.fileExistsCheck"; await fileExistsCheck()
        current = "AgentTests.fileExistsRejectsEscapes"; await fileExistsRejectsEscapes()
        current = "AgentTests.reviewUsesVerifierAnswer"; await reviewUsesVerifierAnswer()
        current = "AgentTests.reviewWithBadAnswerCannotCheck"; await reviewWithBadAnswerCannotCheck()
        current = "AgentTests.reviewFailureCannotCheckAndCostCounts"; await reviewFailureCannotCheckAndCostCounts()
        current = "AgentTests.reviewCostSumsAndBudgetGuards"; await reviewCostSumsAndBudgetGuards()
    }

    func jobRoundTripsThroughJSON() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let build = Check(kind: .command, value: "swift build", expect: "Build complete")
        let step = Step(id: 1, title: "Build it", instructions: "Run the build.", checks: [build],
                        status: .pending, attempts: 0, workerSession: nil, lastFailure: nil)
        let plan = JobPlan(goal: "Ship it", why: nil, assumptions: ["macOS"], risks: [], question: nil, steps: [step])
        let job = Job(id: "j1", request: "build the app", folder: "/tmp/app", state: .awaitingApproval, reason: nil,
                      plan: plan, settings: JobSettings(), spentUSD: 0, replans: 0, approvedRules: [], pendingRules: [],
                      readOnly: false, notices: [], report: nil, createdAt: now, updatedAt: now)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        do {
            let decoded = try decoder.decode(Job.self, from: try encoder.encode(job))
            check(decoded == job)
        } catch { check(false) }

        // The id starts with the local date, so jobs sort by when they were made.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        let id = Job.newID(now: now)
        check(id.hasPrefix("j" + formatter.string(from: now) + "-"))
        let parts = id.split(separator: "-")
        check(parts.count == 3 && parts[1].count == 6 && parts[2].count == 4)
        check(parts[2].allSatisfy { "0123456789abcdef".contains($0) })
        check(JobState.awaitingApproval.rawValue == "awaiting_approval")
        check(StepStatus.verifying.rawValue == "verifying")
        check(Verdict.cannotCheck.rawValue == "cannot_check")
        check(CheckKind.fileExists.rawValue == "file_exists")
    }

    // MARK: State machine

    private let t0 = Date(timeIntervalSince1970: 1_796_000_000)
    private let t1 = Date(timeIntervalSince1970: 1_796_000_100)
    private let build = Check(kind: .command, value: "swift build", expect: "Build complete")

    private func newJob(settings: JobSettings = JobSettings()) -> Job {
        Job(id: "j1", request: "build", folder: "/tmp/app", settings: settings, createdAt: t0, updatedAt: t0)
    }

    private func plan(steps: Int = 2, question: String? = nil) -> JobPlan {
        JobPlan(goal: "Ship", question: question, steps: (1...max(steps, 1)).map {
            Step(id: $0, title: "Step \($0)", instructions: "Do \($0)", checks: [build])
        })
    }

    private func pass(_ evidence: String = "ok") -> [CheckResult] { [CheckResult(check: build, verdict: .pass, evidence: evidence)] }
    private func fail(_ evidence: String) -> [CheckResult] { [CheckResult(check: build, verdict: .fail, evidence: evidence)] }

    private func apply(_ job: Job, _ events: JobEvent...) -> Job {
        events.reduce(job) { JobMachine.apply($1, to: $0, now: t1) }
    }

    /// A job already approved and working on a two-step plan.
    private func workingJob(settings: JobSettings = JobSettings()) -> Job {
        apply(newJob(settings: settings), .started, .planned(plan()), .approved)
    }

    func machineHappyPath() {
        var job = newJob()
        check(JobMachine.next(job) == .waitForOwner("queued"))
        job = apply(job, .started)
        check(job.state == .planning && JobMachine.next(job) == .plan)
        job = apply(job, .planned(plan()))
        check(job.state == .awaitingApproval && JobMachine.next(job) == .waitForOwner("approve the plan"))
        job = apply(job, .approved)
        check(job.state == .working && JobMachine.next(job) == .runStep(1))
        for id in 1...2 {
            job = apply(job, .stepStarted(id, session: "s\(id)"))
            check(job.plan?.steps[id - 1].status == .running && job.plan?.steps[id - 1].workerSession == "s\(id)")
            job = apply(job, .stepFinished(id, denials: []))
            check(JobMachine.next(job) == .verifyStep(id))
            job = apply(job, .checked(id, pass()))
            check(job.plan?.steps[id - 1].status == .passed)
            if id == 1 { check(JobMachine.next(job) == .runStep(2)) }
        }
        check(JobMachine.next(job) == .writeReport && job.state == .working)
        job = apply(job, .reported("All done."))
        check(job.state == .done && job.report == "All done." && JobMachine.next(job) == .finished)
        check(job.updatedAt == t1 && job.createdAt == t0)
    }

    func machineRequiresApprovalBeforeWork() {
        let job = apply(newJob(), .started, .planned(plan()))
        check(JobMachine.next(job) == .waitForOwner("approve the plan"))
        // Step events before approval do not move the job into work.
        check(job.state == .awaitingApproval && job.plan?.steps.allSatisfy { $0.status == .pending } == true)
    }

    func machineDoubleApproveIsNoOp() {
        let working = workingJob()
        let again = JobMachine.apply(.approved, to: working, now: Date(timeIntervalSince1970: 1_797_000_000))
        check(again == working)
        // Approving a job that is not waiting changes nothing, not even updatedAt.
        let queued = newJob()
        check(JobMachine.apply(.approved, to: queued, now: t1) == queued)
        let planning = apply(newJob(), .started)
        check(JobMachine.apply(.approved, to: planning, now: t1) == planning)
    }

    func machineRetryThenBlock() {
        var job = workingJob()   // maxRetries 2
        job = apply(job, .stepStarted(1, session: nil), .stepFinished(1, denials: []), .checked(1, fail("build broke\nline two")))
        check(job.plan?.steps[0].status == .failed && job.plan?.steps[0].lastFailure == "build broke\nline two")
        check(JobMachine.next(job) == .decideFix(1))
        job = apply(job, .fixDecision(1, .retry))
        check(job.plan?.steps[0].attempts == 1 && job.plan?.steps[0].status == .pending && JobMachine.next(job) == .runStep(1))
        job = apply(job, .stepStarted(1, session: nil), .stepFinished(1, denials: []), .checked(1, fail("still broken")), .fixDecision(1, .retry))
        check(job.plan?.steps[0].attempts == 2 && job.state == .working)
        job = apply(job, .stepStarted(1, session: nil), .stepFinished(1, denials: []), .checked(1, fail("third failure\nmore")))
        check(JobMachine.next(job) == .decideFix(1) && job.plan?.steps[0].attempts == 2)
        // At the cap a retry becomes a block.
        let capped = apply(job, .fixDecision(1, .retry))
        check(capped.state == .blocked && capped.reason == "step 1 failed: third failure")
        check(capped.plan?.steps[0].attempts == 2 && JobMachine.next(capped) == .writeReport)
        let blocked = apply(job, .fixDecision(1, .block))
        check(blocked.state == .blocked && blocked.reason == "step 1 failed: third failure")
        check(JobMachine.next(apply(blocked, .reported("Stopped."))) == .finished)
    }

    func machineReplanNeedsReapproval() {
        var job = workingJob()   // maxReplans 1
        job = apply(job, .stepStarted(1, session: nil), .stepFinished(1, denials: []), .checked(1, fail("nope")), .fixDecision(1, .replan))
        check(job.state == .planning && job.plan == nil && job.replans == 1 && JobMachine.next(job) == .plan)
        job = apply(job, .planned(plan(steps: 1)))
        check(job.state == .awaitingApproval && JobMachine.next(job) == .waitForOwner("approve the plan"))
        job = apply(job, .approved, .stepStarted(1, session: nil), .stepFinished(1, denials: []), .checked(1, fail("again")))
        job = apply(job, .fixDecision(1, .replan))
        check(job.state == .blocked && job.reason == "step 1 failed: again" && job.replans == 1)
    }

    func machineRejectsBadPlans() {
        let noChecks = JobPlan(goal: "g", steps: [Step(id: 1, title: "t", instructions: "i", checks: [])])
        var job = apply(newJob(), .started, .planned(noChecks))
        check(job.state == .blocked && job.reason == "the plan had a step with no checks" && job.plan == nil)
        check(JobMachine.next(job) == .writeReport)
        job = apply(newJob(), .started, .planned(JobPlan(goal: "g", steps: [])))
        check(job.state == .blocked && job.reason == "the plan had a step with no checks")
        job = apply(newJob(), .started, .planned(plan(question: "Which database?")))
        check(job.state == .blocked && job.reason == "Which database?")
        check(JobMachine.next(apply(job, .reported("Asked."))) == .finished)
        job = apply(newJob(), .started, .planRejected("too vague"))
        check(job.state == .blocked && job.reason == "too vague")
    }

    func machineBudgetStops() {
        var job = workingJob()   // cap 3
        job = apply(job, .spent(2.3))
        check(job.notices.isEmpty && job.state == .working)
        job = apply(job, .spent(0.1))
        check(job.notices == ["80% of the $3 budget used"] && job.state == .working)
        job = apply(job, .spent(0.2))
        check(job.notices.count == 1)
        job = apply(job, .spent(0.4))
        check(job.state == .blocked && job.reason == "budget" && job.notices.count == 1)
        check(JobMachine.next(job) == .writeReport)
        check(apply(job, .reported("Out of budget.")).state == .blocked)
        // Hitting the cap while still planning stops the job before any plan or step runs.
        var early = apply(newJob(), .started, .spent(3.0))
        check(early.state == .blocked && early.reason == "budget" && early.notices.count == 1)
        early = apply(early, .reported("x"))
        check(JobMachine.next(early) == .finished)
    }

    func machineDenialsWaitForOwner() {
        var job = workingJob()
        job = apply(job, .stepStarted(1, session: "s1"), .stepFinished(1, denials: ["Bash(npm install)"]))
        check(job.pendingRules == ["Bash(npm install)"] && job.plan?.steps[0].status == .running)
        check(JobMachine.next(job) == .waitForOwner("allow: Bash(npm install)"))
        job = apply(job, .rulesApproved(["Bash(npm install)"]))
        check(job.approvedRules == ["Bash(npm install)"] && job.pendingRules.isEmpty && job.state == .working)
        check(job.plan?.steps[0].status == .pending && job.plan?.steps[0].attempts == 0 && JobMachine.next(job) == .runStep(1))
        job = apply(job, .rulesApproved(["Bash(npm install)"]))
        check(job.approvedRules == ["Bash(npm install)"])
        let two = apply(workingJob(), .stepFinished(1, denials: ["Bash(a)", "Bash(b)"]))
        check(JobMachine.next(two) == .waitForOwner("allow: Bash(a), Bash(b)"))
    }

    func machineFinalStatesAndCheckResults() {
        // A cannot-check result does not pass the step.
        let unsure = CheckResult(check: build, verdict: .cannotCheck, evidence: "no access")
        let job = apply(workingJob(), .stepFinished(1, denials: []), .checked(1, pass("fine") + [unsure]))
        check(job.plan?.steps[0].status == .failed && job.plan?.steps[0].lastFailure == "no access")
        // Several failing results are joined by newline.
        let both = apply(workingJob(), .checked(1, fail("one") + fail("two")))
        check(both.plan?.steps[0].lastFailure == "one\ntwo")
        // Reporting does not finish a job with unpassed steps.
        let early = apply(workingJob(), .reported("early"))
        check(early.state == .working && early.report == "early")
        // Cancel and failure end the job; a report then ends the loop.
        let stopped = apply(workingJob(), .cancelled)
        check(stopped.state == .stopped && JobMachine.next(stopped) == .writeReport)
        check(JobMachine.next(apply(stopped, .reported("r"))) == .finished)
        let failed = apply(workingJob(), .failed("worker crashed"))
        check(failed.state == .failed && failed.reason == "worker crashed")
        check(apply(failed, .cancelled).state == .failed)
        // Events round-trip through JSON for the journal.
        let events: [JobEvent] = [.started, .planned(plan()), .stepStarted(1, session: nil), .stepFinished(1, denials: ["x"]),
                                  .checked(1, fail("e")), .fixDecision(1, .replan), .spent(0.5), .reported("r")]
        if let data = try? JSONEncoder().encode(events), let back = try? JSONDecoder().decode([JobEvent].self, from: data) {
            check(back == events)
        } else { check(false) }
    }

    func machineLateEventsCannotReviveFinishedJob() {
        // A cancel lands while the runner is still deciding how to fix a failed step.
        let failedStep = apply(workingJob(), .stepFinished(1, denials: []), .checked(1, fail("nope")))
        let cancelled = apply(failedStep, .cancelled)
        let late = apply(cancelled, .fixDecision(1, .replan))
        check(late == cancelled && late.state == .stopped && late.plan != nil && late.replans == 0)
        check(JobMachine.next(late) == .writeReport)
        check(apply(cancelled, .fixDecision(1, .retry)) == cancelled)

        // Every late event leaves a stopped job untouched, updatedAt included.
        let stopped = apply(workingJob(), .stepStarted(1, session: nil), .cancelled)
        let later = Date(timeIntervalSince1970: 1_797_000_000)
        let events: [JobEvent] = [.fixDecision(1, .replan), .fixDecision(1, .retry), .stepStarted(2, session: "s"),
                                  .stepFinished(1, denials: []), .stepFinished(1, denials: ["Bash(x)"]),
                                  .rulesApproved(["Bash(x)"]), .checked(1, pass()), .checked(1, fail("x"))]
        for event in events { check(JobMachine.apply(event, to: stopped, now: later) == stopped) }
    }
    // MARK: Journal

    private func tempPaths() -> AgentPaths {
        AgentPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent("nova-journal-" + UUID().uuidString))
    }

    func journalReplaysToSameJob() {
        let paths = tempPaths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let journal = JobJournal(paths: paths)
        let events: [JobEvent] = [.started, .planned(plan()), .approved, .stepStarted(1, session: "s1"), .spent(0.5)]
        do {
            try journal.create(newJob())
            var last = newJob()
            for (i, event) in events.enumerated() {
                let at = t0.addingTimeInterval(Double(i + 1))
                last = try journal.append("j1", event, at: at)
            }
            let expected = events.enumerated().reduce(newJob()) {
                JobMachine.apply($1.element, to: $0, now: t0.addingTimeInterval(Double($1.offset + 1)))
            }
            check(last == expected)
            do { let loaded = try journal.load("j1"); check(loaded == expected) }
            check(expected.state == .working && expected.spentUSD == 0.5)
        } catch { check(false) }
    }

    func journalIgnoresTornLastLine() {
        let paths = tempPaths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let journal = JobJournal(paths: paths)
        do {
            try journal.create(newJob())
            let before = try journal.append("j1", .started, at: t1)
            let file = paths.job("j1").appendingPathComponent("journal.jsonl")
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd(); try handle.write(contentsOf: Data("{\"at\":\"2026".utf8)); try handle.close()
            do { let loaded = try journal.load("j1"); check(loaded == before) }
            // A complete line that does not decode, with no newline, is also a torn write.
            let handle2 = try FileHandle(forWritingTo: file)
            try handle2.seekToEnd(); try handle2.write(contentsOf: Data("{\"at\":1}".utf8)); try handle2.close()
            do { let loaded = try journal.load("j1"); check(loaded == before) }
            // The next append drops the torn tail instead of gluing onto it.
            let after = try journal.append("j1", .spent(1.0), at: t1)
            let reloaded = try journal.load("j1")
            check(after.spentUSD == 1.0 && reloaded == after)
        } catch { check(false) }
    }

    func journalResumeDoesNotDoubleCountSpend() {
        let paths = tempPaths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let journal = JobJournal(paths: paths)
        do {
            try journal.create(newJob())
            _ = try journal.append("j1", .spent(1.0), at: t1)
            let first = try journal.load("j1")
            let second = try JobJournal(paths: paths).load("j1")
            check(first.spentUSD == 1.0 && second.spentUSD == 1.0 && first == second)
        } catch { check(false) }
    }

    func journalCreateAndAllRules() {
        let paths = tempPaths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let journal = JobJournal(paths: paths)
        check(paths.job("a") == paths.jobs.appendingPathComponent("a"))
        check(paths.worktree("a") == paths.jobs.appendingPathComponent("a/worktree"))
        check(paths.socket.lastPathComponent == "agent.sock" && paths.lock.lastPathComponent == "agent.lock")
        let later = Job(id: "b", request: "r", folder: "/x", createdAt: t1, updatedAt: t1)
        let earlier = Job(id: "a", request: "r", folder: "/x", createdAt: t0, updatedAt: t0)
        do {
            try journal.create(later); try journal.create(earlier)
            func mode(_ url: URL) -> Int? {
                (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
            }
            check(mode(paths.job("a")) == 0o700)
            check(mode(paths.job("a").appendingPathComponent("job.json")) == 0o600)
            check(mode(paths.job("a").appendingPathComponent("journal.jsonl")) == 0o600)
            var threw = false
            do { try journal.create(earlier) } catch { threw = true }
            check(threw)
            // A folder that fails to load is skipped, not thrown.
            try FileManager.default.createDirectory(at: paths.job("broken"), withIntermediateDirectories: true)
            check(journal.all().map(\.id) == ["a", "b"])
            check(JobJournal(paths: tempPaths()).all().isEmpty)
        } catch { check(false) }
    }

    func journalMiddleBadLineThrows() {
        let paths = tempPaths(); defer { try? FileManager.default.removeItem(at: paths.root) }
        let journal = JobJournal(paths: paths)
        do {
            try journal.create(newJob())
            _ = try journal.append("j1", .started, at: t1)
            let file = paths.job("j1").appendingPathComponent("journal.jsonl")
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd(); try handle.write(contentsOf: Data("garbage\n".utf8)); try handle.close()
            _ = try? journal.append("j1", .approved, at: t1)   // never reached by a healthy file; the log is now damaged
            var threw = false
            do { _ = try journal.load("j1") } catch { threw = true }
            check(threw)
        } catch { check(false) }
    }

    // MARK: Lead and verifier protocol

    static let goodPlanJSON = """
    {"goal":"Add a flag","why":"owner asked","assumptions":["swift 6"],"risks":[],"question":"",
     "steps":[
      {"title":"Edit","instructions":"Add the flag.","checks":[{"kind":"command","value":"swift build","expect":"Build complete"}]},
      {"title":"Check","instructions":"Look at it.","checks":[{"kind":"file_exists","value":"a.txt"},{"kind":"review","value":"flag is documented"}]}
     ]}
    """

    func decodesAGoodPlan() {
        guard case .success(let plan) = LeadProtocol.decodePlan("  \n" + Self.goodPlanJSON + "\n ") else { check(false); return }
        check(plan.goal == "Add a flag" && plan.why == "owner asked" && plan.assumptions == ["swift 6"] && plan.risks.isEmpty)
        check(plan.question == nil)
        check(plan.steps.map(\.id) == [1, 2])
        check(plan.steps.allSatisfy { $0.status == .pending && $0.attempts == 0 })
        check(plan.steps[0].checks == [Check(kind: .command, value: "swift build", expect: "Build complete")])
        check(plan.steps[1].checks.map(\.kind) == [.fileExists, .review])
        check(plan.steps[1].title == "Check" && plan.steps[1].instructions == "Look at it.")
        if case .success(let asked) = LeadProtocol.decodePlan(#"{"goal":"g","assumptions":[],"risks":[],"question":"Which folder?","steps":[{"title":"t","instructions":"i","checks":[{"kind":"review","value":"v"}]}]}"#) {
            check(asked.question == "Which folder?")
        } else { check(false) }
        check(LeadProtocol.decodePlan(#"{"goal":"g","assumptions":[],"risks":[],"steps":[{"title":"t","instructions":"i","checks":[{"kind":"bogus","value":"v"}]}]}"#) == .failure(.invalidJSON))
    }

    func rejectsPlanStepWithoutChecks() {
        let json = #"{"goal":"g","assumptions":[],"risks":[],"steps":[{"title":"a","instructions":"i","checks":[{"kind":"review","value":"v"}]},{"title":"b","instructions":"i","checks":[]}]}"#
        check(LeadProtocol.decodePlan(json) == .failure(.stepWithoutChecks(2)))
        check(LeadError.stepWithoutChecks(2).reason == "Step 2 of Claude's plan had no checks.")
    }

    func rejectsEmptyAndGarbage() {
        check(LeadProtocol.decodePlan("") == .failure(.empty))
        check(LeadProtocol.decodePlan("  \n ") == .failure(.empty))
        check(LeadProtocol.decodePlan("not json") == .failure(.invalidJSON))
        check(LeadProtocol.decodePlan(#"{"goal":"x","steps":[]}"#) == .failure(.noSteps))
        check(LeadProtocol.decodePlan(#"{"goal":"x","assumptions":[],"risks":[],"steps":[]}"#) == .failure(.noSteps))
        check(LeadError.empty.reason == "Claude gave no plan.")
        check(LeadError.invalidJSON.reason == "Claude's plan could not be read.")
        check(LeadError.noSteps.reason == "Claude's plan had no steps.")
    }

    func decodesFixAndReview() {
        if case .success(let (decision, note)) = LeadProtocol.decodeFix(#"{"decision":"replan","note":"wrong approach"}"#) {
            check(decision == .replan && note == "wrong approach")
        } else { check(false) }
        if case .failure(let e) = LeadProtocol.decodeFix(#"{"decision":"maybe","note":"x"}"#) { check(e == .invalidJSON) } else { check(false) }
        if case .failure(let e) = LeadProtocol.decodeFix("") { check(e == .empty) } else { check(false) }
        if case .success(let (verdict, evidence)) = LeadProtocol.decodeReview(#"{"verdict":"cannot_check","evidence":"no access"}"#) {
            check(verdict == .cannotCheck && evidence == "no access")
        } else { check(false) }
        if case .success(let (verdict, _)) = LeadProtocol.decodeReview(#"{"verdict":"pass","evidence":"ok"}"#) { check(verdict == .pass) } else { check(false) }
        if case .failure(let e) = LeadProtocol.decodeReview("nope") { check(e == .invalidJSON) } else { check(false) }
        for schema in [LeadProtocol.planSchema, LeadProtocol.fixSchema, LeadProtocol.reviewSchema] {
            let object = try? JSONSerialization.jsonObject(with: Data(schema.utf8)) as? [String: Any]
            check(object != nil && object?["additionalProperties"] as? Bool == false)
        }
    }

    func promptsAreRedacted() {
        let key = "sk-ant-" + "api03-" + String(repeating: "a1B2c3D4", count: 6)
        let prompt = LeadProtocol.planPrompt(request: "use \(key) to deploy", folder: "/tmp/x", readOnly: false,
                                             dirtyNote: "token \(key)", projectNotes: "key \(key)")
        check(!prompt.contains(key) && prompt.contains("[redacted: api key]"))
        let step = Step(id: 1, title: "t", instructions: "run with \(key)", checks: [Check(kind: .review, value: "no \(key)")],
                        lastFailure: "failed with \(key)")
        let now = Date(timeIntervalSince1970: 0)
        let job = Job(id: "j", request: "r \(key)", folder: "/tmp/\(key)", createdAt: now, updatedAt: now)
        let result = CheckResult(check: step.checks[0], verdict: .fail, evidence: "saw \(key)")
        for text in [LeadProtocol.workerPrompt(job: job, step: step), LeadProtocol.fixPrompt(job: job, step: step, failures: [result]),
                     LeadProtocol.reviewPrompt(step: step, criterion: "criterion \(key)")] {
            check(!text.contains(key))
        }
    }

    func promptsCarryTheRules() {
        let plan = LeadProtocol.planPrompt(request: "do it", folder: "/tmp/x", readOnly: true, dirtyNote: nil, projectNotes: nil)
        check(plan.contains("at least one check") && plan.contains("exits 0") && plan.contains("commit"))
        check(plan.contains("inside the folder") && plan.contains("read-only"))
        let writable = LeadProtocol.planPrompt(request: "do it", folder: "/tmp/x", readOnly: false, dirtyNote: nil, projectNotes: nil)
        check(!writable.contains("read-only"))
        let step = Step(id: 1, title: "Edit", instructions: "Add it.", checks: [Check(kind: .command, value: "make test")],
                        lastFailure: "tests broke")
        let now = Date(timeIntervalSince1970: 0)
        var job = Job(id: "j", request: "r", folder: "/tmp/x", createdAt: now, updatedAt: now)
        job.plan = JobPlan(goal: "The goal", steps: [step])
        let worker = LeadProtocol.workerPrompt(job: job, step: step)
        check(worker.contains("The goal") && worker.contains("Add it.") && worker.contains("make test"))
        check(worker.contains("The last attempt failed the checks:") && worker.contains("tests broke"))
        let long = String(repeating: "x", count: 3000)
        let fix = LeadProtocol.fixPrompt(job: job, step: step, failures: [CheckResult(check: step.checks[0], verdict: .fail, evidence: long)])
        check(fix.contains("make test") && fix.contains("fail") && fix.contains(String(repeating: "x", count: 1500)) && !fix.contains(String(repeating: "x", count: 1501)))
    }
}


// MARK: - Claude runner

extension AgentTests {
    func argumentsAreExact() {
        let folder = URL(fileURLWithPath: "/tmp/app")
        let worker = ClaudeRequest(prompt: "Fix the build", folder: folder, model: "sonnet", budgetUSD: 1.5, schema: nil,
                                   allowedTools: ["Bash(swift build)", "Edit(/tmp/app/a.swift)"],
                                   permissionMode: "acceptEdits", resume: "sess-1", role: "worker")
        check(ClaudeCLI.arguments(for: worker) == [
            "-p", "Fix the build", "--output-format", "stream-json", "--verbose", "--model", "sonnet",
            "--max-budget-usd", "1.50", "--setting-sources", "", "--strict-mcp-config", "--permission-mode", "acceptEdits",
            "--resume", "sess-1", "--allowedTools", "Bash(swift build)", "Edit(/tmp/app/a.swift)",
        ])
        let lead = ClaudeRequest(prompt: "Plan it", folder: folder, model: "opus", budgetUSD: 0.05, schema: "{\"type\":\"object\"}",
                                 allowedTools: [], permissionMode: "default", resume: nil, role: "lead")
        check(ClaudeCLI.arguments(for: lead) == [
            "-p", "Plan it", "--output-format", "stream-json", "--verbose", "--model", "opus",
            "--max-budget-usd", "0.05", "--setting-sources", "", "--strict-mcp-config", "--permission-mode", "default",
            "--json-schema", "{\"type\":\"object\"}",
        ])
        // A key in the prompt never reaches the command line.
        let leaky = ClaudeRequest(prompt: "use key sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123456789", folder: folder, model: "haiku",
                                  budgetUSD: 1, schema: nil, allowedTools: [], permissionMode: "default", resume: nil, role: "lead")
        check(!ClaudeCLI.arguments(for: leaky)[1].contains("abcdefghijklmnop"))
    }

    func parsesStructuredResultFixture() {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/claude-json-schema-result.json")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let result = ClaudeCLI.parse(lines: text.split(separator: "\n").map(String.init), folder: URL(fileURLWithPath: "/tmp/app"))
        check(result.ok)
        check(result.error == nil)
        check(result.costUSD > 0)
        check(result.sessionID != nil)
        // The probe's model answered with the schema's one required field; its value is what Haiku chose to write.
        let object = result.structured.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        check((object?["answer"] as? String)?.contains("ok") == true)
        check(result.denials.isEmpty)
    }

    func extendedDenialsBecomeRules() {
        let line = #"{"type":"result","subtype":"success","is_error":false,"session_id":"s9","total_cost_usd":0.01,"permission_denials":[{"tool_name":"Bash","tool_use_id":"t1","tool_input":{"command":"npm install"}}],"result":"blocked"}"#
        let result = ClaudeCLI.parse(lines: [line], folder: URL(fileURLWithPath: "/tmp/app"))
        check(result.denials == ["Bash(npm install)"])
        check(result.sessionID == "s9")
        check(result.structured == nil)
        // An error result is not a success, but it still cost money and keeps its session.
        let stop = #"{"type":"result","subtype":"error_max_budget_usd","is_error":true,"session_id":"s7","total_cost_usd":0.05,"permission_denials":[],"result":""}"#
        let stopped = ClaudeCLI.parse(lines: [stop], folder: URL(fileURLWithPath: "/tmp/app"))
        check(!stopped.ok)
        check(stopped.error?.contains("error_max_budget_usd") == true)
        check(stopped.costUSD == 0.05)
        check(stopped.sessionID == "s7")
        // No result line at all is not a finished run.
        check(!ClaudeCLI.parse(lines: [], folder: URL(fileURLWithPath: "/tmp/app")).ok)
    }

    func missingClaudeFailsClearly() async {
        let request = ClaudeRequest(prompt: "hi", folder: URL(fileURLWithPath: "/tmp"), model: "haiku", budgetUSD: 0.05, schema: nil,
                                    allowedTools: [], permissionMode: "default", resume: nil, role: "lead")
        let result = await ClaudeCLI(executable: nil, metrics: nil).run(request)
        check(!result.ok)
        check(result.error == "Claude Code was not found")
    }
}

extension AgentTests {
    /// A stand-in for `claude`: a shell script, so nothing here reaches the real Claude Code.
    private func standIn(_ body: String, in dir: URL) throws -> URL {
        let script = dir.appendingPathComponent("fake-claude")
        try ("#!/bin/sh\n" + body + "\n").write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }

    func runnerReadsAStandInProcess() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nova-agent-cli-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let request = ClaudeRequest(prompt: "hi", folder: dir, model: "haiku", budgetUSD: 0.05, schema: nil,
                                    allowedTools: [], permissionMode: "default", resume: nil, role: "lead")
        do {
            // Success: runs in the request's folder, stdin is closed, one metrics record is written.
            let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/claude-json-schema-result.json")
            let ok = try standIn("cat >/dev/null; pwd > cwd.txt; cat '\(fixture.path)'", in: dir)
            let store = dir.appendingPathComponent("metrics.jsonl")
            let result = await ClaudeCLI(executable: ok, metrics: RunMetrics(storeURL: store)).run(request)
            check(result.ok)
            check(result.structured != nil)
            let cwd = (try? String(contentsOf: dir.appendingPathComponent("cwd.txt"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
            check(cwd.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == dir.resolvingSymlinksInPath().path } == true)
            let records = RunMetrics.load(store)
            check(records.count == 1)
            check(records.first?.model == "haiku")

            // Non-zero exit: the stderr tail is the error.
            let bad = try standIn("echo boom >&2; exit 3", in: dir)
            let failed = await ClaudeCLI(executable: bad, metrics: nil).run(request)
            check(!failed.ok)
            check(failed.error == "boom")

            // A run that never finishes is stopped.
            let slow = try standIn("sleep 30", in: dir)
            let started = Date()
            let timedOut = await ClaudeCLI(executable: slow, metrics: nil, timeout: 0.5).run(request)
            check(!timedOut.ok)
            check(timedOut.error == "Claude Code did not finish in 15 minutes")
            check(Date().timeIntervalSince(started) < 10)
        } catch { check(false) }
    }

    // MARK: Workspace (real git in temp folders)

    /// A temp area with `repo/` as a git repository (one commit unless `commit` is false). Local identity only.
    private func makeRepo(commit: Bool = true) -> (root: URL, repo: URL, paths: AgentPaths) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nova-ws-\(UUID().uuidString)")
        let repo = root.appendingPathComponent("repo")
        try? FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        func sh(_ args: String...) { _ = shell(args, in: repo) }
        sh("git", "init", "-q", "-b", "main")
        sh("git", "config", "user.name", "t")
        sh("git", "config", "user.email", "t@t")
        if commit {
            try? "one\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
            sh("git", "add", "a.txt")
            sh("git", "commit", "-q", "-m", "init")
        }
        return (root, repo, AgentPaths(root: root.appendingPathComponent("nova")))
    }

    /// Removes the job worktree through git, then the temp area.
    private func cleanUp(_ area: (root: URL, repo: URL, paths: AgentPaths), jobID: String) {
        _ = shell(["git", "worktree", "remove", "--force", area.paths.worktree(jobID).path], in: area.repo)
        try? FileManager.default.removeItem(at: area.root)
    }

    func worktreeIsCutOnItsOwnBranch() async {
        let area = makeRepo()
        defer { cleanUp(area, jobID: "j1") }
        try? "Use tabs.\n".write(to: area.repo.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        _ = shell(["git", "add", "CLAUDE.md"], in: area.repo)
        _ = shell(["git", "commit", "-q", "-m", "notes"], in: area.repo)
        do {
            let prepared = try await GitWorkspace().prepare(jobID: "j1", folder: area.repo, paths: area.paths)
            let worktree = area.paths.worktree("j1")
            check(!prepared.readOnly)
            check(prepared.folder.resolvingSymlinksInPath().path == worktree.resolvingSymlinksInPath().path)
            check(FileManager.default.fileExists(atPath: worktree.appendingPathComponent("a.txt").path))
            check(shell(["git", "branch", "--show-current"], in: worktree).trimmingCharacters(in: .whitespacesAndNewlines) == "nova/j1")
            check(shell(["git", "branch", "--show-current"], in: area.repo).trimmingCharacters(in: .whitespacesAndNewlines) == "main")
            check(prepared.dirtyNote == nil)
            let root = area.paths.worktree("j1").resolvingSymlinksInPath().path
            check(prepared.allowlist.contains("Edit(/\(root)/**)") && prepared.allowlist.contains("Write(/\(root)/**)"))
            check(!prepared.allowlist.contains("Edit") && !prepared.allowlist.contains("Write"))
            check(prepared.projectNotes == "Use tabs.\n")
            let mode = (try? FileManager.default.attributesOfItem(atPath: area.paths.job("j1").path)[.posixPermissions] as? Int) ?? 0
            check(mode == 0o700)
        } catch { check(false) }
    }

    func dirtyFolderIsNamedInTheNote() async {
        let area = makeRepo()
        defer { cleanUp(area, jobID: "j2") }
        try? "x".write(to: area.repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8) // untracked
        do {
            let prepared = try await GitWorkspace().prepare(jobID: "j2", folder: area.repo, paths: area.paths)
            check(prepared.dirtyNote == "Your uncommitted changes are not in Nova's copy: b.txt.")
        } catch { check(false) }
        // More than five paths: the first five, then a count.
        for name in ["c", "d", "e", "f", "g", "h"] {
            try? "x".write(to: area.repo.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
        }
        let many = GitWorkspace.dirtyNote(porcelain: shell(["git", "status", "--porcelain"], in: area.repo))
        check(many?.hasSuffix("and 2 more.") == true) // b, c..h = 7 paths
        check(many?.contains("a.txt") == false)
    }

    func nonGitFolderIsReadOnly() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nova-ws-\(UUID().uuidString)")
        let plain = root.appendingPathComponent("plain")
        defer { try? FileManager.default.removeItem(at: root) }
        try? FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        do {
            let prepared = try await GitWorkspace().prepare(jobID: "j3", folder: plain, paths: AgentPaths(root: root.appendingPathComponent("nova")))
            check(prepared.readOnly)
            check(prepared.folder == plain)
            check(prepared.allowlist == ["Read", "Grep", "Glob", "Bash(git status)"])
            check(!FileManager.default.fileExists(atPath: root.appendingPathComponent("nova").path))
        } catch { check(false) }
    }

    func unbornRepoIsReadOnly() async {
        let area = makeRepo(commit: false)
        defer { try? FileManager.default.removeItem(at: area.root) }
        do {
            let prepared = try await GitWorkspace().prepare(jobID: "j4", folder: area.repo, paths: area.paths)
            check(prepared.readOnly)
            check(prepared.folder == area.repo)
            check(prepared.dirtyNote == "This folder's git repository has no commits yet, so Nova can only read it.")
            check(!prepared.allowlist.contains("Edit"))
        } catch { check(false) }
    }

    func allowlistDetectsSwiftAndNpm() {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("nova-allow-\(UUID().uuidString)")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let base = ["Read", "Grep", "Glob", "Bash(git status)"]
        let root = dir.resolvingSymlinksInPath().path
        let scoped = ["Edit(/\(root)/**)", "Write(/\(root)/**)"]
        check(GitWorkspace.allowlist(for: dir, readOnly: true) == base)
        check(GitWorkspace.allowlist(for: dir, readOnly: false) == base + scoped)
        try? "// swift".write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try? "{\"scripts\":{\"build\":\"tsc\"}}".write(to: dir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        check(GitWorkspace.allowlist(for: dir, readOnly: true) == base) // read-only: no build rules
        check(GitWorkspace.allowlist(for: dir, readOnly: false)
              == base + scoped + ["Bash(swift build:*)", "Bash(swift test:*)", "Bash(swift run:*)"]) // no npm test script
        try? "{\"scripts\":{\"test\":\"jest\"}}".write(to: dir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try? "".write(to: dir.appendingPathComponent("pytest.ini"), atomically: true, encoding: .utf8)
        check(GitWorkspace.allowlist(for: dir, readOnly: false)
              == base + scoped + ["Bash(swift build:*)", "Bash(swift test:*)", "Bash(swift run:*)",
                                  "Bash(npm test:*)", "Bash(npm run test:*)", "Bash(pytest:*)", "Bash(python -m pytest:*)"])
        check(GitWorkspace.allowlist(for: dir, readOnly: true) == base)
    }

    func claudeMdSymlinkOutsideTheRepoIsIgnored() async {
        let area = makeRepo()
        defer { cleanUp(area, jobID: "j9") }
        let secret = area.root.appendingPathComponent("secret.txt")
        try? "TOP SECRET".write(to: secret, atomically: true, encoding: .utf8)
        try? FileManager.default.createSymbolicLink(at: area.repo.appendingPathComponent("CLAUDE.md"), withDestinationURL: secret)
        _ = shell(["git", "add", "CLAUDE.md"], in: area.repo)
        _ = shell(["git", "commit", "-q", "-m", "link"], in: area.repo)
        do {
            let prepared = try await GitWorkspace().prepare(jobID: "j9", folder: area.repo, paths: area.paths)
            check(prepared.projectNotes == nil)
        } catch { check(false) }
    }

    func subfolderWorktreeKeepsTheRelativePath() async {
        let area = makeRepo()
        defer { cleanUp(area, jobID: "j5") }
        let sub = area.repo.appendingPathComponent("pkg/inner")
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try? "// swift".write(to: sub.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        _ = shell(["git", "add", "pkg"], in: area.repo)
        _ = shell(["git", "commit", "-q", "-m", "pkg"], in: area.repo)
        do {
            let prepared = try await GitWorkspace().prepare(jobID: "j5", folder: sub, paths: area.paths)
            let expected = area.paths.worktree("j5").appendingPathComponent("pkg/inner")
            check(!prepared.readOnly)
            check(prepared.folder.resolvingSymlinksInPath().path == expected.resolvingSymlinksInPath().path)
            check(FileManager.default.fileExists(atPath: prepared.folder.appendingPathComponent("Package.swift").path))
            check(prepared.allowlist.contains("Bash(swift build:*)")) // detected in the subfolder
            check(prepared.allowlist.contains("Edit(/\(expected.resolvingSymlinksInPath().path)/**)"))
            check(shell(["git", "branch", "--show-current"], in: area.paths.worktree("j5")).trimmingCharacters(in: .whitespacesAndNewlines) == "nova/j5")
        } catch { check(false) }
    }

    func resumeReusesTheWorktree() async {
        let area = makeRepo()
        defer { cleanUp(area, jobID: "j6") }
        let workspace = GitWorkspace()
        do {
            _ = try await workspace.prepare(jobID: "j6", folder: area.repo, paths: area.paths)
            // The job's work so far survives a second prepare.
            try "mine".write(to: area.paths.worktree("j6").appendingPathComponent("work.txt"), atomically: true, encoding: .utf8)
            let again = try await workspace.prepare(jobID: "j6", folder: area.repo, paths: area.paths)
            check(!again.readOnly)
            check(FileManager.default.fileExists(atPath: area.paths.worktree("j6").appendingPathComponent("work.txt").path))
        } catch { check(false) }
        // A path that is not this job's worktree is refused, and left alone.
        let stray = area.paths.worktree("j7")
        try? FileManager.default.createDirectory(at: stray, withIntermediateDirectories: true)
        try? "keep".write(to: stray.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
        do {
            _ = try await workspace.prepare(jobID: "j7", folder: area.repo, paths: area.paths)
            check(false)
        } catch { check((error as? WorkspaceError) == .pathInUse(stray.path)) }
        check(FileManager.default.fileExists(atPath: stray.appendingPathComponent("note.txt").path))
        // A worktree on some other branch is refused too.
        _ = shell(["git", "worktree", "add", "-q", "-b", "other", area.paths.worktree("j8").path], in: area.repo)
        do {
            _ = try await workspace.prepare(jobID: "j8", folder: area.repo, paths: area.paths)
            check(false)
        } catch { check((error as? WorkspaceError) == .pathInUse(area.paths.worktree("j8").path)) }
        _ = shell(["git", "worktree", "remove", "--force", area.paths.worktree("j8").path], in: area.repo)
    }
}

// MARK: Checks

private final class FakeClaude: ClaudeRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [ClaudeResult]
    private(set) var requests: [ClaudeRequest] = []
    init(_ answers: [ClaudeResult]) { queue = answers }
    func run(_ request: ClaudeRequest) async -> ClaudeResult { take(request) }
    private func take(_ request: ClaudeRequest) -> ClaudeResult {
        lock.lock(); defer { lock.unlock() }
        requests.append(request)
        return queue.isEmpty ? ClaudeResult(ok: false, error: "none left") : queue.removeFirst()
    }
}

extension AgentTests {
    private func tempFolder() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nova-checks-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var sampleStep: Step { Step(id: 1, title: "Do it", instructions: "Do the thing.", checks: []) }

    private func runChecks(_ checks: [Check], claude: FakeClaude = FakeClaude([]), in dir: URL, budget: Double = 1,
                           timeout: TimeInterval = 600) async -> (results: [CheckResult], costUSD: Double) {
        await CheckRunner(claude: claude, timeout: timeout).run(checks, step: sampleStep, in: dir, model: "haiku", budgetUSD: budget)
    }

    private func verdictAnswer(_ verdict: String, _ evidence: String, cost: Double = 0.01) -> ClaudeResult {
        ClaudeResult(ok: true, structured: #"{"verdict":"\#(verdict)","evidence":"\#(evidence)"}"#, costUSD: cost)
    }

    func emptyCheckFailsWithoutRunning() async {
        let dir = tempFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let claude = FakeClaude([])
        let r = await runChecks([Check(kind: .command, value: "  \n"), Check(kind: .fileExists, value: ""), Check(kind: .review, value: " ")],
                                claude: claude, in: dir)
        check(r.results.map(\.verdict) == [.fail, .fail, .fail])
        check(r.results.allSatisfy { $0.evidence == "This check is empty." })
        check(claude.requests.isEmpty)
    }

    func commandCheckPassAndFail() async {
        let dir = tempFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let r = await runChecks([Check(kind: .command, value: "true"), Check(kind: .command, value: "false"),
                                 Check(kind: .command, value: "echo hello", expect: "hello"),
                                 Check(kind: .command, value: "pwd > where.txt; cat")], in: dir)
        check(r.results.map(\.verdict) == [.pass, .fail, .pass, .pass])
        check(r.results[1].evidence.hasSuffix("exit 1"))
        check(r.results[0].evidence == "exit 0")
        check(r.results[2].evidence == "hello\nexit 0")
        // Runs in the folder, stdin closed (cat returned at once).
        let where_ = (try? String(contentsOf: dir.appendingPathComponent("where.txt"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        check(where_.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == dir.resolvingSymlinksInPath().path } == true)
    }

    func commandCheckExpectMismatchFails() async {
        let dir = tempFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let r = await runChecks([Check(kind: .command, value: "echo hello", expect: "goodbye"),
                                 Check(kind: .command, value: "echo goodbye; exit 3", expect: "goodbye")], in: dir)
        check(r.results.map(\.verdict) == [.fail, .fail])
        check(r.results[0].evidence.hasSuffix("exit 0"))
        check(r.results[1].evidence.hasSuffix("exit 3"))
    }

    func commandCheckTimesOut() async {
        let dir = tempFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let r = await runChecks([Check(kind: .command, value: "exec sleep 30")], in: dir, timeout: 0.5)
        check(r.results.first?.verdict == .fail)
        check(r.results.first?.evidence == "The check did not finish in 10 minutes.")
    }

    func commandCheckEvidenceIsTheTail() async {
        let dir = tempFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let r = await runChecks([Check(kind: .command, value: "printf 'START'; head -c 3000 /dev/zero | tr '\\0' 'x'; echo END")], in: dir)
        let evidence = r.results.first?.evidence ?? ""
        check(!evidence.contains("START"))
        check(evidence.contains("END"))
        check(evidence.hasSuffix("exit 0"))
        check(evidence.count <= 1_500 + 10)
    }

    func fileExistsCheck() async {
        let dir = tempFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try? "x".write(to: dir.appendingPathComponent("sub/a.txt"), atomically: true, encoding: .utf8)
        let r = await runChecks([Check(kind: .fileExists, value: "sub/a.txt"), Check(kind: .fileExists, value: "sub"),
                                 Check(kind: .fileExists, value: "sub/nope.txt"), Check(kind: .fileExists, value: "./sub/../sub/a.txt")], in: dir)
        check(r.results.map(\.verdict) == [.pass, .pass, .fail, .pass])
    }

    func fileExistsRejectsEscapes() async {
        let dir = tempFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let outside = tempFolder(); defer { try? FileManager.default.removeItem(at: outside) }
        try? "x".write(to: outside.appendingPathComponent("secret.txt"), atomically: true, encoding: .utf8)
        try? FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link"), withDestinationURL: outside)
        try? FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("filelink"), withDestinationURL: outside.appendingPathComponent("secret.txt"))
        let up = "../" + outside.lastPathComponent + "/secret.txt"
        let r = await runChecks([Check(kind: .fileExists, value: "../x"), Check(kind: .fileExists, value: up),
                                 Check(kind: .fileExists, value: outside.appendingPathComponent("secret.txt").path),
                                 Check(kind: .fileExists, value: "/etc/hosts"), Check(kind: .fileExists, value: "link/secret.txt"),
                                 Check(kind: .fileExists, value: "filelink")], in: dir)
        check(r.results.map(\.verdict) == Array(repeating: .fail, count: 6))
        check(r.results.allSatisfy { $0.evidence == "The path is outside the job folder." })
    }

    func reviewUsesVerifierAnswer() async {
        let dir = tempFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let claude = FakeClaude([verdictAnswer("fail", "no test added", cost: 0.02)])
        let r = await runChecks([Check(kind: .review, value: "a test was added")], claude: claude, in: dir, budget: 0.5)
        check(r.results.first?.verdict == .fail)
        check(r.results.first?.evidence == "no test added")
        check(r.costUSD == 0.02)
        let req = claude.requests.first
        check(req?.role == "verifier")
        check(req?.model == "haiku")
        check(req?.budgetUSD == 0.5)
        check(req?.schema == LeadProtocol.reviewSchema)
        check(req?.allowedTools == ["Read", "Grep", "Glob"])
        check(req?.permissionMode == "default")
        check(req?.resume == nil)
        check(req?.prompt == LeadProtocol.reviewPrompt(step: sampleStep, criterion: "a test was added"))
    }

    func reviewWithBadAnswerCannotCheck() async {
        let dir = tempFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let claude = FakeClaude([ClaudeResult(ok: true, structured: nil, costUSD: 0.01),
                                 ClaudeResult(ok: true, structured: "not json", costUSD: 0.01),
                                 ClaudeResult(ok: true, structured: #"{"verdict":"maybe","evidence":"x"}"#, costUSD: 0.01)])
        let c = Check(kind: .review, value: "ok?")
        let r = await runChecks([c, c, c], claude: claude, in: dir)
        check(r.results.map(\.verdict) == [.cannotCheck, .cannotCheck, .cannotCheck])
        check(r.results.allSatisfy { $0.evidence == "The verifier's answer could not be read." })
        check(abs(r.costUSD - 0.03) < 1e-9)
    }

    func reviewFailureCannotCheckAndCostCounts() async {
        let dir = tempFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let claude = FakeClaude([ClaudeResult(ok: false, costUSD: 0.04, error: "Claude stopped: error_max_budget_usd"),
                                 ClaudeResult(ok: false, costUSD: 0.01)])
        let c = Check(kind: .review, value: "ok?")
        let r = await runChecks([c, c], claude: claude, in: dir)
        check(r.results.map(\.verdict) == [.cannotCheck, .cannotCheck])
        check(r.results[0].evidence == "Claude stopped: error_max_budget_usd")
        check(r.results[1].evidence == "The verifier's answer could not be read.")
        check(abs(r.costUSD - 0.05) < 1e-9)
    }

    func reviewCostSumsAndBudgetGuards() async {
        let dir = tempFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let claude = FakeClaude([verdictAnswer("pass", "one", cost: 0.10), verdictAnswer("pass", "two", cost: 0.20)])
        let c = Check(kind: .review, value: "ok?")
        let r = await runChecks([c, Check(kind: .command, value: "false"), c], claude: claude, in: dir, budget: 1)
        // Every check ran, in order, even after a failure.
        check(r.results.map(\.verdict) == [.pass, .fail, .pass])
        check(abs(r.costUSD - 0.30) < 1e-9)
        // The second call is given what is left after the first.
        check(claude.requests.count == 2)
        check(abs((claude.requests.last?.budgetUSD ?? 0) - 0.90) < 1e-9)
        // Budget below one cent: no call.
        let none = FakeClaude([verdictAnswer("pass", "x")])
        let low = await runChecks([c], claude: none, in: dir, budget: 0.005)
        check(low.results.first?.verdict == .cannotCheck)
        check(low.results.first?.evidence == "No budget left to run this review.")
        check(low.costUSD == 0)
        check(none.requests.isEmpty)
        // Budget runs out during the list: the later review is not called.
        let tight = FakeClaude([verdictAnswer("pass", "a", cost: 0.095), verdictAnswer("pass", "b")])
        let t = await runChecks([c, c], claude: tight, in: dir, budget: 0.1)
        check(t.results.map(\.verdict) == [.pass, .cannotCheck])
        check(tight.requests.count == 1)
    }
}
