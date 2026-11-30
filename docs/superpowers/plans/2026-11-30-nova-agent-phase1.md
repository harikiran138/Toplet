# Nova Agent, Phase 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A background Nova Agent that takes one job, gets the owner's approval of its plan and checks, has one Claude worker do it in its own git worktree, verifies every step independently, and reports with evidence, driven from a `nova job …` command line.

**Architecture:** A new pure-logic module `NovaAgentCore` holds the job model, a state machine that decides the next action, an append-only journal, and a runner that carries actions out through injected `ClaudeRunning` / `Workspace` / `CheckRunning` protocols (fakes in tests, `claude -p` and `git` in the app). A new executable `NovaAgent` serves a Unix socket; `NovaCLI` gains `job` commands that talk to it. The loop is code; Claude only answers structured questions (`--json-schema`).

**Tech Stack:** Swift 6 toolchain, language mode 5, Command Line Tools only (no Xcode, no XCTest), Foundation + POSIX sockets, `claude` CLI 2.1.332 headless mode, `git worktree`. Tests in the `NovaSelfTest` executable.

**Spec:** `docs/superpowers/specs/2026-11-30-nova-agent-design.md` (phase 1 of section 7: agent app + socket + CLI, one job, one worker in a worktree, verifier, report; plus the plan-approval rule from section 6).

## Global Constraints

- No XCTest, no `@Test`, no SwiftUI macros. New tests are functions in `NovaKit/Tests/NovaSelfTest/AgentTests.swift`, called from `main.swift`, using the existing `check(_:)`.
- Every job stops in `awaiting_approval` after planning; no worker starts before the owner approves. A re-plan returns to `awaiting_approval`.
- Done only when every step's checks passed. Otherwise `blocked`, `failed` or `stopped`, each with a reason.
- Edits happen only in the job's worktree `<support>/jobs/<id>/worktree` on branch `nova/<id>`; never in the owner's checkout. Nothing is merged, committed to another branch, or pushed in phase 1.
- A folder that is not a git repository runs read-only jobs only (workers get no Edit/Write tools).
- Workers: `--setting-sources ""`, `--strict-mcp-config`, `--permission-mode acceptEdits`, `--allowedTools` = the job's allowlist + rules the owner approved for this job.
- Per-job budget cap in estimated dollars, default **$3**; each Claude call gets `--max-budget-usd <remaining>`; at 80 % the job records a notice; at 0 no new call starts and the job is `blocked` with reason `budget`.
- Default models: lead `sonnet`, worker `sonnet`, verifier `haiku`; each overridable per job.
- At most 2 retries per step and 1 re-plan per job.
- One running job at a time in phase 1; later starts wait in `queued`.
- Prompts pass through `SecretRedactor.redact` before leaving the Mac. Logs and metrics hold numbers and states, never the owner's words.
- Agent lock: `~/Library/Application Support/Nova/agent.lock`; socket: `~/Library/Application Support/Nova/agent.sock` (mode 0600). Toplet's `nova.lock` is untouched.
- Support root: `~/Library/Application Support/Nova/` (overridable for tests through `AgentPaths(root:)`).

## Review Focus

1. **Uncommitted changes in the owner's folder.** A worktree is cut from `HEAD`, so uncommitted edits are not in Nova's copy. Expected: the plan shown for approval says so in one line, listing up to 5 changed paths. Test in Task 6.
2. **Agent restarted mid-job.** Expected: the job resumes from the journal; passed steps are not re-run and their spend is not counted twice. Test in Task 3 and Task 8.
3. **Lead answers badly** (no structured output, a step without checks, an empty plan). Expected: job `blocked` with a readable reason, nothing run, no crash. Test in Task 4.
4. **`claude` missing or not logged in.** Expected: job `failed` with "Claude Code was not found" / its stderr tail, within one call. Test in Task 5.
5. **Owner approves twice or approves a job that is not waiting.** Expected: second approve is a no-op answered with the current state. Test in Task 2.

---

## File Structure

| File | Responsibility |
|---|---|
| `NovaKit/Sources/NovaCore/NovaLock.swift` | `NovaLock` moved here from NovaHost (unchanged API) so the agent can use it without UI modules |
| `NovaKit/Sources/NovaAgentCore/Job.swift` | Job, Step, Check, Verdict, Report models (Codable) |
| `NovaKit/Sources/NovaAgentCore/JobMachine.swift` | pure state machine: events in, next action out |
| `NovaKit/Sources/NovaAgentCore/JobJournal.swift` | append-only JSONL journal per job; replay |
| `NovaKit/Sources/NovaAgentCore/LeadProtocol.swift` | JSON schemas and decoders for lead and verifier answers; prompt builders |
| `NovaKit/Sources/NovaAgentCore/ClaudeCLI.swift` | `ClaudeRunning` protocol and the `claude -p` implementation |
| `NovaKit/Sources/NovaAgentCore/Workspace.swift` | worktree creation, dirty check, allowlist detection |
| `NovaKit/Sources/NovaAgentCore/Checks.swift` | deterministic checks (command, file) and verifier review |
| `NovaKit/Sources/NovaAgentCore/JobRunner.swift` | drives one job: machine → actions → journal |
| `NovaKit/Sources/NovaAgentCore/AgentProtocol.swift` | socket request/response types, `AgentServer`, `AgentClient` |
| `NovaKit/Sources/NovaAgent/main.swift` | executable: lock, resume, serve |
| `NovaKit/Sources/NovaCLI/JobCommands.swift` | `nova job …` commands |
| `NovaKit/scripts/install-agent.sh`, `NovaKit/scripts/dev.nova.agent.plist` | build, install, login service |
| `NovaKit/Tests/NovaSelfTest/AgentTests.swift` | all agent tests (fakes inside) |

---

### Task 1: Module scaffold, NovaLock move, job model

**Files:**
- Create: `NovaKit/Sources/NovaCore/NovaLock.swift` (cut `NovaLock` from `NovaKit/Sources/NovaHost/NovaHost.swift:359` to end of that type, make it `public` as now)
- Modify: `NovaKit/Sources/NovaHost/NovaHost.swift` (remove the moved type)
- Modify: `NovaKit/Package.swift` (add library `NovaAgentCore` deps `["NovaCore","NovaClaudeConnector"]`; executable `NovaAgent` deps `["NovaCore","NovaClaudeConnector","NovaAgentCore"]`; add `NovaAgentCore` to `NovaCLI` and `NovaSelfTest` deps)
- Create: `NovaKit/Sources/NovaAgentCore/Job.swift`, `NovaKit/Sources/NovaAgent/main.swift` (prints `NovaAgent` and exits 0 for now)
- Create: `NovaKit/Tests/NovaSelfTest/AgentTests.swift`; Modify `main.swift` to call `AgentTests().run()` before the summary lines

**Interfaces:**
- Produces:
  - `public enum JobState: String, Codable, Sendable { case queued, planning, awaitingApproval = "awaiting_approval", working, verifying, done, blocked, failed, stopped }`
  - `public enum CheckKind: String, Codable, Sendable { case command, fileExists = "file_exists", review }`
  - `public struct Check: Codable, Equatable, Sendable { var kind: CheckKind; var value: String /* command, path, or review criterion */; var expect: String? /* text the command output must contain */ }`
  - `public enum StepStatus: String, Codable, Sendable { case pending, running, passed, failed }`
  - `public struct Step: Codable, Equatable, Sendable { var id: Int; var title: String; var instructions: String; var checks: [Check]; var status: StepStatus; var attempts: Int; var workerSession: String?; var lastFailure: String? }`
  - `public enum Verdict: String, Codable, Sendable { case pass, fail, cannotCheck = "cannot_check" }`
  - `public struct CheckResult: Codable, Equatable, Sendable { var check: Check; var verdict: Verdict; var evidence: String }`
  - `public struct JobPlan: Codable, Equatable, Sendable { var goal: String; var why: String?; var assumptions: [String]; var risks: [String]; var question: String? /* one question only the owner can answer */; var steps: [Step] }`
  - `public struct JobSettings: Codable, Equatable, Sendable { var budgetUSD: Double = 3; var leadModel = "sonnet"; var workerModel = "sonnet"; var verifierModel = "haiku"; var maxRetries = 2; var maxReplans = 1 }`
  - `public struct Job: Codable, Equatable, Sendable { var id: String; var request: String; var folder: String; var state: JobState; var reason: String?; var plan: JobPlan?; var settings: JobSettings; var spentUSD: Double; var replans: Int; var approvedRules: [String]; var pendingRules: [String]; var readOnly: Bool; var notices: [String]; var report: String?; var createdAt: Date; var updatedAt: Date }`
  - `public static func newID(now: Date) -> String` on `Job`: `"j" + yyyyMMdd-HHmmss + "-" + 4 random lowercase hex`

- [ ] **Step 1: Write the failing test** `jobRoundTripsThroughJSON`: build a `Job` with one `Step` holding one `.command` check `swift build`, encode with `JSONEncoder` (`.iso8601` dates), decode, `check(decoded == job)`; `check(Job.newID(now: fixedDate).hasPrefix("j20261130-"))`; `check(JobState.awaitingApproval.rawValue == "awaiting_approval")`.
- [ ] **Step 2: Run** `cd NovaKit && swift run NovaSelfTest` → build fails (`Job` undefined).
- [ ] **Step 3: Move `NovaLock`, add targets, write `Job.swift`** as in Interfaces; all `public`, memberwise `public init`s.
- [ ] **Step 4: Run** `swift run NovaSelfTest` → `… checks, 0 failed`; `swift build --product NovaAgent` succeeds; `bash ../local/tests/run.sh` still passes (Toplet still finds `NovaLock` through NovaCore).
- [ ] **Step 5: Commit** `git add -A NovaKit && git commit -m "feat(nova-agent): NovaAgentCore module, job model; move NovaLock to NovaCore"`

### Task 2: Job state machine

**Files:** Create `NovaKit/Sources/NovaAgentCore/JobMachine.swift`; Test in `AgentTests.swift`.

**Interfaces:**
- Consumes: Task 1 types.
- Produces:
  - `public enum JobEvent: Codable, Equatable, Sendable { case started; case planned(JobPlan); case planRejected(String); case approved; case cancelled; case stepStarted(Int, session: String?); case stepFinished(Int, denials: [String]); case rulesApproved([String]); case checked(Int, [CheckResult]); case fixDecision(Int, FixDecision); case spent(Double); case failed(String); case reported(String) }`
  - `public enum FixDecision: String, Codable, Sendable { case retry, replan, block }`
  - `public enum AgentAction: Equatable, Sendable { case plan; case waitForOwner(String); case runStep(Int); case verifyStep(Int); case decideFix(Int); case writeReport; case finished }`
  - `public enum JobMachine { public static func apply(_ event: JobEvent, to job: Job, now: Date) -> Job; public static func next(_ job: Job) -> AgentAction }`

Rules `next` must follow (the tests pin each):
- `queued`/`planning` with no plan → `.plan`.
- `awaitingApproval` → `.waitForOwner("approve the plan")`; `pendingRules` non-empty → `.waitForOwner("allow: …")`.
- `working`: first step with status `pending` or `failed` whose attempts ≤ `maxRetries` → `.runStep`; a step `running` with a finished event → `.verifyStep`; all passed → `.writeReport`.
- A failed check → `.decideFix(step)`; `retry` increments attempts and sets the step `pending`; `replan` when `replans < maxReplans` clears the plan and goes to `planning` (then `awaitingApproval` again); otherwise `block`.
- `spentUSD >= budgetUSD` before any `.plan`/`.runStep`/`.verifyStep` → state `blocked`, reason `budget`, `.finished`. Crossing 80 % appends notice `"80% of the $<cap> budget used"` once.
- `.approved` only changes state when the job is `awaitingApproval` (else returns the job unchanged).
- `.planned` with an empty step list or any step with no checks → `blocked`, reason `"the plan had a step with no checks"`.
- `.planned` with a non-nil `question` → `blocked`, reason = that question (the owner answers by starting the job again with the answer in the request).
- `done` is set only by `.reported` when every step is `passed`.

- [ ] **Step 1: Write failing tests** `machineHappyPath` (started → plan → planned(2 steps) → waitForOwner → approved → runStep(1) → stepFinished → verifyStep(1) → checked(pass) → runStep(2) … → writeReport → reported → `state == .done`), `machineRequiresApprovalBeforeWork` (`next` after `.planned` is `.waitForOwner`, never `.runStep`), `machineDoubleApproveIsNoOp`, `machineRetryThenBlock` (fail, retry, fail, retry, fail → third `.decideFix` with attempts 2 → block → `state == .blocked`), `machineReplanNeedsReapproval` (replan → `.plan` → planned → `.waitForOwner`), `machineRejectsPlanWithoutChecks`, `machineBlocksOnLeadQuestion` (planned with question "Which database?" → `blocked`, reason "Which database?", `.finished`), `machineBudgetStops` (spent 2.4 of 3 → notice once; spent 3.0 → blocked `budget`), `machineDenialsWaitForOwner` (stepFinished with denials `["Bash(npm install)"]` → `.waitForOwner("allow: Bash(npm install)")`; rulesApproved → `approvedRules` contains it, `.runStep` same step).
- [ ] **Step 2: Run** `swift run NovaSelfTest` → fails to build.
- [ ] **Step 3: Implement `JobMachine.apply` and `JobMachine.next`** as pure functions over `Job` (no I/O, `now` only stamps `updatedAt`).
- [ ] **Step 4: Run** → all pass.
- [ ] **Step 5: Commit** `feat(nova-agent): job state machine with plan approval, retries, budget`

### Task 3: Journal and resume

**Files:** Create `NovaKit/Sources/NovaAgentCore/JobJournal.swift`; Test in `AgentTests.swift`.

**Interfaces:**
- Produces:
  - `public struct AgentPaths: Sendable { public let root: URL; public init(root: URL = <Application Support>/Nova); var jobs: URL; func job(_ id: String) -> URL; func worktree(_ id: String) -> URL; var socket: URL; var lock: URL }`
  - `public final class JobJournal: @unchecked Sendable { public init(paths: AgentPaths); public func create(_ job: Job) throws; public func append(_ id: String, _ event: JobEvent, at: Date) throws -> Job; public func load(_ id: String) throws -> Job; public func all() -> [Job] }`
  - File layout: `<jobs>/<id>/job.json` (the initial job), `<jobs>/<id>/journal.jsonl` (one `{"at":…,"event":…}` per line, file mode 0600). `load` = initial job + `JobMachine.apply` over every line. A trailing partial line (crash mid-write) is ignored.

- [ ] **Step 1: Write failing tests** `journalReplaysToSameJob` (create, append 5 events, `load` equals the job built in memory with the same events), `journalIgnoresTornLastLine` (append raw `{"at":"2026` without newline → `load` still succeeds with the earlier state), `journalResumeDoesNotDoubleCountSpend` (append `.spent(1.0)` once, load twice → `spentUSD == 1.0`). Use a temp root under `FileManager.default.temporaryDirectory`.
- [ ] **Step 2: Run** → fails.
- [ ] **Step 3: Implement** with `FileHandle` append + `synchronize()`; `all()` sorts by `createdAt`.
- [ ] **Step 4: Run** → pass.
- [ ] **Step 5: Commit** `feat(nova-agent): append-only job journal with replay`

### Task 4: Lead and verifier protocol

**Files:** Create `NovaKit/Sources/NovaAgentCore/LeadProtocol.swift`; Test in `AgentTests.swift`.

**Interfaces:**
- Produces:
  - `public enum LeadProtocol { public static let planSchema: String; public static let fixSchema: String; public static let reviewSchema: String }` (JSON Schema strings passed to `--json-schema`)
    - plan: `{goal, why?, assumptions[], risks[], question?, steps:[{title, instructions, checks:[{kind:"command"|"file_exists"|"review", value, expect?}]}]}`
    - fix: `{decision:"retry"|"replan"|"block", note}`
    - review: `{verdict:"pass"|"fail"|"cannot_check", evidence}`
  - `public static func decodePlan(_ json: String) -> Result<JobPlan, LeadError>` (steps numbered from 1, status `.pending`, attempts 0)
  - `public static func decodeFix(_ json: String) -> Result<(FixDecision, String), LeadError>`
  - `public static func decodeReview(_ json: String) -> Result<(Verdict, String), LeadError>`
  - `public enum LeadError: Error, Equatable { case empty, invalidJSON, stepWithoutChecks(Int), noSteps }` with `var reason: String` (owner-readable)
  - `public static func planPrompt(request: String, folder: String, readOnly: Bool, dirtyNote: String?, projectNotes: String?) -> String`
  - `public static func workerPrompt(job: Job, step: Step) -> String`
  - `public static func fixPrompt(job: Job, step: Step, failures: [CheckResult]) -> String`
  - `public static func reviewPrompt(step: Step, criterion: String) -> String`

Prompt content the builder must include: the plan prompt tells the lead every step needs at least one check, prefers `command` checks that exit 0 on success, must not plan commits, pushes, installs or deletions, and must keep work inside the folder; read-only jobs must plan no edits. The worker prompt includes only its step, the goal, and the step's checks.

- [ ] **Step 1: Write failing tests** `decodesAGoodPlan` (fixture JSON with 2 steps → 2 `Step`s, ids 1 and 2), `rejectsPlanStepWithoutChecks` (→ `.stepWithoutChecks(2)`), `rejectsEmptyAndGarbage` (`""` → `.empty`, `"not json"` → `.invalidJSON`, `{"goal":"x","steps":[]}` → `.noSteps`), `decodesFixAndReview`, `promptsAreRedacted` (a request containing `sk-ant-api03-AAAA…` → `planPrompt` output does not contain it).
- [ ] **Step 2: Run** → fails.
- [ ] **Step 3: Implement**; prompts call `SecretRedactor.redact` on owner text.
- [ ] **Step 4: Run** → pass.
- [ ] **Step 5: Commit** `feat(nova-agent): lead/verifier schemas, decoders and prompts`

### Task 5: Claude runner (`claude -p`)

**Files:** Create `NovaKit/Sources/NovaAgentCore/ClaudeCLI.swift`; Modify `NovaKit/Sources/NovaClaudeConnector/ManagedSession.swift` (make `ManagedSession.rule(tool:input:folder:)` `public`); Create fixture `NovaKit/Tests/NovaSelfTest/Fixtures/claude-json-schema-result.json`; Test in `AgentTests.swift`.

**Interfaces:**
- Produces:
  - `public struct ClaudeRequest: Sendable { var prompt: String; var folder: URL; var model: String; var budgetUSD: Double; var schema: String?; var allowedTools: [String]; var permissionMode: String /* "acceptEdits" or "default" */; var resume: String?; var role: String /* lead|worker|verifier */ }`
  - `public struct ClaudeResult: Sendable { var ok: Bool; var structured: String? /* JSON text of the schema answer */; var text: String; var sessionID: String?; var costUSD: Double; var denials: [String] /* narrow rules from ManagedSession.rule */; var error: String? }`
  - `public protocol ClaudeRunning: Sendable { func run(_ request: ClaudeRequest) async -> ClaudeResult }`
  - `public struct ClaudeCLI: ClaudeRunning { public init(executable: URL? = ClaudeLocator.locate(), metrics: RunMetrics? = RunMetrics()) }`
  - `public static func arguments(for request: ClaudeRequest) -> [String]` on `ClaudeCLI`

Arguments (exact): `-p <redacted prompt> --output-format stream-json --verbose --model <model> --max-budget-usd <budget formatted %.2f> --setting-sources "" --strict-mcp-config --permission-mode <mode>`, then `--json-schema <schema>` when set, `--resume <id>` when set, `--allowedTools <rules…>` when non-empty. Parse lines with `StreamParser.parse(line:folder:)` for session id, text, cost, denials and stats; record one `RunRecord` per call. Missing executable → `ok: false, error: "Claude Code was not found"`. Non-zero exit → `error` = stderr tail.

- [ ] **Step 1: Live probe (needs the owner's OK: one Haiku call, under $0.05).** Run `claude -p 'Reply with {"answer":"ok"}' --output-format stream-json --verbose --model haiku --max-budget-usd 0.05 --setting-sources "" --strict-mcp-config --json-schema '{"type":"object","properties":{"answer":{"type":"string"}},"required":["answer"]}'` in a temp folder; save the final `result` line to the fixture; note which field holds the structured answer (the parser reads that field). If the owner says no, write the fixture from the Claude Code docs and mark the field as unverified in the commit message.
- [ ] **Step 2: Write failing tests** `argumentsAreExact` (a worker request with resume and two rules → exact array), `parsesStructuredResultFixture` (fixture → `structured` decodes to `{"answer":"ok"}`, `costUSD > 0`, `sessionID != nil`), `missingClaudeFailsClearly` (`ClaudeCLI(executable: nil)` → `ok == false`, `error == "Claude Code was not found"`), `extendedDenialsBecomeRules` (a result line with a Bash denial `npm install` → `denials == ["Bash(npm install)"]`).
- [ ] **Step 3: Run** → fails.
- [ ] **Step 4: Implement** with `Process`, reading stdout line by line (reuse the pattern in `ManagedSession.consume`), 15-minute timeout per call, stderr tail 400 bytes.
- [ ] **Step 5: Run** → pass. **Commit** `feat(nova-agent): claude -p runner with schema answers, budget and denials`

### Task 6: Workspace (worktree, dirty note, allowlist)

**Files:** Create `NovaKit/Sources/NovaAgentCore/Workspace.swift`; Test in `AgentTests.swift` (real `git` in a temp repo, like `GitAsyncTests`).

**Interfaces:**
- Produces:
  - `public struct PreparedWorkspace: Sendable { var folder: URL /* worktree, or the original folder when read-only */; var readOnly: Bool; var dirtyNote: String?; var allowlist: [String]; var projectNotes: String? /* CLAUDE.md text, first 4,000 chars */ }`
  - `public protocol Workspace: Sendable { func prepare(jobID: String, folder: URL, paths: AgentPaths) async throws -> PreparedWorkspace }`
  - `public struct GitWorkspace: Workspace`
  - `public static func allowlist(for folder: URL, readOnly: Bool) -> [String]`

Behaviour: git repo → `git worktree add -b nova/<id> <paths.worktree(id)> HEAD` (run with the hardened flags used in `GitChanges.swift`: `-c core.fsmonitor= -c core.hooksPath=/dev/null`); `git status --porcelain` non-empty → `dirtyNote = "Your uncommitted changes are not in Nova's copy: <up to 5 paths>[ and N more]."`. Not a repo → `readOnly = true`, folder unchanged. Allowlist always: `Read`, `Grep`, `Glob`, `Bash(git status:*)`, `Bash(git diff:*)`, `Bash(git log:*)`, `Bash(ls:*)`, `Bash(rg:*)`; plus `Edit`, `Write` when not read-only; plus detected: `Package.swift` → `Bash(swift build:*)`, `Bash(swift test:*)`, `Bash(swift run:*)`; `package.json` with a `test` script → `Bash(npm test:*)`, `Bash(npm run test:*)`; `pyproject.toml` or `pytest.ini` → `Bash(pytest:*)`, `Bash(python -m pytest:*)`.

- [ ] **Step 1: Write failing tests** `worktreeIsCutOnItsOwnBranch` (temp repo with one commit → worktree exists, `git -C worktree branch --show-current == "nova/<id>"`, original checkout branch unchanged), `dirtyFolderIsNamedInTheNote` (uncommitted `a.txt` → note contains `a.txt`), `nonGitFolderIsReadOnly` (plain temp folder → `readOnly`, allowlist has no `Edit`), `allowlistDetectsSwiftAndNpm`.
- [ ] **Step 2: Run** → fails. **Step 3: Implement** using `ProcessRunner.run`. **Step 4: Run** → pass.
- [ ] **Step 5: Commit** `feat(nova-agent): per-job git worktree, dirty-folder note, project allowlist`

### Task 7: Checks

**Files:** Create `NovaKit/Sources/NovaAgentCore/Checks.swift`; Test in `AgentTests.swift`.

**Interfaces:**
- Consumes: `ClaudeRunning`, `LeadProtocol.reviewSchema/reviewPrompt/decodeReview`.
- Produces:
  - `public protocol CheckRunning: Sendable { func run(_ checks: [Check], step: Step, in folder: URL, model: String, budgetUSD: Double) async -> (results: [CheckResult], costUSD: Double) }`
  - `public struct CheckRunner: CheckRunning { public init(claude: ClaudeRunning) }`

Behaviour: `.command` runs `/bin/zsh -lc <value>` in the folder (timeout 10 min) by Nova itself, not by Claude; pass = exit 0 and (if `expect`) output contains it; evidence = last 1,500 chars of output plus the exit code. `.fileExists` checks the path relative to the folder. `.review` calls the verifier (`role: "verifier"`, read-only tools `Read`, `Grep`, `Glob`, `permissionMode: "default"`, schema `reviewSchema`); a failed or unparseable call → `.cannotCheck`. Command checks were approved by the owner with the plan, so they run without a further prompt.

- [ ] **Step 1: Write failing tests** `commandCheckPassAndFail` (`true` → pass; `false` → fail with `exit 1` in evidence; `echo hello` with expect `hello` → pass), `fileExistsCheck`, `reviewUsesVerifierAnswer` (fake `ClaudeRunning` returning `{"verdict":"fail","evidence":"no test added"}` → `.fail` with that evidence), `reviewWithBadAnswerCannotCheck`.
- [ ] **Step 2: Run** → fails. **Step 3: Implement.** **Step 4: Run** → pass.
- [ ] **Step 5: Commit** `feat(nova-agent): deterministic checks and independent verifier review`

### Task 8: Job runner

**Files:** Create `NovaKit/Sources/NovaAgentCore/JobRunner.swift`; Test in `AgentTests.swift` with a scripted fake `ClaudeRunning`, a fake `Workspace` and a fake `CheckRunning`.

**Interfaces:**
- Consumes: everything above.
- Produces:
  - `public actor JobRunner { public init(journal: JobJournal, claude: ClaudeRunning, workspace: Workspace, checks: CheckRunning, paths: AgentPaths, onChange: @Sendable @escaping (Job) -> Void = { _ in }); public func start(request: String, folder: URL, settings: JobSettings) async throws -> Job; public func approve(_ id: String) async -> Job?; public func allow(_ id: String) async -> Job?; public func cancel(_ id: String) async -> Job?; public func resumeAll() async; public func job(_ id: String) -> Job?; public func list() -> [Job] }`
  - `public static func report(for job: Job) -> String` (nonisolated): goal; one line per step with ✓/✗ and its first check evidence line; files changed (`git diff --stat` of the worktree against its base, passed in by the runner); spent; branch `nova/<id>`; assumptions; dirty note; for non-done jobs the reason and what is needed from the owner.

Behaviour: one loop per job: `next` → perform → `append` event → repeat until `.waitForOwner` or `.finished`. `.plan` prepares the workspace on first use, calls the lead with `planPrompt` and `planSchema`, appends `.planned` or `.planRejected(reason)`. `.runStep` calls the worker (`acceptEdits`, allowlist + `approvedRules`, `resume` = the step's last session when retrying after `allow`). `.verifyStep` runs the step's checks. `.decideFix` asks the lead with `fixPrompt`/`fixSchema`. Every result's cost is appended as `.spent`. One running job at a time: `start` while another is not finished/waiting appends nothing and leaves the new job `queued`; it starts when the running one finishes. `resumeAll` loads every job not in a final state and continues it (a step found `running` is re-run; its earlier spend stays counted once). `cancel` terminates the running call and appends `.cancelled` (state `stopped`).

- [ ] **Step 1: Write failing tests** `runnerHappyPath` (fake lead plans 1 step with a command check; after `approve`, fake worker succeeds; check passes → `done`, report contains `✓` and `nova/`), `runnerRetriesWithFailureReason` (first check fails → fix `retry` → worker prompt for attempt 2 contains the failure evidence → pass → `done`), `runnerStopsAtBudget` (each fake call costs $1.10, cap $3 → `blocked` reason `budget` before a fourth call), `runnerResumesAfterRestart` (run until step 1 passed, make a new `JobRunner` on the same journal, `resumeAll` → step 1 not re-run (fake worker call count unchanged), job completes), `runnerQueuesSecondJob`, `runnerDenialThenAllowResumesSameSession` (worker returns denial `Bash(npm install)` → waits; `allow` → next worker call has `resume` = the first session id and the rule in `allowedTools`), `runnerBadLeadAnswerBlocks` (lead returns `""` → `blocked`, reason mentions the plan, worker never called).
- [ ] **Step 2: Run** → fails. **Step 3: Implement.** **Step 4: Run** → pass.
- [ ] **Step 5: Commit** `feat(nova-agent): job runner (plan, approve, work, verify, fix, report, resume)`

### Task 9: Socket protocol and the NovaAgent app

**Files:** Create `NovaKit/Sources/NovaAgentCore/AgentProtocol.swift`; Modify `NovaKit/Sources/NovaAgent/main.swift`; Test in `AgentTests.swift`.

**Interfaces:**
- Produces:
  - `public struct AgentRequest: Codable, Sendable { var cmd: String /* start|list|show|approve|allow|cancel|ping */; var id: String?; var folder: String?; var request: String?; var settings: JobSettings? }`
  - `public struct AgentResponse: Codable, Sendable { var ok: Bool; var error: String?; var job: Job?; var jobs: [Job]?; var report: String? }`
  - `public final class AgentServer { public init(socket: URL, handle: @Sendable @escaping (AgentRequest) async -> AgentResponse); public func start() throws; public func stop() }` (one JSON line in, one JSON line out, per connection; socket file mode 0600; removes a stale socket file on start)
  - `public enum AgentClient { public static func send(_ request: AgentRequest, socket: URL, timeout: TimeInterval = 10) async -> AgentResponse }` (no agent → `ok: false, error: "Nova Agent is not running"`)
  - `NovaAgent/main.swift`: take `NovaLock(url: paths.lock)` (exit 0 with "already running" if held), build `JobRunner` with `ClaudeCLI`, `GitWorkspace`, `CheckRunner`, call `resumeAll()`, start `AgentServer`, `RunLoop.main.run()`. Logs via `os_log` subsystem `dev.nova.agent`, states and counts only.

- [ ] **Step 1: Write failing tests** `socketRoundTrip` (server on a temp socket with a handler echoing `ping` → client gets `ok`), `clientWithNoAgentSaysSo`, `socketFileIsPrivate` (mode 0600).
- [ ] **Step 2: Run** → fails. **Step 3: Implement** with POSIX `socket(AF_UNIX)`, a `DispatchSource` accept loop. **Step 4: Run** → pass; `swift run NovaAgent` in one terminal and `swift run NovaCLI job list` (after Task 10) answers.
- [ ] **Step 5: Commit** `feat(nova-agent): local socket protocol and NovaAgent executable`

### Task 10: `nova job` commands

**Files:** Create `NovaKit/Sources/NovaCLI/JobCommands.swift`; Modify `NovaKit/Sources/NovaCLI/main.swift` (dispatch `job` before the existing `--` flags; add the usage lines to the header comment); Test in `AgentTests.swift`.

**Interfaces:**
- Produces: `public enum JobCommands { public static func parse(_ args: [String]) -> Result<AgentRequest, String>; public static func render(_ response: AgentResponse) -> String }`
  - `job start <folder> <request…> [--budget 3] [--lead sonnet] [--worker sonnet] [--verifier haiku]`
  - `job list` · `job show <id>` · `job approve <id>` · `job allow <id>` · `job cancel <id>`
  - `render` for a job in `awaiting_approval` prints goal, assumptions, dirty note, and each step with its checks, then `Approve with: swift run NovaCLI job approve <id>`; for `done`/`blocked`/`failed` prints the report.

- [ ] **Step 1: Write failing tests** `parsesStartWithOptions`, `rejectsUnknownSubcommand` (→ `.failure` naming the valid ones), `rendersPlanForApproval` (contains every check value and the approve hint).
- [ ] **Step 2: Run** → fails. **Step 3: Implement.** **Step 4: Run** → pass.
- [ ] **Step 5: Commit** `feat(nova-agent): nova job command line`

### Task 11: Install and a live end-to-end run

**Files:** Create `NovaKit/scripts/dev.nova.agent.plist` (LaunchAgent `dev.nova.agent`, `RunAtLoad`, `KeepAlive` on crash only, program `~/Applications/Nova Agent.app/Contents/MacOS/NovaAgent`, stdout/stderr to `~/Library/Logs/NovaAgent.log`), `NovaKit/scripts/install-agent.sh` (`swift build -c release --product NovaAgent`, build the `.app` bundle with an `Info.plist` `LSUIElement=1`, ad-hoc `codesign -s -`, copy to `~/Applications/Nova Agent.app`, `launchctl bootstrap gui/$UID` the plist; `--uninstall` reverses it). Modify `NovaKit/README.md` (a "Nova Agent" section: what it does, install, `job` commands, where jobs and logs live).

- [ ] **Step 1: Check disk space** (`df -h /`) and that the release build fits; report the number.
- [ ] **Step 2: Ask the owner before installing** (it adds a login service). On yes, run `scripts/install-agent.sh`; check `launchctl print gui/$UID/dev.nova.agent` shows it running and `swift run NovaCLI job list` answers `ok`.
- [ ] **Step 3: Ask the owner before a live job** (estimated under $0.50 on Haiku/Sonnet). In a temp git repo with a `Package.swift` and one failing test, run `job start <repo> "make the failing test pass" --lead haiku --worker haiku`, `job show` (plan has a `swift test` check), `job approve`, wait, `job show` → `done`, report lists the step ✓ and branch `nova/<id>`; the original checkout's branch and files are unchanged.
- [ ] **Step 4: Run** `swift run NovaSelfTest` and `bash ../local/tests/run.sh` → both pass.
- [ ] **Step 5: Commit** `feat(nova-agent): install script, login service, README`

---

## Later phases (separate plans, after this one works)

2. Notch Jobs page and voice start/status in Toplet (talks to `agent.sock`); each job recorded in the personal-memory task list and closed as done with the report's evidence (spec 5.2 step 7).
3. Plan-usage guard (85 %) from Toplet's usage reader; budgets shown in the notch; live approvals.
4. Research step and playbooks in personal memory.
5. Parallel workers, each in its own worktree; owner-approved merge or pull request.
