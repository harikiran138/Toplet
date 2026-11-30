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
        current = "AgentTests.runnerHappyPath"; await runnerHappyPath()
        current = "AgentTests.runnerRetriesWithFailureReason"; await runnerRetriesWithFailureReason()
        current = "AgentTests.runnerStopsAtBudget"; await runnerStopsAtBudget()
        current = "AgentTests.runnerResumesAfterRestart"; await runnerResumesAfterRestart()
        current = "AgentTests.runnerQueuesSecondJob"; await runnerQueuesSecondJob()
        current = "AgentTests.runnerDenialThenAllowResumesSameSession"; await runnerDenialThenAllowResumesSameSession()
        current = "AgentTests.runnerBadLeadAnswerBlocks"; await runnerBadLeadAnswerBlocks()
        current = "AgentTests.runnerRejectsInvalidIDs"; await runnerRejectsInvalidIDs()
        current = "AgentTests.runnerCancelDuringStepIgnoresLateResult"; await runnerCancelDuringStepIgnoresLateResult()
        current = "AgentTests.runnerDirtyNoteReachesPlanAndReport"; await runnerDirtyNoteReachesPlanAndReport()
        current = "AgentTests.runnerQuestionAndFailureReports"; await runnerQuestionAndFailureReports()
        current = "AgentTests.runnerStartsOnARealRepo"; await runnerStartsOnARealRepo()
        current = "AgentTests.diffStatCountsChangesAndUntracked"; await diffStatCountsChangesAndUntracked()
        current = "AgentTests.reportNamesWhatTheOwnerMustDo"; reportNamesWhatTheOwnerMustDo()
        current = "AgentTests.runnerReadOnlyJob"; await runnerReadOnlyJob()
        current = "AgentTests.runnerFixCallFailureBlocks"; await runnerFixCallFailureBlocks()
        current = "AgentTests.runnerReportsEveryChange"; await runnerReportsEveryChange()
        current = "AgentTests.runnerResumeAllPicksUpEveryUnfinishedJob"; await runnerResumeAllPicksUpEveryUnfinishedJob()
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

// MARK: Runner

/// A stand-in Claude for the runner: answers from a queue per role, records every request, and can hold one worker
/// call open until the test releases it.
private final class ScriptedClaude: ClaudeRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var queues: [String: [ClaudeResult]]
    private var log: [ClaudeRequest] = []
    private let hold: (role: String, call: Int)?
    private var calls: [String: Int] = [:]
    private var held: CheckedContinuation<ClaudeResult, Never>?
    private let entered: AsyncStream<Void>
    private let enteredSignal: AsyncStream<Void>.Continuation

    init(lead: [ClaudeResult] = [], worker: [ClaudeResult] = [], hold: (role: String, call: Int)? = nil) {
        queues = ["lead": lead, "worker": worker]
        self.hold = hold
        (entered, enteredSignal) = AsyncStream<Void>.makeStream()
    }

    var requests: [ClaudeRequest] { lock.lock(); defer { lock.unlock() }; return log }
    func requests(_ role: String) -> [ClaudeRequest] { requests.filter { $0.role == role } }

    func run(_ request: ClaudeRequest) async -> ClaudeResult {
        if let answer = take(request) { return answer }
        return await withCheckedContinuation { continuation in
            park(continuation)
            enteredSignal.yield()
        }
    }

    /// The queued answer, or nil when this call is the one to hold.
    private func take(_ request: ClaudeRequest) -> ClaudeResult? {
        lock.lock(); defer { lock.unlock() }
        log.append(request)
        calls[request.role, default: 0] += 1
        if let hold, hold.role == request.role, hold.call == calls[request.role] { return nil }
        guard var queue = queues[request.role], !queue.isEmpty else { return ClaudeResult(ok: false, error: "none left") }
        let answer = queue.removeFirst()
        queues[request.role] = queue
        return answer
    }

    private func park(_ continuation: CheckedContinuation<ClaudeResult, Never>) {
        lock.lock(); held = continuation; lock.unlock()
    }

    /// Returns once the held call has started.
    func heldCallStarted() async { var it = entered.makeAsyncIterator(); _ = await it.next() }

    func release(_ result: ClaudeResult) {
        lock.lock(); let continuation = held; held = nil; lock.unlock()
        continuation?.resume(returning: result)
    }
}

private final class FakeWorkspace: Workspace, @unchecked Sendable {
    private let lock = NSLock()
    let folder: URL
    let dirtyNote: String?
    let readOnly: Bool
    let failFor: Set<String>
    private var count = 0
    var prepareCount: Int { lock.lock(); defer { lock.unlock() }; return count }

    init(folder: URL, dirtyNote: String? = nil, readOnly: Bool = false, failFor: Set<String> = []) {
        self.folder = folder; self.dirtyNote = dirtyNote; self.readOnly = readOnly; self.failFor = failFor
    }

    private func countCall() { lock.lock(); count += 1; lock.unlock() }

    func prepare(jobID: String, folder: URL, paths: AgentPaths) async throws -> PreparedWorkspace {
        countCall()
        if failFor.contains(jobID) { throw WorkspaceError.pathInUse("/tmp/elsewhere") }
        return PreparedWorkspace(folder: self.folder, readOnly: readOnly, dirtyNote: dirtyNote,
                                 allowlist: ["Read", "Grep", "Glob", "Bash(git status)"], projectNotes: nil)
    }

    func diffStat(folder: URL) async -> String? { "1 file changed, 2 insertions(+)" }
}

/// Checks that answer from a queue (pass when it is empty) and record each call.
private final class FakeChecks: CheckRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [(Verdict, String)]
    private var log: [(step: Int, budget: Double)] = []
    let cost: Double
    init(_ answers: [(Verdict, String)] = [], cost: Double = 0) { queue = answers; self.cost = cost }
    var calls: [(step: Int, budget: Double)] { lock.lock(); defer { lock.unlock() }; return log }

    func run(_ checks: [Check], step: Step, in folder: URL, model: String, budgetUSD: Double) async -> (results: [CheckResult], costUSD: Double) {
        answer(checks, step: step, budgetUSD: budgetUSD)
    }

    private func answer(_ checks: [Check], step: Step, budgetUSD: Double) -> (results: [CheckResult], costUSD: Double) {
        lock.lock(); defer { lock.unlock() }
        log.append((step.id, budgetUSD))
        let (verdict, evidence) = queue.isEmpty ? (.pass, "Build complete\nexit 0") : queue.removeFirst()
        return (checks.map { CheckResult(check: $0, verdict: verdict, evidence: evidence) }, cost)
    }
}

extension AgentTests {
    private func planAnswer(steps: Int = 1, cost: Double = 0.1) -> ClaudeResult {
        let list = (1...steps).map {
            #"{"title":"Step \#($0)","instructions":"Do \#($0)","checks":[{"kind":"command","value":"swift build"}]}"#
        }.joined(separator: ",")
        return ClaudeResult(ok: true, structured: #"{"goal":"Make it build","assumptions":["macOS 14"],"risks":[],"steps":[\#(list)]}"#,
                            sessionID: "lead", costUSD: cost)
    }

    private func workerAnswer(_ session: String, cost: Double = 0.2, denials: [String] = []) -> ClaudeResult {
        ClaudeResult(ok: true, text: "done", sessionID: session, costUSD: cost, denials: denials)
    }

    private struct Rig {
        let runner: JobRunner
        let paths: AgentPaths
        let journal: JobJournal
        let workspace: FakeWorkspace
        let folder: URL
    }

    private func rig(_ claude: ScriptedClaude, checks: FakeChecks = FakeChecks(), dirtyNote: String? = nil,
                     paths: AgentPaths? = nil, readOnly: Bool = false, failFor: Set<String> = [],
                     onChange: @Sendable @escaping (Job) -> Void = { _ in }) -> Rig {
        let paths = paths ?? AgentPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent("nova-runner-\(UUID().uuidString)"))
        let folder = paths.root.appendingPathComponent("project")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let workspace = FakeWorkspace(folder: folder, dirtyNote: dirtyNote, readOnly: readOnly, failFor: failFor)
        let journal = JobJournal(paths: paths)
        let runner = JobRunner(journal: journal, claude: claude, workspace: workspace, checks: checks, paths: paths,
                               onChange: onChange)
        return Rig(runner: runner, paths: paths, journal: journal, workspace: workspace, folder: folder)
    }

    private func settings(budget: Double = 3) -> JobSettings { JobSettings(budgetUSD: budget) }

    func runnerHappyPath() async {
        let claude = ScriptedClaude(lead: [planAnswer()], worker: [workerAnswer("w1")])
        let r = rig(claude); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        do {
            let started = try await r.runner.start(request: "make it build", folder: r.folder, settings: settings())
            check(started.state == .planning && !started.readOnly && r.workspace.prepareCount == 1)
            await r.runner.waitUntilIdle()
            var job = await r.runner.job(started.id)
            check(job?.state == .awaitingApproval && claude.requests("worker").isEmpty)
            let lead = claude.requests("lead").first
            check(lead?.model == "sonnet" && lead?.permissionMode == "default" && lead?.allowedTools == ["Read", "Grep", "Glob"])
            check(lead?.schema == LeadProtocol.planSchema && lead?.folder == r.folder && lead?.resume == nil)
            check(abs((lead?.budgetUSD ?? 0) - 3) < 1e-9)
            _ = await r.runner.approve(started.id)
            await r.runner.waitUntilIdle()
            job = await r.runner.job(started.id)
            check(job?.state == .done)
            let worker = claude.requests("worker").first
            check(worker?.permissionMode == "acceptEdits" && worker?.resume == nil && worker?.folder == r.folder)
            check(worker?.allowedTools == ["Read", "Grep", "Glob", "Bash(git status)"])
            check(abs((worker?.budgetUSD ?? 0) - 2.9) < 1e-9)
            check(job?.plan?.steps.first?.workerSession == "w1")
            check(abs((job?.spentUSD ?? 0) - 0.3) < 1e-9)
            let report = job?.report ?? ""
            check(report.contains("✓") && report.contains("nova/\(started.id)") && report.contains("Build complete"))
            check(report.contains("1 file changed") && report.contains("Make it build") && report.contains("macOS 14"))
            check(!report.contains("Needed from you"))
            do { let value = await r.runner.list().map(\.id); check(value == [started.id]) }
        } catch { check(false) }
    }

    func runnerRetriesWithFailureReason() async {
        let claude = ScriptedClaude(lead: [planAnswer(), ClaudeResult(ok: true, structured: #"{"decision":"retry","note":"fix it"}"#, costUSD: 0.05)],
                                    worker: [workerAnswer("w1"), workerAnswer("w2")])
        let checks = FakeChecks([(.fail, "Expected 42, got 41\nexit 1")])
        let r = rig(claude, checks: checks); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        do {
            let started = try await r.runner.start(request: "fix the sum", folder: r.folder, settings: settings())
            await r.runner.waitUntilIdle()
            _ = await r.runner.approve(started.id)
            await r.runner.waitUntilIdle()
            let job = await r.runner.job(started.id)
            check(job?.state == .done && job?.plan?.steps.first?.attempts == 1)
            let workers = claude.requests("worker")
            check(workers.count == 2)
            check(workers.count == 2 && workers[1].prompt.contains("Expected 42, got 41") && workers[1].resume == nil)
            check(workers.first.map { !$0.prompt.contains("Expected 42") } == true)
            let fix = claude.requests("lead").dropFirst().first
            check(fix?.schema == LeadProtocol.fixSchema && fix?.prompt.contains("Expected 42, got 41") == true)
            check(checks.calls.count == 2)
            check(abs((job?.spentUSD ?? 0) - 0.55) < 1e-9)
        } catch { check(false) }
    }

    func runnerStopsAtBudget() async {
        let claude = ScriptedClaude(lead: [planAnswer(steps: 2, cost: 1.10)],
                                    worker: [workerAnswer("w1", cost: 1.10), workerAnswer("w2", cost: 1.10), workerAnswer("w3", cost: 1.10)])
        let r = rig(claude); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        do {
            let started = try await r.runner.start(request: "two steps", folder: r.folder, settings: settings(budget: 3))
            await r.runner.waitUntilIdle()
            _ = await r.runner.approve(started.id)
            await r.runner.waitUntilIdle()
            let job = await r.runner.job(started.id)
            check(job?.state == .blocked && job?.reason == "budget")
            check(claude.requests.count == 3)
            check(abs((claude.requests.last?.budgetUSD ?? 0) - 0.8) < 1e-9)
            check(job?.report?.contains("raise the budget") == true)
            check(job?.report?.contains("$3.30") == true)
        } catch { check(false) }
        // A budget below one cent never reaches Claude.
        let broke = ScriptedClaude(lead: [planAnswer()])
        let b = rig(broke); defer { try? FileManager.default.removeItem(at: b.paths.root) }
        do {
            let started = try await b.runner.start(request: "tiny", folder: b.folder, settings: settings(budget: 0.005))
            await b.runner.waitUntilIdle()
            let job = await b.runner.job(started.id)
            check(job?.state == .blocked && job?.reason == "budget" && broke.requests.isEmpty && job?.report != nil)
        } catch { check(false) }
    }

    func runnerResumesAfterRestart() async {
        // The first runner gets through step 1, then "crashes" inside step 2's worker call.
        let first = ScriptedClaude(lead: [planAnswer(steps: 2, cost: 0.5)], worker: [workerAnswer("w1", cost: 0.25)], hold: ("worker", 2))
        let r = rig(first)
        do {
            let started = try await r.runner.start(request: "two steps", folder: r.folder, settings: settings())
            await r.runner.waitUntilIdle()
            _ = await r.runner.approve(started.id)
            await first.heldCallStarted()
            let midway = try r.journal.load(started.id)
            check(midway.plan?.steps[0].status == .passed && midway.plan?.steps[1].status == .running)
            check(abs(midway.spentUSD - 0.75) < 1e-9)

            let second = ScriptedClaude(worker: [workerAnswer("w2", cost: 0.25)])
            let ws2 = FakeWorkspace(folder: r.folder)
            let again = JobRunner(journal: JobJournal(paths: r.paths), claude: second, workspace: ws2, checks: FakeChecks(), paths: r.paths)
            await again.resumeAll()
            await again.waitUntilIdle()
            let job = await again.job(started.id)
            check(job?.state == .done && job?.report != nil)
            check(first.requests("worker").count == 2)                      // step 1, then the call that never ended
            check(second.requests("worker").count == 1 && second.requests("lead").isEmpty)
            check(second.requests("worker").first?.prompt.contains("Your step (2)") == true)
            check(ws2.prepareCount == 1)
            check(abs((job?.spentUSD ?? 0) - 1.0) < 1e-9)                   // 0.5 + 0.25 + 0.25, nothing counted twice
        } catch { check(false) }
        // The parked call ends only after its journal is gone, so it can never write into a later run.
        try? FileManager.default.removeItem(at: r.paths.root)
        first.release(workerAnswer("late", cost: 9))
    }

    func runnerQueuesSecondJob() async {
        // Job A's plan call is held open, so A is still running when B arrives.
        let claude = ScriptedClaude(lead: [planAnswer()], hold: ("lead", 1))
        let r = rig(claude); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        do {
            let a = try await r.runner.start(request: "job A", folder: r.folder, settings: settings())
            await claude.heldCallStarted()
            let b = try await r.runner.start(request: "job B", folder: r.folder, settings: settings())
            check(a.state == .planning && b.state == .queued)
            check(r.journal.all().first { $0.id == b.id }?.state == .queued && claude.requests("lead").count == 1)
            claude.release(planAnswer())
            await r.runner.waitUntilIdle()
            let leads = claude.requests("lead")
            check(leads.count == 2 && leads.first?.prompt.contains("job A") == true && leads.last?.prompt.contains("job B") == true)
            do { let value = await r.runner.job(a.id)?.state; check(value == .awaitingApproval) }
            do { let value = await r.runner.job(b.id)?.state; check(value == .awaitingApproval) }
        } catch { check(false) }
    }

    func runnerDenialThenAllowResumesSameSession() async {
        let claude = ScriptedClaude(lead: [planAnswer()],
                                    worker: [workerAnswer("s-1", denials: ["Bash(npm install)"]), workerAnswer("s-1")])
        let r = rig(claude); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        do {
            let started = try await r.runner.start(request: "add a package", folder: r.folder, settings: settings())
            await r.runner.waitUntilIdle()
            _ = await r.runner.approve(started.id)
            await r.runner.waitUntilIdle()
            var job = await r.runner.job(started.id)
            check(job?.pendingRules == ["Bash(npm install)"] && job?.state == .working && job?.report == nil)
            check(JobMachine.next(job!) == .waitForOwner("allow: Bash(npm install)"))
            check(job.map { JobRunner.report(for: $0, diffStat: nil).contains("allow") } == true)
            _ = await r.runner.allow(started.id)
            await r.runner.waitUntilIdle()
            job = await r.runner.job(started.id)
            let workers = claude.requests("worker")
            check(workers.count == 2 && workers.first?.resume == nil)
            check(workers.count == 2 && workers[1].resume == "s-1" && workers[1].allowedTools.contains("Bash(npm install)"))
            check(workers.count == 2 && workers[1].allowedTools.contains("Read"))
            check(job?.state == .done && job?.approvedRules == ["Bash(npm install)"])
        } catch { check(false) }
    }

    func runnerBadLeadAnswerBlocks() async {
        let claude = ScriptedClaude(lead: [ClaudeResult(ok: true, structured: "", costUSD: 0.1)])
        let r = rig(claude); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        do {
            let started = try await r.runner.start(request: "vague", folder: r.folder, settings: settings())
            await r.runner.waitUntilIdle()
            let job = await r.runner.job(started.id)
            check(job?.state == .blocked && job?.reason?.contains("plan") == true)
            check(claude.requests("worker").isEmpty && job?.report != nil)
            check(abs((job?.spentUSD ?? 0) - 0.1) < 1e-9)
        } catch { check(false) }
        // A failed lead call blocks with the call's error.
        let down = ScriptedClaude(lead: [ClaudeResult(ok: false, costUSD: 0.02, error: "Claude Code was not found")])
        let d = rig(down); defer { try? FileManager.default.removeItem(at: d.paths.root) }
        do {
            let started = try await d.runner.start(request: "x", folder: d.folder, settings: settings())
            await d.runner.waitUntilIdle()
            let job = await d.runner.job(started.id)
            check(job?.state == .blocked && job?.reason == "Claude Code was not found")
        } catch { check(false) }
    }

    func runnerRejectsInvalidIDs() async {
        let r = rig(ScriptedClaude()); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        for id in ["", "j1", "../etc", "j20261130-120000-zzzz", "j20261130-120000-abcd/..", "J20261130-120000-abcd"] {
            do { let value = await r.runner.job(id); check(value == nil) }
            do { let value = await r.runner.approve(id); check(value == nil) }
            do { let value = await r.runner.allow(id); check(value == nil) }
            do { let value = await r.runner.cancel(id); check(value == nil) }
        }
        // A well-formed id that names no job is also nil.
        do { let value = await r.runner.job("j20261130-120000-abcd"); check(value == nil) }
    }

    func runnerCancelDuringStepIgnoresLateResult() async {
        let claude = ScriptedClaude(lead: [planAnswer()], hold: ("worker", 1))
        let r = rig(claude); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        do {
            let started = try await r.runner.start(request: "slow", folder: r.folder, settings: settings())
            await r.runner.waitUntilIdle()
            _ = await r.runner.approve(started.id)
            await claude.heldCallStarted()
            let cancelled = await r.runner.cancel(started.id)
            check(cancelled?.state == .stopped)
            claude.release(workerAnswer("late", cost: 0.4))
            await r.runner.waitUntilIdle()
            let job = await r.runner.job(started.id)
            check(job?.state == .stopped && job?.plan?.steps.first?.status == .running)
            check(job?.plan?.steps.first?.workerSession == nil)
            check(job?.report?.contains("stopped") == true)
            check(abs((job?.spentUSD ?? 0) - 0.5) < 1e-9)                 // what the call cost still counts
            check(claude.requests("worker").count == 1)
        } catch { check(false) }
        // Cancelling a job that waits for approval writes its report at once.
        let idle = ScriptedClaude(lead: [planAnswer()])
        let i = rig(idle); defer { try? FileManager.default.removeItem(at: i.paths.root) }
        do {
            let started = try await i.runner.start(request: "x", folder: i.folder, settings: settings())
            await i.runner.waitUntilIdle()
            let job = await i.runner.cancel(started.id)
            check(job?.state == .stopped && job?.report != nil)
            do { let value = await i.runner.cancel(started.id); check(value == job) }                // a second cancel changes nothing
        } catch { check(false) }
    }

    func runnerDirtyNoteReachesPlanAndReport() async {
        let note = "Your uncommitted changes are not in Nova's copy: a.txt."
        let claude = ScriptedClaude(lead: [planAnswer()], worker: [workerAnswer("w1")])
        let r = rig(claude, dirtyNote: note); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        do {
            let started = try await r.runner.start(request: "x", folder: r.folder, settings: settings())
            await r.runner.waitUntilIdle()
            var job = await r.runner.job(started.id)
            check(job?.plan?.assumptions == [note, "macOS 14"])
            check(claude.requests("lead").first?.prompt.contains(note) == true)
            _ = await r.runner.approve(started.id)
            await r.runner.waitUntilIdle()
            job = await r.runner.job(started.id)
            check(job?.state == .done && job?.report?.contains(note) == true)
        } catch { check(false) }
    }

    func runnerQuestionAndFailureReports() async {
        // The lead asks the owner a question: the job blocks and the report asks for an answer.
        let asks = ScriptedClaude(lead: [ClaudeResult(ok: true, structured:
            #"{"goal":"g","assumptions":[],"risks":[],"question":"Which database?","steps":[{"title":"t","instructions":"i","checks":[{"kind":"command","value":"true"}]}]}"#)])
        let r = rig(asks); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        do {
            let started = try await r.runner.start(request: "x", folder: r.folder, settings: settings())
            await r.runner.waitUntilIdle()
            let job = await r.runner.job(started.id)
            check(job?.state == .blocked && job?.reason?.contains("Which database?") == true)
            check(job?.report?.contains("answer the question") == true)
        } catch { check(false) }
        // A worker that fails without denials fails the job.
        let broken = ScriptedClaude(lead: [planAnswer()], worker: [ClaudeResult(ok: false, costUSD: 0.1, error: "Claude stopped: error_max_turns")])
        let b = rig(broken); defer { try? FileManager.default.removeItem(at: b.paths.root) }
        do {
            let started = try await b.runner.start(request: "x", folder: b.folder, settings: settings())
            await b.runner.waitUntilIdle()
            _ = await b.runner.approve(started.id)
            await b.runner.waitUntilIdle()
            let job = await b.runner.job(started.id)
            check(job?.state == .failed && job?.reason == "Claude stopped: error_max_turns" && job?.report != nil)
        } catch { check(false) }
    }

    func reportNamesWhatTheOwnerMustDo() {
        let t = Date(timeIntervalSince1970: 1_796_000_000)
        let step = Step(id: 1, title: "Build", instructions: "b", checks: [build])
        let base = Job(id: "j20261130-120000-abcd", request: "r", folder: "/tmp/x", plan: JobPlan(goal: "Ship", steps: [step]),
                       createdAt: t, updatedAt: t)
        var approve = base; approve.state = .awaitingApproval
        check(JobRunner.report(for: approve, diffStat: nil).contains("approve the plan"))
        var allow = base; allow.state = .working; allow.pendingRules = ["Bash(npm install)"]
        let allowText = JobRunner.report(for: allow, diffStat: nil)
        check(allowText.contains("allow") && allowText.contains("Bash(npm install)"))
        var budget = base; budget.state = .blocked; budget.reason = "budget"; budget.spentUSD = 3.1
        check(JobRunner.report(for: budget, diffStat: nil).contains("raise the budget"))
        var question = base; question.state = .blocked; question.plan = nil; question.reason = "Question for you: Which database?"
        check(JobRunner.report(for: question, diffStat: nil).contains("answer the question"))
        var failedStep = base; failedStep.state = .blocked; failedStep.reason = "step 1 failed: exit 1"
        failedStep.plan?.steps[0].status = .failed; failedStep.plan?.steps[0].lastFailure = "error: x\nexit 1"
        let failedText = JobRunner.report(for: failedStep, diffStat: nil)
        check(failedText.contains("✗") && failedText.contains("error: x") && failedText.contains("Needed from you"))
        var readOnly = base; readOnly.readOnly = true; readOnly.state = .stopped
        let readOnlyText = JobRunner.report(for: readOnly, diffStat: nil)
        check(!readOnlyText.contains("nova/") && readOnlyText.contains("read-only"))
    }

    func runnerStartsOnARealRepo() async {
        let area = makeRepo()
        let claude = ScriptedClaude(lead: [ClaudeResult(ok: true, structured: "", costUSD: 0.01)])
        let journal = JobJournal(paths: area.paths)
        let runner = JobRunner(journal: journal, claude: claude, workspace: GitWorkspace(), checks: FakeChecks(), paths: area.paths)
        var id = ""
        do {
            let started = try await runner.start(request: "x", folder: area.repo, settings: settings())
            id = started.id
            check(!started.readOnly && FileManager.default.fileExists(atPath: area.paths.worktree(id).path))
            await runner.waitUntilIdle()
            let job = await runner.job(id)
            check(job?.state == .blocked && job?.report?.contains("nova/\(id)") == true)
            check(claude.requests.first?.folder.resolvingSymlinksInPath().path == area.paths.worktree(id).resolvingSymlinksInPath().path)
        } catch { check(false) }
        cleanUp(area, jobID: id)
    }

    func diffStatCountsChangesAndUntracked() async {
        let area = makeRepo()
        defer { cleanUp(area, jobID: "j9") }
        let ws = GitWorkspace()
        do {
            let prepared = try await ws.prepare(jobID: "j9", folder: area.repo, paths: area.paths)
            do { let value = await ws.diffStat(folder: prepared.folder); check(value == "No changes.") }
            try "one\ntwo\n".write(to: prepared.folder.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
            try "new".write(to: prepared.folder.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
            try "new".write(to: prepared.folder.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)
            let stat = await ws.diffStat(folder: prepared.folder)
            check(stat == "1 file changed, 1 insertion(+); 2 new files")
        } catch { check(false) }
        let plain = area.root.appendingPathComponent("plain")
        try? FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        do { let value = await ws.diffStat(folder: plain); check(value == nil) }
    }

    func runnerReadOnlyJob() async {
        let claude = ScriptedClaude(lead: [planAnswer()], worker: [workerAnswer("w1")])
        let r = rig(claude, readOnly: true); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        do {
            let started = try await r.runner.start(request: "read it", folder: r.folder, settings: settings())
            check(started.readOnly)
            await r.runner.waitUntilIdle()
            check(claude.requests("lead").first?.prompt.contains("read-only") == true)
            _ = await r.runner.approve(started.id)
            await r.runner.waitUntilIdle()
            let job = await r.runner.job(started.id)
            check(claude.requests("worker").first?.permissionMode == "default")
            check(job?.state == .done && job?.readOnly == true)
            check(job?.report.map { !$0.contains("nova/") && $0.contains("read-only") } == true)
        } catch { check(false) }
    }

    func runnerFixCallFailureBlocks() async {
        for fix in [ClaudeResult(ok: false, costUSD: 0.01, error: "Claude Code did not finish in 15 minutes"),
                    ClaudeResult(ok: true, structured: "garbage", costUSD: 0.01)] {
            let claude = ScriptedClaude(lead: [planAnswer(), fix], worker: [workerAnswer("w1"), workerAnswer("w2")])
            let r = rig(claude, checks: FakeChecks([(.fail, "Expected 42, got 41\nexit 1")]))
            defer { try? FileManager.default.removeItem(at: r.paths.root) }
            do {
                let started = try await r.runner.start(request: "x", folder: r.folder, settings: settings())
                await r.runner.waitUntilIdle()
                _ = await r.runner.approve(started.id)
                await r.runner.waitUntilIdle()
                let job = await r.runner.job(started.id)
                check(job?.state == .blocked && job?.reason == "step 1 failed: Expected 42, got 41")
                check(claude.requests("worker").count == 1 && job?.report?.contains("✗ 1. Step 1: Expected 42, got 41") == true)
            } catch { check(false) }
        }
    }

    func runnerReportsEveryChange() async {
        final class Seen: @unchecked Sendable {
            private let lock = NSLock(); private var jobs: [Job] = []
            func add(_ job: Job) { lock.lock(); jobs.append(job); lock.unlock() }
            var all: [Job] { lock.lock(); defer { lock.unlock() }; return jobs }
        }
        let seen = Seen()
        let claude = ScriptedClaude(lead: [planAnswer()], worker: [workerAnswer("w1")])
        let r = rig(claude, onChange: { seen.add($0) }); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        do {
            let started = try await r.runner.start(request: "x", folder: r.folder, settings: settings())
            await r.runner.waitUntilIdle()
            _ = await r.runner.approve(started.id)
            await r.runner.waitUntilIdle()
            let lines = (try? String(contentsOf: r.paths.job(started.id).appendingPathComponent("journal.jsonl"), encoding: .utf8))?
                .split(separator: "\n").count ?? 0
            check(seen.all.count == lines + 1)                               // the created job, then one per event
            check(seen.all.first?.state == .queued && seen.all.last?.state == .done)
            check(Set(seen.all.map(\.state)).isSuperset(of: [.planning, .awaitingApproval, .working, .done]))
            do { let value = await r.runner.job(started.id); check(seen.all.last == value) }
        } catch { check(false) }
    }

    func runnerResumeAllPicksUpEveryUnfinishedJob() async {
        let broken = "j20261130-000001-0001", unreported = "j20261130-000002-0002", queued = "j20261130-000003-0003"
        let finished = "j20261130-000004-0004", waiting = "j20261130-000005-0005"
        let claude = ScriptedClaude(lead: [planAnswer()])
        let r = rig(claude, failFor: [broken]); defer { try? FileManager.default.removeItem(at: r.paths.root) }
        func make(_ id: String, _ offset: TimeInterval, _ events: [JobEvent]) {
            let at = Date(timeIntervalSince1970: 1_796_000_000 + offset)
            try? r.journal.create(Job(id: id, request: "request \(id)", folder: r.folder.path, createdAt: at, updatedAt: at))
            for event in events { _ = try? r.journal.append(id, event, at: at) }
        }
        make(broken, 1, [.started])
        make(unreported, 2, [.started, .planRejected("Claude gave no plan.")])
        make(queued, 3, [])
        make(finished, 4, [.started, .planRejected("x"), .reported("old")])
        make(waiting, 5, [.started, .planned(plan(steps: 1))])
        await r.runner.resumeAll()
        await r.runner.waitUntilIdle()
        let jobs = Dictionary(uniqueKeysWithValues: r.journal.all().map { ($0.id, $0) })
        check(jobs[broken]?.state == .failed && jobs[broken]?.reason?.contains("already used by something else") == true)
        check(jobs[broken]?.report != nil)
        check(jobs[unreported]?.state == .blocked && jobs[unreported]?.report?.contains("make the request clearer") == true)
        check(jobs[queued]?.state == .awaitingApproval && claude.requests("lead").count == 1)
        check(claude.requests("lead").first?.prompt.contains("request \(queued)") == true)
        check(jobs[finished]?.report == "old" && jobs[waiting]?.state == .awaitingApproval && jobs[waiting]?.report == nil)
        check(r.workspace.prepareCount == 2)                                 // the broken job and the queued one
    }
}
