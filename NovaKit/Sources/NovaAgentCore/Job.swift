import Foundation

/// Where a job is in its life. Raw values are what the journal and the socket carry.
public enum JobState: String, Codable, Sendable {
    case queued, planning, awaitingApproval = "awaiting_approval", working, verifying, done, blocked, failed, stopped
}

public enum CheckKind: String, Codable, Sendable { case command, fileExists = "file_exists", review }

/// One thing that must be true before a step counts as done.
public struct Check: Codable, Equatable, Sendable {
    public var kind: CheckKind
    /// The command, the path, or the review criterion.
    public var value: String
    /// Text the command output must contain.
    public var expect: String?

    public init(kind: CheckKind, value: String, expect: String? = nil) {
        self.kind = kind; self.value = value; self.expect = expect
    }
}

public enum StepStatus: String, Codable, Sendable {
    /// `verifying`: the step's work finished and its checks have not run yet.
    case pending, running, verifying, passed, failed
}

public struct Step: Codable, Equatable, Sendable {
    public var id: Int
    public var title: String
    public var instructions: String
    public var checks: [Check]
    public var status: StepStatus
    public var attempts: Int
    public var workerSession: String?
    public var lastFailure: String?
    /// What the step's checks said the last time they ran. Optional so journals written before it still load.
    public var checkResults: [CheckResult]?

    public init(id: Int, title: String, instructions: String, checks: [Check], status: StepStatus = .pending,
                attempts: Int = 0, workerSession: String? = nil, lastFailure: String? = nil, checkResults: [CheckResult]? = nil) {
        self.id = id; self.title = title; self.instructions = instructions; self.checks = checks
        self.status = status; self.attempts = attempts; self.workerSession = workerSession; self.lastFailure = lastFailure
        self.checkResults = checkResults
    }
}

public enum Verdict: String, Codable, Sendable { case pass, fail, cannotCheck = "cannot_check" }

public struct CheckResult: Codable, Equatable, Sendable {
    public var check: Check
    public var verdict: Verdict
    public var evidence: String

    public init(check: Check, verdict: Verdict, evidence: String) {
        self.check = check; self.verdict = verdict; self.evidence = evidence
    }
}

public struct JobPlan: Codable, Equatable, Sendable {
    public var goal: String
    public var why: String?
    public var assumptions: [String]
    public var risks: [String]
    /// One question only the owner can answer.
    public var question: String?
    public var steps: [Step]

    public init(goal: String, why: String? = nil, assumptions: [String] = [], risks: [String] = [],
                question: String? = nil, steps: [Step]) {
        self.goal = goal; self.why = why; self.assumptions = assumptions; self.risks = risks
        self.question = question; self.steps = steps
    }
}

public struct JobSettings: Codable, Equatable, Sendable {
    public var budgetUSD: Double = 3
    public var leadModel = "sonnet"
    public var workerModel = "sonnet"
    public var verifierModel = "haiku"
    public var maxRetries = 2
    public var maxReplans = 1

    public init() {}

    public init(budgetUSD: Double = 3, leadModel: String = "sonnet", workerModel: String = "sonnet",
                verifierModel: String = "haiku", maxRetries: Int = 2, maxReplans: Int = 1) {
        self.budgetUSD = budgetUSD; self.leadModel = leadModel; self.workerModel = workerModel
        self.verifierModel = verifierModel; self.maxRetries = maxRetries; self.maxReplans = maxReplans
    }
}

public struct Job: Codable, Equatable, Sendable {
    public var id: String
    public var request: String
    public var folder: String
    public var state: JobState
    public var reason: String?
    public var plan: JobPlan?
    public var settings: JobSettings
    public var spentUSD: Double
    public var replans: Int
    public var approvedRules: [String]
    public var pendingRules: [String]
    public var readOnly: Bool
    public var notices: [String]
    public var report: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String, request: String, folder: String, state: JobState = .queued, reason: String? = nil,
                plan: JobPlan? = nil, settings: JobSettings = JobSettings(), spentUSD: Double = 0, replans: Int = 0,
                approvedRules: [String] = [], pendingRules: [String] = [], readOnly: Bool = false,
                notices: [String] = [], report: String? = nil, createdAt: Date, updatedAt: Date) {
        self.id = id; self.request = request; self.folder = folder; self.state = state; self.reason = reason
        self.plan = plan; self.settings = settings; self.spentUSD = spentUSD; self.replans = replans
        self.approvedRules = approvedRules; self.pendingRules = pendingRules; self.readOnly = readOnly
        self.notices = notices; self.report = report; self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    /// `j` + local date and time + 4 random hex characters, so ids sort by creation time and rarely collide.
    public static func newID(now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = String(format: "%04x", UInt16.random(in: .min ... .max))
        return "j" + formatter.string(from: now) + "-" + suffix
    }
}
