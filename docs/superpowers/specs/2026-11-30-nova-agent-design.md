# Nova Agent: design

Date: 2026-11-30. Branch: `feat/nova-agent` (cut from `fix/nova-delivery-timing`).
Status: draft for the owner's approval.

## 1. Intent

Today Nova is a voice and a window onto Claude Code. The owner wants Nova to be an **assistant you
hand a job to**: it understands what is asked and why, researches how when that is not obvious,
plans, has Claude sessions do the work, decides along the way, makes sure the job is really finished,
and gives one final answer with proof. It should get better at this over time.

Nova is its **own application** (it keeps working when Toplet is closed). **Toplet's notch is its
face**: the owner does not want a new window or interface; they reach Nova through the notch, by
voice, and (for scripts) a small command line.

Why: Claude sessions today stop at "I think it's done". The owner's task list fills with
`needs_verification` entries nobody closes (seen in this session's hook output), managed runs ask for
approval on every new shell command (122 refusals in 59 runs), and Nova only relays what Claude says.

## 2. Goals, non-goals, anti-goals

Goals
- G1. Take a job in plain words (spoken or typed) and run it to a verified end, or stop with a clear
  reason and what is needed from the owner.
- G2. Understand before acting: what is asked, why, what "done" means, what is risky.
- G3. Research when the method is unclear (docs, the codebase, the web) and say what it found.
- G4. Split work across Claude worker sessions, watch them, retry or re-plan what stalls.
- G5. Verify independently: the session that did the work never grades it.
- G6. One final report: result, evidence (test output, diff summary, files, links), cost, what is left.
- G7. Learn: keep what worked and what failed per kind of job, and use it next time.
- G8. Stay light: no cost when idle; bounded spend per job.

Non-goals
- A new app window or new UI framework. The notch (and its existing details panel) is the interface.
- Replacing interactive Claude Code sessions. The owner still works in them; Nova runs alongside.
- A separate paid API key. Nova uses the owner's existing `claude` login.
- Multi-user, remote or cloud operation.

Anti-goals (would be a failure even if it "works")
- Saying a job is done without evidence that a check passed.
- Spending without a visible budget, or past it.
- Touching anything outside the job's folder, or committing, pushing, deleting, installing, or sending
  anything, without the owner's yes.
- Making Toplet heavy again (Nova.app once sat at ~1.4 GB; Toplet with Nova is ~4 % CPU, ~200 MB).
- Nagging: asking for approval on routine reads, searches, tests and in-folder edits.

## 3. Constraints (from the project)

- Swift 6 with the Command Line Tools only (no Xcode, no XCTest, no SwiftUI macros). Tests are the
  `NovaSelfTest` executable.
- parlard owns the microphone; there is one listener. Voice stays where it is today (inside Toplet).
- One Nova at a time (`nova.lock`).
- Claude is driven through the official headless CLI: `claude -p --output-format stream-json`, with
  `--json-schema` (structured answers), `--max-budget-usd`, `--model`, `--resume`/`--session-id`,
  `--permission-mode`, `--allowedTools`, `--setting-sources`, `--strict-mcp-config` (all present in
  the installed Claude Code 2.1.332).
- Secrets are redacted before any prompt leaves the Mac (`SecretRedactor`). Logs and metrics hold
  numbers and states, never the owner's words.
- Personal memory and the task list live in `~/.claude/personal-memory/pm.py`.

## 4. Approaches considered

1. **Nova drives a lead Claude and worker Claudes, with the loop in Swift (chosen).** Nova's own code
   runs the job loop; at each decision it asks a "lead" Claude for a structured decision
   (`--json-schema`), and runs the work in separate worker sessions it fully controls.
   Trade-off: more Swift to write, but Nova owns every step, every budget and every check, and it reuses
   `ManagedSession`, memory, metrics and the safety rules already built.
2. **Anthropic Agent SDK service.** Sub-agents and permission callbacks come built in, so less loop code.
   Rejected: adds a Node or Python service beside the Swift code, and may need API-key billing rather
   than the owner's login.
3. **One Claude session using Claude's own sub-agents.** Simplest. Rejected: Nova could not see or
   control the workers, and "is it really done" would rest on Claude grading its own work, the exact
   weakness this project exists to fix.

The owner handed the "how" to the builder and asked for the idea to be improved; approach 1 is the
builder's pick and is recorded as such.

### Improvements over the owner's first sketch (builder's calls, open to correction)
- **The loop is code, the judgement is Claude.** Rather than one long lead session that drives
  everything through tools, Nova asks the lead short, structured questions ("given this job state,
  what next?") and executes the answer itself. Cheaper (each call is small), resumable after a crash,
  testable step by step, and the lead can never skip the verify step because the code does not allow it.
- **Definition of done first.** Every job gets written acceptance checks before any work starts. The
  verifier checks against those, not against "looks fine".
- **Independent verifier.** A fresh, cheaper session with read-only tools checks the result; the
  worker that made it is never asked.
- **Right model per role.** Lead on the strongest model, workers on a mid model, verifier and
  summaries on a small one; each configurable. Bounded with `--max-budget-usd` per call and a job budget.
- **Approvals remembered per job.** Routine work is pre-allowed inside the job folder; a risky action
  asks once and the answer holds for the rest of that job (fixes the refusal loop found on 2026-11-30).
- **Workers in their own git worktree** when a job runs more than one editing worker, so they cannot
  overwrite each other; Nova merges the results, with the owner's yes for anything that lands on a
  branch they use.
- **Playbooks.** After each job Nova writes a short note in personal memory: kind of job, method used,
  what failed, what fixed it. The lead sees the relevant notes when it plans the next similar job.
- **Engine idle = zero.** The agent process sleeps with no pollers when no job runs.

## 5. Design

### 5.1 Pieces and where they live

```
            you (voice / notch / `nova` CLI)
                        │
   Toplet (notch app) ──┼── voice: NovaHost as today (parlar, captions, approvals UI)
                        │       │ "Nova, <job>"  → sends the job to the agent
                        │       ▼
                        │   local socket  ~/Library/Application Support/Nova/agent.sock
                        ▼
   Nova Agent (own app, background, LaunchAgent, no window)
       JobStore (journal on disk)  ←→  JobLoop  ──→ Lead (claude -p, --json-schema)
                                          │──────→ Workers (claude -p, own folder/worktree)
                                          │──────→ Verifier (claude -p, read-only)
                                          └──────→ Memory (pm.py: tasks + playbooks)
```

- **Nova Agent** is a new executable in NovaKit (`NovaAgent`), installed as an app bundle and a login
  LaunchAgent. No window and no microphone. It holds the job engine only.
- **Toplet** keeps today's in-process Nova for voice and the notch, and talks to Nova Agent over the
  socket (the old `NovaLiveClient` pattern: newline-delimited JSON frames). If the agent is not
  running, Toplet's Jobs view says so and offers to start it.
- **`nova` CLI** (`NovaCLI` grows `job` subcommands) talks to the same socket: start, list, show,
  approve, stop. Useful for scripts and for testing.

### 5.2 A job's life

States: `understanding → (researching) → planning → awaiting_approval → working → verifying → (fixing → verifying)* →
done | blocked | failed | stopped`.

1. **Understand.** Lead reads the request (plus folder, recent memory, matching playbooks) and returns:
   goal, why (if stated or inferable), assumptions, risks, questions. If a question would change what
   gets built and nothing answers it, the job goes to `blocked` with that one question; otherwise
   assumptions are recorded and shown.
2. **Research** (only if the lead says the method is unclear). One read-only worker with web and code
   search; returns findings with sources. Capped by time and budget.
3. **Plan.** Lead returns steps, each with: what, which worker role, files or areas, depends-on, and
   **acceptance checks** (commands to run, files that must exist, outputs to compare). Steps without a
   check are not accepted by the code.
   **Owner approves the plan.** Every job stops here and shows the owner the plan and its acceptance
   checks (notch Jobs page, a one-line spoken summary, or `nova job show`). The owner can approve, edit a
   check, add one, or cancel. No worker starts before that yes. An approved plan is the job's contract:
   a re-plan in step 6 changes it and comes back for approval the same way.
4. **Work.** The loop runs ready steps (parallel up to a limit, default 2) as workers. Each worker gets
   only its step, the plan summary and the checks. Progress (tool calls, files touched) streams to the
   notch.
5. **Verify.** For each finished step, the verifier runs the acceptance checks and answers with a
   structured verdict: `pass | fail | cannot_check`, evidence, reason.
6. **Fix.** On `fail`, the lead decides: retry with the verifier's reason, re-plan, or block. Bounded:
   at most 2 retries per step and 1 re-plan per job by default.
7. **Report.** Done only when every step passed. The report: what was done, evidence, files changed,
   cost, time, what is left, and anything assumed. Spoken briefly, full text in the notch details and
   saved with the job. The memory task is marked done with that evidence (not `needs_verification`).
8. **Learn.** A playbook note is written (see 4).

Every state change is appended to the job's journal before it takes effect, so a crash or restart
resumes the job where it was (workers resumed with `--resume`, or re-run if their session is gone).

### 5.3 Decisions and permissions

| Action | Default |
|---|---|
| Read, search, list, run tests and read-only commands in the job folder | allowed |
| Create or edit files inside the job folder (not `.git`, `.claude`, `.mcp.json`, `.env*`) | allowed |
| Web search and fetch | allowed during research |
| git commit, push, branch changes; delete files; install packages; run anything outside the folder; network sends | ask the owner once per job; answer remembered for the job |
| Credentials, payments, account changes | never |

Asking happens in the notch (and by voice) with a short reason; the job keeps running other steps
while it waits. No answer after a configurable time: the step is `blocked`, not guessed.

### 5.4 Budget and models

Per job: a dollar cap (default set in Settings) and a time cap. Each Claude call passes the remaining
budget as `--max-budget-usd`. Crossing 80 % notifies; reaching the cap stops new calls and reports
`blocked: budget`. Defaults (configurable): lead `opus`, workers `sonnet`, verifier and summaries
`haiku`. Every call is recorded in `metrics.jsonl` as today, tagged with job and role.

### 5.5 What the owner sees

- Notch: a Jobs line ("Nova: fixing login test, step 2 of 4, verifying") and a Jobs page in the
  existing details panel: list, the plan and checks waiting for approval (Approve / Edit / Cancel),
  steps with pass/fail, approvals waiting, final report.
- Voice: "Nova, <job>" starts one; "how's the job going?" answers from the job state; the final report
  is spoken in one or two sentences.
- No new window.

## 6. Decided by the owner

- Nova becomes its own app again; Toplet's notch is how it is reached (2026-11-30).
- The owner sees and approves the plan and its done-checks before **every** job starts, and again after
  any re-plan (2026-11-30).
- The owner asked for the idea to be improved and the plan made; the approach and the improvements in
  section 4 are the builder's calls, listed for the owner to correct.

## 6a. Settled after the builder check (builder's calls, open to correction)

- **Processes and locks.** Nova Agent takes its own lock (`agent.lock`); Toplet's in-process Nova keeps
  `nova.lock` and voice. With Toplet closed, running jobs carry on and the CLI works; voice and the notch
  need Toplet (as the owner described: Toplet is how Nova is reached).
- **Where edits happen, from phase 1.** Every job that edits runs in its own git worktree on a branch
  `nova/<job-id>`, never in the owner's checkout. Results land only when the owner says yes (merge, or
  open a pull request). A folder that is not a git repository gets a copy-free mode: read-only jobs only
  until the owner allows edits there.
- **Shell commands.** `--allowedTools` cannot keep Bash inside a folder, so Bash is not pre-allowed as a
  whole. Pre-allowed: an exact list of read-only and test commands detected for the project (for
  example `swift build`, `swift run NovaSelfTest`, `npm test`, `git status`, `git diff`, `ls`, `rg`).
  Anything else comes back as a refusal; the owner's yes is remembered for that exact command for the
  rest of the job and the worker is resumed. No OS sandbox in this version (worktree isolation plus the
  exact-command rule is the guard); revisit if needed.
- **Live approvals.** Phase 1 uses refuse-then-resume (what `ManagedSession` already does). Other steps
  keep running while one waits. `--permission-prompt-tool` (a live approval route) is a later upgrade.
- **Budget on a subscription.** Two limits, both shown in the notch: a per-job cap in estimated dollars
  (passed as `--max-budget-usd`, default $3), and a plan-usage guard: no new Claude call starts while
  the plan's session usage (which Toplet already reads) is above 85 %; the job waits and says so.
  Default models lowered to save plan usage: lead `sonnet`, workers `sonnet`, verifier `haiku`; the lead
  can be raised to `opus` per job or in Settings.
- **How a spoken request becomes a job.** Only by an explicit start: "Nova, take this on: …", "new job:
  …", the notch's Jobs page, or `nova job start`. Nova may offer "make this a job?" for a long request but
  never starts one by itself. Ordinary voice requests keep going to the followed session as today.
- **Workers' Claude setup.** Workers load no personal hooks (they create task noise and can wait for a
  terminal). The project's own settings load only after the owner trusted that folder (existing rule).
  The job's acceptance checks and the project's `CLAUDE.md` text are passed in the worker's prompt.

## 7. Left to the builder

- Exact JSON schemas for the lead's answers, the plan and the verdict.
- Socket message format details (extend the frame format Toplet already decodes).
- Journal file format and layout under `~/Library/Application Support/Nova/jobs/`.
- How playbooks are matched to a new job (tags first; similarity later if needed).
- Order of delivery, as long as each phase is usable on its own:
  1. Agent app + socket + CLI, one job, one worker in a worktree, verifier, report (no parallelism).
  2. Notch Jobs view and voice start/status.
  3. Remembered approvals and budgets.
  4. Research step and playbooks.
  5. Parallel workers in worktrees.
