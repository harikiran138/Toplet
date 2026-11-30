import Foundation
import NovaCore

public enum LeadError: Error, Equatable, Sendable {
    case empty, invalidJSON, noSteps
    /// The 1-based number of the step that has no checks.
    case stepWithoutChecks(Int)

    /// Plain English for the owner.
    public var reason: String {
        switch self {
        case .empty: return "Claude gave no plan."
        case .invalidJSON: return "Claude's plan could not be read."
        case .noSteps: return "Claude's plan had no steps."
        case .stepWithoutChecks(let n): return "Step \(n) of Claude's plan had no checks."
        }
    }
}

/// How Nova Agent talks to the lead Claude (plans, fix decisions) and the verifier Claude (review checks):
/// the JSON schemas for `claude -p --json-schema`, decoders for the answers, and the prompts. Pure, no I/O.
public enum LeadProtocol {
    // MARK: Schemas

    public static let planSchema = """
    {"type":"object","additionalProperties":false,
     "required":["goal","assumptions","risks","steps"],
     "properties":{
      "goal":{"type":"string"},
      "why":{"type":"string"},
      "assumptions":{"type":"array","items":{"type":"string"}},
      "risks":{"type":"array","items":{"type":"string"}},
      "question":{"type":"string"},
      "steps":{"type":"array","minItems":1,"items":{
       "type":"object","additionalProperties":false,
       "required":["title","instructions","checks"],
       "properties":{
        "title":{"type":"string"},
        "instructions":{"type":"string"},
        "checks":{"type":"array","minItems":1,"items":{
         "type":"object","additionalProperties":false,
         "required":["kind","value"],
         "properties":{
          "kind":{"type":"string","enum":["command","file_exists","review"]},
          "value":{"type":"string"},
          "expect":{"type":"string"}}}}}}}}}
    """

    public static let fixSchema = """
    {"type":"object","additionalProperties":false,
     "required":["decision","note"],
     "properties":{
      "decision":{"type":"string","enum":["retry","replan","block"]},
      "note":{"type":"string"}}}
    """

    public static let reviewSchema = """
    {"type":"object","additionalProperties":false,
     "required":["verdict","evidence"],
     "properties":{
      "verdict":{"type":"string","enum":["pass","fail","cannot_check"]},
      "evidence":{"type":"string"}}}
    """

    // MARK: Decoders

    private struct RawCheck: Decodable { var kind: CheckKind; var value: String; var expect: String? }
    private struct RawStep: Decodable { var title: String; var instructions: String; var checks: [RawCheck]? }
    private struct RawPlan: Decodable {
        var goal: String; var why: String?; var assumptions: [String]?; var risks: [String]?
        var question: String?; var steps: [RawStep]
    }
    private struct RawFix: Decodable { var decision: FixDecision; var note: String }
    private struct RawReview: Decodable { var verdict: Verdict; var evidence: String }

    private static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> Result<T, LeadError> {
        let text = json.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .failure(.empty) }
        guard let value = try? JSONDecoder().decode(T.self, from: Data(text.utf8)) else { return .failure(.invalidJSON) }
        return .success(value)
    }

    public static func decodePlan(_ json: String) -> Result<JobPlan, LeadError> {
        let raw: RawPlan
        switch decode(RawPlan.self, json) {
        case .failure(let error): return .failure(error)
        case .success(let value): raw = value
        }
        if raw.steps.isEmpty { return .failure(.noSteps) }
        var steps: [Step] = []
        for (index, step) in raw.steps.enumerated() {
            guard let checks = step.checks, !checks.isEmpty else { return .failure(.stepWithoutChecks(index + 1)) }
            steps.append(Step(id: index + 1, title: step.title, instructions: step.instructions,
                              checks: checks.map { Check(kind: $0.kind, value: $0.value, expect: $0.expect) }))
        }
        let question = raw.question?.trimmingCharacters(in: .whitespacesAndNewlines)
        return .success(JobPlan(goal: raw.goal, why: raw.why, assumptions: raw.assumptions ?? [], risks: raw.risks ?? [],
                                question: (question?.isEmpty ?? true) ? nil : question, steps: steps))
    }

    public static func decodeFix(_ json: String) -> Result<(FixDecision, String), LeadError> {
        decode(RawFix.self, json).map { ($0.decision, $0.note) }
    }

    public static func decodeReview(_ json: String) -> Result<(Verdict, String), LeadError> {
        decode(RawReview.self, json).map { ($0.verdict, $0.evidence) }
    }

    // MARK: Prompts

    private static func clean(_ text: String) -> String { SecretRedactor.redact(text).text }

    private static func describe(_ check: Check) -> String {
        switch check.kind {
        case .command:
            return "- command: \(clean(check.value))" + (check.expect.map { " (output must contain: \(clean($0)))" } ?? "")
        case .fileExists: return "- file exists: \(clean(check.value))"
        case .review: return "- review: \(clean(check.value))"
        }
    }

    public static func planPrompt(request: String, folder: String, readOnly: Bool, dirtyNote: String?, projectNotes: String?) -> String {
        var lines = [
            "You are the lead for a small coding job. Plan it as a short list of steps. A separate worker will do each step, and Nova will check the result.",
            "",
            "Request: \(clean(request))",
            "Folder: \(clean(folder))",
        ]
        if let dirtyNote, !dirtyNote.isEmpty { lines.append("Folder state: \(clean(dirtyNote))") }
        if let projectNotes, !projectNotes.isEmpty { lines.append("Project notes: \(clean(projectNotes))") }
        lines += [
            "",
            "Rules:",
            "- Every step needs at least one check. Nova runs the checks itself to decide whether the step is done.",
            "- Prefer command checks: a command that exits 0 when the step worked. Add expect only when the output must contain some text.",
            "- Use file_exists for a file the step must create, and review only when no command can tell.",
            "- Do not plan commits, pushes, installs or deletions.",
            "- Keep all work inside the folder.",
            "- Keep the plan small: as few steps as will do the job.",
            "- If only the owner can answer something, put one short question in question; otherwise leave it empty.",
        ]
        if readOnly { lines.append("- This job is read-only: plan no edits. Steps may only read, search and report.") }
        return lines.joined(separator: "\n")
    }

    public static func workerPrompt(job: Job, step: Step) -> String {
        var lines = [
            "Goal of the job: \(clean(job.plan?.goal ?? job.request))",
            "",
            "Your step (\(step.id)): \(clean(step.title))",
            clean(step.instructions),
            "",
            "Nova will check your work with:",
        ]
        lines += step.checks.map(describe)
        if let failure = step.lastFailure, !failure.isEmpty {
            lines += ["", "The last attempt failed the checks:", clean(failure), "Fix that this time."]
        }
        lines += [
            "",
            "Do only this step. Stay inside \(clean(job.folder)). Do not commit, push, install anything or delete files.",
        ]
        return lines.joined(separator: "\n")
    }

    public static func fixPrompt(job: Job, step: Step, failures: [CheckResult]) -> String {
        var lines = [
            "A step of the job failed its checks. Decide what to do next.",
            "",
            "Goal: \(clean(job.plan?.goal ?? job.request))",
            "Step \(step.id): \(clean(step.title))",
            clean(step.instructions),
            "Attempts so far: \(step.attempts)",
            "",
            "Failing checks:",
        ]
        for failure in failures {
            let evidence = String(clean(failure.evidence).prefix(1500))
            lines.append("- \(clean(failure.check.value)) -> \(failure.verdict.rawValue): \(evidence)")
        }
        lines += [
            "",
            "Answer with one decision:",
            "- retry: the worker should try this step again, knowing why it failed.",
            "- replan: the plan itself is wrong and needs rewriting.",
            "- block: stop and ask the owner.",
            "Put a short reason in note.",
        ]
        return lines.joined(separator: "\n")
    }

    public static func reviewPrompt(step: Step, criterion: String) -> String {
        [
            "You are checking one thing about a finished step. Look at the files in the folder; change nothing.",
            "",
            "Step: \(clean(step.title))",
            "What it was meant to do: \(clean(step.instructions))",
            "",
            "Criterion: \(clean(criterion))",
            "",
            "Answer pass if the criterion is met, fail if it is not, or cannot_check if you cannot tell. Put what you saw in evidence.",
        ].joined(separator: "\n")
    }
}
