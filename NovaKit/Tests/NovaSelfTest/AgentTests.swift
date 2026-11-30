import Foundation
@testable import NovaAgentCore

/// Checks for Nova Agent's job model. Later tasks add the state machine, journal, runner and socket checks here.
struct AgentTests {
    func run() {
        current = "AgentTests.jobRoundTripsThroughJSON"; jobRoundTripsThroughJSON()
    }

    func runAsync() async {}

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
}
