# Nova: complete project handoff for an AI agent

Generated 2026-11-01 from the repository at `/Users/chepuriharikiran/Desktop/github/Nova`
(branch `fix/focus-on-launch`, 16 commits; the tree was clean at the start of the session, but when
this file was assembled 12 source and test files showed uncommitted edits and a new
`Sources/NovaConversation/NewWork.swift`, made by something other than this handoff, so the
code may be ahead of the commits and docs listed here). Part 1 is an overview written for you.
Parts 2 to 6 are the project's own documents, copied unchanged. Part 7 is the complete source code
(31 Swift files, manifest and scripts, as in the working tree). Part 8 lists the uncommitted edits. Where they disagree with
Part 1, the project documents were written closer to the work; the dated sections inside them
show which statement is newer.

## Part 1. Overview

### What Nova is
A native macOS menu-bar app (Swift 6, about 6,400 lines, macOS 14+, Liquid Glass on macOS 26,
Command Line Tools only, no Xcode) that is the visual companion for Claude Code voice. A teal
glass "pill" under the menu bar shows what the user says, what Claude says back, a live mic
level meter, and start, stop and mute buttons. A details panel shows the followed session's
plan, tool activity, skills, git changes and conversation. It replaced three Claude Code terminal
mods: voice-switch, skill-tracker and multirepo-diff (merged earlier as the `nova` mod).

### The three-part voice setup
| Part | What it does | Owner |
|---|---|---|
| parlar / parlard (Rust, npm `@agent-sh/parlar`) | Mic, voice detection, speech-to-text, end-of-turn decision, text-to-speech, barge-in, voice focus per session | third party, MIT or Apache-2.0 |
| voice-engine (Python hooks in `~/.claude/voice-engine`) | Shapes what Claude says, writes `avatar-state.json` (mood) | the user |
| Nova (this repo) | Display, buttons via `parlar ctl`, read-only transcript reading, status answers, measuring, managed sessions | this repo |

Core rule: **Nova never opens the microphone.** parlard is the single voice source. Nova follows
`parlar ctl watch` (JSON event lines), polls `parlar ctl state` (2 s shown, 10 s hidden), and
runs `parlar ctl ...` for its buttons.

### How one spoken turn travels
```
mic -> parlard (VAD, streaming STT, end-of-turn decision)
    -> parlar hook delivers the words to Claude Code (at a tool boundary, or by waking an idle session)
    -> Claude works, then calls `say` -> parlard TTS -> speaker
Nova watches: parlar ctl watch + the session transcript in ~/.claude/projects (read-only)
```
Nova cannot change mic, end-of-turn timing, or when Claude receives words. Those are in parlard
and parlar's hooks.

### Code map (Swift package, `Package.swift`; one executable `Nova`, one test executable)
| Module (Sources/) | Job | Main files |
|---|---|---|
| NovaApp | menu bar, floating panel, hotkey (Ctrl+Option+Space), hold-fn push to talk, settings window, `--probe`, `--snapshot`, `--turn-report`, `--publish-rate`, `--build-info` | main.swift |
| NovaCompanionUI | pill, dot-matrix meter, face, tabs (Now, Changes, Talk, Run), settings, theme | CompanionView, CompanionModel, CompanionFace, SettingsView, Theme |
| NovaVoice | finds the native parlar binary (even under nvm), runs watch, state, ctl | ParlarLocator, ParlarClient |
| NovaConversation | captions to conversation, intent reading, turn timing, utterance event log | ConversationStore, Intent, TurnTracer, UtteranceLog |
| NovaEmotion | `avatar-state.json` to mood to tint | EmotionMonitor |
| NovaClaudeConnector | transcript locate, tail, parse, plan reducer; managed headless sessions; approval dialog spec; personal memory (pm.py) | Transcript, ManagedSession, ApprovalDialogSpec, PersonalMemory |
| NovaSessionManager | parlar sessions plus transcript titles | SessionManager |
| NovaActivityMonitor | plan, tools, errors, skills, routing, milestones; git changes | ActivityMonitor, Milestones, GitChanges |
| NovaSettings | preferences (UserDefaults `dev.nova.app`) | Settings |
| NovaPermissions | Accessibility, only for hold-fn and only when asked | PermissionCenter |
| NovaCore | shared models, event decoding, process runner, ordered pipe reader, auto rules, test-only faults | Models, ProcessRunner, PipeStream, AutoRules, Faults |
| Tests/NovaSelfTest | self-test executable (no XCTest in the Command Line Tools) | main.swift, SafetyTests.swift, Fixtures/ |

Scripts: `scripts/install.sh` (build, copy to `~/Applications`, add login service
`dev.nova.app`; `--uninstall` removes it), `scripts/build-app.sh` (builds `dist/Nova.app`),
`scripts/build-faults.sh` (test-only build with fault switches; the release build refuses to
package if faults are compiled in).

### Build, run, test
```bash
swift build
swift run NovaSelfTest                          # self-test; docs report 301 checks, 310 in the fault build
.build/debug/Nova --probe 6                     # read-only; connects to real parlard and transcripts
.build/debug/Nova --snapshot out.png --expanded # render the UI to a PNG
./scripts/install.sh                            # install and add login service (restarts Nova)
```
Ad hoc signing means each rebuild makes macOS ask again for Desktop-folder and Accessibility
permission. Developer ID signing and notarisation are not done (no identity on the Mac).

### Key design decisions (do not undo without the user's say)
1. parlard stays the only voice source; Nova observes and sends `ctl` commands.
2. The voice engine stays as Claude Code hooks; Nova only reads its mood file.
3. Observer mode by default and honestly labelled: Nova cannot approve permissions or stop tools in sessions the user started.
4. Managed mode uses Claude Code's official headless mode with Nova's own approval dialogs, narrow per-call allow rules, "Don't Allow" default, Allow disabled 1.5 s, no settings or MCP loaded unless the user agrees.
5. Git calls are hardened: no optional locks, hooks off, no external diff or textconv, filters blanked, wide secret exclude list.
6. One memory and task store only: `~/.claude/personal-memory` through `pm.py`. The diagnosis session's SQLite memory (branch `memory-and-safety` in `~/Desktop/github/Nova-memory`) is deliberately not merged. Nova never marks a task done on its own.
7. Nova sends nothing over the network, records no audio, writes no words to its event log, and keeps its files mode 0600.
8. One Nova instance at a time (lock file). Nova shows status answers but never speaks (its own voice would leak into the mic).

### Current status (as of the repo state above)
Verified (per the docs): build, self-tests, live probe against parlard, transcript reading, git
diffs, resize, idle cost (about 0.3 % CPU, about 88 MB), crash restart, a real headless approval
flow, CPU fix (about 40 % down to about 1.4 % in conversation), ordered pipe reads, backoff,
push-to-talk ordering.

Not verified or not built: end-to-end speech with a real mic, hold-fn, session switching,
Frosted style, Talk tab and Settings window on screen, the newest build installed into
`~/Applications`, the `restart` fault test, Developer ID signing and notarisation, switching
the model by voice in sessions Nova only observes.

Open tracked task: "Nova stabilization mission: fix P0/P1/P2 findings from the deep diagnosis"
(session `c3ec25b2`). That P0/P1/P2 list was not available when this file was written. Commit
`21d163d` ported that session's safety fixes; whether the rest is done is unconfirmed.

### Latest commits
```
f26dfe1 Keep self-test settings in memory so runs leave no preferences files
ce40239 Open details from the mini pill by switching to the full pill
1c8cbb9 Add the utterance event log and test-only fault switches for NovaBench
df677a8 Hold the face still when Reduce Motion is on
758ded4 Record the decision: pm.py stays Nova's only memory store
21d163d Port the diagnosis session's safety fixes: ordered pipe reads, safe approval dialog, ordered push to talk, real backoff, no git locks, wider secret excludes, read-only probes
af7ac80 Fix CPU regression and the main-thread freeze on protected folders
a4e376c One Nova at a time, visible dropped speech with resend, voice health
c474697 Memory controls, verified task events, idle-wake voice delivery
fb8ce07 Connect Nova to personal memory and tasks
d13f61e Conversation upgrade: turn timing, live milestones, instant status answers
e597575 Resolve paths with realpath so /private/tmp approvals still work
60462e6 Allow narrow file rules only inside the session folder
3ecb8b8 Show voice-engine state, log focus repairs, tighten approval scope
a7b1c69 Complete the Nova gap list
cb03068 Nova: native macOS companion for Claude Code voice
```

### Rules for an agent working on this project
- Read Part 6 (validation) first to see what is proven and what is not. Do not claim something is verified unless you ran it.
- Run `swift run NovaSelfTest` after every change; it must exit 0.
- Do not run `scripts/install.sh` or replace the installed app without the user's say (it restarts Nova and re-triggers macOS permission prompts).
- Do not open the mic, send text into the user's live sessions (`ctl hear`), or change parlar or the voice engine; they are out of scope.
- Do not delete user data. Memory and task changes go through `pm.py` only.

---

## Part 2. README.md (verbatim)

# Nova

A native macOS companion for Claude Code voice. Nova sits in the menu bar and floats a teal
Liquid Glass pill under it: what you are saying, what Claude says back, a live voice-level
meter, and one click to start, stop or mute. Open the pill for the followed session's plan,
tool activity, skills, git changes and the conversation.

Nova replaces the Claude Code mods that drew this inside the terminal (voice-switch,
skill-tracker, multirepo-diff, merged as `nova`). See [docs/VALIDATION.md](docs/VALIDATION.md)
for what moved over and what did not.

## What you need

- macOS 14 or later. Liquid Glass needs macOS 26; older systems get the frosted look.
- [parlar](https://github.com/agent-sh/parlar) installed and its daemon running
  (`npm install -g @agent-sh/parlar`, `parlard fetch`, `parlard service`), with the parlar
  Claude Code plugin enabled. Nova finds parlar by itself, including under nvm.
- Swift 6 (the Command Line Tools are enough; Xcode is not needed).

## Build and install

```bash
./scripts/install.sh              # builds, copies to ~/Applications, adds the login service
./scripts/install.sh --uninstall  # removes the app and the login service (settings stay)
```

The login service (`~/Library/LaunchAgents/dev.nova.app.plist`) starts Nova at login and reopens
it if it crashes; Quit Nova leaves it closed until the next login. `./scripts/build-app.sh` alone
builds `dist/Nova.app` without installing.

To sign with a Developer ID instead, set `NOVA_SIGN_IDENTITY` to a name from
`security find-identity -v -p codesigning`. With an ad hoc signature, macOS treats each rebuild
as a new app and asks for folder and Accessibility permission again.


## Using it

| Do | How |
|---|---|
| Show or hide Nova | ⌃⌥Space, or the menu bar icon |
| Start or stop talking | ▶ / ■ on the pill, or the menu |
| Mute the mic | the mic icon, or the menu |
| Push to talk | Hold fn (turn on in Settings; needs Accessibility) |
| Details | click the line of text under the prompt |
| Choose the session that gets your voice | Session menu in the details, or Talk to › in the menu |
| Quiet mode (captions, no speech) | the Quiet switch, or the menu |
| Type to Claude | Talk tab |
| Size (30 %–180 %) | drag the grip at the pill's bottom-left corner, − / + beside it on hover, ⌘− ⌘+ ⌘0, pinch, right-click, the menu bar menu, or Settings › Look |
| Glass style, tint, face on the pill | Settings › Look / Companion |
| Microphone and speaker | the menus at the bottom of the details, or the menu bar menu |
| Start a Claude session Nova runs | Run tab, or New Claude Session… (⌘N in the menu) |
| Change that session's model | the model menu, or type "switch to Haiku" |
| Mini pill (one line) | corner button on hover, ⌘M, right-click, the menu, or Settings › Behaviour |
| Details fold away when quiet (90 s), open on a failed tool | Settings › Behaviour (on by default; a panel you close stays closed for 2 minutes) |
| Voice focus restored when a conversation is on and no session has it | Settings › Behaviour (on by default) |

Tabs in the details: **Now** (plan with the progress pet, tool activity, skills in use, task-first
routing), **Changes** (repos in the session's folder, a worktree picker, and uncommitted / staged /
branch vs base / since opened, with a file's diff), **Talk** (the conversation, kept between runs
unless you turn that off, and typing to Claude), **Run** (a Claude session Nova starts itself).
Nova's face in the details header blinks, looks up while Claude works, moves its mouth with
Claude's voice and takes the voice engine's mood. The Now tab also shows the voice engine's live
state: its delivery, the last event it reacted to, its narration and what it heard last.

### While Claude works

Nova shows what Claude is doing as it happens (heard you, started, reading files, running tests,
passed or failed, done) on the pill and in Now › Progress, without narrating every step. Ask
"what's the status?" by voice and Nova answers on screen at once from Claude's live progress, while
your words still reach Claude. Every spoken turn is timed (numbers only) in Now › Conversation
timing and `Nova --turn-report`. Details and measurements: [docs/CONVERSATION.md](docs/CONVERSATION.md).

### Sessions Nova runs (Run tab)

Nova starts Claude Code's official headless mode in a folder you choose. When Claude is refused a
tool, Nova shows an approval dialog with each call in full. Allowing resumes the same session with
exactly those calls permitted: a shell command as that exact command, a file edit or read by its
exact path, a web fetch by its domain. A call that cannot be narrowed is not allowed, and a tool
that can only be allowed whole is marked as such. These sessions load no settings files and no MCP
servers; if the folder has its own `.claude/settings*.json` or `.mcp.json`, Nova shows what they
contain and loads them only if you agree.

## How it works

parlar owns the microphone, speech recognition, speech and session focus. Nova never opens the
mic: it follows `parlar ctl watch` (the events parlar's own indicators use), polls `parlar ctl
state` every 2 s, and runs `parlar ctl` for its buttons. Task awareness comes from reading the
followed session's transcript in `~/.claude/projects`, read-only. The mood tint comes from the
voice engine's `~/.claude/voice-engine/avatar-state.json`. Details: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Checking a build

```bash
swift run NovaSelfTest                        # 62 checks, exits non-zero on failure
swift build && .build/debug/Nova --probe 6    # connects to the real parlard and transcripts, prints what Nova sees
.build/debug/Nova --snapshot out.png --expanded
open dist/Nova.app --args --expanded changes  # opens with the details showing
```

`NovaSelfTest` is an executable because the Command Line Tools ship neither XCTest nor the Swift
Testing macros.

## Privacy

Nova sends nothing over the network itself. It reads Claude transcripts and runs `git` only on this
Mac. The spoken conversation is kept in `~/Library/Application Support/Nova/conversation.json`,
readable only by you (turn off in Settings › Conversation; Clear deletes it). Sessions you started
are observed: their permission prompts stay in Claude. Sessions Nova runs ask you in Nova. macOS shows its own recording indicator whenever parlard has the mic open.


---

## Part 3. docs/ARCHITECTURE.md (verbatim)

# Nova architecture

Stage 1 of the Nova brief: the audit, what is reused, and how the app is put together.
Written 2026-10-31 from inspecting this Mac.

## 1. What was found

| Component | What it is | Where | Licence |
|---|---|---|---|
| parlar 0.1.10 | Rust daemon `parlard` (mic, VAD, speech recognition, TTS, endpointing, barge-in, session focus) plus `parlar` CLI (MCP server, hooks, `ctl`). The npm `parlar` on PATH is a Node launcher; the native binary is `npm/bin/native/parlar`. | `~/.nvm/versions/node/v20.19.5/lib/node_modules/@agent-sh/parlar` | MIT or Apache-2.0 |
| voice-switch 0.5.4 | Claude Code mod: on/off/mute row above the prompt, auto-start, "switch to Haiku" by voice. | `~/.claude/local-plugins/voice-switch` | MIT |
| voice-engine 1.8.0 | Python hooks in `~/.claude/settings.json`: emotion and delivery guidance, speech gate, planner, narration, mic follower LaunchAgent (`dev.atlas.mic-follow`). Writes `avatar-state.json` for a companion it never built. | `~/.claude/voice-engine` | yours |
| nova mod | voice-switch + skill-tracker + multirepo-diff merged into one Claude Code mod. | `~/.claude/dev-mods/…/nova` | MIT (diff code © Sravan) |

parlard's control surface (from `crates/parlar/src/proto.rs`):

- `parlar ctl state` → `{phase, active, mic_muted, voice_off, sessions:[{session, harness, cwd, focused, pending, waiting}]}`
- `parlar ctl watch` → JSON lines tagged `ui`: `phase`, `levels {user, agent}` (0…1, ~30 Hz), `tool {ok, name}`, `caption {who, text, session, partial, call}`, `notice {text}`
- `parlar ctl on | off | mute | unmute | voice-on | voice-off | talk --session ID | focus ID | hear TEXT | devices | input ID | output ID`

Toolchain: Swift 6.4.2 Command Line Tools, no Xcode, no signing identities. The CLT lack
SwiftUI's and Swift Testing's macro plugins and XCTest, so Nova uses no `@State`, no `#Preview`
and no `@Test`.

## 2. Decisions

1. **parlard is the single source of truth for voice.** Nova never opens the mic; there is one
   listener (parlard). Nova reads parlard's events and sends `ctl` commands. Rewriting the Rust
   pipeline in Swift would have broken working code for no gain.
2. **The voice engine stays as Claude Code hooks.** Its job is shaping what Claude says, which only
   works inside Claude Code. Nova reads its `avatar-state.json` for mood. It is the "managed local
   service" the brief allows: it keeps running where it runs.
3. **Observer mode by default, honestly labelled.** Nova reads transcripts read-only. Through parlar
   it can give voice focus and deliver words to a session parlar is attached to. It cannot approve
   permissions or stop tools, and says so in the UI. Observing never implies control.
4. **Managed mode (stage 5) uses Claude Code's official headless mode** (`claude -p
   --input-format stream-json --output-format stream-json`, with `--permission-prompt-tool` for
   Nova's own approval dialogs). Not built yet.
5. **Git calls are hardened** exactly like the mod's: fsmonitor off, hooks path `/dev/null`,
   `--no-ext-diff --no-textconv`, every repo-defined filter driver blanked, refused if that lookup
   fails.

## 3. Modules

```
NovaApp              menu bar, floating panel, ⌃⌥Space, hold-fn, settings window, --probe / --snapshot
NovaCompanionUI      pill, dot-matrix meter, details tabs, settings, Liquid Glass, menu bar icon
NovaVoice            ParlarLocator (finds the native binary), ParlarClient (watch, state, ctl)
NovaConversation     captions → conversation (partials replaced, 200 lines)
NovaEmotion          avatar-state.json → mood → accent tint
NovaClaudeConnector  transcript locator, tailer (last 256 KB, then appends), parser, plan reducer
NovaSessionManager   parlar sessions + transcript titles, capabilities per mode
NovaActivityMonitor  plan, tools, errors, skills, routing switch; GitChangesMonitor
NovaSettings         Nova's own preferences (UserDefaults dev.nova.app)
NovaPermissions      Accessibility (only for hold-fn, only when asked)
NovaCore             shared models, event decoding, ProcessRunner, logging
```

Data flow: `parlar ctl watch` → ParlarClient → (Conversation, levels, phase) → CompanionModel →
views. Focused session → ActivityMonitor tails its transcript every 1 s → plan, tools, skills,
cwd → GitChangesMonitor follows cwd and refreshes 1 s after an Edit/Write/Bash finishes.

## 4. Reliability

- One child process (`parlar ctl watch`), restarted with backoff 1 → 10 s when parlard goes away,
  stopped on quit. Every other process is short-lived with a timeout and drained pipes.
- One Nova at a time (a second launch exits).
- Level events throttled to 15 Hz for drawing. Measured 0.3 % CPU and ~88 MB idle.
- parlard missing: the pill says "Voice is not running", controls disable, the rest keeps working.


---

## Part 4. docs/CONVERSATION.md (verbatim)

# Real-time conversation: diagnosis and Nova upgrade (2026-10-31)

Scope: Nova only. parlar (the voice daemon) and the voice engine were inspected but not changed.

## 1. How a spoken turn travels today

```
mic → parlard: VAD → streaming STT partials → end-of-turn decision (Smart Turn + word rules)
    → "heard uN" → parlar hook delivers it to Claude Code at the next hook (often PostToolUse)
    → Claude thinks / runs tools → say tool → parlard TTS (Kokoro) → speaker
Nova watches: parlar ctl watch (levels, captions, phases) + the session transcript (read-only)
```

Who owns what:

| Stage | Owner | Nova can change it? |
|---|---|---|
| Mic, VAD, transcription, end-of-turn, barge-in, TTS | parlard (Rust) | no, only observe |
| When Claude receives your words | parlar's hooks (at tool boundaries) | no |
| What Claude says and when | Claude + voice-engine hooks | no |
| Showing progress, answering "status?" at once, measuring | Nova | **yes, built** |

## 2. Measurements from your real sessions (parlard.log, 201 utterances)

| Measure | Result | Reading |
|---|---|---|
| Transcription per partial pass | median 134 ms, p90 281 ms, max 1.2 s | not the main delay |
| Audio re-transcribed per pass | median 2.2 s, max 17.9 s | long sentences are re-decoded from the start, cost grows with length |
| Partial passes per utterance | median 2, max 16 | |
| End-of-turn policy (parlar design) | release ≥ 300 ms after Smart Turn says complete; hold ≤ 2.5 s on "and/so/um"; hard release 3 s | the 0.3–3 s wait after you stop talking |
| Barge-ins | 30, of which 22 were followed by a real utterance | ~27 % look like false interruptions |
| Utterances dropped (no session focused) | 3 | your words were lost |
| Busy acknowledgements | 22 times "Got it. I'm still on this step…" | a fixed line while Claude is mid-tool |
| Voice delivery | `hook_additional_context` under `PostToolUse:…` | **your words wait for Claude's current tool step to end** |

Where it waits unnecessarily: (a) delivery to Claude only at tool boundaries, so a long tool call
holds your question; (b) the reply needs a full Claude model turn; (c) the busy acknowledgement is
a fixed sentence, so it is not relevant to what you asked. None of these can be changed from Nova.

The log has no timestamps, so end-of-turn, delivery, reply and first-audio times could not be read
from it. Nova now measures them (section 3).

## 3. What Nova now does

| Brief item | Built | Where |
|---|---|---|
| Measure every turn | **Turn tracer**: speech length, end-of-turn wait (last voiced audio → release), delivery to Claude (release → transcript), reply (delivery → first `say`), first audio, interruptions. Numbers only, last 500 turns, `~/Library/Application Support/Nova/turns.jsonl` (0600) | `NovaConversation/TurnTracer.swift` |
| Report | Now tab › Conversation timing (typical / slowest 10 %), and `Nova --turn-report` | |
| Intent classification | status question, cancel, correction, question, instruction, acknowledgement, greeting, fragment, small talk; fillers ("um", "you know") removed; unfinished endings ("and", "so", "the") read as fragments | `NovaConversation/Intent.swift` |
| Answer task-status questions at once | when you ask "what's the status / how's it going / are you done", Nova answers on screen within a second from Claude's live progress, and adds the line to the Talk tab as **Nova**. Your words still go to Claude | `StatusAnswer`, `CompanionModel.hear` |
| Real-time task communication | **Milestones** from the transcript: heard you, Claude has your words (actual delivery time), started (only at the first real tool call, never before), looking through files (once per burst), changing a file, running tests, tests passed/failed with counts, snag, done / done with failures. Bookkeeping tools are never narrated; the same kind is not repeated within 6 s; history is not replayed | `NovaActivityMonitor/Milestones.swift` |
| Show progress without waiting for the end | the pill's text line shows the latest milestone for 90 s; Now tab › Progress | |
| Keep conversation and task separate | Nova's answers are its own lines; it never sends text to Claude on its own and never treats a status question as a command | |

Tests: `swift run NovaSelfTest` → 219 checks, 0 failed, including **54 conversation-flow cases**:
34 realistic turns through the intent reader (hesitation, corrections, multi-part instructions,
fragments, status, cancel), recorded task sequences for milestones (normal, failed, rate limits,
silent catch-up then live), timed timelines for the tracer (normal turn, hesitation pause, two
quick turns, interruption, stale turn), status answers, and transcript parsing of real voice
deliveries. These exercise Nova's logic on event sequences; they are **not** audio tests.

## 4. Not done, and why

- **Faster end-of-turn, streaming transcription changes, false-barge-in recovery, incremental
  speech, model warm-up**: all inside parlard. Out of scope (Nova only).
- **Spoken status answers**: Nova shows them; it does not speak. Its own voice would not be
  cancelled by parlar's echo canceller, so the mic would hear it and send it to Claude.
- **Answering ordinary questions while Claude works**: needs a second model call outside Claude's
  session; not built.
- **Live demonstration with your voice**: not yet. Voice was off while this was built. Talk to
  Claude while it works and ask "what's the status?", then run `~/Applications/Nova.app/Contents/MacOS/Nova --turn-report` for real numbers.
- **Recordings**: Nova never records audio.
- **Active CPU**: idle measured at 0.00 s CPU over 20 s; during a conversation not yet measured
  (an earlier diagnosis reported 10–26 % of a core).

## 5. Personal memory and tasks (2026-10-31)

Nova reads your task list from the local personal-memory store (`~/.claude/personal-memory/pm.py`,
run with an argument list, never a shell, no network). Now › Your tasks shows open tasks with their
real state; on-hold tasks are only counted ("1 on hold") so a parked task never nags. A status
answer adds the task recorded for the session you are talking to. At app launch Nova runs
`task recover` once (a task left "running" becomes "needs checking"); probe and snapshot runs only
read. Checked live: the probe listed 3 open tasks, 1 on hold, 17 notes, and all 22 files of the
store were unchanged across it; the installed app's launch moved a "running" task to
"needs checking". Nova does not change task states on its own beyond that.

### Memory controls and verified task events (same day, with your conditions)

| Your condition | How Nova meets it | Checked |
|---|---|---|
| Keep existing data | every change goes through pm.py: correct keeps the old note as superseded, forget is undoable for 24 h; Nova never purges | end-to-end test; real store 16 notes before and after the demo |
| One shared memory | Nova has no store of its own for memory or tasks; it uses pm.py's | by design |
| Privacy | local only, no network; Talk › Nova remembers: remember, correct, forget, undo | end-to-end test on a scratch store (`PM_ROOT`) |
| Verified task events | Claude's real work in a task's session moves it to running; passing tests (from real test output) offer "Mark done?" with the result as proof; a later failure withdraws the offer | end-to-end test through the companion |
| No false completion | Nova never marks a task done on its own; done needs your click and proof; an empty proof is refused | end-to-end test |
| Continuity | tasks and notes reload at launch; a task left running by a crash becomes "needs checking" | restart in the end-to-end test; real restart demo |
| Memories never authorise | approvals (Run tab) do not read memory at all | by design (no code path) |
| Test end to end | creation, recall, correction, deletion, undo, task resumption, recovery after restart | `swift run NovaSelfTest` → 240 checks, 0 failed; real-store demo with one test note, then purged |

Fix found by checking your real conversation: parlar hands spoken words to Claude in two ways,
mid-task as a hook context (71 times in your main session) and by waking an idle session with a
task notification (67 times). The tracer only knew the first, so about half of the delivery and
reply timings were missed. Both are read now (test with the real line's shape).

First real turn measured (before that fix): 2.9 s from your last word to parlar releasing the turn;
88 s until you heard Claude, because Claude was finishing a long task first.

## 6. One Nova, and lost speech made visible (2026-10-31)

- **One instance.** Nova holds a lock on `~/Library/Application Support/Nova/nova.lock` for its
  whole life (released by the system on exit or crash, so it never goes stale). Any second launch,
  from the installed app or any build folder, brings the first forward and exits with code 0, so the
  login service does not relaunch it. Checked: both kinds of second launch stepped aside, one
  process left. The login service `dev.nova.app` was added on 2026-10-31 when you asked for Nova
  to start by itself; `scripts/install.sh --uninstall` removes it.
- **Dropped speech.** parlard drops a finished turn when no session has voice focus and tells no
  one. After each finished turn Nova checks the real focus; if nobody was listening it shows
  "I heard you, but no Claude session was listening" with your words and **Resend** (focus goes back
  to the last focused session, your exact words are sent once; the offer clears first, so a double
  click cannot send twice). Not yet seen live: it needs a real drop.
- **Voice health.** Now › Voice health › Check runs the speech doctor
  (`~/.claude/voice-engine/speechdoctor.py --json`, read-only, ids and counts only) and shows how
  many heard lines reached Claude, how many were dropped, and its advice. On your log today: 197 of
  200 delivered, 3 dropped (u175–u177), 30 idle unloads.
- Not done: missed first words cannot be seen without a recording (needs your consent); parlard's
  own causes (idle unload losing focus) are inside parlar.

## 7. CPU regression and a frozen main thread (2026-11-01)

NovaBench measured the installed app at 40–48 % CPU. Confirmed here and fixed:

| Problem | Root cause | Fix | Before → after |
|---|---|---|---|
| High CPU in a conversation | the level meter published 15×/s even with nothing changing; every publish redrew the whole companion and re-ran the window's layout. With the mic open, room noise kept the dots moving | the meter has its own state (`LevelMeter`, observed only by the dots), levels are rounded to visible steps, a noise gate (0.08) keeps room sound still, the meter sleeps in silence, no Task per tick; parlar's 30 Hz levels are no longer published; parlar state is assigned only on change; the menu-bar icon is built once per state | `Nova --publish-rate 10`: 142 → 0 publishes; CPU 2.6 s/10 s (≈26 %) and ≈18 % steady → 0.43 s/30 s (≈1.4 %); NovaBench UX-001: pass, 1.5 %, 86 MB |
| Nova frozen after a reinstall | the Changes tab listed the session folder on the main thread; for a protected folder (Desktop) macOS holds that call until its privacy prompt is answered, so the whole interface stopped | the folder listing runs off the main thread (`childRepos`, detached task); a pending prompt now only delays the Changes tab | `sample`: main thread in `__open` for all 2,184 samples → idle in the run loop |

Regression tests: the meter does not publish in silence; a level change does not republish the
companion; room-noise levels stay at zero. Not measured: CPU while Claude is speaking (the dots
move then, but only the dots redraw).


## 8. Safety and reliability fixes from the diagnosis session (2026-11-01)

Ported by hand from the diagnosis session's Part A (its separate memory system, Part B, was not
taken: Nova keeps one memory, pm.py).

| Problem | Fix | Checked |
|---|---|---|
| A managed session's last line (the `result` with the permission requests) could be lost: the output handler was cleared when the process ended, before the pipe was drained | `PipeStream` reads each child's output in order to the end of the pipe, then reports the exit; a grandchild holding the pipe cannot stall it (1 s grace). Used for managed sessions and `parlar ctl watch` | 300 runs, 0 lost lines; exit reported in < 3 s with a 5 s grandchild |
| A failed managed session said only "exit code N" | the last 400 bytes of its stderr are added to the message | build |
| Stop could leave a headless `claude` running if it ignored SIGTERM; a stopped run's late output could reach the next run | SIGKILL after 3 s; each run has a generation number and stale output is dropped | build |
| The approval dialog allowed on Return, and appears by itself, maybe mid-typing | "Don't Allow" is the default button; Allow has no key and is disabled for 1.5 s | spec test; not yet seen on screen |
| Push to talk: each press and release ran as its own task, so a quick tap could send `mute` before `unmute` and leave the mic open | one worker applies key events in order and always ends in the latest state | test with a slow `unmute`: ends muted; press-release-press ends open |
| Reconnect backoff reset on any event, so a daemon that sent one line and died was retried every second | `Backoff` resets only after a connection that lasted 10 s | test: 1, 2, 4, 8, 10, 10 |
| An open watch with a daemon that stopped answering still looked fine | three failed `ctl state` calls in a row show voice as unavailable | build |
| Polling `ctl state` every 2 s even with the companion hidden | 10 s while hidden, 2 s while shown | build |
| Nova's `git status` could take `index.lock` and make Claude's own `git add`/`commit` fail | every git call starts with `--no-optional-locks` | test |
| "Since opened" could hash credential files into `.git/objects` | the exclude list now also covers `.npmrc`, `.netrc`, `.git-credentials`, `credentials*`, `*.p12/.pfx/.jks/.keystore`, cloud and SSH folders, service-account JSON, Terraform state and vars, kubeconfig | test |
| `--probe`, `--snapshot` and `--publish-rate` could act on the live system: auto-start voice, move voice focus, mark a pm task running, write turn timings and the saved conversation | read-only runtime: none of these happen | test; live probe against parlard (4 sessions, 63 events): conversation, turns, settings and the memory store unchanged |

`swift run NovaSelfTest` → 272 checks, 0 failed. Not yet installed into `~/Applications` (that
restarts Nova). The snapshot mode still sets and restores the mini-pill setting while rendering.

**Decision (2026-11-01, yours):** Nova keeps one memory and task store, `~/.claude/personal-memory`
through pm.py. The diagnosis session's SQLite memory (branch `memory-and-safety` in
`~/Desktop/github/Nova-memory`) is not merged and will not be wired.


---

## Part 5. docs/EVENTS.md (verbatim)

# Utterance event log and fault switches (2026-11-01)

## events.jsonl

`~/Library/Application Support/Nova/events.jsonl` (mode 0600, folder 0700). One JSON object per line,
keys sorted. Rolls over to `events.1.jsonl` at 5 MB. Written only by the real app; probe, snapshot
and publish-rate runs write nothing. **No words are ever written**: only counts, the kind of turn,
timings and the Claude session id.

| Field | Type | Meaning |
|---|---|---|
| `v` | int | schema version, 1 |
| `run` | string | this Nova process (8 hex chars); a new value after every start, so a restart is visible |
| `id` | string | utterance id within the run: `n1`, `n2`… (parlar's watch events carry no id, so Nova numbers them) |
| `seq` | int | line number within the run, 1, 2, 3… with no gaps |
| `step` | string | `captured`, `routed`, `resent`, `delivered`, `replied`, `outcome` |
| `at` | string | ISO 8601 with milliseconds, UTC |
| `session` | string? | Claude session id with voice focus (on `routed`, `resent`, `delivered`, `replied`, `outcome`) |
| `ms` | int? | milliseconds since this utterance's `captured` |
| `words` | int? | word count (on `captured`) |
| `intent` | string? | the kind of turn (on `captured`): statusQuestion, cancel, correction, question, instruction, acknowledgement, greeting, fragment, smallTalk |
| `outcome` | string? | on `outcome` (and `routed` when dropped): `replied`, `dropped`, `empty`, `stale` |

What each step means and where Nova sees it:

- `captured`: parlard released a finished turn (its final caption on `parlar ctl watch`).
- `routed`: right after release, Nova asks `parlar ctl state` which session has focus. No session
  means parlard dropped the words: an `outcome` line with `dropped` follows. If parlard did not
  answer, the line has no `session` and no outcome, and the utterance stays open.
- `resent`: you pressed Resend on a dropped utterance; it waits for delivery again.
- `delivered`: the words appear in Claude's transcript (transcript time). Matched to the oldest
  open utterance; a second delivery with nobody waiting is not counted.
- `replied`: Claude's first `say` after delivery; an `outcome` `replied` follows.
- `outcome` `empty`: the final caption had no words. `stale`: still open after 180 s.

Not visible to Nova: when parlard finished transcribing (it releases the final caption after
transcription) and when it hands the words to Claude Code (only the transcript time is seen).

## Fault switches (test builds only)

`scripts/build-faults.sh` builds `.build-faults/debug/Nova` with `-DNOVA_FAULTS`. Choose faults with
`NOVA_FAULTS=empty-final,router-failure`. The normal and installed builds compile none of this in:
`Nova --build-info` prints `faults: not compiled in`, and `scripts/build-app.sh` refuses to package
a binary that says otherwise.

| Name | What Nova sees |
|---|---|
| `dropped-frames` | every second `ctl watch` event is lost |
| `empty-final` | final captions of your speech have no words |
| `router-failure` | `ctl state` fails, so the focus is unknown |
| `claude-disconnect` | Claude's transcript stops reaching Nova |
| `submission-timeout` | sending words to parlard (Resend, typed text) times out after 5 s |
| `duplicate-delivery` | every delivery to Claude is reported twice |
| `queue-overflow` | each final caption is followed by 2,000 level events |
| `restart` | Nova exits with status 75 after the first final caption |

Checked: `swift run --build-path .build-faults -Xswiftc -DNOVA_FAULTS NovaSelfTest` → 310 checks,
0 failed, including one test per fault except `restart` (it ends the process; not yet run).
The normal suite (301 checks) confirms no fault is active there.


---

## Part 6. docs/VALIDATION.md (verbatim)

# Nova validation report

2026-10-31, Nova 0.1.0, macOS 27.2 (arm64), parlar 0.1.10. Only what was run is marked verified.

## Verified

| Check | How | Result |
|---|---|---|
| Build | `swift build`, `./scripts/build-app.sh` | dist/Nova.app, 1.3 MB, ad hoc + hardened runtime, `codesign --verify --strict` passes |
| Unit checks | `swift run NovaSelfTest` | 62 checks in 22 tests, 0 failed |
| Finds parlar without the shell's PATH | `env -i HOME=… PATH=/usr/bin:/bin Nova --probe` | native binary found under nvm |
| Connects to the real parlard | probe | phase, mute, quiet, 5–6 sessions, focused session, live watch events (phase, tool) |
| Reads the focused session's transcript | probe + screen | title, branch `main`, plan "Step 2 of 3", 15 tool calls with outcomes |
| Mood from voice-engine | probe | "concerned 0.25" read from avatar-state.json |
| Task-first routing switch | probe + screen | "Routing: on" |
| Git changes (multi-repo diff) | probe from Terminal | repo IgenU_LMS, 1 changed file, 163 diff lines |
| App launches from Finder-style `open`, menu bar + pill | screen captures | pill under the menu bar, Liquid Glass, teal |
| Details panel, Now and Changes tabs | screen captures | real plan, activity, routing; Changes UI drawn |
| Size setting | screen captures at 80 % and 130 % | pill and controls scale |
| Resize from the pill's corner | real mouse events posted to the running app | grip drag 100 % → 140 % (panel 508 → 700 pt, pinned right) and back to 80 %; − 60 % → 50 %; drag to the 30 % floor |
| Hover controls with Nova in the background | screen capture | "− 60 % +" appears beside the grip |
| Changes tab inside the app | after you allowed Desktop access | IgenU_LMS, 1 file, its diff |
| Idle cost | `ps`, `top` | 0.3 % CPU, ~88 MB |
| One child process | `pgrep` | only `parlar ctl watch` |

## Found and fixed during validation

- `ProcessRunner` set its exit handler after starting the process and read output only after exit (race, and a stall on large output).
- The panel swallowed the first click while Nova was in the background (the resize grip and buttons did nothing), and hover never fired: it now takes the first click and watches pointer moves. The Liquid Glass lost its teal in the background: the tint is now painted in.
- The pill prompt was cut off; an old caption ("Eh") showed after the conversation ended.
- Git in the app (not the probe) never returned: macOS was holding it at the **"Nova would like to access files in your Desktop folder"** prompt. Nova now shows "Checking git…" and, if access is refused, says where to allow it.

## Added 2026-10-31 (mini pill, auto panel, voice-focus repair)

| Check | How | Result |
|---|---|---|
| Rules for folding, opening and refocusing | `swift run NovaSelfTest` | 101 checks in 30 tests, 0 failed (4 new tests: panel rules, manual close respected, careful refocus, settings defaults and persistence) |
| Mini pill renders | `Nova --snapshot out.png --mini` | one-line pill with state, mic, meter and play |
| Build | `swift build` | complete |

Not verified for these additions: the running app was not rebuilt or replaced (an ad hoc rebuild asks macOS for folder and Accessibility permission again), so the folding, the failure auto-open and the refocus have not been seen live; they are covered by the rule checks only.

## Not verified

- **Speaking and hearing end to end.** I did not start a conversation or open your mic, and did not send text into your live sessions (`ctl hear`). Start, stop, mute, quiet and typing call `parlar ctl` but were not pressed.
- **Hold fn to talk:** needs Accessibility permission; not granted or tested.
- **Session switching, auto-start voice, Frosted style, tint slider:** built, not exercised.
- **Talk tab, Settings window:** not opened on screen.

## Not built (brief stages still open)

- Managed agent sessions (stage 5) and Nova's own approval dialogs.
- Richer emotional conversation and companion animations beyond the mood tint and level meter (stages 6–7).
- Developer ID signing and notarisation (stage 10): no signing identity on this Mac.
- "Changes since this session started" diff mode, worktree picker (the mod had both).

## Mod parity: can the nova mod be removed?

| Mod feature | In Nova |
|---|---|
| Voice on/off, mute, live phase | yes |
| Auto-start voice | yes (Settings) |
| "Switch to Haiku/Sonnet" by voice | **no** — it runs `/model` inside the Claude session; an outside app cannot |
| Skills in use | yes (from the transcript) |
| Plan pet and progress | yes |
| Task-first routing state | yes |
| Multi-repo diff: uncommitted, staged, branch vs base | yes |
| Diff: since session start, worktrees | no |
| Live refresh after edits | yes |

Removing the nova mod loses voice model switching, the session-start diff mode and the worktree
picker, and the in-terminal views. Keep parlar's own plugin: it carries the voice into Claude.

## Mods removed from Claude Code (2026-10-31)

Done after checking Nova covers them. Nova was then launched by launchd (outside Claude) and
read every feature from real data with the mods gone; one `parlar ctl watch` child, no duplicates.

| Mod | Change | Undo |
|---|---|---|
| voice-switch | `enabledPlugins["voice-switch@local-plugins"]` set to false; files kept in `~/.claude/local-plugins/voice-switch` | set it back to true |
| skill-tracker | removed from `CLAUDE_CODE_PLUGIN_DIRS`; folder moved to `~/.claude/archive/nova-app-migration-20261031/skill-tracker` | move it back, re-add the path |
| multirepo-diff-mod | removed from `CLAUDE_CODE_PLUGIN_DIRS`; git repo left at `~/.claude/plugin-src/multirepo-diff-mod` | re-add the path |
| nova (merged mod) | moved to `~/.claude/archive/nova-app-migration-20261031/nova-mod` | move it back to a dev-mods folder |

Kept: `parlar@parlar` (carries voice into Claude; Nova needs it) and savvy-progress.
Settings backup: `~/.claude/settings.json.bak-nova-app`. Takes effect in new Claude sessions.
Lost with the mods: changing the model by voice ("switch to Haiku").

## parlar's own indicator turned off (2026-10-31)

parlar draws its own floating "swarm" indicator through a separate login service,
`parlar-overlay` (it was also using about 9 % CPU). With Nova as the indicator it showed twice,
so the service was unloaded and disabled in launchd; the files are untouched and parlard keeps
running. Undo:

```bash
launchctl enable gui/$(id -u)/dev.agent-sh.parlar-overlay
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/dev.agent-sh.parlar-overlay.plist
```

Nova's level meter now runs at 15 Hz only while a conversation is on, decays smoothly when
parlard goes quiet (it sends nothing below 1 %), and uses a square-root curve so soft speech
lights the dots (self-test `MeterTests`). Not yet watched with live speech.

## Gap list completed (2026-10-31, second round)

| Gap | Built | How it was checked | Result |
|---|---|---|---|
| Doesn't start by itself | `scripts/install.sh`: ~/Applications + LaunchAgent `dev.nova.app` | launchctl state; macOS showed its Background Activity notice | running under launchd |
| No restart after a crash | `KeepAlive: SuccessfulExit=false` | `kill -9`, then Quit from AppleScript | reopened in seconds; stayed closed after Quit |
| No mic/speaker choice | menus in the details footer and the menu bar, from `parlar ctl devices` | self-test (dedupe); screen capture | real devices listed; switching not pressed |
| No pop-up notices | capsule under the pill for parlar notices and parlard stopping/returning | build + logic | not seen live (no failure to trigger) |
| Conversation forgotten on quit | `~/Library/Application Support/Nova/conversation.json`, 0600, setting + Clear | self-test (save, reload, 0600, clear deletes); screen capture | earlier lines shown after relaunch |
| Can't start its own sessions | Run tab, `claude -p --output-format stream-json` | real headless runs (Haiku) through Nova's code | session ran, output shown |
| No approval dialogs | NSAlert listing each refused call; resume with narrow `--allowedTools` | real run: Write refused → approved via `Edit(//…/hello.txt)` → file written | works end to end ($0.005–0.006 per run) |
| Security review findings | no bare `Bash` fallback; exact-path / domain rules; folder settings and MCP off until you agree | self-test of rules; real run in a folder whose project hook writes a marker | marker not created; approval still worked |
| Model switch by voice | "switch to Haiku/Sonnet/Opus" and a model menu, in Nova's sessions | self-test | observed sessions still cannot be switched from outside |
| Diff: since session start, worktrees | worktree picker; "Since opened" via a private index, secrets excluded | self-test with real git (worktree, edit seen, .env left out, index untouched) | passes |
| No companion animation | `CompanionFace`: blink, gaze, mouth from Claude's voice level, mood | self-test of expressions; screen captures | still face seen; motion not filmed |
| Untested controls | Run, Talk, Now tabs and Settings window opened on screen | screen captures | render with live data; three layout bugs found and fixed |

Self-test: `swift run NovaSelfTest` → 137 checks, 0 failed.

Still not done: **signing** (needs a code-signing certificate in your keychain; with one,
`NOVA_SIGN_IDENTITY="…" ./scripts/install.sh` and macOS stops re-asking for folder and
Accessibility permission after each rebuild); **hold fn** (needs Accessibility, which only you can
grant); **voice into Nova's own sessions** (parlar delivers speech to Claude sessions it is attached
to, not to Nova's headless ones); **model switching in sessions you started**.
Each reinstall currently brings back the "Nova would like to access files in your Desktop folder"
prompt; until it is answered the Changes tab waits.

## Plugin replacement, Nova side (2026-10-31, third round)

The parlar plugin itself was replaced by the other session (patched local copy
`parlar@local-plugins`, original `parlar@parlar` disabled; rollback in its README-NOVA.md). Checked
afterwards: parlard running, Nova connected, 5 sessions registered through the new plugin.

| Item | Built | Checked | Result |
|---|---|---|---|
| Voice-engine updates in Nova | `EngineMonitor` reads `state.json` + `VERSION` once a second when it changes; Now tab section | self-test; screen capture | live: v1.8.0, delivery, last event and age, narration count, last utterance |
| Voice focus repair | (built by the other session) now logs each repair | self-test of the rule; live attempt | **not proven live**: parlar refuses to focus an unknown session, so a drop could not be simulated without opening the mic. The next real repair is logged: `log show --predicate 'subsystem == "dev.nova.app"' --last 1h` |
| Security review, round 2 | folder consent lists every non-safe key; trust fingerprinted and re-asked on change; path rules refuse folders, `..`, patterns and Claude's own config; web-fetch grants name the whole domain | self-test (151 checks); real approval run | write allowed only as `Edit(//…/hello.txt)`, file written |

Your voice state was restored after the test (stopped, mic muted, same focus).



---

## Part 7. Complete source code (working tree, including uncommitted edits)

Every file below is copied unchanged. Order: manifest, scripts, sources by module, tests. The test fixture `Tests/NovaSelfTest/Fixtures/headless-denied.jsonl` (60 KB of recorded headless Claude output) is not copied; it is read from the source folder at test run time.

### `.gitignore`

````text
.build/
*.app
dist/
.DS_Store
.build-faults/

````

### `Package.swift`

````swift
// swift-tools-version: 6.0
import PackageDescription

// Nova: a native macOS companion for Claude Code voice. Each module has one job; NovaApp
// wires them together. Language mode 5 keeps the AppKit/Process code free of Sendable noise;
// shared state lives on the main actor.
let package = Package(
    name: "Nova",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Nova", targets: ["NovaApp"]),
    ],
    targets: [
        .target(name: "NovaCore"),
        .target(name: "NovaSettings", dependencies: ["NovaCore"]),
        .target(name: "NovaPermissions", dependencies: ["NovaCore"]),
        .target(name: "NovaVoice", dependencies: ["NovaCore"]),
        .target(name: "NovaEmotion", dependencies: ["NovaCore"]),
        .target(name: "NovaConversation", dependencies: ["NovaCore"]),
        .target(name: "NovaClaudeConnector", dependencies: ["NovaCore"]),
        .target(name: "NovaSessionManager", dependencies: ["NovaCore", "NovaVoice", "NovaClaudeConnector"]),
        .target(name: "NovaActivityMonitor", dependencies: ["NovaCore", "NovaClaudeConnector"]),
        .target(
            name: "NovaCompanionUI",
            dependencies: [
                "NovaCore", "NovaVoice", "NovaEmotion", "NovaConversation", "NovaSessionManager",
                "NovaActivityMonitor", "NovaSettings", "NovaPermissions",
            ]
        ),
        .executableTarget(
            name: "NovaApp",
            dependencies: [
                "NovaCore", "NovaVoice", "NovaEmotion", "NovaConversation", "NovaClaudeConnector",
                "NovaSessionManager", "NovaActivityMonitor", "NovaCompanionUI", "NovaSettings", "NovaPermissions",
            ]
        ),
        // Run with `swift run NovaSelfTest` (see the file's header for why it is not a test target).
        .executableTarget(
            name: "NovaSelfTest",
            dependencies: [
                "NovaCore", "NovaVoice", "NovaConversation", "NovaClaudeConnector", "NovaActivityMonitor",
                "NovaCompanionUI", "NovaEmotion", "NovaSettings", "NovaSessionManager", "NovaPermissions",
            ],
            path: "Tests/NovaSelfTest",
            exclude: ["Fixtures"] // read from the source folder at run time
        ),
    ],
    swiftLanguageModes: [.v5]
)

````

### `scripts/install.sh`

````bash
#!/bin/sh
# Installs Nova for this user: builds it, copies it to ~/Applications, and adds a login service
# (LaunchAgent dev.nova.app) that starts Nova at login and reopens it if it crashes. Choosing
# Quit Nova exits cleanly, and launchd leaves it closed until the next login.
# `scripts/install.sh --uninstall` removes the service and the app (your settings stay).
set -eu
cd "$(dirname "$0")/.."

LABEL=dev.nova.app
APP="$HOME/Applications/Nova.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

stop_service() {
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
  pkill -f "Nova.app/Contents/MacOS/Nova" 2>/dev/null || true
}

if [ "${1:-}" = "--uninstall" ]; then
  stop_service
  rm -f "$PLIST"
  rm -rf "$APP"
  echo "Removed Nova and its login service."
  exit 0
fi

./scripts/build-app.sh
stop_service
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/Nova"
rm -rf "$APP"
cp -R dist/Nova.app "$APP"

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/Nova</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>5</integer>
  <key>ProcessType</key><string>Interactive</string>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/Nova/nova.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/Nova/nova.log</string>
</dict>
</plist>
PLIST

launchctl enable "$DOMAIN/$LABEL" 2>/dev/null || true
launchctl bootstrap "$DOMAIN" "$PLIST"
echo "Installed $APP; it starts at login and reopens after a crash."

````

### `scripts/build-app.sh`

````bash
#!/bin/sh
# Builds dist/Nova.app from the Swift package. Signs ad hoc ("-") unless NOVA_SIGN_IDENTITY names
# a Developer ID identity from `security find-identity -v -p codesigning`.
set -eu
cd "$(dirname "$0")/.."

VERSION=0.1.0
APP=dist/Nova.app

swift build -c release --product Nova
BIN="$(swift build -c release --show-bin-path)/Nova"
# Fault switches are for test builds only; refuse to package a binary that has them.
if ! "$BIN" --build-info | grep -q "faults: not compiled in"; then
  echo "This build has fault switches compiled in; not packaging it." >&2
  exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Nova"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.nova.app</string>
  <key>CFBundleName</key><string>Nova</string>
  <key>CFBundleDisplayName</key><string>Nova</string>
  <key>CFBundleExecutable</key><string>Nova</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Nova. Uses parlar (MIT/Apache-2.0) as a separate program.</string>
</dict>
</plist>
EOF

IDENTITY="${NOVA_SIGN_IDENTITY:--}"
codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP (signed with: $IDENTITY)"

````

### `scripts/build-faults.sh`

````bash
#!/bin/sh
# A test build of Nova with fault switches compiled in, for NovaBench's reliability cases.
# Never install this build. Run it with NOVA_FAULTS=empty-final,router-failure (see Faults.swift).
set -e
cd "$(dirname "$0")/.."
swift build -c debug --build-path .build-faults -Xswiftc -DNOVA_FAULTS "$@"
echo "Fault build: .build-faults/debug/Nova (not for installing)"

````

### `Sources/NovaActivityMonitor/ActivityMonitor.swift`

````swift
import Combine
import Foundation
import NovaClaudeConnector
import NovaCore

/// Real task awareness for one Claude Code session, built from its transcript: the project and
/// branch, the plan and its progress, recent tool calls with their outcome, and errors.
/// Nothing here is guessed; a value is shown only once the transcript has said it.
@MainActor
public final class ActivityMonitor: ObservableObject {
    public struct ToolActivity: Identifiable, Equatable, Sendable {
        public enum Status: Sendable { case running, ok, failed }
        public let id: String
        public let name: String
        public let summary: String
        public var status: Status
        public let at: Date
    }

    @Published public private(set) var sessionID: String?
    @Published public private(set) var title: String?
    @Published public private(set) var cwd: String?
    @Published public private(set) var branch: String?
    @Published public private(set) var plan: [PlanStep] = []
    @Published public private(set) var tools: [ToolActivity] = []
    @Published public private(set) var errorCount = 0
    @Published public private(set) var lastReply: String?
    @Published public private(set) var isTranscriptFound = false
    /// Skills the session used, newest last (the nova mod's skills pane).
    @Published public private(set) var skills: [SkillUse] = []
    /// The task-first routing switch (`~/.claude/task-first-workflow.state`); missing counts as on.
    @Published public private(set) var taskFirstRouting = "on"

    /// Recent milestones, newest last (the "Progress" list and the pill's live line).
    @Published public private(set) var milestones: [Milestone] = []
    /// Live transcript moments for the turn tracer: prompts, voice deliveries, say calls, turn ends.
    public let timeline = PassthroughSubject<TranscriptEvent, Never>()
    private var tracker = MilestoneTracker()
    /// True while reading the history already in the transcript: state catches up silently.
    private var isCatchingUp = false
    public var isWorking: Bool { tracker.isWorking }
    public var latestMilestone: Milestone? { milestones.last }

    public static let toolLimit = 40
    public static let skillLimit = 100

    public struct SkillUse: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public var isDone: Bool
    }

    let routingFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/task-first-workflow.state")

    private var tailer: TranscriptTailer?
    private var timer: Timer?
    private let locate: (String) -> URL?

    public init(locate: @escaping (String) -> URL? = { TranscriptLocator.find(session: $0) }) {
        self.locate = locate
    }

    public var project: String? { cwd?.folderName }
    public var completedSteps: Int { plan.filter { $0.status == .completed }.count }
    public var currentStep: PlanStep? { plan.first { $0.status == .inProgress } }
    public var progress: Double? { plan.isEmpty ? nil : Double(completedSteps) / Double(plan.count) }

    /// Follows one session; nil stops following.
    public func track(session: String?) {
        guard session != sessionID else { return }
        reset()
        sessionID = session
        guard let session else { return }
        if let url = locate(session) {
            tailer = TranscriptTailer(url: url)
            isTranscriptFound = true
            isCatchingUp = true // the first read is history: no milestones for it
            poll()
        }
        // One read a second; a read with nothing new costs one stat and one seek.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    func poll() {
        readRouting()
        if tailer == nil, let session = sessionID, let url = locate(session) {
            tailer = TranscriptTailer(url: url)
            isTranscriptFound = true
        }
        guard let tailer else { return }
        let lines = tailer.readNewLines()
        for line in lines {
            for event in TranscriptParser.parse(line: line) { apply(event) }
        }
        isCatchingUp = false
    }

    public func apply(_ event: TranscriptEvent) {
        if let milestone = tracker.feed(event), !isCatchingUp {
            milestones.append(milestone)
            if milestones.count > 30 { milestones.removeFirst(milestones.count - 30) }
        }
        switch event {
        case .prompt, .voiceDelivered, .said, .turnEnded:
            if !isCatchingUp { timeline.send(event) }
        case .toolOutput:
            break
        case let .title(t):
            title = t
        case let .context(c, b):
            if let c, c != cwd { cwd = c }
            if let b, b != branch { branch = b }
        case let .toolUse(id, name, summary):
            tools.append(ToolActivity(id: id, name: name, summary: summary, status: .running, at: Date()))
            if tools.count > Self.toolLimit { tools.removeFirst(tools.count - Self.toolLimit) }
            if name == "Skill" {
                skills.append(SkillUse(id: id, name: summary, isDone: false))
                if skills.count > Self.skillLimit { skills.removeFirst(skills.count - Self.skillLimit) }
            }
        case let .toolResult(id, isError):
            if let i = tools.lastIndex(where: { $0.id == id }) { tools[i].status = isError ? .failed : .ok }
            if let i = skills.lastIndex(where: { $0.id == id }) { skills[i].isDone = true }
            if isError { errorCount += 1 }
        case let .plan(update):
            plan = update.applied(to: plan)
        case let .assistantText(text):
            lastReply = String(text.prefix(400))
        }
    }

    func readRouting() {
        let text = (try? String(contentsOf: routingFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = text == "off" ? "off" : "on"
        if value != taskFirstRouting { taskFirstRouting = value }
    }

    private func reset() {
        stop()
        skills = []
        tailer = nil
        tracker = MilestoneTracker()
        milestones = []
        isTranscriptFound = false
        title = nil
        cwd = nil
        branch = nil
        plan = []
        tools = []
        errorCount = 0
        lastReply = nil
    }
}

````

### `Sources/NovaActivityMonitor/GitChanges.swift`

````swift
import Foundation
import NovaCore

/// The multi-repo diff from the nova mod, in the app: the git repos in the followed session's
/// folder, what changed in one of them, and the diff of one file.
///
/// Every git call is hardened the way the mod's are: no filesystem monitor, no hooks, no
/// external diff or textconv, and every filter driver defined by the repo itself (local or
/// worktree config, includes followed) blanked. If that filter lookup fails, the call is refused.
@MainActor
public final class GitChangesMonitor: ObservableObject {
    public enum Mode: String, CaseIterable, Identifiable, Sendable {
        case head = "Uncommitted"
        case staged = "Staged"
        case base = "Branch vs base"
        case opened = "Since opened"
        public var id: String { rawValue }
    }

    public struct Repo: Identifiable, Hashable, Sendable {
        public let path: String
        public var id: String { path }
        public var name: String { path.folderName }
    }

    public struct FileChange: Identifiable, Hashable, Sendable {
        public let path: String
        public let status: String
        public let from: String?
        public var id: String { path }
        /// One letter for the list: M, A, D, R, ? …
        public var letter: String { status == "??" ? "?" : String(status.trimmingCharacters(in: .whitespaces).prefix(1)) }
    }

    public struct DiffLine: Identifiable, Hashable, Sendable {
        public enum Kind: Sendable { case hunk, add, del, context }
        public let id: Int
        public let kind: Kind
        public let text: String
    }

    @Published public private(set) var root: String?
    @Published public private(set) var repos: [Repo] = []
    @Published public private(set) var repo: Repo?
    /// The repo's checkouts: its main folder first, then linked worktrees.
    @Published public private(set) var worktrees: [Worktree] = []
    /// The checkout being compared (a worktree's folder, or the repo's own).
    @Published public private(set) var checkout: String?

    public struct Worktree: Identifiable, Hashable, Sendable {
        public let path: String
        public let branch: String?
        public var id: String { path }
        public var label: String { "\(path.folderName) · \(branch ?? "detached")" }
    }

    /// "Since opened": the tree of each checkout as it was when Nova first showed it.
    private var baselines: [String: String] = [:]
    @Published public var mode: Mode = .head
    @Published public private(set) var files: [FileChange] = []
    @Published public private(set) var file: FileChange?
    @Published public private(set) var diff: [DiffLine] = []
    @Published public private(set) var note: String?
    @Published public private(set) var error: String?
    /// True while a scan runs. A first scan of a protected folder waits for the macOS permission prompt.
    @Published public private(set) var isScanning = false

    nonisolated public static let diffLineLimit = 1500
    static let git = URL(fileURLWithPath: "/usr/bin/git")

    private var filterCache: [String: [String]] = [:]
    /// Why the last scan found no repo, when git said why.
    private var discoverError: String?
    private var ticket = 0

    public init() {}

    /// Follow a folder (the session's working directory). Rescans when it changes.
    public func follow(_ folder: String?) {
        guard folder != root else { return }
        root = folder
        filterCache.removeAll()
        repos = []
        repo = nil
        files = []
        file = nil
        diff = []
        Task { await refresh() }
    }

    public func refresh() async {
        guard let root else { return }
        ticket += 1
        let mine = ticket
        isScanning = true
        defer { if mine == ticket { isScanning = false } }
        let found = await discover(root)
        guard mine == ticket else { return }
        repos = found
        if repo == nil || !found.contains(where: { $0 == repo }) { repo = found.first }
        await loadFiles(ticket: mine)
    }

    public func select(repo: Repo) async {
        self.repo = repo
        checkout = nil
        worktrees = []
        file = nil
        await reload()
    }

    public func select(worktree: Worktree) async {
        checkout = worktree.path
        file = nil
        await reload()
    }

    public func select(mode: Mode) async {
        self.mode = mode
        file = nil
        await reload()
    }

    public func select(file: FileChange) async {
        self.file = file
        await loadDiff()
    }

    private func reload() async {
        ticket += 1
        await loadFiles(ticket: ticket)
    }

    // MARK: Discovery

    /// The repo the folder is in, plus every child folder that is a repo of its own.
    func discover(_ folder: String) async -> [Repo] {
        var found: [Repo] = []
        discoverError = nil
        let top = await run(folder, ["rev-parse", "--show-toplevel"], hardened: false)
        if top.ok {
            found.append(Repo(path: top.out.trimmingCharacters(in: .whitespacesAndNewlines)))
        } else {
            discoverError = Self.explain(top.err, folder: folder)
            if let discoverError { NovaLog.claude.error("git in \(folder, privacy: .public): \(discoverError, privacy: .public)") }
        }
        // Off the main thread: listing a protected folder (Desktop, Documents) waits for the macOS
        // privacy prompt, and on the main thread that froze all of Nova until it was answered.
        let children = await Task.detached(priority: .utility) { Self.childRepos(of: folder) }.value
        for path in children where !found.contains(where: { $0.path == path }) { found.append(Repo(path: path)) }
        return found
    }

    /// Child folders that are git repos of their own. Runs off the main actor.
    nonisolated static func childRepos(of folder: String) -> [String] {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted()
        return names.filter { !$0.hasPrefix(".") }.map { (folder as NSString).appendingPathComponent($0) }
            .filter { fm.fileExists(atPath: ($0 as NSString).appendingPathComponent(".git")) }
    }

    // MARK: Files

    private func loadFiles(ticket mine: Int) async {
        guard let repo else {
            files = []
            diff = []
            error = root == nil ? nil : discoverError ?? "No git repository in \(root?.folderName ?? "this folder")."
            return
        }
        error = nil
        if worktrees.isEmpty || worktrees.first?.path != repo.path { worktrees = await listWorktrees(repo.path) }
        let dir = checkout ?? repo.path
        let listing: (files: [FileChange], note: String?, error: String?)
        switch mode {
        case .head:
            let r = await run(dir, ["status", "--porcelain=v1", "-uall", "-z"])
            listing = r.ok ? (Self.parseStatus(r.out), nil, nil) : ([], nil, r.err)
        case .staged:
            let r = await run(dir, ["diff", "--cached", "--name-status", "-z", "-M"])
            listing = r.ok ? (Self.parseNameStatus(r.out), nil, nil) : ([], nil, r.err)
        case .opened:
            if let trees = await openedTrees(dir) {
                let r = await run(dir, ["diff", "--name-status", "-z", "-M", trees.base, trees.now])
                listing = r.ok ? (Self.parseNameStatus(r.out), "Every change since Nova first showed this checkout, by Claude or anyone", nil) : ([], nil, r.err)
            } else {
                listing = ([], nil, "Could not take a snapshot of this checkout.")
            }
        case .base:
            if let base = await findBase(dir) {
                let r = await run(dir, ["diff", "--name-status", "-z", "-M", base.sha, "HEAD"])
                listing = r.ok ? (Self.parseNameStatus(r.out), "Commits since \(base.ref) (\(base.sha.prefix(7)))", nil) : ([], nil, r.err)
            } else {
                listing = ([], nil, "No base branch found (origin/HEAD, origin/main, origin/master, main, master).")
            }
        }
        guard mine == ticket else { return }
        files = listing.files.sorted { $0.path < $1.path }
        note = listing.note
        error = listing.error
        if let keep = file, files.contains(keep) { await loadDiff() } else if let first = files.first { file = first; await loadDiff() } else { file = nil; diff = [] }
    }

    private func findBase(_ repo: String) async -> (ref: String, sha: String)? {
        let head = await run(repo, ["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"])
        var refs = [head.out.trimmingCharacters(in: .whitespacesAndNewlines)]
        refs += ["origin/main", "origin/master", "main", "master"]
        var seen = Set<String>()
        for ref in refs where !ref.isEmpty && seen.insert(ref).inserted {
            guard (await run(repo, ["rev-parse", "--verify", "--quiet", "\(ref)^{commit}"])).ok else { continue }
            let mb = await run(repo, ["merge-base", "HEAD", ref])
            if mb.ok { return (ref, mb.out.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        return nil
    }

    // MARK: Diff

    private func loadDiff() async {
        guard let repo, let file else { diff = []; return }
        let dir = checkout ?? repo.path
        let diffArgs = ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "-M"]
        let paths = file.from.map { ["--", $0, file.path] } ?? ["--", file.path]
        let r: ProcessRunner.Result
        if file.status == "??" {
            // --no-index exits 1 when the files differ, which they always do here.
            r = await run(dir, diffArgs + ["--no-index", "--", "/dev/null", file.path])
        } else {
            switch mode {
            case .head: r = await run(dir, diffArgs + ["HEAD"] + paths)
            case .staged: r = await run(dir, diffArgs + ["--cached"] + paths)
            case .opened:
                guard let trees = await openedTrees(dir) else { diff = []; return }
                r = await run(dir, diffArgs + [trees.base, trees.now] + paths)
            case .base:
                guard let base = await findBase(dir) else { diff = []; return }
                r = await run(dir, diffArgs + [base.sha, "HEAD"] + paths)
            }
        }
        guard self.file == file else { return }
        diff = Self.parseDiff(r.out)
    }

    // MARK: Worktrees and snapshots

    private func listWorktrees(_ repo: String) async -> [Worktree] {
        let r = await run(repo, ["worktree", "list", "--porcelain"])
        let list = r.ok ? Self.parseWorktrees(r.out) : []
        return list.isEmpty ? [Worktree(path: repo, branch: nil)] : list
    }

    /// The checkout's baseline tree (taken now if it has none) and its tree as it is now.
    private func openedTrees(_ dir: String) async -> (base: String, now: String)? {
        guard let now = await writeTree(dir) else { return nil }
        if baselines[dir] == nil { baselines[dir] = now }
        return (baselines[dir]!, now)
    }

    /// Hashes the checkout's files into git through a private index file inside its git
    /// folder, so your staging area, branches and files are never touched. Untracked files
    /// that usually hold credentials are left out.
    private func writeTree(_ dir: String) async -> String? {
        let indexPath = await run(dir, ["rev-parse", "--path-format=absolute", "--git-path", "nova-index"])
        guard indexPath.ok else { return nil }
        let env = ["GIT_INDEX_FILE": indexPath.out.trimmingCharacters(in: .whitespacesAndNewlines)]
        _ = await run(dir, ["read-tree", "HEAD"], environment: env) // fails harmlessly with no commits
        guard (await run(dir, ["add", "-A", "--", "."] + Self.secretExcludes, environment: env, timeout: 120)).ok else { return nil }
        let tree = await run(dir, ["write-tree"], environment: env)
        return tree.ok ? tree.out.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    /// Every git call starts with these. `--no-optional-locks` matters most: a plain `git status`
    /// takes `index.lock` to refresh the index, which can make the session's own `git add` or
    /// `commit` fail with "Unable to create index.lock".
    nonisolated static let basePrefix = ["--no-optional-locks", "--no-pager", "-c", "core.fsmonitor=false"]
    nonisolated static let hardenedPrefix = basePrefix + ["-c", "core.hooksPath=/dev/null"]

    /// Files that usually hold credentials are never hashed into the private index: hashing writes
    /// the contents into `.git/objects`, where they would outlive the file.
    nonisolated static let secretExcludes = [
        ".env", ".env.*", "*.pem", "*.key", "*.p12", "*.pfx", "*.keystore", "*.jks", "id_rsa*", "id_ed25519*", "id_ecdsa*",
        ".npmrc", ".pypirc", ".netrc", ".git-credentials", "credentials*", "secrets.*", "secret.*", "service-account*.json", "*serviceaccount*.json",
        ".aws/**", ".ssh/**", ".gnupg/**", "*.tfvars", "terraform.tfstate*", ".dockercfg", "kubeconfig*",
    ].map { ":(exclude,glob)**/\($0)" }

    /// `git worktree list --porcelain`: blocks of "worktree PATH", "branch refs/heads/NAME" or "detached".
    nonisolated static func parseWorktrees(_ out: String) -> [Worktree] {
        var result: [Worktree] = []
        var path: String?
        var branch: String?
        for line in out.components(separatedBy: "\n") + [""] {
            if line.hasPrefix("worktree ") {
                path = String(line.dropFirst("worktree ".count))
            } else if line.hasPrefix("branch ") {
                branch = String(line.dropFirst("branch ".count)).replacingOccurrences(of: "refs/heads/", with: "")
            } else if line.isEmpty, let p = path {
                result.append(Worktree(path: p, branch: branch))
                path = nil
                branch = nil
            }
        }
        return result
    }

    // MARK: git

    private func run(_ cwd: String, _ args: [String], hardened: Bool = true, environment: [String: String] = [:], timeout: TimeInterval = 20) async -> ProcessRunner.Result {
        var prefix = Self.hardenedPrefix
        if hardened {
            guard let filters = await filterOverrides(cwd) else {
                return ProcessRunner.Result(ok: false, out: "", err: "Could not read this repo's git config, so Nova did not run git there.")
            }
            prefix += filters
        }
        let r = await ProcessRunner.run(Self.git, prefix + args, timeout: timeout, in: URL(fileURLWithPath: cwd), environment: environment)
        // `diff --no-index` reports a difference with exit 1.
        if !r.ok, r.status == 1, args.contains("--no-index") {
            return ProcessRunner.Result(ok: true, out: r.out, err: r.err, status: 1)
        }
        return r
    }

    /// `-c filter.<name>.<key>=` for each filter key from the repo's own config; nil if that lookup failed.
    private func filterOverrides(_ cwd: String) async -> [String]? {
        if let known = filterCache[cwd] { return known }
        let r = await ProcessRunner.run(
            Self.git,
            Self.basePrefix + ["config", "--includes", "--show-scope", "--null", "--name-only", "--get-regexp", "^filter\\."],
            timeout: 10, in: URL(fileURLWithPath: cwd)
        )
        guard r.status == 0 || r.status == 1 else { return nil } // 1: no filters configured
        let overrides = Self.filterOverrides(fromConfigOutput: r.out)
        filterCache[cwd] = overrides
        return overrides
    }

    // MARK: Parsers (pure, tested)

    /// Turns git's error into a sentence. "Operation not permitted" means macOS privacy protection
    /// (Desktop, Documents, Downloads…) has not let Nova into the folder; only the person can allow it.
    nonisolated static func explain(_ stderr: String, folder: String) -> String? {
        let text = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.localizedCaseInsensitiveContains("operation not permitted") {
            return "macOS has not allowed Nova into \(folder.folderName). Allow it in System Settings › Privacy & Security › Files and Folders › Nova, then press ⟳."
        }
        if text.localizedCaseInsensitiveContains("not a git repository") { return nil }
        return text.isEmpty ? nil : text
    }

    /// `git config --show-scope --null --name-only` prints "scope NUL key NUL" per entry.
    nonisolated static func filterOverrides(fromConfigOutput out: String) -> [String] {
        let parts = out.components(separatedBy: "\0")
        var keys: [String] = []
        var i = 0
        while i + 1 < parts.count {
            let scope = parts[i], key = parts[i + 1]
            if (scope == "local" || scope == "worktree"), key.hasPrefix("filter."),
               ["clean", "smudge", "process", "required"].contains(where: { key.hasSuffix(".\($0)") }), !keys.contains(key) {
                keys.append(key)
            }
            i += 2
        }
        return keys.flatMap { ["-c", $0.hasSuffix(".required") ? "\($0)=false" : "\($0)="] }
    }

    /// `git status --porcelain=v1 -z`: "XY path", a rename followed by its original path.
    nonisolated static func parseStatus(_ out: String) -> [FileChange] {
        var result: [FileChange] = []
        var parts = out.components(separatedBy: "\0").filter { !$0.isEmpty }[...]
        while let entry = parts.popFirst() {
            guard entry.count > 3 else { continue }
            let status = String(entry.prefix(2))
            let path = String(entry.dropFirst(3))
            let from = (status.contains("R") || status.contains("C")) ? parts.popFirst() : nil
            result.append(FileChange(path: path, status: status, from: from))
        }
        return result
    }

    /// `git diff --name-status -z`: "M NUL path", or "R100 NUL old NUL new".
    nonisolated static func parseNameStatus(_ out: String) -> [FileChange] {
        var result: [FileChange] = []
        var parts = out.components(separatedBy: "\0").filter { !$0.isEmpty }[...]
        while let status = parts.popFirst() {
            if status.hasPrefix("R") || status.hasPrefix("C") {
                guard let old = parts.popFirst(), let new = parts.popFirst() else { break }
                result.append(FileChange(path: new, status: String(status.prefix(1)), from: old))
            } else if let path = parts.popFirst() {
                result.append(FileChange(path: path, status: status, from: nil))
            }
        }
        return result
    }

    /// Unified diff text to rows, headers dropped, capped at `diffLineLimit`.
    nonisolated static func parseDiff(_ text: String) -> [DiffLine] {
        var rows: [DiffLine] = []
        var inHunk = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("@@") { inHunk = true; rows.append(DiffLine(id: rows.count, kind: .hunk, text: String(line))); continue }
            guard inHunk else {
                if line.hasPrefix("Binary files") { rows.append(DiffLine(id: rows.count, kind: .hunk, text: "Binary file")) }
                continue
            }
            if line.hasPrefix("diff --git") { inHunk = false; continue }
            if line.hasPrefix("\\") { continue }
            let kind: DiffLine.Kind = line.hasPrefix("+") ? .add : line.hasPrefix("-") ? .del : .context
            rows.append(DiffLine(id: rows.count, kind: kind, text: String(line)))
            if rows.count >= diffLineLimit {
                rows.append(DiffLine(id: rows.count, kind: .hunk, text: "… diff cut at \(diffLineLimit) lines"))
                break
            }
        }
        return rows
    }
}

````

### `Sources/NovaActivityMonitor/Milestones.swift`

````swift
import Foundation
import NovaClaudeConnector
import NovaCore

/// A moment worth telling you about while Claude works: never every tool call, only the steps a
/// person would mention ("on it", "looking through the files", "tests passed", "that failed").
public struct Milestone: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case received, delivered, started, inspecting, editing, testsStarted, testsPassed, testsFailed, error, completed, failed
    }
    public let id = UUID()
    public let kind: Kind
    /// Said the way a colleague would say it.
    public let text: String
    public let at: Date

    public static func == (a: Milestone, b: Milestone) -> Bool { a.kind == b.kind && a.text == b.text && a.at == b.at }
}

/// Turns transcript events into milestones. Pure and value-typed, so it is tested on recorded
/// event sequences. It claims work started only when Claude's first real tool call appears.
public struct MilestoneTracker: Sendable {
    public private(set) var isWorking = false
    private var hasStarted = false
    private var failures = 0
    private var toolNames: [String: String] = [:]
    private var testCalls: Set<String> = []
    private var lastKind: Milestone.Kind?
    private var lastAt: [Milestone.Kind: Date] = [:]
    private var inspectedThisBurst = 0
    // What this burst of work was about and what came of it, for the closing line.
    private var ask: String?
    private var editedFiles: [String] = []
    private var testSummary: String?
    private var lastReply: String?

    /// Tools that are bookkeeping, not work: never narrated.
    static let quietTools: Set<String> = ["say", "update_plan", "wrap_up", "TodoWrite", "ToolSearch", "mark_chapter", "Skill"]
    static let inspectTools: Set<String> = ["Read", "Grep", "Glob", "LS", "WebFetch", "WebSearch", "Explore"]
    static let editTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit"]
    /// The same kind of milestone is not repeated within this many seconds.
    static let quietFor: TimeInterval = 6

    public init() {}

    public mutating func feed(_ event: TranscriptEvent, now: Date = Date()) -> Milestone? {
        switch event {
        case let .prompt(text, _, at):
            isWorking = true
            hasStarted = false
            failures = 0
            startBurst(ask: text)
            return make(.received, "Heard you: “\(Self.short(text))”", at ?? now, force: true)
        case let .voiceDelivered(text, at):
            // parlar hands spoken words over at a tool boundary; this is when Claude really has them.
            if !isWorking { isWorking = true; hasStarted = false; failures = 0; startBurst(ask: text) }
            else if ask == nil { ask = text }
            return make(.delivered, "Claude has your words now: “\(Self.short(text))”", at ?? now, force: true)
        case let .toolUse(id, name, summary):
            toolNames[id] = name
            guard !Self.quietTools.contains(name) else { return nil }
            if Self.editTools.contains(name), !summary.isEmpty, !editedFiles.contains(summary) { editedFiles.append(summary) }
            if Self.isTestCommand(name: name, summary: summary) {
                testCalls.insert(id)
                hasStarted = true
                return make(.testsStarted, "Running the tests now.", now, force: true)
            }
            if isWorking && !hasStarted {
                hasStarted = true
                return make(.started, "On it. Starting with \(Self.describe(name: name, summary: summary)).", now, force: true)
            }
            if Self.inspectTools.contains(name) {
                inspectedThisBurst += 1
                guard lastKind != .inspecting else { return nil }
                return make(.inspecting, "Looking through \(Self.describe(name: name, summary: summary)).", now)
            }
            inspectedThisBurst = 0
            if Self.editTools.contains(name) {
                return make(.editing, "Changing \(summary).", now)
            }
            return nil
        case let .toolOutput(id, text):
            guard testCalls.contains(id) else { return nil }
            testCalls.remove(id)
            let result = Self.testResult(text)
            if result.failed > 0 {
                failures += 1
                testSummary = "tests failed: \(result.failed) of \(result.failed + result.passed)"
                return make(.testsFailed, "Tests failed: \(result.failed) of \(result.failed + result.passed).", now, force: true)
            }
            if result.passed > 0 { testSummary = "tests passed, all \(result.passed)" }
            if result.passed > 0 { return make(.testsPassed, "Tests passed, all \(result.passed).", now, force: true) }
            return nil
        case let .toolResult(id, isError):
            guard isError, let name = toolNames[id], !Self.quietTools.contains(name) else { return nil }
            failures += 1
            if testCalls.remove(id) != nil { testSummary = "the tests didn't pass"; return make(.testsFailed, "The tests didn't pass.", now, force: true) }
            return make(.error, "Hit a snag with \(name). Claude is working around it.", now)
        case let .turnEnded(at):
            guard isWorking else { return nil }
            isWorking = false
            hasStarted = false
            let message = CompletionSummary.compose(ask: ask, files: editedFiles, tests: testSummary, failures: failures, reply: lastReply)
            startBurst(ask: nil)
            return make(failures == 0 ? .completed : .failed, message, at ?? now, force: true)
        case let .assistantText(text):
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lastReply = text }
            return nil
        default:
            return nil
        }
    }

    private mutating func startBurst(ask: String?) {
        self.ask = ask
        editedFiles = []
        testSummary = nil
        lastReply = nil
    }

    private mutating func make(_ kind: Milestone.Kind, _ text: String, _ at: Date, force: Bool = false) -> Milestone? {
        if !force, let last = lastAt[kind], at.timeIntervalSince(last) < Self.quietFor { return nil }
        lastAt[kind] = at
        lastKind = kind
        return Milestone(kind: kind, text: text, at: at)
    }

    // MARK: Reading tool calls

    static func isTestCommand(name: String, summary: String) -> Bool {
        guard name == "Bash" else { return false }
        let s = summary.lowercased()
        let patterns = ["\\btests?\\b", "pytest", "jest", "vitest", "swift test", "novaselftest", "go test", "cargo test", "rspec", "mocha", "unittest", "make (verify|check)", "playwright"]
        return patterns.contains { s.range(of: $0, options: .regularExpression) != nil }
    }

    /// Passed and failed counts from common test runners' summaries.
    static func testResult(_ text: String) -> (passed: Int, failed: Int) {
        let t = text.lowercased()
        func number(_ pattern: String) -> Int {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.matches(in: t, range: NSRange(t.startIndex..., in: t)).last,
                  let r = Range(m.range(at: 1), in: t) else { return 0 }
            return Int(t[r]) ?? 0
        }
        var failed = number("(\\d+) failed")
        var passed = number("(\\d+) passed")
        if passed == 0 { passed = number("(\\d+) checks") }
        if passed == 0 { passed = number("executed (\\d+) tests?") }
        if failed == 0, t.range(of: "\\bfail(ed|ure|ures)?\\b", options: .regularExpression) != nil, passed == 0 { failed = 1 }
        if failed > 0, passed >= failed, t.contains("checks") { passed -= failed } // "60 checks, 2 failed"
        return (passed, failed)
    }

    static func describe(name: String, summary: String) -> String {
        if inspectTools.contains(name) { return summary.isEmpty || summary == name ? "the code" : summary }
        if editTools.contains(name) { return "changes to \(summary)" }
        if name == "Bash" { return summary.prefix(1).lowercased() + summary.dropFirst() }
        return summary.isEmpty ? name : summary
    }

    static func short(_ text: String, limit: Int = 70) -> String {
        let one = text.replacingOccurrences(of: "\n", with: " ")
        return one.count > limit ? String(one.prefix(limit - 2)) + "…" : one
    }
}

/// The closing line for a finished piece of work: what you asked, what changed, how the tests went
/// and what Claude said, never a stock "Done.".
public enum CompletionSummary {
    public static func compose(ask: String?, files: [String], tests: String?, failures: Int, reply: String?) -> String {
        var text = "Finished"
        if let ask, !ask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text += " “\(MilestoneTracker.short(ask, limit: 60))”"
        }
        if failures > 0 { text += ", but \(failures) step\(failures == 1 ? "" : "s") failed along the way" }
        var did: [String] = []
        if !files.isEmpty { did.append("changed " + list(files)) }
        if let tests { did.append(tests) }
        if !did.isEmpty { text += ": " + did.joined(separator: "; ") }
        else if reply == nil { text += failures > 0 ? "" : ", with nothing changed" }
        text += "."
        if let reply {
            let said = StatusAnswer.firstSentence(reply)
            if !said.isEmpty { text += " Claude said: " + (said.count > 160 ? String(said.prefix(158)) + "…" : said) }
        }
        return text
    }

    /// "a", "a and b", "a, b and c", "a, b, c and 2 more".
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        case 3: return "\(names[0]), \(names[1]) and \(names[2])"
        default: return "\(names[0]), \(names[1]), \(names[2]) and \(names.count - 3) more"
        }
    }
}

/// Nova's own answer to "what's the status?", from what Claude is visibly doing right now. Said
/// the way a colleague would: what is happening first, then one useful detail.
public enum StatusAnswer {
    public static func compose(isWorking: Bool, currentStep: String?, stepNumber: Int?, stepCount: Int, latest: Milestone?, lastReply: String?, now: Date = Date()) -> String {
        let fresh = latest.map { now.timeIntervalSince($0.at) < 300 } ?? false
        if isWorking {
            var lead = "Still on it."
            if let m = latest, fresh {
                switch m.kind {
                case .testsStarted: lead = "Running the tests right now."
                case .testsFailed: lead = "Some tests failed, and Claude is looking at why."
                case .testsPassed: lead = "The tests just passed."
                case .editing: lead = "Making changes: \(m.text.replacingOccurrences(of: "Changing ", with: "").replacingOccurrences(of: ".", with: ""))."
                case .inspecting: lead = "Reading through the code."
                case .error: lead = "Hit a snag a moment ago, and working around it."
                case .delivered, .received, .started: lead = "Just getting started."
                default: break
                }
            }
            if let step = currentStep, let n = stepNumber, stepCount > 0 {
                return "\(lead) Step \(n) of \(stepCount): \(step)."
            }
            return lead
        }
        if let m = latest, fresh, m.kind == .completed || m.kind == .failed {
            return m.text // the closing line already says what was asked and what was done
        }
        return "Nothing running right now. Claude is waiting for you."
    }

    public static func firstSentence(_ text: String) -> String {
        let one = text.replacingOccurrences(of: "\n", with: " ")
        if let end = one.range(of: "[.!?](\\s|$)", options: .regularExpression) { return String(one[..<end.upperBound]).trimmingCharacters(in: .whitespaces) }
        return one.count > 120 ? String(one.prefix(118)) + "…" : one
    }
}

````

### `Sources/NovaApp/main.swift`

````swift
import AppKit
import Carbon.HIToolbox
import Combine
import NovaActivityMonitor
import NovaClaudeConnector
import NovaCompanionUI
import NovaConversation
import NovaCore
import NovaEmotion
import NovaPermissions
import NovaSessionManager
import NovaSettings
import NovaVoice
import SwiftUI

/// Holds an exclusive lock on ~/Library/Application Support/Nova/nova.lock for the life of the
/// process. The lock is released by the system when Nova exits or crashes, so it never goes stale.
enum SingleInstance {
    nonisolated(unsafe) static var descriptor: Int32 = -1

    static func acquire() -> Bool {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nova")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(folder.appendingPathComponent("nova.lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return true } // cannot lock: do not block Nova from starting
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { close(fd); return false }
        descriptor = fd
        return true
    }
}

/// Builds the modules once; the app delegate and the command-line modes share them.
@MainActor
final class NovaRuntime {
    let settings = NovaSettings()
    let permissions = PermissionCenter()
    let conversation = ConversationStore()
    let activity = ActivityMonitor()
    let emotion = EmotionMonitor()
    let git = GitChangesMonitor()
    let managed = ManagedSession()
    let engine = EngineMonitor()
    let turns: TurnTracer
    let memory = PersonalMemory()
    let parlar: ParlarClient
    let sessions: SessionManager
    let model: CompanionModel

    /// `readOnly` for probe, snapshot and measuring runs: they watch the live system but never
    /// act on it or write Nova's files (the installed app may be running at the same time).
    init(readOnly: Bool = false) {
        let settings = self.settings
        turns = TurnTracer(storeURL: readOnly ? nil : TurnTracer.defaultStoreURL)
        parlar = ParlarClient(pathOverride: { settings.parlarPath.isEmpty ? nil : settings.parlarPath })
        sessions = SessionManager(parlar: parlar)
        model = CompanionModel(isReadOnly: readOnly, parlar: parlar, conversation: conversation, activity: activity, sessions: sessions, emotion: emotion, settings: settings, permissions: permissions, git: git, managed: managed, engine: engine, turns: turns, memory: memory,
                               events: UtteranceLog(storeURL: readOnly ? nil : UtteranceLog.defaultStoreURL))
    }

    func start() {
        parlar.start()
        emotion.start()
        engine.start()
    }

    func stop() {
        parlar.stop()
        emotion.stop()
        engine.stop()
        memory.stop()
        activity.stop()
    }
}

/// A borderless panel that can still take typing (for the composer), without activating Nova.
final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Hosts the companion. Nova never takes the keyboard from the app you are typing in, so its
/// panel is usually not key; this view still takes the first click (buttons, the resize grip).
final class CompanionHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let runtime = NovaRuntime()
    private var statusItem: NSStatusItem!
    private var panel: CompanionPanel!
    private var settingsWindow: NSWindow?
    private var hotKey: HotKey?
    private var fnMonitors: [Any] = []
    private var isFnDown = false
    private var sizeKeys: Any?
    private var hoverMonitors: [Any] = []
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        runtime.start()
        // Only the real app recovers tasks left running by a crash; probe and snapshot only read.
        runtime.memory.start(recover: true)
        buildStatusItem()
        buildPanel()
        hotKey = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)) { [weak self] in self?.togglePanel() }
        // ⌘+ / ⌘− / ⌘0 resize the companion while one of Nova's windows has the keyboard.
        sizeKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return event }
            switch event.charactersIgnoringModifiers {
            case "=", "+": self.runtime.settings.growCompanion()
            case "-": self.runtime.settings.shrinkCompanion()
            case "0": self.runtime.settings.resetCompanionSize()
            case "m": self.runtime.model.toggleMini()
            default: return event
            }
            return nil
        }
        runtime.settings.$holdFnToTalk.sink { [weak self] _ in DispatchQueue.main.async { self?.updateFnMonitor() } }.store(in: &bag)
        runtime.permissions.$isAccessibilityTrusted.sink { [weak self] _ in DispatchQueue.main.async { self?.updateFnMonitor() } }.store(in: &bag)
        runtime.parlar.$phase.combineLatest(runtime.parlar.$micMuted)
            .map { phase, muted in (phase != .unavailable, phase.isLive && !muted) }
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] available, listening in
                self?.statusItem.button?.image = MenuBarIcon.image(isAvailable: available, isListening: listening)
            }.store(in: &bag)
        // `open Nova.app --args --expanded [now|changes|talk]` opens the details on launch (for checks and demos).
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--expanded") {
            runtime.model.isExpanded = true
            if args.count > i + 1, let tab = CompanionModel.Tab.allCases.first(where: { $0.rawValue.lowercased() == args[i + 1] }) { runtime.model.tab = tab }
        }
        if runtime.settings.showCompanionOnLaunch || args.contains("--expanded") { showPanel() }
        if args.contains("--open-settings") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.openSettings() } }
        runtime.model.chooseFolder = { [weak self] in self?.chooseManagedFolder() }
        runtime.model.reviewApprovals = { [weak self] in self?.reviewApprovals() }
        runtime.managed.onFolderConfigChanged = { [weak self] in DispatchQueue.main.async { self?.askAboutFolderConfig() } }
        // Claude asked for something: bring up the approval dialog.
        runtime.managed.$pending.removeDuplicates().sink { [weak self] list in
            guard !list.isEmpty else { return }
            DispatchQueue.main.async { self?.reviewApprovals() }
        }.store(in: &bag)
        NovaLog.app.info("Nova started")
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Nova's only lasting child process is `parlar ctl watch`; stop it. parlard keeps running.
        runtime.conversation.flush()
        runtime.managed.stop()
        runtime.stop()
    }

    // MARK: Menu bar

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = MenuBarIcon.image(isAvailable: false, isListening: false)
        statusItem.button?.toolTip = "Nova"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let parlar = runtime.parlar
        menu.addItem(item(panel.isVisible ? "Hide Nova" : "Show Nova", #selector(togglePanelAction), key: ""))
        menu.items.last?.toolTip = "⌃⌥Space"
        menu.addItem(.separator())
        let state = NSMenuItem(title: "Voice: \(parlar.phase.rawValue)", action: nil, keyEquivalent: "")
        state.isEnabled = false
        menu.addItem(state)
        menu.addItem(item(parlar.active ? "Stop conversation" : "Start talking", #selector(toggleVoice), key: ""))
        menu.addItem(item(parlar.micMuted ? "Unmute" : "Mute", #selector(toggleMute), key: "m"))
        let quiet = item("Quiet mode", #selector(toggleQuiet), key: "")
        quiet.state = parlar.voiceOff ? .on : .off
        menu.addItem(quiet)

        menu.addItem(deviceItem("Microphone", runtime.model.devices.inputs, #selector(pickInput(_:))))
        menu.addItem(deviceItem("Speaker", runtime.model.devices.outputs, #selector(pickOutput(_:))))
        runtime.model.refreshDevices() // for the next time the menu opens

        let sessionsItem = NSMenuItem(title: "Talk to", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        if runtime.sessions.sessions.isEmpty {
            let none = NSMenuItem(title: "No sessions attached to parlar", action: nil, keyEquivalent: "")
            none.isEnabled = false
            sub.addItem(none)
        }
        for session in runtime.sessions.sessions {
            let s = NSMenuItem(title: session.label, action: #selector(focusSession(_:)), keyEquivalent: "")
            s.target = self
            s.representedObject = session.id
            s.state = session.isFocused ? .on : .off
            sub.addItem(s)
        }
        sessionsItem.submenu = sub
        menu.addItem(sessionsItem)
        let size = NSMenuItem(title: "Size: \(Int((runtime.settings.companionScale * 100).rounded()))%", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        sizeMenu.addItem(item("Larger", #selector(growCompanion), key: "="))
        sizeMenu.addItem(item("Smaller", #selector(shrinkCompanion), key: "-"))
        sizeMenu.addItem(item("Default size", #selector(resetCompanionSize), key: "0"))
        size.submenu = sizeMenu
        menu.addItem(.separator())
        menu.addItem(size)
        let mini = item(runtime.settings.miniMode ? "Full pill" : "Mini pill", #selector(toggleMini), key: "m")
        menu.addItem(mini)
        menu.addItem(item("New Claude Session…", #selector(newManagedSession), key: "n"))
        menu.addItem(item("Settings…", #selector(openSettings), key: ","))
        menu.addItem(item("Quit Nova", #selector(quit), key: "q"))
        if parlar.phase == .unavailable {
            menu.items.filter { [#selector(toggleVoice), #selector(toggleMute), #selector(toggleQuiet)].contains($0.action) }.forEach { $0.isEnabled = false }
        }
    }

    private func item(_ title: String, _ action: Selector, key: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    private func deviceItem(_ title: String, _ list: [AudioDevice], _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        if list.isEmpty {
            let none = NSMenuItem(title: "Open again to load devices", action: nil, keyEquivalent: "")
            none.isEnabled = false
            sub.addItem(none)
        }
        for device in list {
            let d = NSMenuItem(title: device.name, action: action, keyEquivalent: "")
            d.target = self
            d.representedObject = device.id
            d.state = device.current ? .on : .off
            sub.addItem(d)
        }
        item.submenu = sub
        return item
    }

    @objc private func pickInput(_ sender: NSMenuItem) {
        guard let device = runtime.model.devices.inputs.first(where: { $0.id == sender.representedObject as? String }) else { return }
        runtime.model.use(input: device)
    }

    @objc private func pickOutput(_ sender: NSMenuItem) {
        guard let device = runtime.model.devices.outputs.first(where: { $0.id == sender.representedObject as? String }) else { return }
        runtime.model.use(output: device)
    }

    @objc private func newManagedSession() {
        showPanel()
        runtime.model.isExpanded = true
        runtime.model.tab = .run
        chooseManagedFolder()
    }

    @objc private func togglePanelAction() { togglePanel() }
    @objc private func toggleVoice() { runtime.model.toggleVoice() }
    @objc private func toggleMute() { runtime.model.toggleMute() }
    @objc private func toggleQuiet() { runtime.model.toggleQuiet() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func toggleMini() { runtime.model.toggleMini() }
    @objc private func growCompanion() { runtime.settings.growCompanion() }
    @objc private func shrinkCompanion() { runtime.settings.shrinkCompanion() }
    @objc private func resetCompanionSize() { runtime.settings.resetCompanionSize() }
    @objc private func focusSession(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let session = runtime.sessions.sessions.first(where: { $0.id == id }) else { return }
        runtime.model.focus(session)
    }

    // MARK: Companion panel

    private func buildPanel() {
        panel = CompanionPanel(contentRect: NSRect(x: 0, y: 0, width: 508, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let hosting = CompanionHostingView(rootView: CompanionView(model: runtime.model, onOpenSettings: { [weak self] in self?.openSettings() }))
        // As the panel's content view, the hosting view sizes the panel to the companion, so it
        // grows and shrinks with the details and the size setting.
        hosting.sizingOptions = [.minSize, .intrinsicContentSize, .maxSize]
        panel.contentView = hosting
        // Hover: a background panel gets no tracking events, so pointer moves are watched and
        // checked against the panel. Watching the pointer needs no permission (keys would).
        let check: () -> Void = { [weak self] in
            guard let self else { return }
            let inside = self.panel.isVisible && self.panel.frame.contains(NSEvent.mouseLocation)
            if inside != self.runtime.model.isHoveringPill { self.runtime.model.isHoveringPill = inside }
        }
        hoverMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { _ in check() },
            NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .mouseExited]) { event in check(); return event },
        ].compactMap { $0 }
        anchor()
    }

    /// Keeps the companion just under the menu bar at the right, as in the design.
    private func anchor() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        panel.setFrameTopLeftPoint(NSPoint(x: visible.maxX - panel.frame.width - 8, y: visible.maxY - 2))
    }

    func windowDidResize(_ notification: Notification) { anchor() }

    private func showPanel() {
        runtime.parlar.setPolling(visible: true)
        anchor()
        panel.orderFrontRegardless()
    }

    private func togglePanel() {
        if panel.isVisible {
            panel.orderOut(nil)
            runtime.parlar.setPolling(visible: false) // each poll starts a process; 10 s while hidden
        } else {
            showPanel()
        }
    }

    // MARK: Managed sessions

    private func chooseManagedFolder() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.allowsMultipleSelection = false
        open.prompt = "Use This Folder"
        open.message = "Choose the folder Claude works in."
        NSApp.activate(ignoringOtherApps: true)
        if open.runModal() == .OK, let url = open.url {
            runtime.managed.use(folder: url)
            runtime.model.tab = .run
            askAboutFolderConfig()
        }
    }

    /// A folder's own Claude settings and MCP servers can run commands, so they load only
    /// after you have seen what they contain.
    private func askAboutFolderConfig() {
        let config = runtime.managed.folderConfig
        guard !config.isEmpty else { return }
        var lines = ["Files: " + config.files.joined(separator: ", ")]
        if config.hookCount > 0 { lines.append("Hooks: \(config.hookCount) command\(config.hookCount == 1 ? "" : "s") that run automatically") }
        if !config.allowRules.isEmpty { lines.append("Pre-approved permissions: " + config.allowRules.prefix(8).joined(separator: ", ") + (config.allowRules.count > 8 ? " …" : "")) }
        if !config.mcpServers.isEmpty { lines.append("MCP servers: " + config.mcpServers.joined(separator: ", ")) }
        if !config.otherKeys.isEmpty { lines.append("Other settings that can run code or change permissions: " + config.otherKeys.joined(separator: ", ")) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "This folder has its own Claude settings"
        alert.informativeText = lines.joined(separator: "\n") + "\n\nLoad them only if you trust this folder. Without them, Claude still works here, just without these settings."
        alert.addButton(withTitle: "Don't Load")
        alert.addButton(withTitle: "Load Them")
        NSApp.activate(ignoringOtherApps: true)
        runtime.managed.setTrust(alert.runModal() == .alertSecondButtonReturn)
    }

    /// The approval dialog: every refused call in full; allow them all or none.
    private func reviewApprovals() {
        let pending = runtime.managed.pending
        guard !pending.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Claude wants to run \(pending.count == 1 ? "this" : "these \(pending.count)") in \(runtime.managed.folder?.path.folderName ?? "its folder")"
        alert.informativeText = pending.map { d -> String in
            let what = "• \(d.tool): \(d.detail.isEmpty ? "(no details)" : d.detail)"
            if d.rule == nil { return what + "\n   Cannot be allowed narrowly, so it will not be allowed. Claude will be asked to do it another way." }
            if let note = d.scopeNote { return what + "\n   ⚠︎ " + note }
            return what
        }.joined(separator: "\n\n") + "\n\nAllowing lets Claude run exactly what is listed, then continue."
        // The dialog appears on its own, maybe while you are typing elsewhere, so Return denies and
        // Allow cannot be pressed for the first moment.
        ApprovalDialogSpec.buttons.forEach { alert.addButton(withTitle: $0) }
        let allow = alert.buttons[ApprovalDialogSpec.allowIndex]
        allow.keyEquivalent = ""
        allow.isEnabled = false
        let enable = Timer(timeInterval: ApprovalDialogSpec.allowEnabledAfter, repeats: false) { _ in
            MainActor.assumeIsolated { allow.isEnabled = true }
        }
        RunLoop.main.add(enable, forMode: .common) // the modal loop does not run the default mode
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        enable.invalidate()
        let allowed = answer.rawValue == NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + ApprovalDialogSpec.allowIndex
        if allowed { runtime.managed.approvePending() } else { runtime.managed.denyPending() }
    }

    // MARK: Settings

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: runtime.model)))
            w.title = "Nova Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Hold fn to talk

    private func updateFnMonitor() {
        fnMonitors.forEach(NSEvent.removeMonitor)
        fnMonitors = []
        guard runtime.settings.holdFnToTalk, runtime.permissions.isAccessibilityTrusted else { return }
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard event.keyCode == UInt16(kVK_Function) else { return }
            let down = event.modifierFlags.contains(.function)
            Task { @MainActor in self?.fn(down) }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handler) { fnMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { handler($0); return $0 }) { fnMonitors.append(local) }
    }

    private func fn(_ down: Bool) {
        guard down != isFnDown else { return }
        isFnDown = down
        runtime.parlar.pushToTalk(down)
    }
}

/// A system-wide shortcut through Carbon's hot keys, which need no Accessibility permission.
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    private static var actions: [UInt32: () -> Void] = [:]

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action
        let id = EventHotKeyID(signature: OSType(0x4E4F5641), id: 1) // "NOVA"
        HotKey.actions[id.id] = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            DispatchQueue.main.async { HotKey.actions[hk.id]?() }
            return noErr
        }, 1, &spec, nil, &handler)
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

// MARK: - Command-line modes, for checking a build without clicking

@MainActor
enum CommandLineModes {
    /// `Nova --probe [seconds]`: connect to the real parlard and transcripts, print what Nova sees as JSON, exit.
    static func probe(seconds: Double) {
        let runtime = NovaRuntime(readOnly: true)
        var events = 0
        var kinds = Set<String>()
        let cancel = runtime.parlar.events.sink { event in
            events += 1
            kinds.insert(String(describing: event).components(separatedBy: "(").first ?? "")
        }
        runtime.start()
        Task { await runtime.memory.refresh() } // read only: the probe never recovers or writes
        Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            Task { @MainActor in
                _ = cancel
                let a = runtime.activity
                let report: [String: Any] = [
                    "parlarBinary": runtime.parlar.binary?.path ?? NSNull(),
                    "phase": runtime.parlar.phase.rawValue,
                    "active": runtime.parlar.active,
                    "micMuted": runtime.parlar.micMuted,
                    "quiet": runtime.parlar.voiceOff,
                    "sessions": runtime.sessions.sessions.count,
                    "focusedProject": runtime.sessions.focused?.project ?? NSNull(),
                    "watchEvents": events,
                    "watchEventKinds": kinds.sorted(),
                    "transcriptFound": a.isTranscriptFound,
                    "sessionTitle": a.title ?? NSNull(),
                    "branch": a.branch ?? NSNull(),
                    "planSteps": a.plan.count,
                    "planDone": a.completedSteps,
                    "toolCallsSeen": a.tools.count,
                    "toolFailures": a.errorCount,
                    "mood": "\(runtime.emotion.mood.emotion) \(String(format: "%.2f", runtime.emotion.mood.intensity))",
                    "skillsSeen": a.skills.map(\.name),
                    "taskFirstRouting": a.taskFirstRouting,
                    "pet": runtime.model.pet.label,
                    "gitRepos": runtime.git.repos.map(\.name),
                    "gitFilesChanged": runtime.git.files.count,
                    "gitFirstFile": runtime.git.file?.path ?? NSNull(),
                    "gitDiffLines": runtime.git.diff.count,
                    "gitError": runtime.git.error ?? NSNull(),
                    "memoryAvailable": runtime.memory.isAvailable,
                    "memoryTasksShown": runtime.memory.visibleTasks.map { "\($0.title.prefix(40)) [\($0.stateLabel)]" },
                    "memoryOnHold": runtime.memory.onHoldCount,
                    "memoryNotes": runtime.memory.privacy?.notes?.active ?? NSNull(),
                    "headline": runtime.model.headline,
                    "prompt": runtime.model.prompt.plain,
                ]
                let data = try! JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                print(String(decoding: data, as: UTF8.self))
                runtime.stop()
                exit(0)
            }
        }
    }

    /// `Nova --snapshot <file.png> [--expanded] [seconds]`: render the companion with live data to a PNG.
    static func snapshot(path: String, expanded: Bool, mini: Bool = false, seconds: Double) {
        let runtime = NovaRuntime(readOnly: true)
        runtime.start()
        Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            Task { @MainActor in
                let wasMini = runtime.settings.miniMode
                runtime.settings.miniMode = mini
                runtime.model.isExpanded = expanded && !mini
                let view = CompanionView(model: runtime.model, onOpenSettings: {})
                    .environment(\.novaSnapshot, true)
                    .padding(30)
                    .background(LinearGradient(colors: [Color(red: 0.2, green: 0.3, blue: 0.33), Color(red: 0.45, green: 0.52, blue: 0.53)], startPoint: .top, endPoint: .bottom))
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                    print("snapshot failed"); exit(1)
                }
                try? png.write(to: URL(fileURLWithPath: path))
                print("wrote \(path)")
                runtime.settings.miniMode = wasMini  // a snapshot must not change the saved setting
                runtime.stop()
                exit(0)
            }
        }
    }
}

extension CommandLineModes {
    /// `Nova --managed-probe <folder> <prompt> [model]`: runs a managed session end to end and
    /// stands in for the person by allowing every refused call once, to check the approval path.
    static func managedProbe(folder: String, prompt: String, model: String) {
        let session = ManagedSession()
        session.model = model
        session.use(folder: URL(fileURLWithPath: folder))
        var approvals = 0
        var watch: AnyCancellable?
        watch = session.$isRunning.dropFirst().sink { running in
            guard !running else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if !session.pending.isEmpty, approvals < 2 {
                    approvals += 1
                    print("approving: " + session.pending.map { "\($0.tool) [\($0.rule ?? "not allowable")]" }.joined(separator: ", "))
                    session.approvePending()
                    if session.isRunning { return } // resumed; wait for it to finish
                    print("nothing could be allowed narrowly, so the session was not resumed")
                }
                for line in session.lines { print("\(line.kind): \(line.text.prefix(160))") }
                print(String(format: "approvals=%d pending=%d cost=$%.4f session=%@", approvals, session.pending.count, session.totalCost, session.sessionID ?? "none"))
                _ = watch
                exit(0)
            }
        }
        session.send(prompt)
        Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { _ in print("timed out"); exit(2) }
    }
}

extension CommandLineModes {
    /// `Nova --turn-report`: the timing of your recent spoken turns, from turns.jsonl.
    static func turnReport() {
        let records = TurnTracer.load(TurnTracer.defaultStoreURL)
        let s = TurnSummary.of(Array(records.suffix(100)))
        func line(_ name: String, _ st: TurnSummary.Stat?) -> String {
            guard let st else { return "\(name): no data" }
            return "\(name): median \(st.median) ms, p90 \(st.p90) ms (\(st.count) turns)"
        }
        print("turns recorded: \(records.count) (last 100 summarised); interruptions: \(s.interruptions)")
        print(line("end of turn (you stop → released)", s.endOfTurn))
        print(line("delivery (released → Claude has it)", s.delivery))
        print(line("reply (Claude has it → first say)", s.reply))
        print(line("first audio (released → you hear Claude)", s.firstAudio))
        let intents = Dictionary(grouping: records, by: { (r: TurnRecord) in r.intent }).mapValues { $0.count }.sorted { $0.value > $1.value }
        print("turn kinds: " + intents.map { "\($0.key.rawValue) \($0.value)" }.joined(separator: ", "))
        exit(0)
    }
}

extension CommandLineModes {
    /// `Nova --publish-rate [seconds]`: how often each part of Nova republishes its state while
    /// running against the live system (every publish redraws the companion). Read-only.
    static func publishRate(seconds: Double) {
        let runtime = NovaRuntime(readOnly: true)
        var counts: [String: Int] = [:]
        var keep: [AnyCancellable] = []
        func watch(_ name: String, _ p: ObservableObjectPublisher) { keep.append(p.sink { _ in counts[name, default: 0] += 1 }) }
        watch("parlar", runtime.parlar.objectWillChange)
        watch("conversation", runtime.conversation.objectWillChange)
        watch("activity", runtime.activity.objectWillChange)
        watch("sessions", runtime.sessions.objectWillChange)
        watch("emotion", runtime.emotion.objectWillChange)
        watch("engine", runtime.engine.objectWillChange)
        watch("git", runtime.git.objectWillChange)
        watch("memory", runtime.memory.objectWillChange)
        watch("turns", runtime.turns.objectWillChange)
        watch("settings", runtime.settings.objectWillChange)
        watch("model (all)", runtime.model.objectWillChange)
        runtime.start()
        Task { await runtime.memory.refresh() }
        // Skip the first 5 s of start-up, then count.
        Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { _ in
            MainActor.assumeIsolated { counts = [:] }
            Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
                MainActor.assumeIsolated {
                    _ = keep
                    for (k, v) in counts.sorted(by: { $0.value > $1.value }) { print(String(format: "%-14@ %4d publishes  (%.1f per second)", k as NSString, v, Double(v) / seconds)) }
                    runtime.stop()
                    exit(0)
                }
            }
        }
    }
}

// MARK: - Entry

let args = CommandLine.arguments
let app = NSApplication.shared

if args.contains("--build-info") {
    // Checked by scripts/build-app.sh: a build with fault switches must never be packaged.
    print("faults: \(Faults.isCompiledIn ? "compiled in" : "not compiled in")")
    exit(0)
} else if let i = args.firstIndex(of: "--probe") {
    let seconds = args.count > i + 1 ? Double(args[i + 1]) ?? 4 : 4
    app.setActivationPolicy(.prohibited)
    MainActor.assumeIsolated { CommandLineModes.probe(seconds: seconds) }
    app.run()
} else if let i = args.firstIndex(of: "--managed-probe"), args.count > i + 2 {
    app.setActivationPolicy(.prohibited)
    let model = args.count > i + 3 ? args[i + 3] : "haiku"
    MainActor.assumeIsolated { CommandLineModes.managedProbe(folder: args[i + 1], prompt: args[i + 2], model: model) }
    app.run()
} else if let i = args.firstIndex(of: "--publish-rate") {
    app.setActivationPolicy(.prohibited)
    let seconds = args.count > i + 1 ? Double(args[i + 1]) ?? 10 : 10
    MainActor.assumeIsolated { CommandLineModes.publishRate(seconds: seconds) }
    app.run()
} else if args.contains("--turn-report") {
    MainActor.assumeIsolated { CommandLineModes.turnReport() }
} else if let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 {
    app.setActivationPolicy(.prohibited)
    let seconds = args.last.flatMap(Double.init) ?? 3
    MainActor.assumeIsolated { CommandLineModes.snapshot(path: args[i + 1], expanded: args.contains("--expanded"), mini: args.contains("--mini"), seconds: seconds) }
    app.run()
} else {
    // One Nova at a time, however it was started (the installed app, a build folder, another
    // checkout): a lock on a file in Application Support. A second launch brings the first
    // forward and exits cleanly (exit 0, so the login service does not relaunch it).
    if !SingleInstance.acquire() {
        if let id = Bundle.main.bundleIdentifier {
            NSRunningApplication.runningApplications(withBundleIdentifier: id).first { $0 != NSRunningApplication.current }?.activate()
        }
        print("Nova is already running; this launch steps aside.")
        exit(0)
    }
    app.setActivationPolicy(.accessory) // menu bar app: no Dock icon, no terminal needed
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    app.run()
}

````

### `Sources/NovaClaudeConnector/ApprovalDialogSpec.swift`

````swift
import Foundation

/// How the approval dialog is built, kept apart from AppKit so it can be checked.
///
/// The dialog appears by itself while the person is doing something else, so a stray Return or
/// Space must never allow a command: "Don't Allow" is the default button, and "Allow" cannot be
/// pressed for the first moments after the dialog appears.
public enum ApprovalDialogSpec {
    /// Button titles in the order they are added; the first is the default (Return).
    public static let buttons = ["Don't Allow", "Allow and Continue"]
    public static let defaultIndex = 0
    public static let allowIndex = 1
    /// Seconds before Allow can be pressed.
    public static let allowEnabledAfter: TimeInterval = 1.5
}

````

### `Sources/NovaClaudeConnector/ManagedSession.swift`

````swift
import CryptoKit
import Foundation
import NovaCore

/// Managed mode: a Claude Code session Nova starts and drives itself, through Claude Code's
/// official headless mode (`claude -p --output-format stream-json`). Unlike an observed session,
/// Nova owns this one, so it can show Claude's permission requests as approval dialogs.
///
/// How approvals work: in headless mode Claude Code refuses any tool call that would need a
/// prompt and lists the refusals in its final `result` message (`permission_denials`). Nova
/// shows them; when you allow them, Nova resumes the same session (`--resume`) with exactly
/// those calls permitted (`--allowedTools`; a shell command is allowed as that exact command
/// only) and asks Claude to carry on. Nothing is allowed that you did not see.
///
/// Managed sessions load no settings files by default (`--setting-sources ""`) and no MCP
/// servers (`--strict-mcp-config`): your personal hooks wait for a terminal and would hang a
/// headless session, and a folder's own `.claude/settings*.json` or `.mcp.json` can run
/// commands. A folder's settings load only after you agree to what they contain.
@MainActor
public final class ManagedSession: ObservableObject {
    public struct Line: Identifiable, Equatable, Sendable {
        public enum Kind: Sendable { case you, claude, tool, toolFailed, note, error }
        public let id = UUID()
        public let kind: Kind
        public let text: String
    }

    /// One tool call Claude Code refused, waiting for your decision.
    public struct Denial: Identifiable, Equatable, Sendable {
        public let id: String
        public let tool: String
        public let detail: String
        /// The narrowest `--allowedTools` rule for this call; nil when it cannot be narrowed safely
        /// (then it is not offered for approval).
        public let rule: String?
        /// True when the rule allows the whole tool for the next turn, not just this call.
        public let isWholeTool: Bool
        /// What the rule covers when that is wider than this one call (shown in the dialog).
        public let scopeNote: String?

        public init(id: String, tool: String, detail: String, rule: String?, isWholeTool: Bool = false, scopeNote: String? = nil) {
            self.id = id
            self.tool = tool
            self.detail = detail
            self.rule = rule
            self.isWholeTool = isWholeTool
            self.scopeNote = scopeNote
        }
    }

    /// What a folder's own Claude configuration would do, shown before it is loaded.
    public struct FolderConfig: Equatable, Sendable {
        public var files: [String] = []
        public var hookCount = 0
        public var allowRules: [String] = []
        public var mcpServers: [String] = []
        /// Settings keys outside the known-safe list (they can run code or change permissions).
        public var otherKeys: [String] = []
        /// A fingerprint of the files' contents, to notice a change after you agreed.
        public var fingerprint = ""
        public var isEmpty: Bool { files.isEmpty }
    }

    /// Settings keys that cannot run code or widen permissions. Everything else is listed for you.
    nonisolated static let safeSettingsKeys: Set<String> = ["$schema", "model", "theme", "outputStyle", "includeCoAuthoredBy", "cleanupPeriodDays", "language", "spinnerTipsEnabled"]

    @Published public private(set) var folder: URL?
    @Published public var model: String = "" // "" = the account's default
    @Published public private(set) var sessionID: String?
    @Published public private(set) var isRunning = false
    @Published public private(set) var lines: [Line] = []
    @Published public private(set) var pending: [Denial] = []
    @Published public private(set) var totalCost: Double = 0
    @Published public private(set) var claudeBinary: URL?
    /// The chosen folder's own Claude configuration, if it has any.
    @Published public private(set) var folderConfig = FolderConfig()
    /// Load the folder's settings and MCP servers. Off until you agree.
    @Published public var trustFolderConfig = false
    /// The fingerprint you agreed to; trust lapses if the files change.
    private var trustedFingerprint: String?
    /// Called when the folder's settings changed after you agreed, so the app can ask again.
    public var onFolderConfigChanged: () -> Void = {}

    /// Records your decision about the folder's settings as they are now.
    public func setTrust(_ trusted: Bool) {
        trustFolderConfig = trusted
        trustedFingerprint = trusted ? folderConfig.fingerprint : nil
    }

    /// How a run of the session ended, for whoever tracks it.
    public struct RunEnd: Equatable, Sendable {
        public let status: Int32
        public let sessionID: String?
        /// What Claude said last, if anything.
        public let lastText: String?
        /// Calls Claude Code refused and is waiting on you for.
        public let denials: [Denial]
    }
    /// Called when Claude's session id is known, at the start of every run (including after an approval).
    public var onSessionStarted: (String) -> Void = { _ in }
    /// Called when a run ends: finished, failed, or stopped by you. Not called for a run that was replaced.
    public var onRunEnded: (RunEnd) -> Void = { _ in }

    public static let lineLimit = 300
    public static let models = ["", "haiku", "sonnet", "opus"]

    private var process: Process?
    private var buffer = Data()
    private var heardSinceStart = false

    public init() {
        claudeBinary = ClaudeLocator.locate()
    }

    public var canStart: Bool { folder != nil && claudeBinary != nil && !isRunning }

    public func use(folder: URL) {
        guard folder != self.folder else { return }
        stop()
        self.folder = folder
        folderConfig = Self.inspect(folder: folder)
        trustFolderConfig = false
        trustedFingerprint = nil
        sessionID = nil
        lines = []
        pending = []
        totalCost = 0
        note("New session in \(folder.path.folderName). Nova starts it when you send the first message.")
    }

    /// Starts a brand-new session with this request. It never resumes an earlier session, so new
    /// work cannot slip into old context. Does nothing while a session is running.
    public func startNew(in folder: URL, prompt: String) {
        guard !isRunning else { return }
        if folder != self.folder { use(folder: folder) } else { resetSession() }
        send(prompt)
    }

    func resetSession() {
        sessionID = nil
        lines = []
        pending = []
        totalCost = 0
    }

    /// Sends a message, starting the session on the first one. "switch to Haiku" (or Sonnet,
    /// Opus) changes the model for the following turns instead of going to Claude.
    public func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let asked = ModelSwitch.requested(in: trimmed) {
            model = asked
            note("Model for the next turns: \(asked.capitalized).")
            return
        }
        lines.append(Line(kind: .you, text: trimmed))
        run(prompt: trimmed, allowed: [])
    }

    /// Allows the pending calls that can be allowed narrowly, and asks Claude to continue.
    /// Calls with no safe rule are not allowed; Claude is told to find another way.
    public func approvePending() {
        let all = pending
        guard !all.isEmpty else { return }
        pending = []
        let granted = all.filter { $0.rule != nil }
        let refused = all.filter { $0.rule == nil }
        if !granted.isEmpty { note("Allowed: " + granted.map { "\($0.tool) \($0.detail)" }.joined(separator: "; ")) }
        if !refused.isEmpty { note("Could not be allowed safely: " + refused.map { "\($0.tool) \($0.detail)" }.joined(separator: "; ")) }
        guard !granted.isEmpty else { return }
        var prompt = "The user approved these tool calls you were refused: " + granted.map { "\($0.tool) \($0.detail)" }.joined(separator: "; ") + ". Please retry exactly those and continue the task."
        if !refused.isEmpty { prompt += " These were not approved because they cannot be allowed narrowly; do them another way or ask: " + refused.map(\.detail).joined(separator: "; ") }
        run(prompt: prompt, allowed: granted.compactMap(\.rule))
    }

    /// Reads the folder's `.claude/settings.json`, `.claude/settings.local.json` and `.mcp.json`:
    /// hooks, pre-approved permissions, MCP servers, every other non-safe key, and a fingerprint.
    nonisolated static func inspect(folder: URL) -> FolderConfig {
        var config = FolderConfig()
        var hasher = SHA256()
        func json(_ name: String) -> [String: Any]? {
            let url = folder.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url) else { return nil }
            config.files.append(name)
            hasher.update(data: Data(name.utf8))
            hasher.update(data: data)
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? ["(unreadable JSON)": true]
        }
        for name in [".claude/settings.json", ".claude/settings.local.json"] {
            guard let s = json(name) else { continue }
            if let hooks = s["hooks"] as? [String: Any] {
                config.hookCount += hooks.values.compactMap { $0 as? [[String: Any]] }.flatMap { $0 }.reduce(0) { $0 + (($1["hooks"] as? [Any])?.count ?? 1) }
            }
            config.allowRules += ((s["permissions"] as? [String: Any])?["allow"] as? [String]) ?? []
            for key in s.keys.sorted() where key != "hooks" && !safeSettingsKeys.contains(key) {
                if key == "permissions", let perms = s[key] as? [String: Any] {
                    config.otherKeys += perms.keys.filter { $0 != "allow" }.sorted().map { "permissions.\($0)" }
                } else if !config.otherKeys.contains(key) {
                    config.otherKeys.append(key)
                }
            }
        }
        if let mcp = json(".mcp.json") { config.mcpServers = ((mcp["mcpServers"] as? [String: Any]) ?? [:]).keys.sorted() }
        config.fingerprint = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return config
    }

    public func denyPending() {
        guard !pending.isEmpty else { return }
        note("Not allowed: " + pending.map(\.tool).joined(separator: ", "))
        pending = []
    }

    public func stop() {
        let wasRunning = isRunning
        generation += 1 // anything the old process still reports is ignored
        defer { if wasRunning { onRunEnded(RunEnd(status: 15, sessionID: sessionID, lastText: lastClaudeText, denials: pending)) } }
        if let process, process.isRunning {
            process.terminate()
            // SIGTERM can be ignored; never leave a headless session running unseen.
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        }
        process = nil
        isRunning = false
    }

    /// Counts runs, so a late report from a stopped process cannot touch the run that replaced it.
    private var generation = 0

    // MARK: Running claude

    private func run(prompt: String, allowed: [String]) {
        guard let folder, let claude = claudeBinary, !isRunning else {
            if claudeBinary == nil { error("Claude Code was not found. Install it, or check ~/.local/bin/claude.") }
            return
        }
        // Trust covers the settings as you saw them. If they changed since, stop trusting them.
        if trustFolderConfig {
            let now = Self.inspect(folder: folder)
            if now.fingerprint != trustedFingerprint {
                folderConfig = now
                trustFolderConfig = false
                trustedFingerprint = nil
                note("This folder's Claude settings changed since you allowed them, so this turn runs without them.")
                onFolderConfigChanged()
            }
        }
        var args = ["-p", prompt, "--output-format", "stream-json", "--verbose"]
        // No settings files and no MCP servers unless you agreed to the folder's own.
        args += trustFolderConfig ? ["--setting-sources", "project,local"] : ["--setting-sources", "", "--strict-mcp-config"]
        if !model.isEmpty { args += ["--model", model] }
        if let sessionID { args += ["--resume", sessionID] }
        if !allowed.isEmpty { args += ["--allowedTools"] + allowed }

        let p = Process()
        p.executableURL = claude
        p.arguments = args
        p.currentDirectoryURL = folder
        p.standardInput = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        // An app opened from Finder has a bare PATH; Claude's own tools need the usual one.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin", env["PATH"] ?? ""].joined(separator: ":")
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        let errPipe = Pipe()
        p.standardError = errPipe
        let tail = StderrTail()
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil } else { tail.append(chunk) }
        }
        buffer = Data()
        generation += 1
        let mine = generation
        do {
            try p.run()
            process = p
            isRunning = true
            heardSinceStart = false
            // One reader, in order, to the end of the pipe. The old handler pair could drop the
            // last line, and the last line is the `result` that carries the permission requests.
            let events = PipeStream.events(of: p, pipe: out)
            Task { @MainActor [weak self] in
                for await event in events {
                    guard let self, self.generation == mine else { return }
                    switch event {
                    case let .data(chunk): self.consume(chunk)
                    case let .exited(status): self.finished(status: status, stderr: tail.text)
                    }
                }
            }
            // A session that says nothing for 45 s is usually held by a macOS prompt.
            DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self, weak p] in
                guard let self, let p, p === self.process, p.isRunning, !self.heardSinceStart else { return }
                self.note("Still waiting for Claude Code. If macOS is showing a permission prompt (files, keychain), answer it.")
            }
        } catch {
            self.error("Could not start Claude Code: \(error.localizedDescription)")
        }
    }

    private func finished(status: Int32, stderr: String = "") {
        isRunning = false
        process = nil
        if status != 0 && status != 15 {
            error("Claude Code stopped with exit code \(status)." + (stderr.isEmpty ? "" : " " + stderr))
        }
        onRunEnded(RunEnd(status: status, sessionID: sessionID, lastText: lastClaudeText, denials: pending))
    }

    private var lastClaudeText: String? { lines.last(where: { $0.kind == .claude })?.text }

    private func consume(_ chunk: Data) {
        heardSinceStart = true
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            for event in StreamParser.parse(line: line, folder: folder) { apply(event) }
        }
    }

    func apply(_ event: StreamParser.Event) {
        switch event {
        case let .started(id, model):
            sessionID = id
            onSessionStarted(id)
            if lines.count <= 2 { note("Claude \(model) is working in \(folder?.path.folderName ?? "the folder").") }
        case let .text(text): append(.claude, text)
        case let .tool(name, detail): append(.tool, "\(name) \(detail)")
        case let .toolFailed(text): append(.toolFailed, text)
        case let .finished(cost, denials):
            totalCost += cost
            pending = denials
            if !denials.isEmpty { note("Claude needs your permission for \(denials.count) call\(denials.count == 1 ? "" : "s").") }
        }
    }

    private func append(_ kind: Line.Kind, _ text: String) {
        lines.append(Line(kind: kind, text: text))
        if lines.count > Self.lineLimit { lines.removeFirst(lines.count - Self.lineLimit) }
    }

    private func note(_ text: String) { append(.note, text) }
    private func error(_ text: String) { append(.error, text) }
}

/// Reads Claude Code's `stream-json` output: only the parts Nova shows.
public enum StreamParser {
    public enum Event: Equatable, Sendable {
        case started(sessionID: String, model: String)
        case text(String)
        case tool(name: String, detail: String)
        case toolFailed(String)
        case finished(cost: Double, denials: [ManagedSession.Denial])
    }

    public static func parse(line: String, folder: URL? = nil) -> [Event] {
        guard let data = line.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        switch o["type"] as? String {
        case "system":
            guard o["subtype"] as? String == "init", let id = o["session_id"] as? String else { return [] }
            return [.started(sessionID: id, model: o["model"] as? String ?? "")]
        case "assistant":
            let content = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            return content.compactMap { block in
                switch block["type"] as? String {
                case "text":
                    let text = (block["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : .text(text)
                case "tool_use":
                    let name = block["name"] as? String ?? "tool"
                    return .tool(name: TranscriptParser.displayName(name), detail: describe(tool: name, input: block["input"] as? [String: Any] ?? [:]))
                default: return nil
                }
            }
        case "user":
            let content = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            return content.compactMap { block in
                guard block["type"] as? String == "tool_result", block["is_error"] as? Bool == true else { return nil }
                let text = (block["content"] as? String) ?? ((block["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: " ") ?? "")
                return .toolFailed(String(text.prefix(200)))
            }
        case "result":
            let denials = (o["permission_denials"] as? [[String: Any]] ?? []).compactMap { d -> ManagedSession.Denial? in
                guard let tool = d["tool_name"] as? String, let id = d["tool_use_id"] as? String else { return nil }
                let input = d["tool_input"] as? [String: Any] ?? [:]
                let r = rule(tool: tool, input: input, folder: folder)
                return ManagedSession.Denial(id: id, tool: tool, detail: describe(tool: tool, input: input), rule: r?.rule, isWholeTool: r?.isWholeTool ?? false, scopeNote: r?.scopeNote)
            }
            return [.finished(cost: o["total_cost_usd"] as? Double ?? 0, denials: denials)]
        default:
            return []
        }
    }

    /// What a call does, in full where it matters for a decision (a shell command is shown whole).
    static func describe(tool: String, input: [String: Any]) -> String {
        if tool == "Bash", let command = input["command"] as? String { return command }
        if let path = (input["file_path"] ?? input["notebook_path"] ?? input["path"]) as? String { return path }
        if let url = input["url"] as? String { return url }
        if let pattern = input["pattern"] as? String { return pattern }
        return ""
    }

    /// The narrowest `--allowedTools` rule for one call, or nil if none is safe:
    /// - a shell command exactly as asked, never with characters a rule would read as a pattern;
    /// - a file edit or read by one exact path inside the session's folder (never a folder, a
    ///   symlink, or a control file such as .claude, .git, .mcp.json or .claude.json);
    /// - a web fetch by its domain, with a note that the whole domain is allowed;
    /// - anything else by tool name, flagged so the dialog says the whole tool is allowed.
    static func rule(tool: String, input: [String: Any], folder: URL? = nil) -> (rule: String, isWholeTool: Bool, scopeNote: String?)? {
        switch tool {
        case "Bash":
            guard let command = input["command"] as? String, !command.isEmpty,
                  command.rangeOfCharacter(from: CharacterSet(charactersIn: "*()\n")) == nil else { return nil }
            return ("Bash(\(command))", false, nil)
        case "Write", "Edit", "MultiEdit", "NotebookEdit":
            guard let path = safeFilePath(input["file_path"] ?? input["notebook_path"], mustExist: tool != "Write", inside: folder) else { return nil }
            return ("Edit(/\(path))", false, nil)
        case "Read":
            guard let path = safeFilePath(input["file_path"], mustExist: true, inside: folder) else { return nil }
            return ("Read(/\(path))", false, nil)
        case "WebFetch":
            guard let url = (input["url"] as? String).flatMap(URL.init(string:)), let host = url.host?.lowercased(),
                  host.range(of: "^[a-z0-9.-]+$", options: .regularExpression) != nil else { return nil }
            return ("WebFetch(domain:\(host))", false, "Allows fetching any page on \(host) for the next turn, not only this one.")
        default:
            guard !tool.contains("("), !tool.contains("*") else { return nil }
            return (tool, true, "Allows every \(tool) call for the next turn, not only this one.")
        }
    }

    /// The canonical path from the system (`realpath`). Foundation's resolvingSymlinksInPath
    /// strips a leading /private, which would make /private/tmp paths look different.
    static func realPath(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    /// Control files: anything named like these (any case) is never offered, because changing it
    /// would widen what Claude may do.
    nonisolated static let controlNames: Set<String> = [".claude", ".git", ".mcp.json", ".claude.json", ".envrc"]

    /// The path, if it is safe to allow on its own. An allowlist: the file must be inside the
    /// session's folder once symlinks are resolved, must not be a symlink or a folder, must not
    /// pass through a control file or folder (compared by path component, ignoring case), and
    /// must be spelled exactly as it resolves (so the rule matches only that file).
    static func safeFilePath(_ raw: Any?, mustExist: Bool, inside folder: URL?) -> String? {
        guard let folder, let path = raw as? String, path.hasPrefix("/"), !path.hasSuffix("/") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard !parts.contains(where: { $0 == "." || $0 == ".." || $0.isEmpty }) else { return nil }
        guard path.rangeOfCharacter(from: CharacterSet(charactersIn: "*?[]()!\\{}#")) == nil else { return nil }
        let fm = FileManager.default
        let url = URL(fileURLWithPath: path)
        let resolved: String
        if let attrs = try? fm.attributesOfItem(atPath: path) {
            let type = attrs[.type] as? FileAttributeType
            guard type == .typeRegular else { return nil } // not a folder, not a symlink
            guard let real = realPath(path) else { return nil }
            resolved = real
        } else {
            guard !mustExist else { return nil }
            var parentIsDir: ObjCBool = false
            let parent = url.deletingLastPathComponent()
            guard fm.fileExists(atPath: parent.path, isDirectory: &parentIsDir), parentIsDir.boolValue else { return nil }
            guard let realParent = realPath(parent.path) else { return nil }
            resolved = (realParent as NSString).appendingPathComponent(url.lastPathComponent)
        }
        guard resolved == path else { return nil }
        guard let root = realPath(folder.path) else { return nil }
        guard resolved.lowercased().hasPrefix(root.lowercased() + "/") else { return nil }
        let inner = resolved.dropFirst(root.count + 1).split(separator: "/").map { $0.lowercased() }
        guard !inner.contains(where: { controlNames.contains($0) }) else { return nil }
        return resolved
    }
}

/// "switch to Haiku", "use sonnet", "change the model to opus": the model asked for, if any.
/// Only an explicit request counts; a passing mention ("we could use Sonnet") does not.
public enum ModelSwitch {
    public static func requested(in text: String) -> String? {
        let said = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let named = "(haiku|hiku|sonnet|sonet|opus)\\b"
        let patterns = [
            "\\b(?:switch|change|set|go)\\b(?:\\s+\\w+){0,4}?\\s+to\\s+(?:the\\s+)?\(named)",
            "^(?:please\\s+)?use\\s+(?:the\\s+)?\(named)",
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: said, range: NSRange(said.startIndex..., in: said)),
                  let r = Range(m.range(at: 1), in: said) else { continue }
            let word = String(said[r])
            return word.hasPrefix("h") ? "haiku" : word.hasPrefix("s") ? "sonnet" : "opus"
        }
        return nil
    }
}

/// Finds the `claude` command for an app that does not get the shell's PATH.
public enum ClaudeLocator {
    public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var dirs = (environment["PATH"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        dirs += [home.appendingPathComponent(".local/bin"), home.appendingPathComponent(".claude/local")]
        dirs += ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) }
        for dir in dirs {
            let candidate = dir.appendingPathComponent("claude")
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }
}

/// The last few hundred bytes of a child's stderr, so a failed start can say why.
final class StderrTail: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ chunk: Data) {
        lock.lock(); defer { lock.unlock() }
        data.append(chunk)
        if data.count > 400 { data = data.suffix(400) }
    }
    var text: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

````

### `Sources/NovaClaudeConnector/PersonalMemory.swift`

````swift
import Foundation
import NovaCore

/// A task on record in your personal memory (`~/.claude/personal-memory/pm.py`).
public struct MemoryTask: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var session: String
    public var project: String
    public var state: String
    public var blocker: String
    public var evidence: String
    public var approval: String
    public var updated: String

    /// "needs_verification" reads as "needs checking".
    public var stateLabel: String {
        switch state {
        case "needs_verification": return "needs checking"
        case "on_hold": return "on hold"
        default: return state.replacingOccurrences(of: "_", with: " ")
        }
    }
}

/// A note Nova can recall (active notes only).
public struct MemoryNote: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var text: String
}

public struct MemoryPrivacy: Codable, Equatable, Sendable {
    public struct Counts: Codable, Equatable, Sendable {
        public var active: Int?
        public var tasksOpen: Int?
        public var tasksOnHold: Int?
        public var forgotten: Int?
        public var superseded: Int?
    }
    public var folder: String?
    public var notes: Counts?
    public var recallPaused: Bool?
    public var network: String?
}

/// Nova's connection to your personal memory and task list. It runs the local `pm.py` with an
/// argument list (never a shell) and nothing goes over the network. Nova reads your tasks; the
/// only change it makes is the one pm.py asks for at launch (`task recover`: a task left
/// "running" by a crash becomes "needs checking"), and never from probe or snapshot runs.
@MainActor
public final class PersonalMemory: ObservableObject {
    @Published public private(set) var tasks: [MemoryTask] = []
    @Published public private(set) var privacy: MemoryPrivacy?
    @Published public private(set) var isAvailable = false
    @Published public private(set) var lastError: String?
    @Published public private(set) var notes: [MemoryNote] = []
    /// The note you forgot last, for Undo (pm.py keeps it 24 h).
    @Published public private(set) var lastForgotten: MemoryNote?

    public let script: URL
    public let python: URL
    private var timer: Timer?
    /// Extra environment for pm.py (tests point PM_ROOT at a scratch store).
    private let environment: [String: String]

    public nonisolated static var defaultScript: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/personal-memory/pm.py")
    }

    public init(script: URL = PersonalMemory.defaultScript, python: URL = URL(fileURLWithPath: "/usr/bin/python3"), environment: [String: String] = [:]) {
        self.script = script
        self.python = python
        self.environment = environment
        isAvailable = FileManager.default.fileExists(atPath: script.path)
    }

    /// Tasks Nova shows. On-hold tasks stay out of sight until you name them, so a parked task
    /// never nags.
    public var visibleTasks: [MemoryTask] { tasks.filter { $0.state != "on_hold" } }
    public var onHoldCount: Int { tasks.filter { $0.state == "on_hold" }.count }

    /// The task recorded for a Claude session, matched by its id (pm.py may keep a short prefix).
    public func task(forSession id: String?) -> MemoryTask? {
        guard let id, !id.isEmpty else { return nil }
        return visibleTasks.first { !$0.session.isEmpty && (id.hasPrefix($0.session) || $0.session.hasPrefix(id)) }
    }

    /// `recover` only from the real app launch.
    public func start(recover: Bool) {
        guard isAvailable else { return }
        Task {
            if recover { _ = await run(["task", "recover"]) }
            await refresh()
        }
        // Tasks change slowly; a look every 30 s costs one short python run.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public func refresh() async {
        guard isAvailable else { return }
        if let data = await run(["task", "list", "--json"]) {
            let next = Self.decodeTasks(data)
            if next != tasks { tasks = next }
        }
        if let data = await run(["list", "--json"]), let list = try? JSONDecoder().decode([MemoryNote].self, from: data), list != notes {
            notes = list
        }
        if let data = await run(["privacy", "--json"]), let p = try? JSONCoding.decoder.decode(MemoryPrivacy.self, from: data), p != privacy {
            privacy = p
        }
    }

    /// Notes that match some words (active notes only), for showing what Nova knows.
    public func search(_ words: String) async -> [String] {
        guard isAvailable, let data = await run(["search"] + words.split(separator: " ").map(String.init) + ["--json"]),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows.compactMap { $0["text"] as? String }
    }

    // MARK: Your controls (every change goes through pm.py; nothing is deleted outright)

    /// Saves a note. Returns its id.
    @discardableResult
    public func remember(_ text: String, tag: String? = nil) async -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let out = await run(["add", clean] + (tag.map { ["--tag", $0] } ?? []))
        await refresh()
        return out.flatMap { Self.firstID(in: String(decoding: $0, as: UTF8.self)) }
    }

    /// Replaces a note's text; pm.py keeps the old one as superseded.
    public func correct(_ id: String, to text: String) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        _ = await run(["correct", id, clean])
        await refresh()
    }

    /// Takes a note out of recall at once; Undo within 24 h. It is not deleted.
    public func forget(_ note: MemoryNote) async {
        guard await run(["forget", note.id]) != nil else { return }
        lastForgotten = note
        await refresh()
    }

    public func undoForget() async {
        guard let note = lastForgotten else { return }
        _ = await run(["restore", note.id])
        lastForgotten = nil
        await refresh()
    }

    /// Records that work on a task is under way.
    public func markRunning(_ task: MemoryTask) async {
        guard task.state != "running", task.state != "on_hold", task.state != "done" else { return }
        _ = await run(["task", "update", task.id, "--state", "running"])
        await refresh()
    }

    /// Adds a task for work Nova started, and returns its id. pm.py can set a task's session only
    /// when the task is created, so Nova adds it once the session id is known.
    @discardableResult
    public func addTask(title: String, project: String, session: String?) async -> String? {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAvailable, !clean.isEmpty else { return nil }
        let out = await run(["task", "add", clean, "--project", project] + (session.map { ["--session", $0] } ?? []))
        await refresh()
        return out.flatMap { Self.taskID(in: String(decoding: $0, as: UTF8.self)) }
    }

    /// Moves a task Nova is tracking to a new state. `blocker` is cleared unless given, so a task that
    /// was waiting for approval does not keep saying so after it runs again. Never `done`: that needs
    /// your click and proof (see `complete`).
    public func track(_ id: String, state: String, blocker: String = "", evidence: String? = nil) async {
        guard isAvailable, state != "done" else { return }
        var args = ["task", "update", id, "--state", state, "--blocker", blocker]
        if let evidence, !evidence.isEmpty { args += ["--evidence", String(evidence.prefix(300))] }
        _ = await run(args)
        await refresh()
    }

    static func taskID(in text: String) -> String? {
        text.range(of: "t-[0-9a-f]{4,}", options: .regularExpression).map { String(text[$0]) }
    }

    /// Marks a task done with its evidence. Only ever called from your click.
    public func complete(_ task: MemoryTask, evidence: String) async {
        let proof = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !proof.isEmpty else { return } // pm.py would record it as needs checking; Nova never asks without proof
        _ = await run(["task", "done", task.id, "--evidence", proof])
        await refresh()
    }

    static func firstID(in text: String) -> String? {
        text.range(of: "[0-9]{8}-[0-9]{6}-[0-9a-f]{4}", options: .regularExpression).map { String(text[$0]) }
    }

    private func run(_ args: [String]) async -> Data? {
        let r = await ProcessRunner.run(python, [script.path] + args, timeout: 10, environment: environment)
        guard r.ok else {
            lastError = r.err.isEmpty ? "pm.py \(args.first ?? "") failed" : String(r.err.prefix(200))
            return nil
        }
        lastError = nil
        return Data(r.out.utf8)
    }

    public nonisolated static func decodeTasks(_ data: Data) -> [MemoryTask] {
        (try? JSONDecoder().decode([MemoryTask].self, from: data)) ?? []
    }
}

````

### `Sources/NovaClaudeConnector/Transcript.swift`

````swift
import Foundation
import NovaCore

/// Observer mode: Nova reads a Claude Code session's transcript
/// (`~/.claude/projects/<folder>/<session id>.jsonl`) to show what the session is doing. It is
/// strictly read-only. Reading a transcript gives no control over the session: Nova cannot
/// answer its permission prompts or type into it. The transcript format is internal to Claude
/// Code, so the parser takes only the fields it knows and skips anything else.
public enum TranscriptLocator {
    public static var projectsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
    }

    public static func find(session: String, root: URL = projectsRoot) -> URL? {
        guard isSafeID(session) else { return nil }
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        for folder in folders {
            let candidate = folder.appendingPathComponent("\(session).jsonl")
            if fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    /// Session ids are UUIDs; anything else is refused so an id can never walk out of the folder.
    static func isSafeID(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isHexDigit || $0 == "-" }
    }
}

/// What Nova takes from one transcript line.
public enum TranscriptEvent: Equatable, Sendable {
    case title(String)
    case context(cwd: String?, branch: String?)
    case toolUse(id: String, name: String, summary: String)
    case toolResult(id: String, isError: Bool)
    case plan(PlanUpdate)
    case assistantText(String)
    /// You asked for something: typed, queued while Claude worked, or spoken (`viaVoice`).
    case prompt(text: String, viaVoice: Bool, at: Date?)
    /// The moment Claude Code actually received a spoken utterance (parlar delivers it at a hook).
    case voiceDelivered(text: String, at: Date?)
    /// Claude spoke through parlar's say tool.
    case said(text: String, at: Date?)
    /// The text a tool returned (the first part), for test results and errors.
    case toolOutput(id: String, text: String)
    /// Claude finished its turn (the Stop hook ran).
    case turnEnded(at: Date?)
}

/// One call to a plan tool: the desktop app's `update_plan`, or Claude Code's `TodoWrite`.
public struct PlanUpdate: Equatable, Sendable {
    public var items: [PlanStep]?
    public var advance = false
    public var done: [Int] = []
    public var start: Int?

    public init(items: [PlanStep]? = nil, advance: Bool = false, done: [Int] = [], start: Int? = nil) {
        self.items = items
        self.advance = advance
        self.done = done
        self.start = start
    }

    /// Applies this update to the current steps. `items` replaces the list; `advance`, `done`
    /// and `start` move it along (1-based indexes for done and start).
    public func applied(to previous: [PlanStep]) -> [PlanStep] {
        if let items { return items }
        var list = previous
        func finish(_ i: Int) { if list.indices.contains(i) { list[i].status = .completed } }
        if advance {
            if let current = list.firstIndex(where: { $0.status == .inProgress }) { finish(current) }
            if let next = list.firstIndex(where: { $0.status == .pending }) { list[next].status = .inProgress }
        }
        for n in done { finish(n - 1) }
        if let start, list.indices.contains(start - 1) { list[start - 1].status = .inProgress }
        return list
    }
}

public enum TranscriptParser {
    public static func parse(line: String) -> [TranscriptEvent] {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var events: [TranscriptEvent] = []
        let type = object["type"] as? String

        let at = (object["timestamp"] as? String).flatMap(parseDate)
        if type == "system", object["subtype"] as? String == "stop_hook_summary" { return [.turnEnded(at: at)] }
        if type == "attachment", let a = object["attachment"] as? [String: Any] {
            switch a["type"] as? String {
            case "hook_additional_context":
                // parlar hands a spoken line over as "[voice u12] what was said (Reply out loud …)".
                let lines = (a["content"] as? [String]) ?? []
                return lines.compactMap { line in
                    guard let text = voiceText(line) else { return nil }
                    return .voiceDelivered(text: text, at: at)
                }
            case "queued_command":
                guard let prompt = a["prompt"] as? String, !prompt.hasPrefix("<"),
                      (a["origin"] as? [String: Any])?["kind"] as? String == "human" else { return [] }
                return [.prompt(text: prompt, viaVoice: false, at: at)]
            default:
                return []
            }
        }
        if type == "custom-title", let title = object["customTitle"] as? String, !title.isEmpty {
            return [.title(title)]
        }
        if let cwd = object["cwd"] as? String {
            events.append(.context(cwd: cwd, branch: object["gitBranch"] as? String))
        }
        // A typed prompt: a plain user message that is not tooling or a system note.
        if type == "user", object["isMeta"] as? Bool != true, let message = object["message"] as? [String: Any] {
            let content = message["content"]
            let text = (content as? String) ?? ((content as? [[String: Any]])?.first(where: { $0["type"] as? String == "text" })?["text"] as? String)
            // parlar waking an idle session: a task notification carrying the spoken line.
            if let text, text.contains("spoke to you by voice"), let spoken = voiceText(text) {
                return [.voiceDelivered(text: spoken, at: at)]
            }
            if let text, !text.isEmpty, !text.hasPrefix("<"), !(content is [[String: Any]] && ((content as? [[String: Any]]) ?? []).contains { $0["type"] as? String == "tool_result" }) {
                if let spoken = voiceText(text) { events.append(.prompt(text: spoken, viaVoice: true, at: at)) } else { events.append(.prompt(text: text, viaVoice: false, at: at)) }
            }
        }
        guard type == "assistant" || type == "user",
              let message = object["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]] else { return events }

        for block in content {
            switch block["type"] as? String {
            case "tool_use":
                guard let id = block["id"] as? String, let name = block["name"] as? String else { continue }
                let input = block["input"] as? [String: Any] ?? [:]
                events.append(.toolUse(id: id, name: displayName(name), summary: summary(name: name, input: input)))
                if displayName(name) == "say", let spoken = input["text"] as? String { events.append(.said(text: spoken, at: at)) }
                if let plan = planUpdate(name: name, input: input) { events.append(.plan(plan)) }
            case "tool_result":
                guard let id = block["tool_use_id"] as? String else { continue }
                events.append(.toolResult(id: id, isError: block["is_error"] as? Bool ?? false))
                let output = (block["content"] as? String) ?? ((block["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? "")
                if !output.isEmpty { events.append(.toolOutput(id: id, text: String(output.suffix(600)))) }
            case "text" where type == "assistant":
                if let text = block["text"] as? String, !text.isEmpty { events.append(.assistantText(text)) }
            default:
                continue
            }
        }
        return events
    }

    nonisolated(unsafe) static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) static let isoPlain = ISO8601DateFormatter()

    static func parseDate(_ s: String) -> Date? { isoFractional.date(from: s) ?? isoPlain.date(from: s) }

    /// The spoken line in parlar's hand-over text, wherever "[voice uN]" appears:
    /// "[voice u12] okay what next (Reply out loud …)" or, when parlar wakes an idle session,
    /// "…The user spoke to you by voice: [voice u203] Can you … ?\n(heard: …)" → the words only.
    public static func voiceText(_ line: String) -> String? {
        guard let open = line.range(of: "[voice"), let close = line.range(of: "]", range: open.upperBound..<line.endIndex) else { return nil }
        var text = String(line[close.upperBound...])
        if let end = text.firstIndex(of: "\n") { text = String(text[..<end]) }
        for marker in [" (Reply out loud", " (heard:"] {
            if let note = text.range(of: marker) { text = String(text[..<note.lowerBound]) }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// `mcp__server__tool` reads as `tool`.
    public static func displayName(_ name: String) -> String {
        guard name.hasPrefix("mcp__") else { return name }
        return name.components(separatedBy: "__").last ?? name
    }

    /// A short label for a tool call: what it touched, never its full input.
    static func summary(name: String, input: [String: Any]) -> String {
        if let description = input["description"] as? String, !description.isEmpty { return String(description.prefix(80)) }
        if let path = (input["file_path"] ?? input["notebook_path"] ?? input["path"]) as? String { return (path as NSString).lastPathComponent }
        if let pattern = input["pattern"] as? String { return String(pattern.prefix(60)) }
        if let skill = input["skill"] as? String { return skill }
        return displayName(name)
    }

    static func planUpdate(name: String, input: [String: Any]) -> PlanUpdate? {
        if name == "TodoWrite", let todos = input["todos"] as? [[String: Any]] {
            return PlanUpdate(items: steps(todos))
        }
        guard name.hasSuffix("update_plan") else { return nil }
        return PlanUpdate(
            items: (input["items"] as? [[String: Any]]).map(steps),
            advance: input["advance"] as? Bool ?? false,
            done: input["done"] as? [Int] ?? [],
            start: input["start"] as? Int
        )
    }

    static func steps(_ raw: [[String: Any]]) -> [PlanStep] {
        raw.compactMap { item in
            guard let content = item["content"] as? String else { return nil }
            let status = PlanStep.Status(rawValue: item["status"] as? String ?? "pending") ?? .pending
            return PlanStep(content: content, status: status)
        }
    }
}

/// Reads lines appended to a transcript since the last call. The first read starts near the
/// end (the last 256 KB), so opening a long session does not parse its whole history.
public final class TranscriptTailer {
    public let url: URL
    private var offset: UInt64?
    private var carry = Data()

    public static let initialWindow: UInt64 = 256 * 1024

    public init(url: URL) {
        self.url = url
    }

    public func readNewLines() -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        var start: UInt64
        var skipFirst = false
        if let offset {
            start = offset
            if size < offset { start = 0; carry.removeAll() } // truncated or replaced
        } else {
            start = size > Self.initialWindow ? size - Self.initialWindow : 0
            skipFirst = start > 0 // the window may begin mid-line
        }
        guard size > start else { offset = size; return [] }
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        offset = start + UInt64(data.count)

        var buffer = carry + data
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            if skipFirst { skipFirst = false; continue }
            if !line.isEmpty { lines.append(line) }
        }
        carry = buffer
        return lines
    }
}

````

### `Sources/NovaCompanionUI/CompanionFace.swift`

````swift
import NovaCore
import NovaEmotion
import SwiftUI

/// How the face looks for a mood and a voice phase. Pure, so it is tested without drawing.
public struct FaceExpression: Equatable, Sendable {
    /// 0 closed … 1 wide open.
    public var eyeOpen: Double
    /// Where the eyes look, -1…1 on each axis (positive: right, up).
    public var lookX: Double
    public var lookY: Double
    /// Mouth shape: positive smiles, negative frowns.
    public var mouthCurve: Double
    /// Shows a small orbiting spark while Claude works.
    public var isThinking: Bool

    public static func make(mood: Mood, phase: VoicePhase) -> FaceExpression {
        let strength = 0.4 + mood.intensity * 0.6
        var e = FaceExpression(eyeOpen: 0.8, lookX: 0, lookY: 0, mouthCurve: 0.25, isThinking: false)
        switch mood.emotion {
        case "happy", "excited", "playful", "warm":
            e.mouthCurve = 0.55 * strength + 0.2
            e.eyeOpen = 0.7
        case "concerned", "apologetic", "sad":
            e.mouthCurve = -0.35 * strength
            e.eyeOpen = 0.75
        case "serious", "focused":
            e.mouthCurve = 0.02
            e.eyeOpen = 0.65
        default:
            break
        }
        switch phase {
        case .listening, .interrupting:
            e.eyeOpen = 1
        case .working, .connecting:
            e.lookX = 0.45
            e.lookY = 0.5
            e.isThinking = true
        case .stopped, .unavailable:
            e.eyeOpen = min(e.eyeOpen, 0.35)
        default:
            break
        }
        return e
    }
}

/// Nova's face: a small teal glass head with eyes that blink and look, and a mouth that moves
/// with Claude's voice. Animates only while a conversation is on; otherwise it is a still image.
public struct CompanionFace: View {
    var mood: Mood
    var phase: VoicePhase
    /// Claude's speaking level, 0…1, for the mouth.
    var voiceLevel: Double
    var accent: Color
    var size: CGFloat
    /// System setting: with Reduce Motion on, the face holds still (its expression still changes).
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(mood: Mood, phase: VoicePhase, voiceLevel: Double, accent: Color, size: CGFloat) {
        self.mood = mood
        self.phase = phase
        self.voiceLevel = voiceLevel
        self.accent = accent
        self.size = size
    }

    public var body: some View {
        let isAnimating = phase.isLive && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !isAnimating)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let face = FaceExpression.make(mood: mood, phase: phase)
            Canvas { gc, box in
                draw(in: &gc, size: box, face: face, time: isAnimating ? t : 0)
            }
            .frame(width: size, height: size)
        }
        .accessibilityLabel("Nova, \(mood.emotion), \(phase.rawValue)")
    }

    private func draw(in gc: inout GraphicsContext, size box: CGSize, face: FaceExpression, time t: Double) {
        let s = min(box.width, box.height)
        // Breathing: a slow 2 % swell while live.
        let breathe = 1 + 0.02 * sin(t * 1.6)
        let headRect = CGRect(x: s * 0.06, y: s * 0.08, width: s * 0.88 * breathe, height: s * 0.82 * breathe)
        let head = Path(roundedRect: headRect, cornerRadius: s * 0.3, style: .continuous)
        gc.fill(head, with: .linearGradient(
            Gradient(colors: [accent.opacity(0.55), Color(red: 0.06, green: 0.31, blue: 0.35).opacity(0.9)]),
            startPoint: CGPoint(x: headRect.midX, y: headRect.minY), endPoint: CGPoint(x: headRect.midX, y: headRect.maxY)))
        gc.stroke(head, with: .color(.white.opacity(0.45)), lineWidth: max(1, s * 0.03))
        // Glass highlight across the top.
        let shine = Path(roundedRect: CGRect(x: headRect.minX + s * 0.12, y: headRect.minY + s * 0.06, width: headRect.width * 0.6, height: s * 0.12), cornerRadius: s * 0.06)
        gc.fill(shine, with: .color(.white.opacity(0.18)))

        // Blink: a quick close every few seconds.
        let blinkPhase = t.truncatingRemainder(dividingBy: 4.2)
        let blink = blinkPhase < 0.14 ? abs(blinkPhase - 0.07) / 0.07 : 1
        let open = max(0.08, face.eyeOpen * blink)
        let eyeW = s * 0.12, eyeH = s * 0.16 * open
        let lookX = face.lookX * s * 0.05, lookY = -face.lookY * s * 0.05
        for dx in [-0.17, 0.17] {
            let c = CGPoint(x: headRect.midX + dx * s + lookX, y: headRect.minY + headRect.height * 0.42 + lookY)
            gc.fill(Path(ellipseIn: CGRect(x: c.x - eyeW / 2, y: c.y - eyeH / 2, width: eyeW, height: eyeH)), with: .color(.white))
        }

        // Mouth: a curve that opens with Claude's voice.
        let mouthY = headRect.minY + headRect.height * 0.7
        let width = s * 0.3
        let openAmount = phase == .speaking ? min(1, voiceLevel * 1.4) : 0
        var mouth = Path()
        mouth.move(to: CGPoint(x: headRect.midX - width / 2, y: mouthY))
        mouth.addQuadCurve(to: CGPoint(x: headRect.midX + width / 2, y: mouthY),
                           control: CGPoint(x: headRect.midX, y: mouthY + s * 0.14 * face.mouthCurve + s * 0.16 * openAmount))
        if openAmount > 0.05 {
            mouth.addQuadCurve(to: CGPoint(x: headRect.midX - width / 2, y: mouthY),
                               control: CGPoint(x: headRect.midX, y: mouthY + s * 0.02))
            gc.fill(mouth, with: .color(.white.opacity(0.85)))
        } else {
            gc.stroke(mouth, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: max(1.2, s * 0.05), lineCap: .round))
        }

        // Thinking: a spark circling the head.
        if face.isThinking {
            let a = t * 3
            let r = s * 0.46
            let p = CGPoint(x: box.width / 2 + cos(a) * r, y: box.height / 2 + sin(a) * r)
            gc.fill(Path(ellipseIn: CGRect(x: p.x - s * 0.05, y: p.y - s * 0.05, width: s * 0.1, height: s * 0.1)), with: .color(accent))
        }
    }
}

````

### `Sources/NovaCompanionUI/CompanionModel.swift`

````swift
import Combine
import Foundation
import NovaActivityMonitor
import NovaClaudeConnector
import NovaConversation
import NovaCore
import NovaEmotion
import NovaPermissions
import NovaSessionManager
import NovaSettings
import NovaVoice
import SwiftUI

/// Everything the companion draws, gathered from the modules, plus the actions its controls run.
/// It holds no voice state of its own: parlar is the single source of truth.
@MainActor
public final class CompanionModel: ObservableObject {
    public let parlar: ParlarClient
    public let conversation: ConversationStore
    public let activity: ActivityMonitor
    public let sessions: SessionManager
    public let emotion: EmotionMonitor
    public let settings: NovaSettings
    public let permissions: PermissionCenter
    public let git: GitChangesMonitor
    public let managed: ManagedSession
    public let engine: EngineMonitor
    public let turns: TurnTracer
    /// One line per utterance step, for NovaBench and for finding lost speech (no words kept).
    public let events: UtteranceLog
    private var droppedID: String?
    /// When a live conversation stopped, and whether you stopped it in Nova (then it stays stopped).
    private var voiceStoppedAt: Date?
    private var voiceStoppedByUser = false
    private var voiceRestarts: [Date] = []
    private var gaveUpRestarting = false
    /// When Nova opened sessions of its own (for the cool-down and the hourly limit).
    private var autoOpens: [Date] = []
    /// The task Nova is tracking for the session it opened; `id` is set once pm.py has it.
    private var managedTask: (title: String, id: String?)?
    public let memory: PersonalMemory
    /// A task Claude's work just gave proof for: Nova offers to mark it done; you decide.
    @Published public private(set) var completionOffer: (task: MemoryTask, evidence: String)?
    /// Words parlar released while no session was listening: shown with a Resend button.
    @Published public private(set) var droppedSpeech: String?
    /// The speech doctor's last report (read-only), shown on request.
    @Published public private(set) var voiceHealth: VoiceHealth?
    @Published public var memoryDraft = ""
    @Published public var editingNoteID: String?
    @Published public var editDraft = ""
    /// Asks the app to show a folder picker for a new managed session.
    public var chooseFolder: () -> Void = {}
    @Published public var runDraft = ""

    public enum Tab: String, CaseIterable, Identifiable {
        case now = "Now", changes = "Changes", talk = "Talk", run = "Run"
        public var id: String { rawValue }
    }
    @Published public var tab: Tab = .now
    /// True while the pointer is over the pill: the size controls at its corner show.
    @Published public var isHoveringPill = false { didSet { if isHoveringPill { noteInteraction() } } }
    /// The size and screen point where a corner drag began (screen coordinates, so the
    /// panel moving while it resizes does not skew the drag).
    var resizeStart: (scale: Double, point: CGPoint)?
    private var didAutoStart = false
    // Housekeeping: when the details last mattered, whether the person closed them, and the voice-focus repair.
    private var lastInteraction = Date()
    private var lastUserClosed: Date?
    private var seenFailures = 0
    private var lastFocusAttempt: Date?
    private var rememberedFocus: String?
    private var housekeeper: Timer?

    @Published public var isExpanded = false
    /// The composer's text. Kept here: the command line tools lack SwiftUI's @State macro.
    @Published public var draft = ""
    /// The level meter has its own small state: a change redraws only the dots, never the whole
    /// companion (at 15 times a second that was most of Nova's CPU during a conversation).
    public let meter = LevelMeter()
    public var levels: [Double] { meter.levels }
    @Published public private(set) var status: String?
    /// A short notice under the pill (parlard stopped or came back, a mic problem); clears itself.
    @Published public private(set) var toast: String?
    @Published public private(set) var devices = AudioDevices()
    private var toastWork: DispatchWorkItem?
    private var wasLive = false
    private var wasUnavailable = false

    private var bag = Set<AnyCancellable>()
    /// Meter state: the newest level parlard sent, and the level drawn now, which falls off
    /// smoothly when parlard goes quiet (it sends nothing below 1 %).
    private var latestLevel = 0.0
    private var shownLevel = 0.0
    private var meterTimer: Timer?

    /// Probe, snapshot and measuring runs: Nova watches but never acts. It does not start voice,
    /// move voice focus, change task states or save the conversation.
    public let isReadOnly: Bool

    public init(
        isReadOnly: Bool = false,
        parlar: ParlarClient, conversation: ConversationStore, activity: ActivityMonitor, sessions: SessionManager,
        emotion: EmotionMonitor, settings: NovaSettings, permissions: PermissionCenter, git: GitChangesMonitor, managed: ManagedSession, engine: EngineMonitor, turns: TurnTracer, memory: PersonalMemory,
        events: UtteranceLog? = nil
    ) {
        self.events = events ?? UtteranceLog()
        self.isReadOnly = isReadOnly
        self.engine = engine
        self.turns = turns
        self.memory = memory
        self.git = git
        self.managed = managed
        self.parlar = parlar
        self.conversation = conversation
        self.activity = activity
        self.sessions = sessions
        self.emotion = emotion
        self.settings = settings
        self.permissions = permissions

        // Redraw when any module changes.
        for publisher in [
            parlar.objectWillChange.eraseToAnyPublisher(), conversation.objectWillChange.eraseToAnyPublisher(),
            activity.objectWillChange.eraseToAnyPublisher(), sessions.objectWillChange.eraseToAnyPublisher(),
            emotion.objectWillChange.eraseToAnyPublisher(), settings.objectWillChange.eraseToAnyPublisher(),
            permissions.objectWillChange.eraseToAnyPublisher(), git.objectWillChange.eraseToAnyPublisher(),
            managed.objectWillChange.eraseToAnyPublisher(), engine.objectWillChange.eraseToAnyPublisher(),
        ] {
            publisher.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        }
        parlar.events.sink { [weak self] event in self?.receive(event) }.store(in: &bag)
        // Timing and instant answers use every event with its arrival time.
        parlar.timedEvents.sink { [weak self] pair in self?.hear(pair.0, at: pair.1) }.store(in: &bag)
        activity.timeline.sink { [weak self] event in
            #if NOVA_FAULTS
            if Faults.on(.claudeDisconnect) { return }
            #endif
            switch event {
            case let .voiceDelivered(_, at):
                self?.turns.delivered(at: at ?? Date())
                self?.events.delivered(at: at ?? Date())
                #if NOVA_FAULTS
                if Faults.on(.duplicateDelivery) { self?.events.delivered(at: at ?? Date()) }
                #endif
            case let .said(_, at):
                self?.turns.said(at: at ?? Date())
                self?.events.replied(at: at ?? Date())
            default: break
            }
        }.store(in: &bag)
        turns.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        memory.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        managed.onSessionStarted = { [weak self] id in self?.managedSessionStarted(id) }
        managed.onRunEnded = { [weak self] end in self?.managedRunEnded(end) }
        // Verified task events: work started in the task's session moves it to running; passing
        // tests offer "Mark done" with the result as proof. Nothing is marked done on its own.
        activity.$milestones.compactMap(\.last).removeDuplicates().sink { [weak self] m in self?.taskEvent(m) }.store(in: &bag)
        // Notices worth a look: anything parlard flags, and parlard stopping or coming back.
        parlar.$notice.compactMap { $0 }.removeDuplicates().sink { [weak self] text in self?.show(toast: text) }.store(in: &bag)
        parlar.$phase.removeDuplicates().sink { [weak self] p in self?.noticePhase(p) }.store(in: &bag)
        // Keep or drop the saved conversation as the setting changes.
        settings.$keepHistory.removeDuplicates().filter { _ in !isReadOnly }.sink { [weak conversation] keep in
            conversation?.storeURL = keep ? ConversationStore.defaultStoreURL : nil
        }.store(in: &bag)
        // The polled state counts too, for a conversation already on when Nova starts.
        parlar.$phase.removeDuplicates().sink { [weak self] p in p.isLive ? self?.startMeter() : self?.stopMeter() }.store(in: &bag)
        // Follow the session that has voice focus.
        parlar.$sessions.sink { [weak self] list in
            guard let self, self.settings.followFocusedSession else { return }
            self.activity.track(session: list.first(where: \.focused)?.session)
        }.store(in: &bag)
        // Changes follow the session's folder, and refresh a second after a tool that can change
        // files finishes (the mod refreshed after Edit, Write, NotebookEdit and Bash).
        activity.$cwd.removeDuplicates().sink { [weak self] cwd in self?.git.follow(cwd) }.store(in: &bag)
        activity.$tools
            .map { tools in tools.filter { Self.fileTools.contains($0.name) && $0.status != .running }.map(\.id) }
            .removeDuplicates()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in Task { await self?.git.refresh() } }
            .store(in: &bag)
        // Auto-start: once parlard first answers, start talking to the focused session.
        parlar.$sessions.sink { [weak self] list in
            guard let self, !self.isReadOnly, !self.didAutoStart, self.settings.autoStartVoice, !list.isEmpty else { return }
            self.didAutoStart = true
            if !self.parlar.active { self.toggleVoice() }
        }.store(in: &bag)
        // A newly failed tool opens the details once, unless the person just closed them.
        activity.$tools.map { tools in tools.filter { $0.status == .failed }.count }.removeDuplicates().dropFirst().sink { [weak self] count in
            guard let self else { return }
            let new = max(0, count - self.seenFailures)
            self.seenFailures = count
            guard self.settings.autoExpandOnFailure, !self.settings.miniMode else { return }
            let closedAgo = self.lastUserClosed.map { Date().timeIntervalSince($0) }
            if PanelRules.shouldExpand(isExpanded: self.isExpanded, newFailures: new, secondsSinceUserClosed: closedAgo) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { self.isExpanded = true }
                self.noteInteraction()
            }
        }.store(in: &bag)
        // Repair a live conversation that has no focused session, as soon as the list changes.
        parlar.$sessions.sink { [weak self] _ in self?.refocusIfNeeded() }.store(in: &bag)
        // A slow tick for the rest: fold the details away after a quiet spell, retry a refocus.
        housekeeper = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.housekeep() }
        }
    }

    /// Marks that the person (or a tool) just used the panel, so it will not fold away yet.
    public func noteInteraction() { lastInteraction = Date() }

    /// Opens or closes the details for the person. Closing it by hand pauses automatic opening for a while.
    /// In the mini pill there is no room for details, so opening them switches to the full pill
    /// first (the click used to set a state the mini pill never showed, so it did nothing).
    public func toggleDetails() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            if settings.miniMode {
                settings.miniMode = false
                isExpanded = true
            } else {
                isExpanded.toggle()
            }
        }
        if !isExpanded { lastUserClosed = Date() }
        noteInteraction()
    }

    /// Switches between the full pill and the shorter one-line pill. Going mini folds the details away.
    public func toggleMini() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            settings.miniMode.toggle()
            if settings.miniMode { isExpanded = false }
        }
    }

    func housekeep(now: Date = Date()) {
        refocusIfNeeded(now)
        guard settings.autoCollapse else { return }
        let lastTool = activity.tools.last?.at ?? .distantPast
        let idle = now.timeIntervalSince(max(lastInteraction, lastTool))
        let busy = activity.tools.contains { $0.status == .running }
        if PanelRules.shouldCollapse(isExpanded: isExpanded, secondsIdle: idle, isHovering: isHoveringPill, isBusy: busy) {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { isExpanded = false }
        }
    }

    /// parlard drops what it hears when no session holds voice focus. If a conversation is on and nobody
    /// has focus, give it back to the session that had it (or the only one attached). Never steals focus.
    func refocusIfNeeded(_ now: Date = Date()) {
        let list = parlar.sessions
        let focusedID = list.first(where: \.focused)?.session
        if let focusedID { rememberedFocus = focusedID }
        guard settings.autoRefocus, !isReadOnly else { return }
        guard let id = FocusRules.sessionToFocus(
            ids: list.compactMap(\.session), focusedID: focusedID, remembered: rememberedFocus,
            isLive: parlar.phase.isLive, secondsSinceAttempt: lastFocusAttempt.map { now.timeIntervalSince($0) }
        ) else { return }
        lastFocusAttempt = now
        // Logged so a real repair can be confirmed later: log show --predicate 'subsystem == "dev.nova.app"'
        NovaLog.voice.notice("voice focus was lost during a conversation; restoring it to \(id, privacy: .public)")
        Task {
            await parlar.focus(id)
            await parlar.refreshState()
            show(toast: "Voice focus restored.", for: 3)
        }
    }

    /// Every parlar event with its arrival time: the turn tracer, and an instant answer when you
    /// ask how the work is going (Claude still gets your words; Nova just answers first).
    func hear(_ event: ParlarEvent, at: Date) {
        turns.ingest(event, at: at)
        guard case let .caption(c) = event, c.who == "user", !c.partial else { return }
        let id = events.captured(text: c.text, at: at)
        #if NOVA_FAULTS
        if Faults.on(.restart) { exit(75) }
        #endif
        guard !c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if Intent.of(c.text) == .statusQuestion { answerStatus() }
        checkDelivered(c.text, id: id)
        considerNewSession(c.text)
    }

    /// New work spoken while the current session is busy gets a session of its own, tracked in your task
    /// list. Strict on purpose (see `NewWorkRule`): starting a session is real work. parlar still hands
    /// your words to the focused session, which Nova cannot stop; the new session is the one tracked here.
    func considerNewSession(_ text: String, now: Date = Date()) {
        guard !isReadOnly else { return }
        let folder = parlar.focusedSession.map { URL(fileURLWithPath: $0.cwd) }
        autoOpens.removeAll { now.timeIntervalSince($0) > 3600 }
        let decision = NewWorkRule.decide(
            text: text, enabled: settings.autoNewSession && managed.claudeBinary != nil, focusedIsBusy: activity.isWorking,
            managedRunning: managed.isRunning, hasFolder: folder != nil,
            secondsSinceLast: autoOpens.last.map { now.timeIntervalSince($0) }, opensThisHour: autoOpens.count)
        guard case let .open(title, request) = decision, let folder else { return }
        autoOpens.append(now)
        managedTask = (title, nil)
        NovaLog.voice.notice("opening a new session for new work")
        managed.startNew(in: folder, prompt: request)
        let said = "Opened a new session for: \(title)"
        conversation.addNova(said)
        show(toast: said, for: 6)
    }

    func managedSessionStarted(_ sessionID: String) {
        guard !isReadOnly, let work = managedTask else { return }
        Task {
            if let id = work.id {
                await memory.track(id, state: "running")
            } else if let id = await memory.addTask(title: work.title, project: managed.folder?.lastPathComponent ?? "", session: sessionID) {
                managedTask?.id = id
                await memory.track(id, state: "running")
            }
        }
    }

    /// Every state change goes to pm.py. Finished work is "needs checking" with Claude's own words as the
    /// note, never "done": done needs your click and proof.
    func managedRunEnded(_ end: ManagedSession.RunEnd) {
        guard !isReadOnly, let work = managedTask else { return }
        let state: String, blocker: String
        var evidence = ""
        if !end.denials.isEmpty {
            (state, blocker) = ("blocked", "waiting for your approval of \(end.denials.count) call\(end.denials.count == 1 ? "" : "s") in Nova")
        } else if end.status == 0 {
            let said = end.lastText.map { StatusAnswer.firstSentence($0) } ?? ""
            (state, blocker) = ("needs_verification", "")
            evidence = "Claude session \(end.sessionID?.prefix(8) ?? "?") finished" + (said.isEmpty ? "." : ": \(said)")
            conversation.addNova("The new session finished “\(work.title)”." + (said.isEmpty ? "" : " \(said)"))
        } else if end.status == 15 {
            (state, blocker) = ("cancelled", "")
        } else {
            (state, blocker) = ("failed", "Claude Code exited with code \(end.status)")
            conversation.addNova("The new session for “\(work.title)” stopped with an error.")
        }
        if state != "blocked" { managedTask = nil }
        let project = managed.folder?.lastPathComponent ?? ""
        Task {
            var id = work.id
            if id == nil { id = await memory.addTask(title: work.title, project: project, session: end.sessionID) } // never started
            if let id { await memory.track(id, state: state, blocker: blocker, evidence: evidence) }
        }
    }

    /// parlard drops what it hears when no session has voice focus, and says nothing. Check the
    /// real state right after a finished turn; if nobody was listening, say so and offer a resend.
    func checkDelivered(_ text: String, id: String? = nil) {
        Task {
            let known = await parlar.refreshState()
            if let id { events.routed(id, session: parlar.focusedSession?.session, known: known) }
            guard known, parlar.focusedSession == nil, !parlar.sessions.isEmpty else { return }
            droppedID = id
            droppedSpeech = text
            NovaLog.voice.notice("an utterance was released with no session in focus")
        }
    }

    /// Puts focus back and sends your exact words once. Duplicate-safe: the offer is cleared first.
    public func resendDropped() {
        guard let text = droppedSpeech else { return }
        droppedSpeech = nil
        Task {
            let target = parlar.lastFocusedSession ?? (parlar.sessions.count == 1 ? parlar.sessions[0].session : nil)
            guard let target else { show(toast: "Pick a session in Session ▾ first, then say it again.", for: 6); return }
            await parlar.focus(target)
            let ok = await parlar.send(text: text)
            if ok, let id = droppedID { events.resent(id, session: target) }
            droppedID = nil
            show(toast: ok ? "Sent again: “\(text.prefix(50))”" : "Could not resend. Say it again, please.", for: 5)
        }
    }

    public func dismissDropped() { droppedSpeech = nil }

    public func checkVoiceHealth() {
        Task { voiceHealth = await VoiceHealth.run() }
    }

    func taskEvent(_ m: Milestone) {
        guard !isReadOnly, let task = memory.task(forSession: parlar.focusedSession?.session ?? activity.sessionID) else { return }
        switch m.kind {
        case .started, .delivered, .testsStarted, .editing:
            Task { await memory.markRunning(task) }
        case .testsPassed:
            let time = DateFormatter.localizedString(from: m.at, dateStyle: .none, timeStyle: .short)
            completionOffer = (task, "\(m.text) (Claude session \(activity.sessionID?.prefix(8) ?? "?"), \(time))")
        case .testsFailed, .failed:
            if completionOffer?.task.id == task.id { completionOffer = nil } // proof no longer holds
        default:
            break
        }
    }

    public func acceptCompletion() {
        guard let offer = completionOffer else { return }
        completionOffer = nil
        Task { await memory.complete(offer.task, evidence: offer.evidence) }
    }

    public func dismissCompletion() { completionOffer = nil }

    public func answerStatus() {
        let plan = activity.plan
        let step = activity.currentStep
        let number = step.flatMap { s in plan.firstIndex(where: { $0.id == s.id }).map { $0 + 1 } }
        var answer = StatusAnswer.compose(isWorking: activity.isWorking, currentStep: step?.content, stepNumber: number,
                                          stepCount: plan.count, latest: activity.latestMilestone, lastReply: activity.lastReply)
        // The task on record for this session, from your personal memory.
        if let task = memory.task(forSession: parlar.focusedSession?.session) {
            answer += " On your list: \(task.title) (\(task.stateLabel))."
        }
        conversation.addNova(answer)
        show(toast: answer, for: 8)
    }

    func receive(_ event: ParlarEvent) {
        conversation.apply(event)
        if case let .levels(user, agent) = event {
            latestLevel = parlar.phase == .speaking ? agent : max(user, agent)
            if parlar.phase.isLive, latestLevel >= Self.noiseGate { startMeter() } // wake a sleeping meter
        } else if case let .phase(p, _, _) = event {
            p.isLive ? startMeter() : stopMeter()
        }
    }

    /// The meter ticks at 15 Hz while a conversation is on and stops otherwise, so it costs
    /// nothing at rest. Each tick the newest level enters on the right and the matrix scrolls
    /// left like a waveform; with no new level it decays instead of freezing.
    func startMeter() {
        guard meterTimer == nil else { return }
        // The timer fires on the main run loop; no Task is created per tick.
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickMeter() }
        }
    }

    func stopMeter() {
        meterTimer?.invalidate()
        meterTimer = nil
        latestLevel = 0
        shownLevel = 0
        if meter.levels.contains(where: { $0 != 0 }) { meter.set(Array(repeating: 0, count: DotMatrix.columns)) }
    }

    /// Levels are rounded to the steps the dots can show, so tiny changes do not redraw anything.
    /// Below this the sound is the room, not a voice; the dots stay still.
    static let noiseGate = 0.08
    static func quantise(_ level: Double) -> Double { level < noiseGate ? 0 : (level * 20).rounded() / 20 }

    func tickMeter() {
        // Rise at once, fall over about a third of a second.
        shownLevel = max(latestLevel, shownLevel * 0.72)
        latestLevel = 0
        let next = Array((meter.levels + [Self.quantise(shownLevel)]).suffix(DotMatrix.columns))
        if next != meter.levels { meter.set(next) } // publish only what the dots would actually change
        // All quiet: the meter sleeps until the next sound wakes it (see receive).
        if shownLevel < Self.noiseGate && next.allSatisfy({ $0 == 0 }) {
            meterTimer?.invalidate()
            meterTimer = nil
        }
    }

    /// Claude's voice level for the face's mouth, from the meter (already rounded).
    public var voiceLevel: Double { parlar.phase == .speaking ? (levels.last ?? 0) : 0 }

    /// Corner drag: out (left and down, away from the menu bar corner the pill is pinned to)
    /// grows, in shrinks. 300 points of travel is one whole size step of 1.0.
    public func resizeDragChanged(mouse: CGPoint) {
        if resizeStart == nil { resizeStart = (settings.companionScale, mouse) }
        guard let start = resizeStart else { return }
        let travel = ((start.point.x - mouse.x) + (start.point.y - mouse.y)) / 2
        settings.setScale(start.scale + travel / 300)
    }

    public func resizeDragEnded() { resizeStart = nil }

    /// Asks the app to show the approval dialog for the managed session's refused calls.
    public var reviewApprovals: () -> Void = {}
    public func managedNeedsReview() { reviewApprovals() }

    public func show(toast text: String, for seconds: Double = 6) {
        toastWork?.cancel()
        toast = text
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func noticePhase(_ p: VoicePhase) {
        if p == .unavailable, wasLive { show(toast: "Voice stopped: parlard is not running. Nova will reconnect when it is back.") }
        if p != .unavailable, wasUnavailable, wasLive { show(toast: "Voice is back.") }
        if p.isLive {
            voiceStoppedAt = nil
            voiceStoppedByUser = false
        } else if p == .stopped, wasLive {
            voiceStoppedAt = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + VoiceKeepAlive.settle + 0.3) { [weak self] in self?.keepVoiceAlive() }
        }
        if p.isLive { wasLive = true } else if p == .stopped { wasLive = false }
        wasUnavailable = p == .unavailable
    }

    /// A conversation that stopped by itself is turned back on, once it has stayed stopped for a moment. Never
    /// after you pressed Stop in Nova, and never more than `VoiceKeepAlive.giveUpAfter` times in ten minutes.
    func keepVoiceAlive(now: Date = Date()) {
        guard !isReadOnly else { return }
        voiceRestarts.removeAll { now.timeIntervalSince($0) > VoiceKeepAlive.window }
        let target = parlar.focusedSession?.session ?? parlar.lastFocusedSession
        guard VoiceKeepAlive.shouldRestart(
            enabled: settings.keepVoiceOn, phase: parlar.phase, stoppedForSeconds: voiceStoppedAt.map { now.timeIntervalSince($0) },
            stoppedByUser: voiceStoppedByUser, hasSession: target != nil,
            secondsSinceRestart: voiceRestarts.last.map { now.timeIntervalSince($0) }, restartsInWindow: voiceRestarts.count
        ), let target else {
            if settings.keepVoiceOn, !voiceStoppedByUser, voiceRestarts.count >= VoiceKeepAlive.giveUpAfter, voiceStoppedAt != nil, !gaveUpRestarting {
                gaveUpRestarting = true
                show(toast: "Voice keeps stopping by itself, so Nova will stop turning it back on for a while. Press the mic to restart it.", for: 8)
            }
            return
        }
        gaveUpRestarting = false
        voiceRestarts.append(now)
        NovaLog.voice.notice("voice stopped by itself; turning it back on")
        Task {
            await parlar.turnOn(session: target)
            await parlar.refreshState()
            show(toast: "Voice stopped by itself, so Nova turned it back on.", for: 5)
        }
    }

    public func refreshDevices() {
        Task { devices = await parlar.devices() }
    }

    public func use(input device: AudioDevice) {
        Task {
            await parlar.useInput(device)
            devices = await parlar.devices()
            show(toast: "Microphone: \(device.name)", for: 3)
        }
    }

    public func use(output device: AudioDevice) {
        Task {
            await parlar.useOutput(device)
            devices = await parlar.devices()
            show(toast: "Speaker: \(device.name)", for: 3)
        }
    }

    static let fileTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit", "Bash"]

    /// The skills pane's pet: asleep with no plan, busy while a step runs, happy when all are done.
    public var pet: (face: String, label: String) {
        let plan = activity.plan
        if plan.isEmpty { return ("(-_-) zzz", "Resting") }
        let done = plan.filter { $0.status == .completed }.count
        if done == plan.count { return ("(=^o^=)", "All steps done") }
        let current = activity.currentStep.map { ": \($0.content)" } ?? ""
        return ("(=^.^=)", "Step \(done + 1) of \(plan.count)\(current)")
    }

    // MARK: - What the pill says

    public var isFnReady: Bool { settings.holdFnToTalk && permissions.isAccessibilityTrusted }

    public var prompt: Prompt {
        Prompt.for(phase: parlar.phase, micMuted: parlar.micMuted, isFnReady: isFnReady)
    }

    public var headline: String {
        // A caption is shown while the conversation is on, or for two minutes after it was said;
        // an old line from an earlier conversation would only confuse.
        if let partial = conversation.partial { return partial }
        if let last = conversation.lines.last, parlar.phase.isLive || Date().timeIntervalSince(last.at) < 120 { return last.text }
        if let notice = parlar.notice, parlar.phase == .unavailable { return notice }
        // What Claude is doing, as the latest milestone, while it is fresh.
        if let m = activity.latestMilestone, Date().timeIntervalSince(m.at) < 90 { return m.text }
        if let step = activity.currentStep { return step.content }
        if let project = activity.project { return "Following \(project)" }
        return "Nova is ready."
    }

    // MARK: - Actions

    public func toggleVoice() {
        Task {
            if parlar.active { voiceStoppedByUser = true; await parlar.turnOff() } else { await parlar.turnOn(session: parlar.focusedSession?.session) }
            await parlar.refreshState()
        }
    }

    public func toggleMute() {
        Task {
            if parlar.micMuted { await parlar.unmute() } else { await parlar.mute() }
            await parlar.refreshState()
        }
    }

    public func toggleQuiet() {
        Task {
            await parlar.setQuiet(!parlar.voiceOff)
            await parlar.refreshState()
        }
    }

    public func send(_ text: String) {
        Task {
            let ok = await parlar.send(text: text)
            status = ok ? "Sent to \(sessions.focused?.project ?? "the focused session")." : "Not sent: no session is listening."
        }
    }

    public func focus(_ session: SessionManager.Session) {
        Task { await sessions.focus(session) }
    }
}

/// The pill's first line. `fn` is drawn bold, as in the design.
public struct Prompt: Equatable, Sendable {
    public var lead: String
    public var key: String?
    public var tail: String

    public var plain: String { lead + (key ?? "") + tail }

    public static func `for`(phase: VoicePhase, micMuted: Bool, isFnReady: Bool) -> Prompt {
        switch phase {
        case .unavailable: return Prompt(lead: "Voice is not running", tail: "")
        case .connecting: return Prompt(lead: "Connecting…", tail: "")
        case .listening: return Prompt(lead: "Listening…", tail: "")
        case .working: return Prompt(lead: "Thinking…", tail: "")
        case .speaking: return Prompt(lead: "Speaking", tail: "")
        case .interrupting: return Prompt(lead: "Go ahead…", tail: "")
        case .stopped, .ready:
            if phase == .ready && !micMuted { return Prompt(lead: "Listening…", tail: "") }
            return isFnReady ? Prompt(lead: "Hold ", key: "fn", tail: " to talk") : Prompt(lead: "", key: "▶", tail: " to talk")
        }
    }
}

/// The dot-matrix level meter: 3 rows × 9 columns. A column lights from the middle row out as
/// its level rises; unlit dots stay faintly visible, as in the design.
public enum DotMatrix {
    public static let rows = 3
    public static let columns = 9

    /// Brightness 0…1 for each dot, rows top to bottom.
    public static func brightness(levels: [Double]) -> [[Double]] {
        let cols = Array((Array(repeating: 0.0, count: columns) + levels).suffix(columns))
        return (0..<rows).map { row in
            cols.map { level in
                // A square-root curve so soft speech still lights the middle row, then the
                // top and bottom rows as it gets louder. Lit dots brighten with the level.
                let loud = level.squareRoot()
                let threshold = row == 1 ? 0.12 : 0.5
                return loud >= threshold ? min(1, 0.45 + loud * 0.6) : 0.16
            }
        }
    }
}

/// The speech doctor's findings (`~/.claude/voice-engine/speechdoctor.py --json`): read-only, from
/// parlard's log, ids and counts only.
public struct VoiceHealth: Equatable, Sendable {
    public var heard = 0
    public var delivered = 0
    public var dropped: [Int] = []
    public var events: [String: Int] = [:]
    public var advice: [String] = []
    public var error: String?

    public static let script = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/voice-engine/speechdoctor.py")

    static func run() async -> VoiceHealth {
        guard FileManager.default.fileExists(atPath: script.path) else { return VoiceHealth(error: "The speech doctor is not installed.") }
        let r = await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/python3"), [script.path, "--json"], timeout: 20)
        guard r.ok else { return VoiceHealth(error: "The speech doctor did not run.") }
        return parse(Data(r.out.utf8)) ?? VoiceHealth(error: "The speech doctor's report could not be read.")
    }

    public static func parse(_ data: Data) -> VoiceHealth? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var h = VoiceHealth()
        h.heard = o["heard"] as? Int ?? 0
        h.delivered = o["delivered"] as? Int ?? 0
        h.dropped = o["dropped_no_focus"] as? [Int] ?? []
        h.events = o["events"] as? [String: Int] ?? [:]
        h.advice = o["advice"] as? [String] ?? []
        return h
    }
}

/// The dots' state, kept apart from the companion so that only the dots redraw.
@MainActor
public final class LevelMeter: ObservableObject {
    @Published public private(set) var levels: [Double] = Array(repeating: 0, count: DotMatrix.columns)
    func set(_ next: [Double]) { if next != levels { levels = next } }
}


````

### `Sources/NovaCompanionUI/CompanionView.swift`

````swift
import AppKit
import NovaActivityMonitor
import NovaClaudeConnector
import NovaConversation
import NovaCore
import NovaEmotion
import NovaSessionManager
import SwiftUI

/// The floating companion: the pill, and the panel that opens beneath it.
public struct CompanionView: View {
    @ObservedObject var model: CompanionModel
    var onOpenSettings: () -> Void

    public init(model: CompanionModel, onOpenSettings: @escaping () -> Void) {
        self.model = model
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.settings.miniMode { MiniPillView(model: model) } else { PillView(model: model) }
            if let lost = model.droppedSpeech {
                VStack(alignment: .leading, spacing: 6) {
                    Text("I heard you, but no Claude session was listening.").font(.system(size: 12, weight: .semibold))
                    Text("“\(lost.prefix(90))”").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.7)).lineLimit(2)
                    HStack(spacing: 14) {
                        Button("Resend") { model.resendDropped() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(NovaTheme.aqua)
                        Button("Dismiss") { model.dismissDropped() }.buttonStyle(.plain).font(.system(size: 12))
                    }
                }
                .foregroundStyle(NovaTheme.text)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: 480 * model.settings.companionScale, alignment: .leading)
                .background(GlassBackground(cornerRadius: 18))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Your words were not delivered")
            }
            if let waited = model.turns.queuedSeconds, model.droppedSpeech == nil {
                Text("Claude is busy, so your words are queued (\(waited) s). They arrive when it finishes its step.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NovaTheme.text)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .frame(maxWidth: 480 * model.settings.companionScale, alignment: .leading)
                    .background(GlassBackground(cornerRadius: 18))
                    .accessibilityLabel("Your words are queued for \(waited) seconds while Claude is busy")
            }
            if let toast = model.toast {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NovaTheme.text)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .frame(maxWidth: 480 * model.settings.companionScale, alignment: .leading)
                    .background(GlassBackground(cornerRadius: 18))
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .accessibilityLabel("Notice: \(toast)")
            }
            if model.isExpanded && !model.settings.miniMode {
                ExpandedPanel(model: model, onOpenSettings: onOpenSettings)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .onAppear { model.refreshDevices() }
            }
        }
        .padding(14) // room for the shadow
        .fixedSize()
        .environment(\.novaGlass, GlassConfig(isLiquid: model.settings.glassStyle == "liquid", tint: model.settings.glassTint))
    }
}

public struct PillView: View {
    @ObservedObject var model: CompanionModel

    public init(model: CompanionModel) { self.model = model }

    public var body: some View {
        let s = model.settings.companionScale
        let accent = NovaTheme.accent(for: model.emotion.mood)
        VStack(alignment: .leading, spacing: 18 * s) {
            HStack(spacing: 18 * s) {
                if model.settings.faceOnPill {
                    CompanionFace(mood: model.emotion.mood, phase: model.parlar.phase, voiceLevel: model.voiceLevel, accent: accent, size: 34 * s)
                }
                PromptText(prompt: model.prompt, color: accent, size: 21 * s)
                    .layoutPriority(1)
                Spacer(minLength: 12 * s)
                Button(action: model.toggleMute) {
                    Image(systemName: model.parlar.micMuted ? "mic.slash" : "mic.fill")
                        .font(.system(size: 19 * s, weight: .medium))
                        .foregroundStyle(model.parlar.micMuted ? NovaTheme.aquaDim : accent)
                        .frame(width: 26 * s, height: 26 * s)
                }
                .buttonStyle(.plain)
                .help(model.parlar.micMuted ? "Unmute" : "Mute")
                .accessibilityLabel(model.parlar.micMuted ? "Unmute microphone" : "Mute microphone")
                .disabled(!model.parlar.phase.isLive)

                MeterDots(meter: model.meter, color: accent, dot: 6 * s, gap: 5 * s)
                    .accessibilityLabel("Voice level")

                Button(action: model.toggleVoice) {
                    Group {
                        if model.parlar.active {
                            RoundedRectangle(cornerRadius: 4 * s, style: .continuous).fill(accent).frame(width: 20 * s, height: 20 * s)
                        } else {
                            Image(systemName: "play.fill").font(.system(size: 17 * s)).foregroundStyle(accent)
                        }
                    }
                    .frame(width: 26 * s, height: 26 * s)
                }
                .buttonStyle(.plain)
                .help(model.parlar.active ? "Stop the conversation" : "Start talking")
                .accessibilityLabel(model.parlar.active ? "Stop voice conversation" : "Start voice conversation")
                .disabled(model.parlar.phase == .unavailable)
            }

            Button { model.toggleDetails() } label: {
                Text(model.headline)
                    .font(.system(size: 19 * s))
                    .foregroundStyle(NovaTheme.text)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Older words fade, as in the design.
                    .mask(LinearGradient(colors: [.white.opacity(0.55), .white], startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.isExpanded ? "Hide details" : "Show details")
        }
        .padding(.horizontal, 34 * s)
        .padding(.vertical, 26 * s)
        .frame(width: 480 * s)
        .background(GlassBackground(cornerRadius: 58 * s))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .overlay(alignment: .topLeading) { RecordingDot(isOn: model.parlar.phase.isLive && !model.parlar.micMuted, inset: 30 * s) }
        .overlay(alignment: .bottomLeading) { ResizeCorner(model: model).offset(x: -8, y: 8) }
        // Pinch on a trackpad to resize; right-click for size steps.
        .simultaneousGesture(MagnifyGesture().onEnded { value in model.settings.setScale(s * value.magnification) })
        .contextMenu {
            Button("Larger") { model.settings.growCompanion() }
            Button("Smaller") { model.settings.shrinkCompanion() }
            Button("Default size") { model.settings.resetCompanionSize() }
            Button("Mini mode") { model.toggleMini() }
            Text("Size: \(Int((model.settings.companionScale * 100).rounded()))%")
        }
    }
}

/// The shorter pill: one line with the state, the mic, the level meter and start or stop. Tap the state to
/// open the details; the corner button goes back to the full pill.
public struct MiniPillView: View {
    @ObservedObject var model: CompanionModel

    public init(model: CompanionModel) { self.model = model }

    public var body: some View {
        let s = model.settings.companionScale
        let accent = NovaTheme.accent(for: model.emotion.mood)
        HStack(spacing: 14 * s) {
            Button { model.toggleDetails() } label: {
                PromptText(prompt: model.prompt, color: accent, size: 16 * s)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.headline)
            .accessibilityLabel("Nova: \(model.prompt.plain). \(model.headline)")
            .layoutPriority(1)
            Spacer(minLength: 8 * s)
            Button(action: model.toggleMute) {
                Image(systemName: model.parlar.micMuted ? "mic.slash" : "mic.fill")
                    .font(.system(size: 14 * s, weight: .medium))
                    .foregroundStyle(model.parlar.micMuted ? NovaTheme.aquaDim : accent)
                    .frame(width: 20 * s, height: 20 * s)
            }
            .buttonStyle(.plain)
            .help(model.parlar.micMuted ? "Unmute" : "Mute")
            .accessibilityLabel(model.parlar.micMuted ? "Unmute microphone" : "Mute microphone")
            .disabled(!model.parlar.phase.isLive)
            MeterDots(meter: model.meter, color: accent, dot: 4 * s, gap: 3.5 * s)
                .accessibilityLabel("Voice level")
            Button(action: model.toggleVoice) {
                Group {
                    if model.parlar.active {
                        RoundedRectangle(cornerRadius: 3 * s, style: .continuous).fill(accent).frame(width: 14 * s, height: 14 * s)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 13 * s)).foregroundStyle(accent)
                    }
                }
                .frame(width: 20 * s, height: 20 * s)
            }
            .buttonStyle(.plain)
            .help(model.parlar.active ? "Stop the conversation" : "Start talking")
            .accessibilityLabel(model.parlar.active ? "Stop voice conversation" : "Start voice conversation")
            .disabled(model.parlar.phase == .unavailable)
        }
        .padding(.horizontal, 24 * s)
        .padding(.vertical, 13 * s)
        .frame(width: 340 * s)
        .background(GlassBackground(cornerRadius: 23 * s))
        .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
        .overlay(alignment: .topLeading) { RecordingDot(isOn: model.parlar.phase.isLive && !model.parlar.micMuted, inset: 18 * s) }
        .overlay(alignment: .bottomLeading) { ResizeCorner(model: model).offset(x: -8, y: 8) }
        .simultaneousGesture(MagnifyGesture().onEnded { value in model.settings.setScale(s * value.magnification) })
        .contextMenu {
            Button("Full pill") { model.toggleMini() }
            Button("Larger") { model.settings.growCompanion() }
            Button("Smaller") { model.settings.shrinkCompanion() }
            Button("Default size") { model.settings.resetCompanionSize() }
        }
    }
}

/// Size controls at the pill's bottom-left corner: a grip to drag, and − / + with the size
/// while the pointer is over the pill.
struct ResizeCorner: View {
    @ObservedObject var model: CompanionModel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.down.left.and.arrow.up.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(NovaTheme.aqua)
                .frame(width: 22, height: 22)
                .background(Circle().fill(NovaTheme.glassBottom.opacity(0.92)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { _ in model.resizeDragChanged(mouse: NSEvent.mouseLocation) }
                        .onEnded { _ in model.resizeDragEnded() }
                )
                .help("Drag to resize Nova")
                .accessibilityLabel("Resize Nova")
            if model.isHoveringPill {
                Button { model.toggleMini() } label: {
                    Image(systemName: model.settings.miniMode ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(NovaTheme.aqua)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(NovaTheme.glassBottom.opacity(0.92)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(model.settings.miniMode ? "Full pill (⌘M)" : "Mini pill (⌘M)")
                .accessibilityLabel(model.settings.miniMode ? "Switch to the full pill" : "Switch to the mini pill")
                .transition(.opacity)
            }
            if model.isHoveringPill || model.resizeStart != nil {
                HStack(spacing: 4) {
                    sizeButton("minus", "Smaller (⌘−)") { model.settings.shrinkCompanion() }
                    Text("\(Int((model.settings.companionScale * 100).rounded()))%")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(NovaTheme.text)
                        .frame(minWidth: 32)
                    sizeButton("plus", "Larger (⌘+)") { model.settings.growCompanion() }
                }
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(Capsule().fill(NovaTheme.glassBottom.opacity(0.92)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.isHoveringPill)
    }

    private func sizeButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(NovaTheme.aqua).frame(width: 14, height: 14)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A small red dot on the pill whenever parlard's mic is open (macOS also shows its own).
struct RecordingDot: View {
    var isOn: Bool
    var inset: CGFloat
    var body: some View {
        if isOn {
            Circle().fill(Color.red).frame(width: 7, height: 7).padding(.leading, inset).padding(.top, 14)
                .accessibilityLabel("Microphone is on")
        }
    }
}

struct PromptText: View {
    var prompt: Prompt
    var color: Color
    var size: CGFloat

    var body: some View {
        var text = Text(prompt.lead)
        if let key = prompt.key { text = text + Text(key).fontWeight(.bold) }
        text = text + Text(prompt.tail)
        return text
            .font(.system(size: size, weight: .regular))
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

public struct DotMatrixView: View {
    var levels: [Double]
    var color: Color
    var dot: CGFloat = 6
    var gap: CGFloat = 5

    public var body: some View {
        let grid = DotMatrix.brightness(levels: levels)
        VStack(spacing: gap) {
            ForEach(0..<DotMatrix.rows, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<DotMatrix.columns, id: \.self) { col in
                        Circle().fill(color.opacity(grid[row][col])).frame(width: dot, height: dot)
                    }
                }
            }
        }
        .animation(.easeOut(duration: 0.08), value: levels)
    }
}

/// Details under the pill, in three tabs.
struct ExpandedPanel: View {
    @ObservedObject var model: CompanionModel
    var onOpenSettings: () -> Void

    var body: some View {
        let s = model.settings.companionScale
        VStack(alignment: .leading, spacing: 14) {
            header(model.activity)
            Picker("", selection: $model.tab) {
                ForEach(CompanionModel.Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch model.tab {
            case .now: NowTab(model: model)
            case .changes: ChangesTab(git: model.git)
            case .talk: TalkTab(model: model)
            case .run: RunTab(model: model, session: model.managed)
            }
            footer
        }
        .padding(22)
        // The details stay readable when the pill is made small.
        .frame(width: max(420, 480 * s), alignment: .leading)
        .background(GlassBackground(cornerRadius: 26))
        .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
        .foregroundStyle(NovaTheme.text)
    }

    private func header(_ activity: ActivityMonitor) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                CompanionFace(mood: model.emotion.mood, phase: model.parlar.phase, voiceLevel: model.voiceLevel,
                              accent: NovaTheme.accent(for: model.emotion.mood), size: 34)
                Text(activity.title ?? activity.project ?? "No session followed")
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer()
                sessionPicker
            }
            HStack(spacing: 10) {
                if let project = activity.project { Label(project, systemImage: "folder").lineLimit(1) }
                if let branch = activity.branch { Label(branch, systemImage: "arrow.triangle.branch").lineLimit(1) }
                if activity.errorCount > 0 {
                    Label("\(activity.errorCount) failed", systemImage: "exclamationmark.triangle").foregroundStyle(NovaTheme.failure)
                }
            }
            .font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.7))
        }
    }

    private var sessionPicker: some View {
        Menu {
            if model.sessions.sessions.isEmpty { Text("No sessions are attached to parlar") }
            ForEach(model.sessions.sessions) { session in
                Button { model.focus(session) } label: {
                    if session.isFocused { Label(session.label, systemImage: "checkmark") } else { Text(session.label) }
                }
            }
        } label: {
            Label("Session", systemImage: "rectangle.stack").font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Choose which Claude session gets your voice")
    }

    /// "MacBook Air Microphone" reads as "MacBook Air" in the footer; the menu shows full names.
    static func shortName(_ name: String) -> String {
        let trimmed = name.replacingOccurrences(of: " Microphone", with: "").replacingOccurrences(of: " Speakers", with: "")
        return trimmed.count > 16 ? String(trimmed.prefix(15)) + "…" : trimmed
    }

    /// Mic or speaker choice, from parlard's device list.
    private func deviceMenu(_ symbol: String, _ list: [AudioDevice], pick: @escaping (AudioDevice) -> Void) -> some View {
        Menu {
            if list.isEmpty { Text("No devices reported by parlar") }
            ForEach(list) { device in
                Button { pick(device) } label: {
                    if device.current { Label(device.name, systemImage: "checkmark") } else { Text(device.name) }
                }
            }
        } label: {
            Label(Self.shortName(list.first(where: \.current)?.name ?? "Device"), systemImage: symbol).font(.system(size: 11)).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: 130)
        .layoutPriority(-1) // gives way to Quiet and Settings in a narrow panel
        .help(symbol == "mic" ? "Microphone" : "Speaker")
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Toggle("Quiet", isOn: Binding(get: { model.parlar.voiceOff }, set: { _ in model.toggleQuiet() }))
                .toggleStyle(.switch).controlSize(.mini).fixedSize().help("Captions only: Claude's replies are not spoken")
            deviceMenu("mic", model.devices.inputs) { model.use(input: $0) }
            deviceMenu("speaker.wave.2", model.devices.outputs) { model.use(output: $0) }
            Spacer()
            Button("Settings", action: onOpenSettings).buttonStyle(.plain).font(.system(size: 12)).fixedSize()
        }
        .font(.system(size: 12))
    }
}

/// Plan with the pet, tool activity, skills used and the routing switch (the mod's skills pane).
struct NowTab: View {
    @ObservedObject var model: CompanionModel

    var body: some View {
        let activity = model.activity
        let pet = model.pet
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(pet.face).font(.system(size: 13, design: .monospaced)).foregroundStyle(NovaTheme.aqua)
                Text(pet.label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                Text("Routing: \(activity.taskFirstRouting)").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)).fixedSize()
                    .help("Task-first routing, from ~/.claude/task-first-workflow.state")
            }
            if !activity.plan.isEmpty {
                ProgressView(value: activity.progress ?? 0).tint(NovaTheme.aqua)
                ForEach(activity.plan.prefix(6)) { step in
                    HStack(spacing: 8) {
                        Image(systemName: step.status == .completed ? "checkmark.circle.fill" : step.status == .inProgress ? "circle.dotted" : "circle")
                            .foregroundStyle(step.status == .pending ? NovaTheme.text.opacity(0.4) : NovaTheme.aqua)
                        Text(step.content).font(.system(size: 12)).lineLimit(1)
                            .foregroundStyle(step.status == .completed ? NovaTheme.text.opacity(0.55) : NovaTheme.text)
                    }
                }
            }
            if !activity.tools.isEmpty {
                Text("Activity").font(.system(size: 12, weight: .semibold))
                ForEach(activity.tools.suffix(5).reversed()) { tool in
                    HStack(spacing: 8) {
                        Image(systemName: tool.status == .running ? "circle.dotted" : tool.status == .ok ? "checkmark.circle" : "xmark.octagon")
                            .foregroundStyle(tool.status == .failed ? NovaTheme.failure : NovaTheme.aqua)
                        Text(tool.name).font(.system(size: 12, weight: .medium))
                        Text(tool.summary).font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.6)).lineLimit(1)
                    }
                }
            }
            if let offer = model.completionOffer { CompletionOffer(model: model, title: offer.task.title, evidence: offer.evidence) }
            if model.memory.isAvailable && (!model.memory.tasks.isEmpty) { TasksSection(memory: model.memory) }
            if !activity.milestones.isEmpty { ProgressSection(milestones: activity.milestones) }
            if model.turns.summary.turns > 0 { TimingSection(summary: model.turns.summary) }
            if let engine = model.engine.status { EngineSection(status: engine) }
            VoiceHealthSection(model: model)
            Text("Skills in use").font(.system(size: 12, weight: .semibold))
            if activity.skills.isEmpty {
                Text("No skills used yet in what Nova has read.").font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.5))
            }
            ForEach(activity.skills.suffix(6).reversed()) { skill in
                HStack(spacing: 8) {
                    Text(skill.isDone ? "done" : "active").font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(skill.isDone ? NovaTheme.text.opacity(0.5) : NovaTheme.aqua)
                    Text(skill.name).font(.system(size: 12)).lineLimit(1)
                }
            }
        }
    }
}

/// The multi-repo diff: repo, compare mode, changed files, and the selected file's diff.
struct ChangesTab: View {
    @ObservedObject var git: GitChangesMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if git.repos.count > 1 {
                    Menu(git.repo?.name ?? "Repo") {
                        ForEach(git.repos) { repo in Button(repo.name) { Task { await git.select(repo: repo) } } }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                } else if let repo = git.repo {
                    Label(repo.name, systemImage: "shippingbox").font(.system(size: 12)).lineLimit(1)
                }
                Picker("", selection: Binding(get: { git.mode }, set: { mode in Task { await git.select(mode: mode) } })) {
                    ForEach(GitChangesMonitor.Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                Button { Task { await git.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).help("Rescan")
            }
            if git.worktrees.count > 1 {
                Menu {
                    ForEach(git.worktrees) { tree in
                        Button { Task { await git.select(worktree: tree) } } label: {
                            if tree.path == (git.checkout ?? git.repo?.path) { Label(tree.label, systemImage: "checkmark") } else { Text(tree.label) }
                        }
                    }
                } label: {
                    Label(git.worktrees.first(where: { $0.path == (git.checkout ?? git.repo?.path) })?.label ?? "Worktree", systemImage: "arrow.triangle.branch")
                        .font(.system(size: 12)).lineLimit(1)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Compare inside another worktree of this repo")
            }
            if let note = git.note { Text(note).font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)) }
            if let error = git.error { Text(error).font(.system(size: 11)).foregroundStyle(NovaTheme.failure) }
            if git.files.isEmpty && git.error == nil {
                Text(git.isScanning ? "Checking git… If macOS asks to allow Nova into this folder, answer that first." : git.root == nil ? "Waiting for a session folder." : git.repo == nil ? "No git repository here." : "No changes.").font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.5))
            } else {
                Text("\(git.files.count) file\(git.files.count == 1 ? "" : "s") changed").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6))
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(git.files) { file in
                            Button { Task { await git.select(file: file) } } label: {
                                HStack(spacing: 8) {
                                    Text(file.letter).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(color(for: file.letter)).frame(width: 12)
                                    Text(file.path).font(.system(size: 12)).lineLimit(1).truncationMode(.head)
                                        .foregroundStyle(file == git.file ? NovaTheme.aqua : NovaTheme.text)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 120)
                if !git.diff.isEmpty {
                    ScrollView([.vertical, .horizontal]) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(git.diff) { line in
                                Text(line.text.isEmpty ? " " : line.text)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(line.kind == .hunk ? NovaTheme.text.opacity(0.5) : NovaTheme.text)
                                    .padding(.horizontal, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(background(for: line.kind))
                            }
                        }
                    }
                    .frame(height: 220)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.22)))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func color(for letter: String) -> Color {
        switch letter {
        case "A", "?": return .green
        case "D": return NovaTheme.failure
        case "R", "C": return .cyan
        default: return .yellow
        }
    }

    private func background(for kind: GitChangesMonitor.DiffLine.Kind) -> Color {
        switch kind {
        case .add: return Color.green.opacity(0.18)
        case .del: return Color.red.opacity(0.18)
        default: return .clear
        }
    }
}

/// The conversation and typing to Claude through parlar.
struct TalkTab: View {
    @ObservedObject var model: CompanionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.conversation.lines.isEmpty {
                Text("Nothing said yet in this run of Nova.").font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.5))
            }
            ForEach(model.conversation.lines.suffix(8)) { line in
                HStack(alignment: .top, spacing: 6) {
                    Text(line.speaker == .user ? "You" : line.speaker == .nova ? "Nova" : "Claude").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(line.speaker == .user ? NovaTheme.aqua : line.speaker == .nova ? NovaTheme.aquaDim : NovaTheme.text)
                    Text(line.text).font(.system(size: 12)).lineLimit(3)
                }
            }
            if !model.conversation.lines.isEmpty {
                Button("Clear conversation") { model.conversation.clear() }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6))
            }
            if model.memory.isAvailable { MemorySection(model: model, memory: model.memory) }
            TextField("Type to Claude…", text: $model.draft)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.18)))
                .onSubmit {
                    model.send(model.draft)
                    model.draft = ""
                }
                .accessibilityLabel("Message to the focused Claude session")
            if let status = model.status { Text(status).font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)) }
        }
    }
}

/// A Claude session Nova starts and owns: pick a folder, talk to it, approve what it asks for.
struct RunTab: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var session: ManagedSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { model.chooseFolder() } label: {
                    Label(session.folder?.path.folderName ?? "Choose a folder…", systemImage: "folder.badge.plus").font(.system(size: 12)).lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("The folder Claude works in")
                Spacer()
                Picker("", selection: $session.model) {
                    ForEach(ManagedSession.models, id: \.self) { Text($0.isEmpty ? "Default model" : $0.capitalized).tag($0) }
                }
                .labelsHidden().fixedSize()
                if session.isRunning {
                    Button("Stop") { session.stop() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(NovaTheme.failure)
                }
            }
            if session.claudeBinary == nil {
                Text("Claude Code was not found on this Mac.").font(.system(size: 11)).foregroundStyle(NovaTheme.failure)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if session.lines.isEmpty {
                        Text("Start a Claude session that Nova runs itself. Its permission requests come to you here as approval dialogs. It runs without your personal hooks and plugins.")
                            .font(.system(size: 12)).foregroundStyle(NovaTheme.text.opacity(0.55))
                    }
                    ForEach(session.lines.suffix(40)) { line in
                        HStack(alignment: .top, spacing: 6) {
                            Text(label(line.kind)).font(.system(size: 11, weight: .semibold)).foregroundStyle(color(line.kind)).frame(width: 46, alignment: .leading)
                            Text(line.text).font(.system(size: 12, design: line.kind == .tool ? .monospaced : .default)).lineLimit(line.kind == .claude ? 6 : 2)
                                .foregroundStyle(line.kind == .note ? NovaTheme.text.opacity(0.6) : NovaTheme.text)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: session.lines.count > 6 ? 220 : nil)
            if !session.pending.isEmpty {
                HStack {
                    Text("Waiting for your approval (\(session.pending.count))").font(.system(size: 12, weight: .semibold)).foregroundStyle(NovaTheme.aqua)
                    Spacer()
                    Button("Review…") { model.managedNeedsReview() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
                }
            }
            HStack(spacing: 8) {
                TextField(session.folder == nil ? "Choose a folder first" : (session.sessionID == nil ? "Ask Claude to…" : "Reply to Claude…"), text: $model.runDraft)
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.18)))
                    .disabled(session.folder == nil || session.isRunning)
                    .onSubmit {
                        session.send(model.runDraft)
                        model.runDraft = ""
                    }
                    .accessibilityLabel("Message to Nova's Claude session")
                if session.isRunning { ProgressView().controlSize(.small) }
            }
            if session.totalCost > 0 {
                Text(String(format: "This session so far: $%.3f", session.totalCost)).font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5))
            }
        }
    }

    private func label(_ kind: ManagedSession.Line.Kind) -> String {
        switch kind {
        case .you: return "You"
        case .claude: return "Claude"
        case .tool: return "Tool"
        case .toolFailed: return "Refused"
        case .note: return "Nova"
        case .error: return "Error"
        }
    }

    private func color(_ kind: ManagedSession.Line.Kind) -> Color {
        switch kind {
        case .you: return NovaTheme.aqua
        case .toolFailed, .error: return NovaTheme.failure
        default: return NovaTheme.text.opacity(0.75)
        }
    }
}

/// The voice engine's live state: its delivery, the last event it reacted to, its narration, and
/// what it heard most recently.
struct EngineSection: View {
    var status: EngineStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Voice engine").font(.system(size: 12, weight: .semibold))
                if let v = status.version { Text("v\(v)").font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5)) }
                Spacer()
                if let d = status.delivery {
                    Text(d.capitalized + (status.intensity.map { String(format: " %.0f%%", $0 * 100) } ?? ""))
                        .font(.system(size: 11)).foregroundStyle(NovaTheme.aqua)
                }
            }
            HStack(spacing: 10) {
                if let e = status.lastEvent {
                    Label("\(e)\(status.lastEventAt.map { " · " + Self.ago($0) } ?? "")", systemImage: e == "failure" ? "exclamationmark.triangle" : "bolt")
                        .foregroundStyle(e == "failure" ? NovaTheme.failure : NovaTheme.text.opacity(0.7))
                }
                Label("\(status.narrations) narrated\(status.lastNarrationAt.map { " · last " + Self.ago($0) } ?? "")", systemImage: "text.bubble")
                    .foregroundStyle(NovaTheme.text.opacity(0.7))
                if status.isNarrationHeld { Text("held while you speak").foregroundStyle(NovaTheme.aqua) }
            }
            .font(.system(size: 11)).lineLimit(1)
            if let heard = status.recentlyHeard.last {
                Text("Heard: \(heard)").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)).lineLimit(2)
            }
        }
    }

    static func ago(_ date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(s / 60) min ago" }
        return "\(s / 3600) h ago"
    }
}

/// What Claude has been doing, as a person would tell it: newest first, a few lines.
struct ProgressSection: View {
    var milestones: [Milestone]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Progress").font(.system(size: 12, weight: .semibold))
            ForEach(milestones.suffix(5).reversed()) { m in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: icon(m.kind)).foregroundStyle(color(m.kind)).frame(width: 14)
                    Text(m.text).font(.system(size: 12)).lineLimit(2)
                    Spacer(minLength: 4)
                    Text(EngineSection.ago(m.at)).font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.45)).fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func icon(_ k: Milestone.Kind) -> String {
        switch k {
        case .received, .delivered: return "ear"
        case .started: return "play.circle"
        case .inspecting: return "doc.text.magnifyingglass"
        case .editing: return "pencil"
        case .testsStarted: return "checklist"
        case .testsPassed, .completed: return "checkmark.circle"
        case .testsFailed, .error, .failed: return "exclamationmark.triangle"
        }
    }

    private func color(_ k: Milestone.Kind) -> Color {
        switch k {
        case .testsFailed, .error, .failed: return NovaTheme.failure
        default: return NovaTheme.aqua
        }
    }
}

/// How long each part of a spoken turn takes, measured on your own conversations.
struct TimingSection: View {
    var summary: TurnSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Conversation timing").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(summary.turns) turns · typical / slowest 10%").font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5))
            }
            row("After you stop talking", summary.endOfTurn)
            row("Until Claude gets it", summary.delivery)
            row("Until Claude replies", summary.reply)
            row("Until you hear it", summary.firstAudio)
        }
        .font(.system(size: 11))
    }

    @ViewBuilder private func row(_ label: String, _ stat: TurnSummary.Stat?) -> some View {
        if let stat {
            HStack {
                Text(label).foregroundStyle(NovaTheme.text.opacity(0.75))
                Spacer()
                Text("\(Self.seconds(stat.median)) / \(Self.seconds(stat.p90))").monospacedDigit()
            }
        }
    }

    static func seconds(_ ms: Int) -> String { ms < 1000 ? "\(ms) ms" : String(format: "%.1f s", Double(ms) / 1000) }
}

/// Your task list from personal memory. On-hold tasks are only counted, so they never nag.
struct TasksSection: View {
    @ObservedObject var memory: PersonalMemory

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Your tasks").font(.system(size: 12, weight: .semibold))
                Spacer()
                if memory.onHoldCount > 0 {
                    Text("\(memory.onHoldCount) on hold").font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5))
                        .help("Parked tasks stay out of the way until you ask about them by name.")
                }
            }
            ForEach(memory.visibleTasks.prefix(4)) { task in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(task.stateLabel)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(color(task.state).opacity(0.22)))
                            .foregroundStyle(color(task.state))
                            .fixedSize()
                        Text(task.title).font(.system(size: 12)).lineLimit(2)
                    }
                    if !task.blocker.isEmpty {
                        Text(task.blocker).font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5)).lineLimit(1).padding(.leading, 4)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func color(_ state: String) -> Color {
        switch state {
        case "done": return NovaTheme.aqua
        case "blocked", "failed": return NovaTheme.failure
        case "needs_verification": return .yellow
        default: return NovaTheme.text.opacity(0.8)
        }
    }
}

/// Passing tests are proof, but you decide whether the task is really finished.
struct CompletionOffer: View {
    @ObservedObject var model: CompanionModel
    var title: String
    var evidence: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tests passed for “\(title)”. Mark it done?").font(.system(size: 12, weight: .semibold))
            Text("Proof: \(evidence)").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)).lineLimit(2)
            HStack(spacing: 14) {
                Button("Mark done") { model.acceptCompletion() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(NovaTheme.aqua)
                Button("Not yet") { model.dismissCompletion() }.buttonStyle(.plain).font(.system(size: 12))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.18)))
    }
}

/// What Nova remembers about you, with your controls: remember, correct, forget, undo.
/// Everything stays on this Mac (pm.py, no network).
struct MemorySection: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var memory: PersonalMemory

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Nova remembers").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(memory.notes.count) notes · this Mac only").font(.system(size: 10)).foregroundStyle(NovaTheme.text.opacity(0.5))
            }
            ForEach(memory.notes.suffix(4).reversed()) { note in
                if model.editingNoteID == note.id {
                    HStack(spacing: 6) {
                        TextField("Correct this note", text: $model.editDraft)
                            .textFieldStyle(.plain).font(.system(size: 12))
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.18)))
                            .onSubmit { save(note) }
                        Button("Save") { save(note) }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                        Button("Cancel") { model.editingNoteID = nil }.buttonStyle(.plain).font(.system(size: 11))
                    }
                } else {
                    HStack(alignment: .top, spacing: 6) {
                        Text(note.text).font(.system(size: 12)).lineLimit(2)
                        Spacer(minLength: 4)
                        Button { model.editDraft = note.text; model.editingNoteID = note.id } label: { Image(systemName: "pencil") }
                            .buttonStyle(.plain).help("Correct").accessibilityLabel("Correct this note")
                        Button { Task { await memory.forget(note) } } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain).help("Forget (undo within 24 hours)").accessibilityLabel("Forget this note")
                    }
                }
            }
            if let gone = memory.lastForgotten {
                HStack {
                    Text("Forgot “\(gone.text.prefix(40))”").font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6)).lineLimit(1)
                    Spacer()
                    Button("Undo") { Task { await memory.undoForget() } }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                }
            }
            TextField("Remember something about you…", text: $model.memoryDraft)
                .textFieldStyle(.plain).font(.system(size: 12))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.18)))
                .onSubmit {
                    let text = model.memoryDraft
                    model.memoryDraft = ""
                    Task { await memory.remember(text, tag: "preference") }
                }
                .accessibilityLabel("Something for Nova to remember")
        }
    }

    private func save(_ note: MemoryNote) {
        let text = model.editDraft
        model.editingNoteID = nil
        Task { await memory.correct(note.id, to: text) }
    }
}

/// Where spoken words got lost, from the speech doctor, on request (it reads parlard's log).
struct VoiceHealthSection: View {
    @ObservedObject var model: CompanionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Voice health").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(model.voiceHealth == nil ? "Check" : "Check again") { model.checkVoiceHealth() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(NovaTheme.aqua)
            }
            if let h = model.voiceHealth {
                if let error = h.error {
                    Text(error).font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.6))
                } else {
                    Text("\(h.delivered) of \(h.heard) heard lines reached Claude\(h.dropped.isEmpty ? "." : "; \(h.dropped.count) were dropped with nobody listening.")")
                        .font(.system(size: 11)).foregroundStyle(h.dropped.isEmpty ? NovaTheme.text : NovaTheme.failure)
                    ForEach(h.advice.prefix(3), id: \.self) { line in
                        Text("• " + line).font(.system(size: 11)).foregroundStyle(NovaTheme.text.opacity(0.7)).lineLimit(3)
                    }
                }
            }
        }
    }
}

/// The dot matrix bound to the meter alone, so a level change redraws just these dots.
struct MeterDots: View {
    @ObservedObject var meter: LevelMeter
    var color: Color
    var dot: CGFloat
    var gap: CGFloat
    var body: some View { DotMatrixView(levels: meter.levels, color: color, dot: dot, gap: gap) }
}


````

### `Sources/NovaCompanionUI/SettingsView.swift`

````swift
import AppKit
import NovaCore
import NovaSettings
import SwiftUI

public struct SettingsView: View {
    @ObservedObject var model: CompanionModel

    public init(model: CompanionModel) { self.model = model }

    public var body: some View {
        Form {
            Section("Voice") {
                LabeledContent("parlar") {
                    Text(model.parlar.binary?.path ?? "Not found").font(.system(size: 11)).textSelection(.enabled).lineLimit(2)
                }
                TextField("Custom parlar path", text: Binding(get: { model.settings.parlarPath }, set: { model.settings.parlarPath = $0 }), prompt: Text("Found automatically"))
                Toggle("Quiet mode (captions only)", isOn: Binding(get: { model.parlar.voiceOff }, set: { _ in model.toggleQuiet() }))
                LabeledContent("State", value: model.parlar.phase.rawValue.capitalized)
            }
            Section("Hold fn to talk") {
                Toggle("Hold fn to talk", isOn: Binding(get: { model.settings.holdFnToTalk }, set: { on in
                    model.settings.holdFnToTalk = on
                    // Ask macOS only now, because the person turned it on.
                    if on && !model.permissions.isAccessibilityTrusted { model.permissions.requestAccessibility() }
                }))
                LabeledContent("Accessibility", value: model.permissions.isAccessibilityTrusted ? "Allowed" : "Not allowed")
                if model.settings.holdFnToTalk && !model.permissions.isAccessibilityTrusted {
                    Button("Open Accessibility settings") { model.permissions.openAccessibilitySettings() }
                }
                Text("Set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing”, or fn also opens emoji or dictation.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Section("Behaviour") {
                Toggle("Mini pill (one line)", isOn: Binding(get: { model.settings.miniMode }, set: { _ in model.toggleMini() }))
                Toggle("Fold the details away when quiet", isOn: Binding(get: { model.settings.autoCollapse }, set: { model.settings.autoCollapse = $0 }))
                Toggle("Open the details when a tool fails", isOn: Binding(get: { model.settings.autoExpandOnFailure }, set: { model.settings.autoExpandOnFailure = $0 }))
                Toggle("Restore voice focus when none is set", isOn: Binding(get: { model.settings.autoRefocus }, set: { model.settings.autoRefocus = $0 }))
                Toggle("Turn voice back on if it stops by itself", isOn: Binding(get: { model.settings.keepVoiceOn }, set: { model.settings.keepVoiceOn = $0 }))
                Toggle("Open a new session for new work when the current one is busy", isOn: Binding(get: { model.settings.autoNewSession }, set: { model.settings.autoNewSession = $0 }))
                Text("Quiet means 90 seconds with no pointer, tool or typing. A panel you close yourself stays closed for two minutes.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Section("Look") {
                LabeledContent("Size") {
                    HStack {
                        Slider(value: Binding(get: { model.settings.companionScale }, set: { model.settings.setScale($0) }), in: NovaSettings.scaleRange)
                        Text("\(Int(model.settings.companionScale * 100))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Picker("Glass", selection: Binding(get: { model.settings.glassStyle }, set: { model.settings.glassStyle = $0 })) {
                    Text("Liquid Glass").tag("liquid")
                    Text("Frosted").tag("frosted")
                }
                LabeledContent("Teal tint") {
                    Slider(value: Binding(get: { model.settings.glassTint }, set: { model.settings.glassTint = $0 }), in: 0...1)
                }
                if #unavailable(macOS 26.0) {
                    Text("Liquid Glass needs macOS 26 or later; Frosted is used.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Section("Conversation") {
                Toggle("Keep conversation history", isOn: Binding(get: { model.settings.keepHistory }, set: { model.settings.keepHistory = $0 }))
                Text("Saved only on this Mac, readable only by you, last 200 lines. Turning this off deletes the saved copy.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Button("Clear conversation") { model.conversation.clear() }
            }
            Section("Companion") {
                Toggle("Show Nova's face on the pill", isOn: Binding(get: { model.settings.faceOnPill }, set: { model.settings.faceOnPill = $0 }))
                Toggle("Start talking when Nova launches", isOn: Binding(get: { model.settings.autoStartVoice }, set: { model.settings.autoStartVoice = $0 }))
                Toggle("Show the companion when Nova starts", isOn: Binding(get: { model.settings.showCompanionOnLaunch }, set: { model.settings.showCompanionOnLaunch = $0 }))
                Toggle("Follow the session that has voice focus", isOn: Binding(get: { model.settings.followFocusedSession }, set: { model.settings.followFocusedSession = $0 }))
            }
            Section("Keyboard") {
                LabeledContent("Show or hide Nova", value: "⌃⌥Space")
                LabeledContent("Push to talk", value: "Hold fn")
                LabeledContent("Settings", value: "⌘,")
                LabeledContent("Larger / smaller / default size", value: "⌘+  ⌘−  ⌘0")
                LabeledContent("Resize with the trackpad", value: "Pinch the pill")
            }
            Section("Privacy") {
                Text("Nova does not use the microphone. parlar records, and macOS shows its recording indicator. Nova reads Claude Code transcripts on this Mac only and sends nothing over the network itself. Observed sessions' permission prompts are answered in Claude; sessions Nova starts ask you in Nova.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 720)
        .onAppear { model.permissions.refresh() }
    }
}

/// The menu bar icon: a laptop with a face on a teal capsule, as in the design. Gray while
/// parlard is unreachable.
public enum MenuBarIcon {
    /// One image per state, built once: rebuilding it on every change redrew the menu bar needlessly.
    nonisolated(unsafe) private static var cache: [String: NSImage] = [:]

    public static func image(isAvailable: Bool, isListening: Bool) -> NSImage {
        let key = "\(isAvailable)-\(isListening)"
        if let cached = cache[key] { return cached }
        let made = draw(isAvailable: isAvailable, isListening: isListening)
        cache[key] = made
        return made
    }

    static func draw(isAvailable: Bool, isListening: Bool) -> NSImage {
        let size = NSSize(width: 34, height: 20)
        let image = NSImage(size: size, flipped: false) { rect in
            let fill = isAvailable ? NSColor(red: 0.12, green: 0.62, blue: 0.66, alpha: 1) : NSColor(white: 0.45, alpha: 1)
            fill.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 1), xRadius: 9.5, yRadius: 9.5).fill()
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: isListening ? .bold : .semibold)
                .applying(.init(paletteColors: [.white]))
            if let symbol = NSImage(systemSymbolName: "macbook", accessibilityDescription: "Nova")?.withSymbolConfiguration(config)
                ?? NSImage(systemSymbolName: "laptopcomputer", accessibilityDescription: "Nova")?.withSymbolConfiguration(config) {
                let s = symbol.size
                symbol.draw(in: NSRect(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2, width: s.width, height: s.height))
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Nova"
        return image
    }
}

````

### `Sources/NovaCompanionUI/Theme.swift`

````swift
import AppKit
import NovaEmotion
import SwiftUI

/// Colours and glass taken from the design: a deep teal glass capsule, bright aqua accents,
/// soft white text.
public enum NovaTheme {
    public static let aqua = Color(red: 0.25, green: 0.90, blue: 0.90)
    public static let aquaDim = Color(red: 0.16, green: 0.55, blue: 0.56)
    public static let glassTop = Color(red: 0.09, green: 0.42, blue: 0.45)
    public static let glassBottom = Color(red: 0.06, green: 0.31, blue: 0.35)
    public static let text = Color.white.opacity(0.88)
    public static let failure = Color(red: 1.0, green: 0.45, blue: 0.42)

    /// The accent shifts a little with the voice engine's mood; teal stays the base.
    public static func accent(for mood: Mood) -> Color {
        let shift = mood.intensity * 0.35
        switch mood.emotion {
        case "concerned", "serious", "apologetic": return Color(red: 0.25 + shift * 0.6, green: 0.86 - shift * 0.2, blue: 0.88)
        case "excited", "happy", "warm", "playful": return Color(red: 0.30, green: 0.95, blue: 0.80 - shift * 0.3)
        default: return aqua
        }
    }
}

/// Snapshots render without the live blur (it only exists on screen), using a flat fill instead.
private struct SnapshotKey: EnvironmentKey { static let defaultValue = false }
public extension EnvironmentValues {
    var novaSnapshot: Bool {
        get { self[SnapshotKey.self] }
        set { self[SnapshotKey.self] = newValue }
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// How the glass looks: Liquid Glass (macOS 26 and later) or the classic frosted blur, and how
/// strongly teal tints it.
public struct GlassConfig: Equatable, Sendable {
    public var isLiquid = true
    public var tint = 0.55
    public init(isLiquid: Bool = true, tint: Double = 0.55) {
        self.isLiquid = isLiquid
        self.tint = tint
    }
}

private struct GlassKey: EnvironmentKey { static let defaultValue = GlassConfig() }
public extension EnvironmentValues {
    var novaGlass: GlassConfig {
        get { self[GlassKey.self] }
        set { self[GlassKey.self] = newValue }
    }
}

/// The teal glass. Liquid: the system's Liquid Glass, which refracts and lights what is behind
/// it, tinted teal. Frosted: a live blur with a teal wash. Both get a soft light pooling low in
/// the middle and a bright rim, as in the design.
struct GlassBackground: View {
    var cornerRadius: CGFloat
    @Environment(\.novaSnapshot) private var isSnapshot
    @Environment(\.novaGlass) private var glass

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        // A bright rim on the lit top-left, fading round the sides, catching again bottom-right.
        let rim = shape.strokeBorder(
            LinearGradient(colors: [Color.white.opacity(0.6), Color.white.opacity(0.08), Color.white.opacity(0.28)], startPoint: .topLeading, endPoint: .bottomTrailing),
            lineWidth: 1.2
        )
        let glow = RadialGradient(colors: [Color.white.opacity(0.14), .clear], center: UnitPoint(x: 0.45, y: 0.85), startRadius: 4, endRadius: 220)
        // Light catching the top edge of the glass, and a little depth along the bottom.
        let specular = LinearGradient(
            stops: [.init(color: Color.white.opacity(0.28), location: 0), .init(color: Color.white.opacity(0.06), location: 0.32), .init(color: .clear, location: 0.55)],
            startPoint: .top, endPoint: .bottom
        )
        let depth = LinearGradient(colors: [.clear, Color.black.opacity(0.16)], startPoint: UnitPoint(x: 0.5, y: 0.6), endPoint: .bottom)
        Group {
            if #available(macOS 26.0, *), glass.isLiquid, !isSnapshot {
                // The glass takes on the active app's look; when Nova is in the background that
                // drains the tint, so the teal is painted in as well.
                // A light teal wash, so the refraction of what is behind still shows.
                ZStack {
                    LinearGradient(
                        colors: [NovaTheme.glassTop.opacity(0.08 + glass.tint * 0.38), NovaTheme.glassBottom.opacity(0.12 + glass.tint * 0.42)],
                        startPoint: .top, endPoint: .bottom
                    )
                    glow
                    specular
                    depth
                }
                .clipShape(shape)
                .glassEffect(.regular.tint(NovaTheme.glassTop.opacity(0.1 + glass.tint * 0.55)).interactive(), in: shape)
            } else {
                ZStack {
                    if !isSnapshot { VisualEffect() }
                    LinearGradient(
                        colors: [NovaTheme.glassTop.opacity(isSnapshot ? 1 : 0.35 + glass.tint * 0.6), NovaTheme.glassBottom.opacity(isSnapshot ? 1 : 0.4 + glass.tint * 0.55)],
                        startPoint: .top, endPoint: .bottom
                    )
                    glow
                    specular
                    depth
                }
                .clipShape(shape)
            }
        }
        .overlay(rim)
    }
}

````

### `Sources/NovaConversation/ConversationStore.swift`

````swift
import Foundation
import NovaCore

/// The spoken conversation as captions: what the person said and what Claude said back,
/// newest last. Built only from parlar's caption events, so it shows exactly what was heard
/// and spoken. The last 200 lines; saved between runs only when a store file is set
/// (the Keep conversation history setting), readable only by this user.
@MainActor
public final class ConversationStore: ObservableObject {
    public struct Line: Identifiable, Equatable, Sendable, Codable {
        public enum Speaker: String, Sendable, Codable { case user, agent, parlar, nova }
        public let id: UUID
        public let speaker: Speaker
        public let text: String
        public let session: String?
        public let at: Date
    }

    @Published public private(set) var lines: [Line] = []
    /// The words heard so far for the line being spoken; replaced by each partial, cleared by the final line.
    @Published public private(set) var partial: String?

    public static let limit = 200

    /// Where the conversation is kept between runs, or nil to keep it in memory only.
    public var storeURL: URL? {
        didSet { if storeURL == nil { removeSavedFile(oldValue) } else { load() } }
    }
    private var saveWork: DispatchWorkItem?

    public static var defaultStoreURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Nova/conversation.json")
    }

    public init(storeURL: URL? = nil) {
        self.storeURL = storeURL
        load()
    }

    private func load() {
        guard let storeURL, let data = try? Data(contentsOf: storeURL),
              let saved = try? JSONDecoder().decode([Line].self, from: data) else { return }
        lines = Array(saved.suffix(Self.limit))
    }

    /// Saves a second after the last change, readable only by this user.
    private func scheduleSave() {
        guard let storeURL else { return }
        saveWork?.cancel()
        let snapshot = lines
        let work = DispatchWorkItem {
            let fm = FileManager.default
            try? fm.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: storeURL, options: [.atomic, .completeFileProtection])
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func removeSavedFile(_ url: URL?) {
        saveWork?.cancel()
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    /// Writes any pending save now (on quit).
    public func flush() {
        guard let work = saveWork, !work.isCancelled else { return }
        work.perform()
        work.cancel()
    }

    public func apply(_ event: ParlarEvent) {
        guard case let .caption(caption) = event else { return }
        let text = caption.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if caption.partial {
            partial = text.isEmpty ? nil : text
            return
        }
        guard !text.isEmpty else { return }
        let speaker = Line.Speaker(rawValue: caption.who) ?? .agent
        if speaker == .user { partial = nil }
        lines.append(Line(id: UUID(), speaker: speaker, text: text, session: caption.session, at: Date()))
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
        scheduleSave()
    }

    /// The single line the compact companion shows: the words being heard, else the last line.
    public var headline: String? { partial ?? lines.last?.text }

    /// Adds a line Nova said itself (an instant status answer), kept apart from Claude's.
    public func addNova(_ text: String) {
        lines.append(Line(id: UUID(), speaker: .nova, text: text, session: nil, at: Date()))
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
        scheduleSave()
    }

    /// Forgets the conversation, here and on disk.
    public func clear() {
        lines.removeAll()
        partial = nil
        removeSavedFile(storeURL)
    }
}

````

### `Sources/NovaConversation/Intent.swift`

````swift
import Foundation

/// What a finished spoken turn is for. Nova uses it only to answer status questions on the spot
/// and to label the timing record; your words still go to Claude through parlar unchanged.
public enum Intent: String, Codable, Sendable, CaseIterable {
    case statusQuestion, cancel, correction, question, instruction, acknowledgement, greeting, fragment, smallTalk

    /// Verbs that start a request for work. "Can you <verb>" and "<verb> ..." are instructions.
    static let actionVerbs = ["fix", "add", "make", "build", "create", "run", "check", "update", "change", "remove", "delete", "write",
                              "open", "move", "rename", "test", "deploy", "commit", "push", "implement", "improve", "install", "set up",
                              "setup", "refactor", "debug", "investigate", "review", "audit", "design", "generate", "convert", "migrate",
                              "clean up", "find", "show", "look into", "start", "stop", "connect", "configure", "upgrade", "optimize",
                              "summarize", "draft", "prepare", "send", "schedule", "back up", "backup", "organize", "analyze", "research"]
    static var verbPattern: String { actionVerbs.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") }

    public static func of(_ raw: String) -> Intent {
        let text = clean(raw)
        let words = text.split(separator: " ")
        guard !words.isEmpty else { return .fragment }
        func starts(_ patterns: [String]) -> Bool { patterns.contains { text.range(of: "^(\($0))\\b", options: .regularExpression) != nil } }
        func has(_ patterns: [String]) -> Bool { patterns.contains { text.range(of: $0, options: .regularExpression) != nil } }

        // Trailing "and", "so", "um": the sentence was not finished.
        if text.range(of: "\\b(and|so|but|or|um|uh|like|because|then|the|a|to)$", options: .regularExpression) != nil, words.count < 25 { return .fragment }
        if starts(["stop", "cancel", "abort", "never ?mind", "forget it", "hold on,? stop"]) || has(["\\bstop (that|it|working|the task)\\b", "\\bcancel (that|it|the task)\\b"]) { return .cancel }
        if has(["what('s| is) (the )?status", "^status\\b", "how('s| is) it going", "how (are|is) (it|things|the work) (going|coming)",
                "what are you (doing|working on|up to)", "what is claude (doing|working on)", "are you (done|finished)", "is it (done|finished|ready)",
                "where are (we|you)( at)?", "how far (along )?(are|is)", "(any )?progress\\b", "what('s| is) happening", "what did you (find|change)",
                "how long (will|is) (it|this)"]) { return .statusQuestion }
        if starts(["no,? i meant", "i meant", "actually,?", "sorry,? i meant", "scratch that", "not that", "no wait", "wait,? no", "i mean"]) { return .correction }
        if starts(["hi", "hello", "hey( nova| claude)?$", "good (morning|afternoon|evening)"]) && words.count <= 4 { return .greeting }
        if words.count <= 3, starts(["ok(ay)?", "thanks?( you)?", "got it", "cool", "great", "nice", "yes", "yeah", "yep", "no", "nope", "sure", "fine", "alright", "right", "perfect", "sounds good"]) { return .acknowledgement }
        if starts(["(can|could|would|will) you (please |also |just )?(\(verbPattern))", "(i|we) (want|need) (you )?to (\(verbPattern))", "(i|we)'?d like (you )?to (\(verbPattern))",
                   "(please |also |now )?(\(verbPattern)) .{8,}"]) { return .instruction }
        if text.hasSuffix("?") || starts(["what", "why", "how", "when", "where", "which", "who", "is", "are", "do", "does", "did", "can", "could", "should", "will", "would", "have", "has"]) { return .question }
        if starts(["please", "\(verbPattern)", "look", "go", "try", "use", "let's", "lets", "i want", "i need", "we need"]) { return .instruction }
        if words.count <= 2 { return .fragment }
        return .smallTalk
    }

    /// Lower case, fillers out ("um", "uh", "you know"), one space between words.
    static func clean(_ raw: String) -> String {
        var t = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let keepQuestion = t.hasSuffix("?")
        t = t.replacingOccurrences(of: "[.!,;:]+$", with: "", options: .regularExpression)
        // Speech recognition mishears the wake word ("no va", "at last"), so those count as Nova too.
        t = t.replacingOccurrences(of: "^((hey|hi|ok|okay) )?(nova|no va|noah|atlas|at last|claude)[, ]+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "^(um+|uh+|er+|hmm+|so|okay so|ok so|well|then|and)[, ]+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\b(um+|uh+|er+|you know)\\b", with: " ", options: .regularExpression)
        // A word said twice in a row ("the the", "right, right") is a stumble, not two words.
        t = t.replacingOccurrences(of: "\\b([a-z']+)[, ]+\\1\\b", with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if keepQuestion && !t.hasSuffix("?") { t += "?" }
        return t
    }

    /// The request in a few clean words, for a task title: politeness and wake words off, first letter up.
    public static func workTitle(of raw: String, limit: Int = 80) -> String {
        var t = clean(raw)
        t = t.replacingOccurrences(of: "^((can|could|would|will) you|(i|we)'?d like you to|(i|we) (want|need) you to|(i|we) (want|need) to|please)( (please|also|just))?[, ]+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "[?.!]+$", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        guard let first = t.first else { return "" }
        t = first.uppercased() + t.dropFirst()
        return t.count > limit ? String(t.prefix(limit - 1)) + "…" : t
    }
}

````

### `Sources/NovaConversation/NewWork.swift`

````swift
import Foundation

/// When a spoken request should open a session of its own instead of piling into the one that is
/// busy. Pure rules, so every condition is tested. Opening a session starts real work, so the rule
/// is strict: a clear request, not small talk or room noise, and never while another is running.
public enum NewWorkRule {
    /// A request with no "new task" wording needs this many words, so a stray phrase never counts.
    public static let minWords = 5
    /// At most one opened session per this many seconds, and `hourlyLimit` per hour.
    public static let cooldown: TimeInterval = 120
    public static let hourlyLimit = 3

    public enum Reason: String, Equatable, Sendable {
        case off, notARequest, tooShort, currentSessionFree, noFolder, alreadyRunning, tooSoon, hourlyLimit
    }

    public enum Decision: Equatable, Sendable {
        /// Open a new session. `title` is the task name; `request` is what the new session is asked.
        case open(title: String, request: String)
        case skip(Reason)
    }

    /// "New task: ...", "start a new session to ...", "also ...", "in a separate session": you said it is new.
    static let markers = [
        "(this is )?(a )?new (task|session|work|job)( is)?",
        "(start|open|begin|create|spin up) (a |another )?(new |separate )?(session|task)( to| for| and)?",
        "(another|one more|separate) (task|thing|job)",
        "also",
    ]

    /// The request with the "new task" wording taken off, and whether it was there.
    static func stripMarker(_ text: String) -> (rest: String, marked: Bool) {
        let clean = Intent.clean(text)
        for marker in markers {
            if let r = clean.range(of: "^(\(marker))\\b[:,]?\\s*", options: .regularExpression) {
                return (String(clean[r.upperBound...]), true)
            }
        }
        if let r = clean.range(of: "\\s+in (a|another) (new |separate )?session$", options: .regularExpression) {
            return (String(clean[..<r.lowerBound]), true)
        }
        return (clean, false)
    }

    public static func decide(
        text: String, enabled: Bool, focusedIsBusy: Bool, managedRunning: Bool, hasFolder: Bool,
        secondsSinceLast: TimeInterval?, opensThisHour: Int
    ) -> Decision {
        guard enabled else { return .skip(.off) }
        guard !managedRunning else { return .skip(.alreadyRunning) }
        guard hasFolder else { return .skip(.noFolder) }
        let (rest, marked) = stripMarker(text)
        let intent = Intent.of(rest)
        let words = rest.split(separator: " ").count
        if marked {
            let notWork: Set<Intent> = [.cancel, .statusQuestion, .acknowledgement, .greeting, .fragment]
            guard words >= 3, !notWork.contains(intent) else { return .skip(.notARequest) }
        } else {
            guard intent == .instruction else { return .skip(.notARequest) }
            guard words >= minWords else { return .skip(.tooShort) }
            guard focusedIsBusy else { return .skip(.currentSessionFree) }
        }
        if let last = secondsSinceLast, last < cooldown { return .skip(.tooSoon) }
        guard opensThisHour < hourlyLimit else { return .skip(.hourlyLimit) }
        let title = Intent.workTitle(of: rest)
        guard !title.isEmpty else { return .skip(.notARequest) }
        return .open(title: title, request: title)
    }
}

````

### `Sources/NovaConversation/TurnTracer.swift`

````swift
import Combine
import Foundation
import NovaCore

/// The timing of one spoken turn, from your voice to Claude's first spoken reply. Numbers only:
/// no audio and no words are kept, just the word count and what kind of turn it was.
public struct TurnRecord: Codable, Equatable, Sendable {
    public var releasedAt: Date
    public var words: Int
    public var intent: Intent
    /// How long you spoke (first to last voiced audio).
    public var speechMs: Int?
    /// From your last voiced audio to parlar releasing the turn (end-of-turn wait).
    public var endOfTurnMs: Int?
    /// From release to Claude Code receiving the words (parlar delivers at a tool boundary).
    public var deliveryMs: Int?
    /// From Claude receiving the words to its first spoken reply (model and tool time).
    public var replyMs: Int?
    /// From release to the first sound of Claude's voice.
    public var firstAudioMs: Int?
    /// Times you were cut off or cut Claude off during this turn.
    public var interruptions: Int = 0
}

/// Pure timing logic, fed timestamped events; the app wraps it in `TurnTracer`.
public struct TurnTimer: Sendable {
    /// User level from parlard (peak × 6, capped at 1) counted as speech.
    public static let voiced = 0.1
    /// Agent level counted as Claude's voice.
    public static let agentVoiced = 0.05
    /// A turn still waiting for Claude is closed after this long, with what it has.
    public static let giveUpAfter: TimeInterval = 180
    /// A turn Claude Code has not received after this long shows the "queued" notice.
    public static let queuedAfter: TimeInterval = 8

    private var speechStart: Date?
    private var lastVoiced: Date?
    private var interruptions = 0
    public private(set) var open: [TurnRecord] = []

    public init() {}

    public mutating func audio(user: Double, agent: Double, at: Date) {
        if user >= Self.voiced {
            if speechStart == nil { speechStart = at }
            lastVoiced = at
        }
        if agent >= Self.agentVoiced, let i = open.lastIndex(where: { $0.firstAudioMs == nil }) {
            open[i].firstAudioMs = ms(open[i].releasedAt, at)
        }
    }

    public mutating func interrupted() { interruptions += 1 }

    /// parlar released a finished turn (its final caption).
    public mutating func released(text: String, at: Date) {
        var record = TurnRecord(releasedAt: at, words: text.split(separator: " ").count, intent: Intent.of(text))
        if let start = speechStart, let last = lastVoiced, last >= start {
            record.speechMs = ms(start, last)
            record.endOfTurnMs = ms(last, at)
        }
        record.interruptions = interruptions
        open.append(record)
        speechStart = nil
        lastVoiced = nil
        interruptions = 0
    }

    /// Claude Code received spoken words (transcript time). Each delivered line matches the oldest
    /// turn still waiting; several lines handed over together arrive as several calls.
    public mutating func delivered(at: Date) {
        guard let i = open.firstIndex(where: { $0.deliveryMs == nil && $0.releasedAt <= at.addingTimeInterval(2) }) else { return }
        open[i].deliveryMs = max(0, ms(open[i].releasedAt, at))
    }

    /// Claude spoke (transcript time of its say call).
    public mutating func said(at: Date) {
        guard let i = open.firstIndex(where: { $0.deliveryMs != nil && $0.replyMs == nil }) else { return }
        let deliveredAt = open[i].releasedAt.addingTimeInterval(Double(open[i].deliveryMs ?? 0) / 1000)
        open[i].replyMs = max(0, ms(deliveredAt, at))
    }

    /// Whole seconds the oldest turn has waited for Claude Code to receive it, once that passes
    /// `queuedAfter`. parlar hands words over at a tool boundary, so a busy Claude holds them.
    public func queuedSeconds(now: Date) -> Int? {
        guard let r = open.first(where: { $0.deliveryMs == nil }) else { return nil }
        let waited = now.timeIntervalSince(r.releasedAt)
        return waited >= Self.queuedAfter ? Int(waited) : nil
    }

    /// Turns that are finished (replied and heard) or given up on; they leave `open`.
    public mutating func closed(now: Date) -> [TurnRecord] {
        var done: [TurnRecord] = []
        open.removeAll { r in
            let complete = r.replyMs != nil && r.firstAudioMs != nil
            let stale = now.timeIntervalSince(r.releasedAt) > Self.giveUpAfter
            if complete || stale { done.append(r) }
            return complete || stale
        }
        return done
    }

    private func ms(_ a: Date, _ b: Date) -> Int { Int((b.timeIntervalSince(a) * 1000).rounded()) }
}

/// Median and 90th percentile of each timing, over recent turns.
public struct TurnSummary: Equatable, Sendable {
    public struct Stat: Equatable, Sendable {
        public var median: Int
        public var p90: Int
        public var count: Int
    }
    public var turns: Int
    public var endOfTurn: Stat?
    public var delivery: Stat?
    public var reply: Stat?
    public var firstAudio: Stat?
    public var interruptions: Int

    public static func of(_ records: [TurnRecord]) -> TurnSummary {
        func stat(_ values: [Int]) -> Stat? {
            guard !values.isEmpty else { return nil }
            let s = values.sorted()
            return Stat(median: s[s.count / 2], p90: s[min(s.count - 1, Int(Double(s.count) * 0.9))], count: s.count)
        }
        return TurnSummary(
            turns: records.count,
            endOfTurn: stat(records.compactMap(\.endOfTurnMs)),
            delivery: stat(records.compactMap(\.deliveryMs)),
            reply: stat(records.compactMap(\.replyMs)),
            firstAudio: stat(records.compactMap(\.firstAudioMs)),
            interruptions: records.reduce(0) { $0 + $1.interruptions }
        )
    }
}

/// Times every spoken turn from parlar's live events and Claude's transcript, and keeps the last
/// 500 records in `~/Library/Application Support/Nova/turns.jsonl` (numbers only, readable only by you).
@MainActor
public final class TurnTracer: ObservableObject {
    @Published public private(set) var summary = TurnSummary.of([])
    @Published public private(set) var recent: [TurnRecord] = []
    /// Seconds your last words have waited for Claude Code; nil when nothing is queued.
    @Published public private(set) var queuedSeconds: Int?
    private var timer = TurnTimer()
    private let storeURL: URL?
    private var tick: Timer?

    public static let keep = 500
    public static var defaultStoreURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nova/turns.jsonl")
    }

    public init(storeURL: URL? = nil) {
        self.storeURL = storeURL
        recent = Self.load(storeURL)
        summary = TurnSummary.of(Array(recent.suffix(100)))
    }

    public func ingest(_ event: ParlarEvent, at: Date) {
        switch event {
        case let .levels(user, agent):
            timer.audio(user: user, agent: agent, at: at)
        case let .caption(c) where c.who == "user" && !c.partial && !c.text.trimmingCharacters(in: .whitespaces).isEmpty:
            timer.released(text: c.text, at: at)
            startTicking()
        case let .phase(p, _, _) where p == .interrupting:
            timer.interrupted()
        default:
            return
        }
        collect(now: at)
    }

    public func delivered(at: Date) { timer.delivered(at: at); collect(now: Date()) }
    public func said(at: Date) { timer.said(at: at); collect(now: Date()) }

    private func startTicking() {
        guard tick == nil else { return }
        // Only while turns are open, to close stale ones; stops itself.
        tick = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.collect(now: Date()) }
        }
    }

    private func collect(now: Date) {
        let done = timer.closed(now: now)
        if timer.open.isEmpty { tick?.invalidate(); tick = nil }
        // Assign only a real change: every assignment of a @Published value redraws Nova.
        let queued = timer.queuedSeconds(now: now)
        if queued != queuedSeconds { queuedSeconds = queued }
        guard !done.isEmpty else { return }
        recent = Array((recent + done).suffix(Self.keep))
        summary = TurnSummary.of(Array(recent.suffix(100)))
        save(done)
    }

    private func save(_ records: [TurnRecord]) {
        guard let storeURL else { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let lines = recent.compactMap { (try? enc.encode($0)).map { String(decoding: $0, as: UTF8.self) } }.joined(separator: "\n") + "\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? Data(lines.utf8).write(to: storeURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
    }

    public static func load(_ url: URL?) -> [TurnRecord] {
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return text.split(separator: "\n").compactMap { try? dec.decode(TurnRecord.self, from: Data($0.utf8)) }
    }

    public func clear() {
        recent = []
        summary = TurnSummary.of([])
        if let storeURL { try? FileManager.default.removeItem(at: storeURL) }
    }
}

````

### `Sources/NovaConversation/UtteranceLog.swift`

````swift
import Foundation
import NovaCore

/// One step in the life of a spoken utterance, as one JSON line. Never the words: only counts,
/// the kind of turn, timings and the Claude session id.
public struct UtteranceEvent: Codable, Equatable, Sendable {
    public enum Step: String, Codable, Sendable {
        /// parlard released a finished turn (its final caption).
        case captured
        /// Which session had voice focus at release; `session` is nil when none did.
        case routed
        /// Nova resent the words after a drop (your click on Resend).
        case resent
        /// Claude Code has the words (transcript time).
        case delivered
        /// Claude's first spoken reply after delivery.
        case replied
        /// The end of the utterance: see `outcome`.
        case outcome
    }

    public enum Outcome: String, Codable, Sendable {
        case replied, dropped, empty, stale
    }

    /// Schema version.
    public var v = 1
    /// This Nova process; changes on every start, so a restart shows as a new run.
    public var run: String
    /// Utterance id within the run, "n1", "n2"…
    public var id: String
    /// Line number within the run, so a reader can spot gaps.
    public var seq: Int
    public var step: Step
    public var at: Date
    public var session: String?
    /// Milliseconds since `captured`.
    public var ms: Int?
    public var words: Int?
    public var intent: Intent?
    public var outcome: Outcome?
}

/// Pure bookkeeping for the event log, fed timestamped steps; `UtteranceLog` adds the file.
/// Deliveries and replies match the oldest utterance still waiting, as parlar hands them over in order.
public struct UtteranceTracker: Sendable {
    public static let giveUpAfter: TimeInterval = 180

    struct Open: Sendable {
        var id: String
        var capturedAt: Date
        var session: String?
        var delivered: Date?
    }

    public let run: String
    private var nextID = 0
    private var seq = 0
    private var open: [Open] = []

    public init(run: String = String(UUID().uuidString.prefix(8)).lowercased()) {
        self.run = run
    }

    public var openCount: Int { open.count }

    private mutating func line(_ id: String, _ step: UtteranceEvent.Step, _ at: Date, session: String? = nil, since: Date? = nil,
                               words: Int? = nil, intent: Intent? = nil, outcome: UtteranceEvent.Outcome? = nil) -> UtteranceEvent {
        seq += 1
        return UtteranceEvent(run: run, id: id, seq: seq, step: step, at: at, session: session,
                              ms: since.map { max(0, Int((at.timeIntervalSince($0) * 1000).rounded())) },
                              words: words, intent: intent, outcome: outcome)
    }

    /// A final caption. An empty one ends at once with outcome `empty`. Returns the id and the lines.
    public mutating func captured(text: String, at: Date) -> (id: String, lines: [UtteranceEvent]) {
        nextID += 1
        let id = "n\(nextID)"
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = clean.split(separator: " ").count
        var out = [line(id, .captured, at, words: words, intent: clean.isEmpty ? nil : Intent.of(clean))]
        if clean.isEmpty {
            out.append(line(id, .outcome, at, since: at, outcome: .empty))
        } else {
            open.append(Open(id: id, capturedAt: at))
        }
        return (id, out)
    }

    /// The focused session at release. No session means parlard dropped the words. When Nova could
    /// not read the focus (`known` false) the line has no session and the utterance stays open.
    public mutating func routed(_ id: String, session: String?, known: Bool = true, at: Date) -> [UtteranceEvent] {
        guard let i = open.firstIndex(where: { $0.id == id }) else { return [] }
        open[i].session = session
        let start = open[i].capturedAt
        var out = [line(id, .routed, at, session: known ? session : nil, since: start)]
        if known, session == nil {
            open.remove(at: i)
            out.append(line(id, .outcome, at, since: start, outcome: .dropped))
        }
        return out
    }

    /// A dropped utterance sent again by hand; it waits for delivery once more.
    public mutating func resent(_ id: String, session: String?, at: Date) -> [UtteranceEvent] {
        open.append(Open(id: id, capturedAt: at, session: session))
        return [line(id, .resent, at, session: session)]
    }

    /// Claude Code received spoken words. A second delivery with nobody waiting is not counted twice.
    public mutating func delivered(at: Date) -> [UtteranceEvent] {
        guard let i = open.firstIndex(where: { $0.delivered == nil && $0.capturedAt <= at.addingTimeInterval(2) }) else { return [] }
        open[i].delivered = at
        return [line(open[i].id, .delivered, at, session: open[i].session, since: open[i].capturedAt)]
    }

    /// Claude spoke: the oldest delivered utterance is answered and ends.
    public mutating func replied(at: Date) -> [UtteranceEvent] {
        guard let i = open.firstIndex(where: { $0.delivered != nil }) else { return [] }
        let u = open.remove(at: i)
        return [line(u.id, .replied, at, session: u.session, since: u.capturedAt),
                line(u.id, .outcome, at, session: u.session, since: u.capturedAt, outcome: .replied)]
    }

    /// Utterances waiting longer than `giveUpAfter` end as `stale`.
    public mutating func expire(now: Date) -> [UtteranceEvent] {
        let stale = open.filter { now.timeIntervalSince($0.capturedAt) > Self.giveUpAfter }
        open.removeAll { now.timeIntervalSince($0.capturedAt) > Self.giveUpAfter }
        return stale.map { line($0.id, .outcome, now, session: $0.session, since: $0.capturedAt, outcome: .stale) }
    }
}

/// Appends each utterance step to `~/Library/Application Support/Nova/events.jsonl` (readable only
/// by you), for NovaBench and for diagnosing lost speech. Numbers only, never words. The file rolls
/// over to `events.1.jsonl` at 5 MB.
@MainActor
public final class UtteranceLog {
    public private(set) var tracker = UtteranceTracker()
    private let storeURL: URL?
    private var tick: Timer?
    /// Every line written, for tests and for runs without a file.
    public private(set) var written: [UtteranceEvent] = []

    public static let maxBytes = 5 * 1024 * 1024
    public static var defaultStoreURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nova/events.jsonl")
    }

    public init(storeURL: URL? = nil) {
        self.storeURL = storeURL
    }

    @discardableResult
    public func captured(text: String, at: Date = Date()) -> String {
        let r = tracker.captured(text: text, at: at)
        write(r.lines)
        startTicking()
        return r.id
    }

    public func routed(_ id: String, session: String?, known: Bool = true, at: Date = Date()) { write(tracker.routed(id, session: session, known: known, at: at)) }
    public func resent(_ id: String, session: String?, at: Date = Date()) { write(tracker.resent(id, session: session, at: at)); startTicking() }
    public func delivered(at: Date) { write(tracker.delivered(at: at)) }
    public func replied(at: Date) { write(tracker.replied(at: at)) }
    public func expire(now: Date = Date()) {
        write(tracker.expire(now: now))
        if tracker.openCount == 0 { tick?.invalidate(); tick = nil }
    }

    private func startTicking() {
        guard tick == nil else { return }
        tick = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.expire() }
        }
    }

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, enc in
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var c = enc.singleValueContainer()
            try c.encode(f.string(from: date))
        }
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private func write(_ lines: [UtteranceEvent]) {
        guard !lines.isEmpty else { return }
        written.append(contentsOf: lines)
        if written.count > 1000 { written.removeFirst(written.count - 1000) }
        guard let storeURL else { return }
        let text = lines.compactMap { (try? Self.encoder.encode($0)).map { String(decoding: $0, as: UTF8.self) } }.joined(separator: "\n") + "\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let size = (try? fm.attributesOfItem(atPath: storeURL.path))?[.size] as? Int, size > Self.maxBytes {
            let old = storeURL.deletingPathExtension().appendingPathExtension("1.jsonl")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: storeURL, to: old)
        }
        if !fm.fileExists(atPath: storeURL.path) {
            fm.createFile(atPath: storeURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: storeURL) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(text.utf8))
    }
}

````

### `Sources/NovaCore/AutoRules.swift`

````swift
import Foundation

/// When the details panel closes or opens by itself. Pure rules, so they can be checked without a window.
public enum PanelRules {
    /// Seconds of quiet (no pointer, no tool running, no conversation) before the panel folds away.
    public static let idleLimit: TimeInterval = 90
    /// After the person closes the panel themselves, it will not pop open again for this long.
    public static let respectUserFor: TimeInterval = 120

    public static func shouldCollapse(isExpanded: Bool, secondsIdle: TimeInterval, isHovering: Bool, isBusy: Bool) -> Bool {
        isExpanded && !isHovering && !isBusy && secondsIdle >= idleLimit
    }

    /// A newly failed tool is worth a look, unless the person has just closed the panel on purpose.
    public static func shouldExpand(isExpanded: Bool, newFailures: Int, secondsSinceUserClosed: TimeInterval?) -> Bool {
        guard !isExpanded, newFailures > 0 else { return false }
        if let closed = secondsSinceUserClosed, closed < respectUserFor { return false }
        return true
    }
}

/// When Nova may hand voice focus back to a session. Speech heard with no session in focus is dropped by
/// parlard, so a live conversation with nobody focused is a fault worth repairing, carefully.
public enum FocusRules {
    public static let cooldown: TimeInterval = 20

    /// The session to focus, or nil. Never steals focus: only acts while a conversation is on and nothing is
    /// focused, and picks the one remembered from before, or the only one attached.
    public static func sessionToFocus(
        ids: [String], focusedID: String?, remembered: String?, isLive: Bool, secondsSinceAttempt: TimeInterval?
    ) -> String? {
        guard isLive, focusedID == nil, !ids.isEmpty else { return nil }
        if let last = secondsSinceAttempt, last < cooldown { return nil }
        if let remembered, ids.contains(remembered) { return remembered }
        return ids.count == 1 ? ids[0] : nil
    }
}

/// When Nova turns a conversation back on after it stopped by itself. parlard can close the mic while a
/// session is still working, and a closed mic means nothing you say is heard. Pure rules: it never acts
/// when you pressed Stop in Nova, and it gives up if the restarts do not stick.
public enum VoiceKeepAlive {
    /// The conversation must stay stopped this long before Nova acts (a restart on parlard's side is quick).
    public static let settle: TimeInterval = 2
    /// At most one restart per this many seconds.
    public static let cooldown: TimeInterval = 30
    /// After this many restarts inside `window`, Nova stops trying until the window passes.
    public static let giveUpAfter = 3
    public static let window: TimeInterval = 600

    public static func shouldRestart(
        enabled: Bool, phase: VoicePhase, stoppedForSeconds: TimeInterval?, stoppedByUser: Bool, hasSession: Bool,
        secondsSinceRestart: TimeInterval?, restartsInWindow: Int
    ) -> Bool {
        guard enabled, phase == .stopped, !stoppedByUser, hasSession, let stopped = stoppedForSeconds, stopped >= settle else { return false }
        if let last = secondsSinceRestart, last < cooldown { return false }
        return restartsInWindow < giveUpAfter
    }
}


````

### `Sources/NovaCore/Faults.swift`

````swift
import Foundation

/// Failures NovaBench can switch on to test Nova's reliability. Each one is simulated at Nova's own
/// boundary (Nova never touches audio or parlard itself):
///
/// - `droppedFrames`: every second event from `parlar ctl watch` is lost before Nova sees it.
/// - `emptyFinal`: final captions of your speech arrive with no words.
/// - `routerFailure`: `parlar ctl state` fails, so Nova cannot see which session has focus.
/// - `claudeDisconnect`: Claude's transcript stops reaching Nova (no deliveries, no replies).
/// - `submissionTimeout`: sending words to parlard (Resend, typed text) times out.
/// - `duplicateDelivery`: each delivery to Claude is reported twice.
/// - `queueOverflow`: each final caption is followed by a burst of 2,000 level events.
/// - `restart`: Nova exits (status 75) right after the first final caption, as in a crash.
public enum Fault: String, CaseIterable, Sendable {
    case droppedFrames = "dropped-frames"
    case emptyFinal = "empty-final"
    case routerFailure = "router-failure"
    case claudeDisconnect = "claude-disconnect"
    case submissionTimeout = "submission-timeout"
    case duplicateDelivery = "duplicate-delivery"
    case queueOverflow = "queue-overflow"
    case restart
}

/// The switch for `Fault`s. Faults exist only in a build made with `-DNOVA_FAULTS`
/// (`scripts/build-faults.sh`); the normal and installed builds compile none of this in, and
/// `on(_:)` is always false there. In a fault build they are chosen with the environment variable
/// `NOVA_FAULTS`, a comma-separated list such as `empty-final,router-failure`.
public enum Faults {
    #if NOVA_FAULTS
    public static let isCompiledIn = true
    nonisolated(unsafe) public static var active: Set<Fault> = parse(ProcessInfo.processInfo.environment["NOVA_FAULTS"])
    #else
    public static let isCompiledIn = false
    #endif

    @inline(__always)
    public static func on(_ fault: Fault) -> Bool {
        #if NOVA_FAULTS
        return active.contains(fault)
        #else
        return false
        #endif
    }

    /// Unknown names are ignored.
    public static func parse(_ list: String?) -> Set<Fault> {
        Set((list ?? "").split(separator: ",").compactMap { Fault(rawValue: $0.trimmingCharacters(in: .whitespaces)) })
    }

    #if NOVA_FAULTS
    nonisolated(unsafe) private static var dropToggle = false
    /// For `droppedFrames`: true for every second event.
    public static func dropThisEvent() -> Bool {
        dropToggle.toggle()
        return dropToggle
    }
    #endif
}

````

### `Sources/NovaCore/Models.swift`

````swift
import Foundation
import os

/// Shared logger. Messages go to the unified log under subsystem `dev.nova.app`
/// (`log stream --predicate 'subsystem == "dev.nova.app"'`).
public enum NovaLog {
    public static let voice = Logger(subsystem: "dev.nova.app", category: "voice")
    public static let claude = Logger(subsystem: "dev.nova.app", category: "claude")
    public static let app = Logger(subsystem: "dev.nova.app", category: "app")
}

/// The voice phase as parlard reports it, plus `unavailable` when Nova cannot reach parlard.
public enum VoicePhase: String, Codable, Sendable, CaseIterable {
    case stopped, connecting, ready, listening, working, speaking, interrupting
    case unavailable

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        // A phase a newer parlard adds should not break decoding.
        self = VoicePhase(rawValue: raw) ?? .ready
    }

    public var isLive: Bool { self != .stopped && self != .unavailable }
}

/// One harness session parlard knows about (`parlar ctl state`).
public struct VoiceSession: Codable, Equatable, Sendable, Identifiable {
    public var session: String?
    public var harness: String
    public var cwd: String
    public var focused: Bool
    public var pending: Int
    public var waiting: Bool

    public var id: String { session ?? cwd }

    public init(session: String?, harness: String, cwd: String, focused: Bool, pending: Int = 0, waiting: Bool = false) {
        self.session = session
        self.harness = harness
        self.cwd = cwd
        self.focused = focused
        self.pending = pending
        self.waiting = waiting
    }
}

/// `parlar ctl state` output.
public struct VoiceStateReport: Codable, Equatable, Sendable {
    public var phase: VoicePhase
    public var active: Bool
    public var micMuted: Bool
    public var voiceOff: Bool
    public var sessions: [VoiceSession]
}

public struct Caption: Equatable, Sendable {
    public var who: String
    public var text: String
    public var session: String?
    public var partial: Bool
    public var call: String?
}

/// One line of `parlar ctl watch`: the events parlar's own indicators draw from.
public enum ParlarEvent: Equatable, Sendable {
    case notice(String)
    case phase(VoicePhase, micMuted: Bool, voiceOff: Bool)
    case levels(user: Double, agent: Double)
    case tool(ok: Bool, name: String?)
    case caption(Caption)
    case unknown(String)

    private struct Raw: Decodable {
        var ui: String
        var text: String?
        var phase: VoicePhase?
        var micMuted: Bool?
        var voiceOff: Bool?
        var user: Double?
        var agent: Double?
        var ok: Bool?
        var name: String?
        var who: String?
        var session: String?
        var partial: Bool?
        var call: String?
    }

    /// Decodes one JSON line; nil for a line that is not JSON at all.
    public static func decode(line: String) -> ParlarEvent? {
        guard let data = line.data(using: .utf8), let raw = try? JSONCoding.decoder.decode(Raw.self, from: data) else {
            return nil
        }
        switch raw.ui {
        case "notice": return .notice(raw.text ?? "")
        case "phase": return .phase(raw.phase ?? .ready, micMuted: raw.micMuted ?? false, voiceOff: raw.voiceOff ?? false)
        case "levels": return .levels(user: clamp(raw.user), agent: clamp(raw.agent))
        case "tool": return .tool(ok: raw.ok ?? true, name: raw.name)
        case "caption":
            return .caption(Caption(who: raw.who ?? "agent", text: raw.text ?? "", session: raw.session, partial: raw.partial ?? false, call: raw.call))
        default: return .unknown(raw.ui)
        }
    }

    private static func clamp(_ v: Double?) -> Double { min(1, max(0, v ?? 0)) }
}

public enum JSONCoding {
    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()
}

/// A step of the agent's task plan, from the plan tool or Claude Code's todo list.
public struct PlanStep: Equatable, Sendable, Identifiable {
    public enum Status: String, Sendable { case pending, inProgress = "in_progress", completed }
    public var content: String
    public var status: Status
    public var id: String { content }

    public init(content: String, status: Status) {
        self.content = content
        self.status = status
    }
}

public extension String {
    /// Last path component of a folder path, for showing a project name.
    var folderName: String {
        let trimmed = hasSuffix("/") ? String(dropLast()) : self
        return (trimmed as NSString).lastPathComponent
    }
}

/// A microphone or speaker parlard can use (`parlar ctl devices`).
public struct AudioDevice: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var current: Bool
}

public struct AudioDevices: Codable, Equatable, Sendable {
    public var inputs: [AudioDevice]
    public var outputs: [AudioDevice]

    public init(inputs: [AudioDevice] = [], outputs: [AudioDevice] = []) {
        self.inputs = inputs
        self.outputs = outputs
    }

    /// One entry per name (some systems list a device several times), the current one kept,
    /// at most six of each kind.
    public var tidy: AudioDevices {
        func clean(_ list: [AudioDevice]) -> [AudioDevice] {
            var seen = Set<String>()
            let ordered = list.filter(\.current) + list.filter { !$0.current }
            return Array(ordered.filter { seen.insert($0.name).inserted }.prefix(6))
        }
        return AudioDevices(inputs: clean(inputs), outputs: clean(outputs))
    }
}


````

### `Sources/NovaCore/PipeStream.swift`

````swift
import Foundation

/// What a child process's output pipe produces, in order: its bytes, then its exit.
public enum PipeEvent: Sendable, Equatable {
    case data(Data)
    case exited(Int32)
}

/// Reads a child's output to the end of the pipe, on one background thread, and delivers the
/// chunks and then the exit status in order.
///
/// `readabilityHandler` plus a `terminationHandler` that clears it can drop the last bytes the
/// child wrote (measured: 1 to 3 % of runs lose the final line). The final line of a managed
/// session is its `result`, which carries the permission requests, so this reads until EOF.
/// If a grandchild keeps the pipe open after the child exits, the exit is still reported after
/// `grace` seconds so a caller is never stuck.
public enum PipeStream {
    public static func events(of process: Process, pipe: Pipe, grace: TimeInterval = 1.0) -> AsyncStream<PipeEvent> {
        AsyncStream { continuation in
            let finished = Finished()
            let finish: @Sendable () -> Void = {
                guard finished.claim() else { return }
                continuation.yield(.exited(process.terminationStatus))
                continuation.finish()
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let handle = pipe.fileHandleForReading
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    continuation.yield(.data(chunk))
                }
                process.waitUntilExit()
                finish()
            }
            // Backstop for a pipe held open by a grandchild.
            let watcher = DispatchQueue.global(qos: .utility)
            DispatchQueue.global(qos: .utility).async {
                process.waitUntilExit()
                watcher.asyncAfter(deadline: .now() + grace) { finish() }
            }
        }
    }

    private final class Finished: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}

/// Reconnect delays that grow while a connection keeps failing and reset only after one has
/// actually lasted. Resetting on any event let a daemon that sent one line and died be
/// retried every second forever.
public struct Backoff: Equatable, Sendable {
    public var delay: TimeInterval
    public let initial: TimeInterval
    public let maximum: TimeInterval
    public let healthyAfter: TimeInterval

    public init(initial: TimeInterval = 1, maximum: TimeInterval = 10, healthyAfter: TimeInterval = 10) {
        self.delay = initial
        self.initial = initial
        self.maximum = maximum
        self.healthyAfter = healthyAfter
    }

    /// The wait before the next attempt, after a connection that lasted `lived` seconds.
    public mutating func next(afterConnectionLasted lived: TimeInterval) -> TimeInterval {
        if lived >= healthyAfter { delay = initial }
        let wait = delay
        delay = min(maximum, delay * 2)
        return wait
    }
}

````

### `Sources/NovaCore/ProcessRunner.swift`

````swift
import Foundation

/// Runs a short-lived process with a timeout, off the main thread.
public enum ProcessRunner {
    public struct Result: Sendable {
        public var ok: Bool
        public var out: String
        public var err: String
        public var status: Int32 = 0

        public init(ok: Bool, out: String, err: String, status: Int32 = 0) {
            self.ok = ok
            self.out = out
            self.err = err
            self.status = status
        }
    }

    public static func run(_ executable: URL, _ args: [String], timeout: TimeInterval, in directory: URL? = nil, environment: [String: String] = [:]) async -> Result {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = args
                if let directory { process.currentDirectoryURL = directory }
                if !environment.isEmpty { process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 } }
                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                // Set before run so a fast exit is never missed.
                let done = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in done.signal() }
                do { try process.run() } catch {
                    continuation.resume(returning: Result(ok: false, out: "", err: error.localizedDescription))
                    return
                }
                // Drain both pipes while the process runs, so a large output cannot fill a pipe and stall it.
                var outData = Data(), errData = Data()
                let reads = DispatchGroup()
                reads.enter()
                DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); reads.leave() }
                reads.enter()
                DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); reads.leave() }
                if done.wait(timeout: .now() + timeout) == .timedOut {
                    process.terminate()
                    continuation.resume(returning: Result(ok: false, out: "", err: "timed out"))
                    return
                }
                reads.wait()
                let o = String(decoding: outData, as: UTF8.self)
                let e = String(decoding: errData, as: UTF8.self)
                continuation.resume(returning: Result(ok: process.terminationStatus == 0, out: o, err: e.trimmingCharacters(in: .whitespacesAndNewlines), status: process.terminationStatus))
            }
        }
    }
}

````

### `Sources/NovaEmotion/EmotionMonitor.swift`

````swift
import Foundation
import NovaCore

/// What the voice engine (`~/.claude/voice-engine`) publishes for a companion: its emotion
/// controller writes `avatar-state.json` on every hook. Nova reads it; it never writes it.
public struct AvatarState: Codable, Equatable, Sendable {
    public var version: Int?
    public var activity: String?
    public var emotion: String?
    public var intensity: Double?
    public var mouthLevel: Double?
    public var blink: Bool?
    public var timestamp: Double?
}

/// The companion's mood, reduced to what the UI draws: a name and a strength from 0 to 1.
public struct Mood: Equatable, Sendable {
    public var emotion: String
    public var intensity: Double
    public var activity: String

    public static let neutral = Mood(emotion: "neutral", intensity: 0.1, activity: "idle")

    /// A state older than this is stale; the companion goes back to neutral.
    public static let freshFor: TimeInterval = 600

    public static func from(_ state: AvatarState, now: Date = Date()) -> Mood {
        guard let at = state.timestamp, now.timeIntervalSince1970 - at < freshFor else { return .neutral }
        return Mood(
            emotion: state.emotion ?? "neutral",
            intensity: min(1, max(0, state.intensity ?? 0.1)),
            activity: state.activity ?? "idle"
        )
    }
}

@MainActor
public final class EmotionMonitor: ObservableObject {
    @Published public private(set) var mood: Mood = .neutral

    public let path: URL
    private var timer: Timer?
    private var lastModified: Date?

    public init(path: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/voice-engine/avatar-state.json")) {
        self.path = path
    }

    public func start() {
        read()
        // A stat every half second; the file is only decoded when it changed.
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.read() }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    func read() {
        let modified = (try? FileManager.default.attributesOfItem(atPath: path.path))?[.modificationDate] as? Date
        if modified == nil { mood = .neutral; return }
        if modified == lastModified {
            // Let a stale mood fade back to neutral even when the file stops changing.
            if let at = lastModified, Date().timeIntervalSince(at) > Mood.freshFor { mood = .neutral }
            return
        }
        lastModified = modified
        guard let data = try? Data(contentsOf: path), let state = try? JSONCoding.decoder.decode(AvatarState.self, from: data) else { return }
        let next = Mood.from(state)
        if next != mood { mood = next }
    }
}

/// What the voice engine (`~/.claude/voice-engine/state.json`) reports beyond the mood: its
/// delivery state, the last Claude Code event it reacted to, its narration, and what it heard
/// most recently. Read-only; the engine stays a set of Claude Code hooks.
public struct EngineStatus: Equatable, Sendable {
    public var version: String?
    public var delivery: String?
    public var intensity: Double?
    public var lastEvent: String?
    public var lastEventAt: Date?
    public var narrations: Int = 0
    public var lastNarrationAt: Date?
    public var isNarrationHeld = false
    public var recentlyHeard: [String] = []

    public init() {}

    /// Parses `state.json`; unknown or missing fields are left empty.
    public static func parse(_ data: Data, version: String?) -> EngineStatus? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var s = EngineStatus()
        s.version = version
        let delivery = (o["memory"] as? [String: Any]) ?? (o["last"] as? [String: Any])
        s.delivery = delivery?["state"] as? String
        s.intensity = delivery?["intensity"] as? Double
        if let event = o["event"] as? [String: Any] {
            s.lastEvent = event["task"] as? String
            s.lastEventAt = (event["at"] as? Double).map(Date.init(timeIntervalSince1970:))
        }
        if let n = o["narration"] as? [String: Any] {
            s.narrations = n["n"] as? Int ?? 0
            s.lastNarrationAt = (n["last_spoken"] as? Double).map(Date.init(timeIntervalSince1970:))
            s.isNarrationHeld = !(n["held"] is NSNull) && n["held"] != nil
        }
        s.recentlyHeard = ((o["recent"] as? [String]) ?? []).suffix(3).map { String($0.prefix(140)) }
        return s
    }
}

@MainActor
public final class EngineMonitor: ObservableObject {
    @Published public private(set) var status: EngineStatus?

    public let folder: URL
    private var timer: Timer?
    private var lastModified: Date?

    public init(folder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/voice-engine")) {
        self.folder = folder
    }

    public func start() {
        read()
        // The engine rewrites state.json on every hook; a stat a second is enough.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.read() }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    func read() {
        let file = folder.appendingPathComponent("state.json")
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        guard let modified else { status = nil; return }
        guard modified != lastModified, let data = try? Data(contentsOf: file) else { return }
        lastModified = modified
        let version = (try? String(contentsOf: folder.appendingPathComponent("VERSION"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let next = EngineStatus.parse(data, version: version), next != status { status = next }
    }
}

````

### `Sources/NovaPermissions/PermissionCenter.swift`

````swift
import AppKit
import ApplicationServices
import Foundation
import NovaCore

/// What Nova needs from macOS, and nothing more.
///
/// - Microphone: none. parlard records; Nova only reads parlard's state. macOS shows its own
///   recording indicator for parlard whenever the mic is open.
/// - Accessibility: only for "Hold fn to talk", because reading the fn key outside Nova's own
///   windows needs it. Nova asks only when the person turns that option on, and never escalates
///   on its own.
@MainActor
public final class PermissionCenter: ObservableObject {
    @Published public private(set) var isAccessibilityTrusted = AXIsProcessTrusted()

    public init() {}

    public func refresh() {
        isAccessibilityTrusted = AXIsProcessTrusted()
    }

    /// Shows the system prompt. Call only from an explicit action of the person.
    public func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        isAccessibilityTrusted = AXIsProcessTrustedWithOptions(options)
    }

    public func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

````

### `Sources/NovaSessionManager/SessionManager.swift`

````swift
import Combine
import Foundation
import NovaClaudeConnector
import NovaCore
import NovaVoice

/// The sessions Nova can show, and how far Nova may act on each.
///
/// - Observed: a Claude Code session the person started. Nova reads its transcript and, through
///   parlar, can give it voice focus and deliver spoken or typed words to it, because parlar is
///   attached to it. Nova cannot approve its permission prompts or stop its tools.
/// - Managed: a session Nova would start itself through Claude Code's headless mode. Not built yet.
@MainActor
public final class SessionManager: ObservableObject {
    public enum Mode: String, Sendable { case observed, managed }

    public struct Capabilities: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let readActivity = Capabilities(rawValue: 1 << 0)
        public static let voiceFocus = Capabilities(rawValue: 1 << 1)
        public static let sendWords = Capabilities(rawValue: 1 << 2)
        public static let approvePermissions = Capabilities(rawValue: 1 << 3)
    }

    public struct Session: Identifiable, Equatable, Sendable {
        public let id: String
        public let sessionID: String?
        public let cwd: String
        public let harness: String
        public let isFocused: Bool
        public let mode: Mode
        public var title: String?

        public var project: String { cwd.folderName }
        public var label: String { title.map { "\($0) · \(project)" } ?? project }

        public var capabilities: Capabilities {
            switch mode {
            case .observed: return [.readActivity, .voiceFocus, .sendWords]
            case .managed: return [.readActivity, .voiceFocus, .sendWords, .approvePermissions]
            }
        }
    }

    @Published public private(set) var sessions: [Session] = []
    public var focused: Session? { sessions.first(where: \.isFocused) }

    private let parlar: ParlarClient
    private var titles: [String: String] = [:]
    private var cancellable: AnyCancellable?

    public init(parlar: ParlarClient) {
        self.parlar = parlar
        cancellable = parlar.$sessions.sink { [weak self] list in
            Task { @MainActor in self?.update(from: list) }
        }
    }

    func update(from list: [VoiceSession]) {
        sessions = list.map { s in
            Session(
                id: s.id, sessionID: s.session, cwd: s.cwd, harness: s.harness, isFocused: s.focused,
                mode: .observed, title: s.session.flatMap(title(for:))
            )
        }
    }

    public func focus(_ session: Session) async {
        guard let id = session.sessionID else { return }
        await parlar.focus(id)
    }

    /// The session's title, read once from the end of its transcript.
    private func title(for session: String) -> String? {
        if let known = titles[session] { return known.isEmpty ? nil : known }
        var found = ""
        if let url = TranscriptLocator.find(session: session) {
            for line in TranscriptTailer(url: url).readNewLines() {
                for case let .title(t) in TranscriptParser.parse(line: line) { found = t }
            }
        }
        titles[session] = found
        return found.isEmpty ? nil : found
    }
}

````

### `Sources/NovaSettings/Settings.swift`

````swift
import Foundation
import NovaCore

/// Nova's own preferences, in UserDefaults (`dev.nova.app`). Voice settings that parlar owns,
/// such as quiet mode or the mic device, are not stored here: Nova reads them from parlar.
@MainActor
public final class NovaSettings: ObservableObject {
    private let defaults: UserDefaults

    @Published public var parlarPath: String { didSet { defaults.set(parlarPath, forKey: Keys.parlarPath) } }
    @Published public var holdFnToTalk: Bool { didSet { defaults.set(holdFnToTalk, forKey: Keys.holdFn) } }
    @Published public var showCompanionOnLaunch: Bool { didSet { defaults.set(showCompanionOnLaunch, forKey: Keys.showOnLaunch) } }
    @Published public var followFocusedSession: Bool { didSet { defaults.set(followFocusedSession, forKey: Keys.followFocus) } }
    /// Start a voice conversation with the focused session when Nova launches (the mod's autoStart).
    @Published public var autoStartVoice: Bool { didSet { defaults.set(autoStartVoice, forKey: Keys.autoStart) } }
    /// Companion size, 0.3 (tiny) to 1.8 (large).
    @Published public var companionScale: Double { didSet { defaults.set(companionScale, forKey: Keys.scale) } }
    /// "liquid" (macOS 26 Liquid Glass) or "frosted" (classic blur).
    @Published public var glassStyle: String { didSet { defaults.set(glassStyle, forKey: Keys.glassStyle) } }
    /// How much teal tints the glass, 0 (clear) to 1 (solid).
    @Published public var glassTint: Double { didSet { defaults.set(glassTint, forKey: Keys.glassTint) } }
    /// Keep the spoken conversation between runs (on this Mac only).
    @Published public var keepHistory: Bool { didSet { defaults.set(keepHistory, forKey: Keys.keepHistory) } }

    /// A shorter one-line pill.
    @Published public var miniMode: Bool { didSet { defaults.set(miniMode, forKey: Keys.miniMode) } }
    /// Show Nova's animated face on the pill too (it always shows in the details).
    @Published public var faceOnPill: Bool { didSet { defaults.set(faceOnPill, forKey: Keys.faceOnPill) } }
    /// Fold the details away after a quiet spell.
    @Published public var autoCollapse: Bool { didSet { defaults.set(autoCollapse, forKey: Keys.autoCollapse) } }
    /// Open the details by themselves when a tool fails.
    @Published public var autoExpandOnFailure: Bool { didSet { defaults.set(autoExpandOnFailure, forKey: Keys.autoExpand) } }
    /// Hand voice focus back when a conversation is on and no session has it.
    @Published public var autoRefocus: Bool { didSet { defaults.set(autoRefocus, forKey: Keys.autoRefocus) } }
    /// Turn voice back on if parlard closes the mic by itself (never after you pressed Stop in Nova).
    @Published public var keepVoiceOn: Bool { didSet { defaults.set(keepVoiceOn, forKey: Keys.keepVoiceOn) } }
    /// Open a new Claude session by itself when you ask for new work while the current one is busy.
    @Published public var autoNewSession: Bool { didSet { defaults.set(autoNewSession, forKey: Keys.autoNewSession) } }

    public static let scaleRange = 0.3...1.8
    public static let scaleStep = 0.1

    /// Sets the size, kept in range and rounded to 5 % so steps land on even numbers.
    public func setScale(_ value: Double) {
        let clamped = min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, value))
        companionScale = (clamped * 20).rounded() / 20
    }

    public func growCompanion() { setScale(companionScale + Self.scaleStep) }
    public func shrinkCompanion() { setScale(companionScale - Self.scaleStep) }
    public func resetCompanionSize() { setScale(1.0) }

    enum Keys {
        static let parlarPath = "parlarPath"
        static let holdFn = "holdFnToTalk"
        static let showOnLaunch = "showCompanionOnLaunch"
        static let followFocus = "followFocusedSession"
        static let autoStart = "autoStartVoice"
        static let scale = "companionScale"
        static let glassStyle = "glassStyle"
        static let glassTint = "glassTint"
        static let keepHistory = "keepHistory"
        static let miniMode = "miniMode"
        static let faceOnPill = "faceOnPill"
        static let autoCollapse = "autoCollapse"
        static let autoExpand = "autoExpandOnFailure"
        static let autoRefocus = "autoRefocus"
        static let autoNewSession = "autoNewSession"
        static let keepVoiceOn = "keepVoiceOn"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.showOnLaunch: true, Keys.followFocus: true, Keys.holdFn: false, Keys.autoStart: false,
            Keys.scale: 1.0, Keys.glassStyle: "liquid", Keys.glassTint: 0.55, Keys.keepHistory: true,
            Keys.miniMode: false, Keys.faceOnPill: false, Keys.autoCollapse: true, Keys.autoExpand: true, Keys.autoRefocus: true, Keys.autoNewSession: true, Keys.keepVoiceOn: true,
        ])
        parlarPath = defaults.string(forKey: Keys.parlarPath) ?? ""
        holdFnToTalk = defaults.bool(forKey: Keys.holdFn)
        showCompanionOnLaunch = defaults.bool(forKey: Keys.showOnLaunch)
        followFocusedSession = defaults.bool(forKey: Keys.followFocus)
        autoStartVoice = defaults.bool(forKey: Keys.autoStart)
        companionScale = min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, defaults.double(forKey: Keys.scale)))
        glassStyle = defaults.string(forKey: Keys.glassStyle) ?? "liquid"
        glassTint = min(1, max(0, defaults.double(forKey: Keys.glassTint)))
        keepHistory = defaults.bool(forKey: Keys.keepHistory)
        miniMode = defaults.bool(forKey: Keys.miniMode)
        faceOnPill = defaults.bool(forKey: Keys.faceOnPill)
        autoCollapse = defaults.bool(forKey: Keys.autoCollapse)
        autoExpandOnFailure = defaults.bool(forKey: Keys.autoExpand)
        autoRefocus = defaults.bool(forKey: Keys.autoRefocus)
        autoNewSession = defaults.bool(forKey: Keys.autoNewSession)
        keepVoiceOn = defaults.bool(forKey: Keys.keepVoiceOn)
    }
}

````

### `Sources/NovaVoice/ParlarClient.swift`

````swift
import Combine
import Foundation
import NovaCore

/// Nova's single view of voice state. parlard owns the microphone, speech recognition, speech
/// and session focus; Nova never opens the mic. It follows `parlar ctl watch` (the event stream
/// parlar's own indicators use), polls `parlar ctl state` for sessions, and sends `parlar ctl`
/// commands for the buttons.
@MainActor
public final class ParlarClient: ObservableObject {
    @Published public private(set) var phase: VoicePhase = .unavailable
    @Published public private(set) var micMuted = true
    @Published public private(set) var voiceOff = false
    @Published public private(set) var active = false
    @Published public private(set) var sessions: [VoiceSession] = []
    /// Latest audio levels. Deliberately not published: they change 30 times a second, and
    /// publishing them redrew the whole companion each time. The meter reads them on its own tick.
    public private(set) var userLevel: Double = 0
    public private(set) var agentLevel: Double = 0
    @Published public private(set) var notice: String?
    @Published public private(set) var binary: URL?
    /// Every event, for the conversation and activity modules.
    public let events = PassthroughSubject<ParlarEvent, Never>()
    /// Every event as it arrives, with its arrival time, before any UI throttling (for timing).
    public let timedEvents = PassthroughSubject<(ParlarEvent, Date), Never>()

    public var focusedSession: VoiceSession? { sessions.first(where: \.focused) }
    /// The session that last had focus, for putting it back.
    public private(set) var lastFocusedSession: String?

    private var watch: Process?
    private var buffer = Data()
    private var backoff = Backoff()
    private var watchStartedAt = Date()
    private var reconnectTimer: Timer?
    private var watchGeneration = 0
    /// `ctl state` failures in a row; an open watch with a daemon that no longer answers is wedged.
    private var stateFailures = 0
    private var pollTimer: Timer?
    private var pollInterval: TimeInterval = 2
    private var isStopping = false
    private var lastLevelsAt = Date.distantPast
    private let pathOverride: () -> String?
    /// Replaces the `parlar ctl` call. For tests only.
    var ctlOverride: (([String], TimeInterval) async -> (ok: Bool, out: String))?

    /// Levels arrive at 30 Hz; the UI redraws at most this often.
    private static let levelInterval: TimeInterval = 1.0 / 15

    public init(pathOverride: @escaping () -> String? = { nil }) {
        self.pathOverride = pathOverride
    }

    public func start() {
        isStopping = false
        binary = ParlarLocator.locate(override: pathOverride())
        guard binary != nil else {
            phase = .unavailable
            notice = "parlar was not found. Install it, or set its path in Nova settings."
            NovaLog.voice.error("parlar binary not found")
            return
        }
        startWatch()
        Task { await refreshState() }
        schedulePolling()
    }

    /// Focus changes send no event, so sessions are polled: every 2 s while the companion is on
    /// screen, every 10 s while it is hidden (each poll starts a process).
    public func setPolling(visible: Bool) {
        let wanted: TimeInterval = visible ? 2 : 10
        guard wanted != pollInterval else { return }
        pollInterval = wanted
        if pollTimer != nil { schedulePolling() }
    }

    private func schedulePolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refreshState() }
        }
    }

    public func stop() {
        isStopping = true
        pollTimer?.invalidate()
        pollTimer = nil
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        if let watch, watch.isRunning { watch.terminate() }
        watch = nil
    }

    // MARK: - Commands (each one parlar ctl call)

    public func turnOn(session: String?) async {
        if let session { await ctl(["talk", "--session", session], timeout: 15) } else { await ctl(["on"]) }
    }
    public func turnOff() async { await ctl(["off"]) }
    public func mute() async { await ctl(["mute"]) }
    public func unmute() async { await ctl(["unmute"]) }
    public func setQuiet(_ quiet: Bool) async { await ctl([quiet ? "voice-off" : "voice-on"]) }
    public func focus(_ session: String) async { await ctl(["focus", session]); await refreshState() }

    /// Delivers typed text to the focused session as if it had been spoken.
    public func send(text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        #if NOVA_FAULTS
        if Faults.on(.submissionTimeout) { try? await Task.sleep(nanoseconds: 5_000_000_000); return false }
        #endif
        return await ctl(["hear", trimmed]).ok
    }

    private var pttWanted = false
    private var pttApplied: Bool?
    private var pttRunning = false
    var isPushToTalkBusy: Bool { pttRunning }

    /// Push to talk: open the mic (starting the conversation if it is off), close it on release.
    /// One worker applies key events in order and always ends in the state of the latest one, so
    /// a quick tap can never send `mute` before `unmute` and leave the microphone open.
    public func pushToTalk(_ isDown: Bool) {
        pttWanted = isDown
        guard !pttRunning else { return }
        pttRunning = true
        Task { @MainActor in
            while pttApplied != pttWanted {
                let target = pttWanted
                if target {
                    if !active { await turnOn(session: focusedSession?.session) }
                    await unmute()
                } else {
                    await mute()
                }
                pttApplied = target
            }
            pttRunning = false
        }
    }

    /// The mics and speakers parlard can use.
    public func devices() async -> AudioDevices {
        let r = await ctl(["devices"])
        guard r.ok, let data = r.out.data(using: .utf8), let list = try? JSONCoding.decoder.decode(AudioDevices.self, from: data) else {
            return AudioDevices()
        }
        return list.tidy
    }

    public func useInput(_ device: AudioDevice) async { await ctl(["input", device.id]) }
    public func useOutput(_ device: AudioDevice) async { await ctl(["output", device.id]) }

    @discardableResult
    public func ctl(_ args: [String], timeout: TimeInterval = 5) async -> (ok: Bool, out: String) {
        if let ctlOverride { return await ctlOverride(args, timeout) }
        guard let binary else { return (false, "") }
        let result = await ProcessRunner.run(binary, ["ctl"] + args, timeout: timeout)
        if !result.ok { NovaLog.voice.error("parlar ctl \(args.first ?? "", privacy: .public) failed: \(result.err, privacy: .public)") }
        return (result.ok, result.out)
    }

    // MARK: - State poll

    /// Returns false when parlard did not answer, so the focus is not known.
    @discardableResult
    public func refreshState() async -> Bool {
        var r = await ctl(["state"], timeout: 3)
        #if NOVA_FAULTS
        if Faults.on(.routerFailure) { r = (false, "") }
        #endif
        guard r.ok, let data = r.out.data(using: .utf8), let report = try? JSONCoding.decoder.decode(VoiceStateReport.self, from: data) else {
            stateFailures += 1
            if (watch?.isRunning != true || stateFailures >= 3), phase != .unavailable { phase = .unavailable }
            return false
        }
        stateFailures = 0
        apply(report)
        return true
    }

    func apply(_ report: VoiceStateReport) {
        // Assign only real changes: every assignment of a @Published value redraws Nova.
        if phase != report.phase { phase = report.phase }
        if active != report.active { active = report.active }
        if micMuted != report.micMuted { micMuted = report.micMuted }
        if voiceOff != report.voiceOff { voiceOff = report.voiceOff }
        if sessions != report.sessions { sessions = report.sessions }
        if let id = report.sessions.first(where: \.focused)?.session { lastFocusedSession = id }
    }

    // MARK: - Watch stream

    private func startWatch() {
        guard let binary, watch?.isRunning != true else { return }
        let process = Process()
        process.executableURL = binary
        process.arguments = ["ctl", "watch"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            watch = process
            watchStartedAt = Date()
            watchGeneration += 1
            let mine = watchGeneration
            NovaLog.voice.info("watching parlard")
            // One reader, in order, to the end of the pipe; a stale stream is ignored.
            let events = PipeStream.events(of: process, pipe: out)
            Task { @MainActor [weak self] in
                for await event in events {
                    guard let self, self.watchGeneration == mine else { return }
                    switch event {
                    case let .data(chunk): self.consume(chunk)
                    case .exited: self.watchEnded()
                    }
                }
            }
        } catch {
            NovaLog.voice.error("could not start parlar ctl watch: \(error.localizedDescription, privacy: .public)")
            watchEnded()
        }
    }

    /// parlard stopped or restarted: show it, and reconnect with backoff (1 s up to 10 s). The
    /// wait resets only after a connection that lasted, so a daemon that sends one line and dies
    /// is not retried every second forever.
    private func watchEnded() {
        watch = nil
        buffer = Data()
        guard !isStopping else { return }
        if phase != .unavailable { phase = .unavailable }
        let delay = backoff.next(afterConnectionLasted: Date().timeIntervalSince(watchStartedAt))
        reconnectTimer?.invalidate()
        reconnectTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isStopping else { return }
                self.startWatch()
            }
        }
    }

    func consume(_ chunk: Data) {
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            if var event = ParlarEvent.decode(line: line) {
                #if NOVA_FAULTS
                if Faults.on(.droppedFrames), Faults.dropThisEvent() { continue }
                if Faults.on(.emptyFinal), case var .caption(c) = event, c.who == "user", !c.partial {
                    c.text = ""
                    event = .caption(c)
                }
                #endif
                timedEvents.send((event, Date()))
                handle(event)
                #if NOVA_FAULTS
                if Faults.on(.queueOverflow), case let .caption(c) = event, c.who == "user", !c.partial {
                    for _ in 0..<2000 {
                        timedEvents.send((.levels(user: 0.3, agent: 0), Date()))
                        handle(.levels(user: 0.3, agent: 0))
                    }
                }
                #endif
            }
        }
    }

    func handle(_ event: ParlarEvent) {
        switch event {
        case let .phase(p, muted, off):
            if phase != p { phase = p }
            if micMuted != muted { micMuted = muted }
            if voiceOff != off { voiceOff = off }
            if active != (p != .stopped) { active = p != .stopped }
            if !p.isLive { userLevel = 0; agentLevel = 0 }
        case let .levels(user, agent):
            let now = Date()
            guard now.timeIntervalSince(lastLevelsAt) >= Self.levelInterval else { return }
            lastLevelsAt = now
            userLevel = user
            agentLevel = agent
        case let .notice(text):
            notice = text
        default:
            break
        }
        events.send(event)
    }
}

````

### `Sources/NovaVoice/ParlarLocator.swift`

````swift
import Foundation

/// Finds parlar's native binary. An app opened from Finder does not get the shell's PATH, and the
/// `parlar` on PATH is a Node launcher (`#!/usr/bin/env node`) that fails without node, so Nova
/// calls the native binary that sits beside it (`npm/bin/native/parlar`).
public enum ParlarLocator {
    public static func locate(override: String? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let override, !override.isEmpty, let found = native(for: URL(fileURLWithPath: (override as NSString).expandingTildeInPath)) {
            return found
        }
        for dir in searchDirectories(environment: environment) {
            if let found = native(for: dir.appendingPathComponent("parlar")) { return found }
        }
        return nil
    }

    /// PATH first, then the places a GUI app would not see: nvm's Node versions (newest first),
    /// Homebrew, /usr/local, ~/.local and ~/.cargo.
    static func searchDirectories(environment: [String: String]) -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var dirs = (environment["PATH"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: nvm.path)) ?? []
        for v in versions.sorted(by: { $0.compare($1, options: .numeric) == .orderedDescending }) {
            dirs.append(nvm.appendingPathComponent(v).appendingPathComponent("bin"))
        }
        dirs += ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) }
        dirs += [home.appendingPathComponent(".local/bin"), home.appendingPathComponent(".cargo/bin")]
        return dirs
    }

    /// The native binary for a `parlar` path: itself when it is not a script, else the
    /// `native/parlar` beside the launcher it points to.
    public static func native(for url: URL) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        let resolved = url.resolvingSymlinksInPath()
        if isScript(resolved) {
            let candidate = resolved.deletingLastPathComponent().appendingPathComponent("native/parlar")
            return fm.isExecutableFile(atPath: candidate.path) ? candidate : nil
        }
        return fm.isExecutableFile(atPath: resolved.path) ? resolved : nil
    }

    static func isScript(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 2)) ?? Data()
        return head == Data("#!".utf8)
    }
}

````

### `Tests/NovaSelfTest/SafetyTests.swift`

````swift
import Foundation
@testable import NovaActivityMonitor
@testable import NovaClaudeConnector
@testable import NovaCompanionUI
@testable import NovaConversation
@testable import NovaCore
@testable import NovaEmotion
@testable import NovaPermissions
@testable import NovaSessionManager
@testable import NovaSettings
@testable import NovaVoice

/// Checks for the 2026-10-31 diagnosis findings ported into Nova: lost final output, accidental
/// approval, push-to-talk ordering, reconnect backoff, git locks and credential files, read-only probes.
@MainActor
struct SafetyTests {
    func run() {
        approvalDialogDeniesByDefault()
        backoffGrowsWhileAConnectionKeepsFailing()
        gitCallsTakeNoOptionalLocksAndSkipCredentialFiles()
    }

    static func makeModel(readOnly: Bool, parlar: ParlarClient, autoStart: Bool = false) -> CompanionModel {
        let settings = NovaSettings(defaults: scratchDefaults())
        settings.autoStartVoice = autoStart
        return CompanionModel(
            isReadOnly: readOnly,
            parlar: parlar, conversation: ConversationStore(), activity: ActivityMonitor(locate: { _ in nil }),
            sessions: SessionManager(parlar: parlar), emotion: EmotionMonitor(path: URL(fileURLWithPath: "/nonexistent")),
            settings: settings, permissions: PermissionCenter(), git: GitChangesMonitor(), managed: ManagedSession(),
            engine: EngineMonitor(folder: URL(fileURLWithPath: "/nonexistent")), turns: TurnTracer(),
            memory: PersonalMemory(script: URL(fileURLWithPath: "/nonexistent/pm.py"))
        )
    }

    func approvalDialogDeniesByDefault() {
        check(ApprovalDialogSpec.buttons[ApprovalDialogSpec.defaultIndex] == "Don't Allow") // Return must never allow
        check(ApprovalDialogSpec.buttons[ApprovalDialogSpec.allowIndex].hasPrefix("Allow"))
        check(ApprovalDialogSpec.defaultIndex != ApprovalDialogSpec.allowIndex)
        check(ApprovalDialogSpec.allowEnabledAfter >= 1)
    }

    func backoffGrowsWhileAConnectionKeepsFailing() {
        var b = Backoff()
        // A daemon that sends one line and dies is not healthy: the wait must keep growing.
        let waits = (0..<6).map { _ in b.next(afterConnectionLasted: 0.3) }
        check(waits == [1, 2, 4, 8, 10, 10])
        check(b.next(afterConnectionLasted: 60) == 1) // a connection that lasted resets it
        check(b.next(afterConnectionLasted: 0.2) == 2)
    }

    func gitCallsTakeNoOptionalLocksAndSkipCredentialFiles() {
        check(GitChangesMonitor.hardenedPrefix.first == "--no-optional-locks")
        check(GitChangesMonitor.basePrefix.contains("--no-optional-locks"))
        check(GitChangesMonitor.hardenedPrefix.contains("core.hooksPath=/dev/null"))
        let excluded = GitChangesMonitor.secretExcludes.joined(separator: " ")
        for name in [".npmrc", "credentials*", "*.p12", ".aws/**", "service-account*.json", ".env", ".env.*", "*.pem"] { check(excluded.contains("**/" + name)) }
        check(GitChangesMonitor.secretExcludes.allSatisfy { $0.hasPrefix(":(exclude,glob)**/") })
    }
}

final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    var calls: [String] { lock.lock(); defer { lock.unlock() }; return items }
}

@MainActor
struct SafetyAsyncTests {
    func run() async {
        await finalLineIsNeverLost()
        await exitIsReportedEvenIfAGrandchildHoldsThePipe()
        await pushToTalkAlwaysEndsInTheLatestState()
        await readOnlyModelNeverActs()
        await voiceComesBackOnlyWhenItStoppedByItself()
    }

    /// The model end to end: a live conversation that stops by itself is turned back on; one you stopped is not.
    func voiceComesBackOnlyWhenItStoppedByItself() async {
        func report(_ phase: VoicePhase, active: Bool) -> VoiceStateReport {
            VoiceStateReport(phase: phase, active: active, micMuted: false, voiceOff: false,
                             sessions: [VoiceSession(session: "s1", harness: "claude", cwd: "/x", focused: true)])
        }
        // Stops by itself: Nova talks again.
        let parlar = ParlarClient()
        let log = CallLog()
        parlar.ctlOverride = { args, _ in log.add(args.joined(separator: " ")); return (true, "") }
        let model = SafetyTests.makeModel(readOnly: false, parlar: parlar)
        parlar.apply(report(.listening, active: true))
        parlar.apply(report(.stopped, active: false))
        try? await Task.sleep(nanoseconds: 100_000_000)
        model.keepVoiceAlive(now: Date().addingTimeInterval(3))
        try? await Task.sleep(nanoseconds: 300_000_000)
        check(log.calls.contains("talk --session s1")) // turned back on, for the session that had focus
        // A second stop right away is left alone (cool-down); the restarts are capped as well.
        parlar.apply(report(.listening, active: true))
        parlar.apply(report(.stopped, active: false))
        let before = log.calls.count
        model.keepVoiceAlive(now: Date().addingTimeInterval(8))
        try? await Task.sleep(nanoseconds: 200_000_000)
        check(log.calls.count == before)

        // You press Stop in Nova: it stays stopped.
        let quiet = ParlarClient()
        let quietLog = CallLog()
        quiet.ctlOverride = { args, _ in quietLog.add(args.joined(separator: " ")); return (true, "") }
        let stopper = SafetyTests.makeModel(readOnly: false, parlar: quiet)
        quiet.apply(report(.listening, active: true))
        stopper.toggleVoice() // active, so this stops it
        try? await Task.sleep(nanoseconds: 200_000_000)
        quiet.apply(report(.stopped, active: false))
        stopper.keepVoiceAlive(now: Date().addingTimeInterval(3))
        try? await Task.sleep(nanoseconds: 300_000_000)
        check(quietLog.calls.contains("off") && !quietLog.calls.contains { $0.hasPrefix("talk") })

        // Probe and snapshot runs never touch the microphone.
        let probe = ParlarClient()
        let probeLog = CallLog()
        probe.ctlOverride = { args, _ in probeLog.add(args.joined(separator: " ")); return (true, "") }
        let readOnly = SafetyTests.makeModel(readOnly: true, parlar: probe)
        probe.apply(report(.listening, active: true))
        probe.apply(report(.stopped, active: false))
        readOnly.keepVoiceAlive(now: Date().addingTimeInterval(3))
        try? await Task.sleep(nanoseconds: 200_000_000)
        check(probeLog.calls.isEmpty)
    }

    /// The old readability/termination handler pair lost the last line in 1 to 3 % of runs.
    func finalLineIsNeverLost() async {
        var lost = 0
        for _ in 0..<300 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "echo started; echo FINAL; exit 3"]
            let out = Pipe()
            p.standardOutput = out
            do { try p.run() } catch { check(false); return }
            var text = ""
            var status: Int32?
            for await event in PipeStream.events(of: p, pipe: out) {
                switch event {
                case let .data(d): text += String(decoding: d, as: UTF8.self)
                case let .exited(code): status = code
                }
            }
            if !text.contains("FINAL") || status != 3 { lost += 1 }
        }
        check(lost == 0)
    }

    func exitIsReportedEvenIfAGrandchildHoldsThePipe() async {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "echo hi; (sleep 5 &) ; exit 0"] // a background child inherits stdout
        let out = Pipe()
        p.standardOutput = out
        do { try p.run() } catch { check(false); return }
        let began = Date()
        var status: Int32?
        for await event in PipeStream.events(of: p, pipe: out, grace: 0.4) { if case let .exited(c) = event { status = c } }
        check(status == 0)
        check(Date().timeIntervalSince(began) < 3) // did not wait for the 5 s grandchild
    }

    /// The case that left the microphone open: press and release quickly while `unmute` is slow.
    func pushToTalkAlwaysEndsInTheLatestState() async {
        let parlar = ParlarClient()
        parlar.apply(VoiceStateReport(phase: .listening, active: true, micMuted: true, voiceOff: false, sessions: []))
        let log = CallLog()
        parlar.ctlOverride = { args, _ in
            let name = args.first ?? ""
            try? await Task.sleep(nanoseconds: name == "unmute" ? 150_000_000 : 5_000_000)
            log.add(name)
            return (true, "")
        }
        parlar.pushToTalk(true)
        parlar.pushToTalk(false)
        for _ in 0..<150 where parlar.isPushToTalkBusy { try? await Task.sleep(nanoseconds: 20_000_000) }
        check(!parlar.isPushToTalkBusy)
        check(log.calls.filter { $0 == "mute" || $0 == "unmute" }.last == "mute")
        // A held key that is pressed again while busy still ends open.
        parlar.pushToTalk(true)
        parlar.pushToTalk(false)
        parlar.pushToTalk(true)
        for _ in 0..<150 where parlar.isPushToTalkBusy { try? await Task.sleep(nanoseconds: 20_000_000) }
        check(log.calls.filter { $0 == "mute" || $0 == "unmute" }.last == "unmute")
    }

    /// Probe and snapshot runs watch the live system; they must not start voice or move focus.
    func readOnlyModelNeverActs() async {
        func lostFocus(_ parlar: ParlarClient) {
            parlar.apply(VoiceStateReport(phase: .listening, active: false, micMuted: false, voiceOff: false,
                                          sessions: [VoiceSession(session: "a", harness: "claude", cwd: "/x", focused: false)]))
        }
        let quiet = ParlarClient()
        let quietLog = CallLog()
        quiet.ctlOverride = { args, _ in quietLog.add(args.joined(separator: " ")); return (true, "") }
        let probe = SafetyTests.makeModel(readOnly: true, parlar: quiet, autoStart: true)
        lostFocus(quiet)
        probe.refocusIfNeeded(Date())
        try? await Task.sleep(nanoseconds: 300_000_000)
        check(quietLog.calls.isEmpty) // no focus, no auto-start, nothing sent to parlard

        let live = ParlarClient()
        let liveLog = CallLog()
        live.ctlOverride = { args, _ in liveLog.add(args.joined(separator: " ")); return (true, "") }
        let normal = SafetyTests.makeModel(readOnly: false, parlar: live)
        lostFocus(live)
        normal.refocusIfNeeded(Date())
        try? await Task.sleep(nanoseconds: 300_000_000)
        check(liveLog.calls.contains { $0.hasPrefix("focus") }) // the same state is repaired in the real app
    }
}

/// The utterance event log NovaBench reads, and the fault switches' absence from normal builds.
@MainActor
struct EventLogTests {
    func run() {
        normalLifecycle()
        droppedEmptyAndUnknownRouting()
        duplicatesAndStaleTurns()
        fileHasNoWordsAndIsPrivate()
        detailsOpenFromTheMiniPill()
        #if !NOVA_FAULTS
        faultsAreNotInThisBuild()
        #endif
    }

    func normalLifecycle() {
        var t = UtteranceTracker(run: "r1")
        let t0 = Date(timeIntervalSince1970: 1_000)
        let c = t.captured(text: "fix the login test please", at: t0)
        check(c.id == "n1" && c.lines.map(\.step) == [.captured])
        check(c.lines[0].words == 5 && c.lines[0].intent != nil)
        let r = t.routed(c.id, session: "s1", at: t0.addingTimeInterval(0.2))
        check(r.count == 1 && r[0].session == "s1" && r[0].ms == 200)
        let d = t.delivered(at: t0.addingTimeInterval(3))
        check(d.first?.step == .delivered && d.first?.ms == 3000 && d.first?.session == "s1")
        let a = t.replied(at: t0.addingTimeInterval(5))
        check(a.map(\.step) == [.replied, .outcome] && a.last?.outcome == .replied)
        check(t.openCount == 0)
        let seqs = (c.lines + r + d + a).map(\.seq)
        check(seqs == [1, 2, 3, 4, 5]) // no gaps
    }

    func droppedEmptyAndUnknownRouting() {
        var t = UtteranceTracker(run: "r1")
        let t0 = Date(timeIntervalSince1970: 1_000)
        let empty = t.captured(text: "   ", at: t0)
        check(empty.lines.map(\.step) == [.captured, .outcome] && empty.lines.last?.outcome == .empty)
        check(t.openCount == 0)
        let lost = t.captured(text: "are you there", at: t0)
        let r = t.routed(lost.id, session: nil, at: t0)
        check(r.last?.outcome == .dropped && t.openCount == 0)
        // Resend puts it back in line, and its delivery is then counted.
        _ = t.resent(lost.id, session: "s1", at: t0.addingTimeInterval(10))
        check(t.delivered(at: t0.addingTimeInterval(11)).first?.id == lost.id)
        // Nova could not read focus: no session, no drop, still waiting.
        var u = UtteranceTracker(run: "r2")
        let x = u.captured(text: "run the tests", at: t0)
        let ux = u.routed(x.id, session: "s9", known: false, at: t0)
        check(ux.count == 1 && ux[0].session == nil && ux[0].outcome == nil && u.openCount == 1)
    }

    func duplicatesAndStaleTurns() {
        var t = UtteranceTracker(run: "r1")
        let t0 = Date(timeIntervalSince1970: 1_000)
        let c = t.captured(text: "check the build", at: t0)
        _ = t.routed(c.id, session: "s1", at: t0)
        check(t.delivered(at: t0.addingTimeInterval(1)).count == 1)
        check(t.delivered(at: t0.addingTimeInterval(1)).isEmpty) // a duplicate delivery is not counted twice
        let s = t.captured(text: "and then deploy", at: t0)
        check(t.expire(now: t0.addingTimeInterval(100)).isEmpty)
        let gone = t.expire(now: t0.addingTimeInterval(UtteranceTracker.giveUpAfter + 1))
        check(Set(gone.map(\.id)) == [c.id, s.id] && gone.allSatisfy { $0.outcome == .stale })
    }

    /// Clicking the words in the mini pill used to do nothing visible: details never show there.
    func detailsOpenFromTheMiniPill() {
        let model = SafetyTests.makeModel(readOnly: false, parlar: ParlarClient())
        model.settings.miniMode = true
        model.toggleDetails()
        check(!model.settings.miniMode && model.isExpanded) // full pill, details showing
        model.toggleDetails()
        check(!model.isExpanded && !model.settings.miniMode) // closing keeps the full pill
    }

    func fileHasNoWordsAndIsPrivate() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nova-events-\(UUID().uuidString)/events.jsonl")
        let log = UtteranceLog(storeURL: url)
        let id = log.captured(text: "my secret password is swordfish")
        log.routed(id, session: "s1")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        check(text.split(separator: "\n").count == 2)
        check(!text.contains("swordfish") && !text.contains("password"))
        for key in ["\"run\"", "\"id\"", "\"seq\"", "\"step\"", "\"at\"", "\"v\""] { check(text.contains(key)) }
        let mode = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
        check(mode == 0o600)
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    func faultsAreNotInThisBuild() {
        check(!Faults.isCompiledIn)
        check(Fault.allCases.allSatisfy { !Faults.on($0) })
        check(Faults.parse("empty-final, router-failure,nonsense") == [.emptyFinal, .routerFailure])
        check(Fault.allCases.count == 8)
    }
}

#if NOVA_FAULTS
/// Run only in the fault build (`scripts/build-faults.sh`): each switch really changes what Nova sees.
@MainActor
struct FaultTests {
    func line(_ json: String) -> Data { Data((json + "\n").utf8) }
    let final = #"{"ui":"caption","who":"user","text":"run the tests now","partial":false}"#
    let focused = #"{"kind":"state","phase":"listening","active":true,"mic_muted":false,"voice_off":false,"sessions":[{"session":"s1","harness":"claude","cwd":"/x","focused":true,"pending":0,"waiting":false}]}"#

    func setup(_ faults: Set<Fault>) -> (ParlarClient, CompanionModel) {
        Faults.active = faults
        let parlar = ParlarClient()
        let state = focused
        parlar.ctlOverride = { args, _ in args.first == "state" ? (true, state) : (true, "") }
        return (parlar, SafetyTests.makeModel(readOnly: false, parlar: parlar))
    }

    func run() async {
        check(Faults.isCompiledIn)
        var events = 0

        var (parlar, model) = setup([.droppedFrames])
        let sink = parlar.timedEvents.sink { _ in events += 1 }
        for _ in 0..<4 { parlar.consume(line(#"{"ui":"levels","user":0.3,"agent":0}"#)) }
        check(events == 2) // every second event lost
        sink.cancel()

        (parlar, model) = setup([.emptyFinal])
        parlar.consume(line(final))
        check(model.events.written.map(\.step) == [.captured, .outcome])
        check(model.events.written.last?.outcome == .empty)

        (parlar, model) = setup([])
        parlar.consume(line(final))
        try? await Task.sleep(nanoseconds: 300_000_000)
        check(model.events.written.last?.step == .routed && model.events.written.last?.session == "s1") // control: no fault

        (parlar, model) = setup([.routerFailure])
        let refreshed = await parlar.refreshState()
        check(!refreshed)
        parlar.consume(line(final))
        try? await Task.sleep(nanoseconds: 300_000_000)
        let routed = model.events.written.last
        check(routed?.step == .routed && routed?.session == nil && routed?.outcome == nil)
        check(model.droppedSpeech == nil) // an unknown focus is not reported as lost speech

        (parlar, model) = setup([.claudeDisconnect])
        parlar.consume(line(final))
        try? await Task.sleep(nanoseconds: 300_000_000)
        model.activity.timeline.send(.voiceDelivered(text: "run the tests now", at: Date()))
        check(!model.events.written.contains { $0.step == .delivered })

        (parlar, model) = setup([.duplicateDelivery])
        parlar.consume(line(final))
        try? await Task.sleep(nanoseconds: 300_000_000)
        model.activity.timeline.send(.voiceDelivered(text: "run the tests now", at: Date()))
        check(model.events.written.filter { $0.step == .delivered }.count == 1) // the duplicate is not counted

        (parlar, model) = setup([.queueOverflow])
        events = 0
        let flood = parlar.timedEvents.sink { _ in events += 1 }
        let began = Date()
        parlar.consume(line(final))
        check(events == 2001)
        check(Date().timeIntervalSince(began) < 2) // Nova keeps up
        flood.cancel()

        (parlar, model) = setup([.submissionTimeout])
        let sent = await parlar.send(text: "hello")
        check(!sent)

        Faults.active = []
        _ = model
    }
}
#endif

````

### `Tests/NovaSelfTest/main.swift`

````swift
// Nova's checks as a plain executable: the Command Line Tools ship neither XCTest nor the
// Swift Testing macro plugin, so `swift run NovaSelfTest` runs these without Xcode and exits
// non-zero on any failure.
import Foundation
@testable import NovaActivityMonitor
@testable import NovaClaudeConnector
@testable import NovaCompanionUI
@testable import NovaConversation
@testable import NovaCore
@testable import NovaEmotion
@testable import NovaVoice
@testable import NovaSettings
@testable import NovaSessionManager
@testable import NovaPermissions

struct ParlarEventTests {
    func decodesEveryIndicatorEvent() {
        check(ParlarEvent.decode(line: #"{"ui":"phase","phase":"listening","mic_muted":false,"voice_off":true}"#) == .phase(.listening, micMuted: false, voiceOff: true))
        check(ParlarEvent.decode(line: #"{"ui":"levels","user":0.4,"agent":1.7}"#) == .levels(user: 0.4, agent: 1))
        check(ParlarEvent.decode(line: #"{"ui":"tool","ok":false,"name":"Bash"}"#) == .tool(ok: false, name: "Bash"))
        check(ParlarEvent.decode(line: #"{"ui":"notice","text":"mic overloaded"}"#) == .notice("mic overloaded"))
        let caption = ParlarEvent.decode(line: #"{"ui":"caption","who":"user","text":"hi","partial":true}"#)
        check(caption == .caption(Caption(who: "user", text: "hi", session: nil, partial: true, call: nil)))
    }

    func toleratesNewOrBrokenLines() {
        check(ParlarEvent.decode(line: #"{"ui":"sparkle"}"#) == .unknown("sparkle"))
        check(ParlarEvent.decode(line: #"{"ui":"phase","phase":"dreaming","mic_muted":true,"voice_off":false}"#) == .phase(.ready, micMuted: true, voiceOff: false))
        check(ParlarEvent.decode(line: "not json") == nil)
    }

    func decodesTheStateReport() throws {
        let json = #"{"kind":"state","phase":"stopped","active":false,"mic_muted":true,"voice_off":false,"sessions":[{"session":"abc","harness":"claude","cwd":"/x/IgenU_LMS","focused":true,"pending":2,"waiting":true}]}"#
        let report = try JSONCoding.decoder.decode(VoiceStateReport.self, from: Data(json.utf8))
        check(report.phase == .stopped)
        check(report.sessions.first?.cwd.folderName == "IgenU_LMS")
        check(report.sessions.first?.focused == true)
    }
}

struct ConversationTests {
    @MainActor func partialsAreReplacedThenFinalised() {
        let store = ConversationStore()
        store.apply(.caption(Caption(who: "user", text: "draft an", session: nil, partial: true, call: nil)))
        store.apply(.caption(Caption(who: "user", text: "draft an email", session: nil, partial: true, call: nil)))
        check(store.headline == "draft an email")
        store.apply(.caption(Caption(who: "user", text: "Draft an email to investors.", session: "s", partial: false, call: nil)))
        store.apply(.caption(Caption(who: "agent", text: "Got it.", session: "s", partial: false, call: nil)))
        check(store.partial == nil)
        check(store.lines.map(\.speaker) == [.user, .agent])
        check(store.headline == "Got it.")
    }

    @MainActor func keepsAtMostTheLimit() {
        let store = ConversationStore()
        for i in 0..<(ConversationStore.limit + 5) {
            store.apply(.caption(Caption(who: "agent", text: "line \(i)", session: nil, partial: false, call: nil)))
        }
        check(store.lines.count == ConversationStore.limit)
        check(store.lines.first?.text == "line 5")
    }
}

struct TranscriptTests {
    func readsToolCallsResultsAndContext() {
        let use = #"{"type":"assistant","cwd":"/a/Nova","gitBranch":"main","message":{"content":[{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"/a/Nova/x.swift"}}]}}"#
        check(TranscriptParser.parse(line: use) == [.context(cwd: "/a/Nova", branch: "main"), .toolUse(id: "t1", name: "Edit", summary: "x.swift")])
        let result = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":true}]}}"#
        check(TranscriptParser.parse(line: result) == [.toolResult(id: "t1", isError: true)])
        check(TranscriptParser.parse(line: #"{"type":"custom-title","customTitle":"Build Nova"}"#) == [.title("Build Nova")])
        check(TranscriptParser.parse(line: "{broken").isEmpty)
    }

    func mcpToolsReadByTheirShortName() {
        check(TranscriptParser.displayName("mcp__ccd_turn__update_plan") == "update_plan")
        check(TranscriptParser.displayName("Bash") == "Bash")
    }

    func planToolsBecomePlanUpdates() {
        let plan = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"p","name":"mcp__ccd_turn__update_plan","input":{"items":[{"content":"Audit","status":"completed"},{"content":"Build","status":"in_progress"}]}}]}}"#
        let events = TranscriptParser.parse(line: plan)
        check(events.contains(.plan(PlanUpdate(items: [PlanStep(content: "Audit", status: .completed), PlanStep(content: "Build", status: .inProgress)]))))
        let todo = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"q","name":"TodoWrite","input":{"todos":[{"content":"A","status":"pending"}]}}]}}"#
        check(TranscriptParser.parse(line: todo).contains(.plan(PlanUpdate(items: [PlanStep(content: "A", status: .pending)]))))
    }

    func planUpdatesMoveTheList() {
        let start = [PlanStep(content: "a", status: .inProgress), PlanStep(content: "b", status: .pending), PlanStep(content: "c", status: .pending)]
        check(PlanUpdate(advance: true).applied(to: start).map(\.status) == [.completed, .inProgress, .pending])
        check(PlanUpdate(done: [1, 9], start: 3).applied(to: start).map(\.status) == [.completed, .pending, .inProgress])
    }

    func refusesSessionIdsThatAreNotIds() {
        check(TranscriptLocator.isSafeID("85eea24d-5246-450f-a9fe-68de11d9f669"))
        check(!TranscriptLocator.isSafeID("../../etc/passwd"))
        check(!TranscriptLocator.isSafeID(""))
    }

    func tailerReadsOnlyNewCompleteLines() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nova-tail-\(UUID().uuidString).jsonl")
        try "one\ntwo\npart".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let tailer = TranscriptTailer(url: url)
        check(tailer.readNewLines() == ["one", "two"])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("ial\nthree\n".utf8))
        try handle.close()
        check(tailer.readNewLines() == ["partial", "three"])
        check(tailer.readNewLines().isEmpty)
    }

    @MainActor func activityFollowsATranscript() {
        let monitor = ActivityMonitor(locate: { _ in nil })
        monitor.apply(.context(cwd: "/a/Nova", branch: "main"))
        monitor.apply(.toolUse(id: "1", name: "Bash", summary: "Build"))
        monitor.apply(.toolResult(id: "1", isError: true))
        monitor.apply(.plan(PlanUpdate(items: [PlanStep(content: "x", status: .completed), PlanStep(content: "y", status: .inProgress)])))
        check(monitor.project == "Nova")
        check(monitor.tools.first?.status == .failed)
        check(monitor.errorCount == 1)
        check(monitor.currentStep?.content == "y")
        check(monitor.progress == 0.5)
    }
}

struct LocatorTests {
    func mapsTheNodeLauncherToTheNativeBinary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nova-loc-\(UUID().uuidString)")
        let bin = root.appendingPathComponent("npm/bin")
        try FileManager.default.createDirectory(at: bin.appendingPathComponent("native"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let launcher = bin.appendingPathComponent("parlar.js")
        try "#!/usr/bin/env node\n".write(to: launcher, atomically: true, encoding: .utf8)
        let native = bin.appendingPathComponent("native/parlar")
        try Data([0xCF, 0xFA, 0xED, 0xFE]).write(to: native)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: native.path)
        let link = root.appendingPathComponent("parlar")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: launcher)
        check(ParlarLocator.native(for: link)?.resolvingSymlinksInPath().path == native.resolvingSymlinksInPath().path)
        check(ParlarLocator.native(for: root.appendingPathComponent("missing")) == nil)
    }
}

struct CompanionTests {
    func promptFollowsTheVoicePhase() {
        check(Prompt.for(phase: .stopped, micMuted: true, isFnReady: true).plain == "Hold fn to talk")
        check(Prompt.for(phase: .stopped, micMuted: true, isFnReady: false).plain == "▶ to talk")
        check(Prompt.for(phase: .listening, micMuted: false, isFnReady: true).plain == "Listening…")
        check(Prompt.for(phase: .unavailable, micMuted: true, isFnReady: true).plain == "Voice is not running")
    }

    func dotMatrixLightsFromTheMiddleRowOut() {
        let quiet = DotMatrix.brightness(levels: [])
        check(quiet.allSatisfy { $0.allSatisfy { $0 < 0.2 } })
        let grid = DotMatrix.brightness(levels: [0.1, 0.9])
        check(grid[1][8] > 0.5 && grid[0][8] > 0.5) // loud: all rows
        check(grid[1][7] > 0.5 && grid[0][7] < 0.2) // soft: middle row only
        check(grid.count == DotMatrix.rows && grid[0].count == DotMatrix.columns)
    }

    func staleMoodFallsBackToNeutral() {
        let now = Date()
        let fresh = AvatarState(version: 1, activity: "thinking", emotion: "concerned", intensity: 0.4, mouthLevel: 0, blink: false, timestamp: now.timeIntervalSince1970 - 5)
        check(Mood.from(fresh, now: now).emotion == "concerned")
        var stale = fresh
        stale.timestamp = now.timeIntervalSince1970 - Mood.freshFor - 1
        check(Mood.from(stale, now: now) == .neutral)
    }
}

struct GitChangesTests {
    func parsesStatusWithRenamesAndUntracked() {
        let files = GitChangesMonitor.parseStatus(" M a.swift\0R  new name.swift\0old name.swift\0?? notes.md\0")
        check(files.map(\.path) == ["a.swift", "new name.swift", "notes.md"])
        check(files[1].from == "old name.swift" && files[1].letter == "R")
        check(files[2].letter == "?")
    }

    func parsesNameStatusWithScores() {
        let files = GitChangesMonitor.parseNameStatus("M\0x.ts\0R087\0old.ts\0new.ts\0D\0gone.ts\0")
        check(files.map(\.path) == ["x.ts", "new.ts", "gone.ts"])
        check(files[1].from == "old.ts" && files[1].status == "R")
    }

    func diffDropsHeadersAndMarksLines() {
        let rows = GitChangesMonitor.parseDiff("diff --git a/x b/x\nindex 1..2\n--- a/x\n+++ b/x\n@@ -1,2 +1,2 @@\n same\n-old\n+new\n\\ No newline at end of file\n")
        check(rows.map(\.kind) == [.hunk, .context, .del, .add, .context])
        check(rows[3].text == "+new")
    }

    func explainsPrivacyBlocksPlainly() {
        check(GitChangesMonitor.explain("fatal: cannot change to '/x/Desk': Operation not permitted", folder: "/x/Desk")?.contains("Privacy & Security") == true)
        check(GitChangesMonitor.explain("fatal: not a git repository (or any of the parent directories): .git", folder: "/x") == nil)
    }

    func blanksOnlyTheRepositorysOwnFilters() {
        let out = "global\0filter.lfs.clean\0local\0filter.evil one.clean\0local\0filter.evil one.required\0worktree\0filter.w.smudge\0local\0core.editor\0"
        let args = GitChangesMonitor.filterOverrides(fromConfigOutput: out)
        check(args == ["-c", "filter.evil one.clean=", "-c", "filter.evil one.required=false", "-c", "filter.w.smudge="])
    }
}

struct ModParityTests {
    @MainActor func skillsAreTrackedFromTheTranscript() {
        let monitor = ActivityMonitor(locate: { _ in nil })
        let use = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"s1","name":"Skill","input":{"skill":"plugin-authoring"}}]}}"#
        for e in TranscriptParser.parse(line: use) { monitor.apply(e) }
        check(monitor.skills.map(\.name) == ["plugin-authoring"] && monitor.skills[0].isDone == false)
        monitor.apply(.toolResult(id: "s1", isError: false))
        check(monitor.skills[0].isDone)
    }
}

struct SizeTests {
    @MainActor func sizeStepsStayInRangeAndRound() {
        let defaults = scratchDefaults()
        let settings = NovaSettings(defaults: defaults)
        check(settings.companionScale == 1.0)
        settings.growCompanion()
        check(abs(settings.companionScale - 1.1) < 0.001)
        for _ in 0..<20 { settings.growCompanion() }
        check(settings.companionScale == NovaSettings.scaleRange.upperBound)
        for _ in 0..<30 { settings.shrinkCompanion() }
        check(settings.companionScale == NovaSettings.scaleRange.lowerBound)
        settings.setScale(1.237)
        check(abs(settings.companionScale - 1.25) < 0.001)
        settings.resetCompanionSize()
        check(settings.companionScale == 1.0)
        check(defaults.double(forKey: "companionScale") == 1.0)
    }
}

struct MeterTests {
    @MainActor func meterFollowsAudioAndDecays() {
        let parlar = ParlarClient()
        let model = CompanionModel(
            parlar: parlar, conversation: ConversationStore(), activity: ActivityMonitor(locate: { _ in nil }),
            sessions: SessionManager(parlar: parlar), emotion: EmotionMonitor(path: URL(fileURLWithPath: "/nonexistent")),
            settings: NovaSettings(defaults: scratchDefaults()),
            permissions: PermissionCenter(), git: GitChangesMonitor(), managed: ManagedSession(), engine: EngineMonitor(folder: URL(fileURLWithPath: "/nonexistent")), turns: TurnTracer(), memory: PersonalMemory(script: URL(fileURLWithPath: "/nonexistent/pm.py"))
        )
        model.receive(.levels(user: 0.6, agent: 0))
        model.tickMeter()
        check(model.levels.last == 0.6)
        let lit = DotMatrix.brightness(levels: model.levels)
        check(lit[1][8] > 0.5 && lit[0][8] > 0.5) // loud speech lights all rows
        model.tickMeter() // parlard went quiet: the level falls instead of freezing
        check(model.levels.last! < 0.6 && model.levels.last! > 0.3)
        for _ in 0..<20 { model.tickMeter() }
        check(model.levels.last == 0)
        // Silence: a tick that would change nothing must not publish (this redrew Nova 15 times a second).
        var publishes = 0
        let watch = model.meter.objectWillChange.sink { _ in publishes += 1 }
        for _ in 0..<15 { model.tickMeter() }
        check(publishes == 0)
        watch.cancel()
        // Level changes redraw only the dots: the companion itself does not republish.
        var modelPublishes = 0
        let watchModel = model.objectWillChange.sink { _ in modelPublishes += 1 }
        model.receive(.levels(user: 0.7, agent: 0))
        model.tickMeter()
        check(model.levels.last == 0.7 && modelPublishes == 0)
        watchModel.cancel()
        check(CompanionModel.quantise(0.05) == 0 && CompanionModel.quantise(0.61) == 0.6) // room noise stays still
        check(DotMatrix.brightness(levels: [0.03])[1][8] > 0.5) // soft speech still lights the middle row
        model.stopMeter()
    }
}

struct DeviceAndHistoryTests {
    func devicesAreDeduplicatedCurrentFirst() {
        let json = #"{"kind":"devices","inputs":[{"id":"a","name":"Mic","current":false},{"id":"b","name":"Mic","current":true},{"id":"c","name":"USB","current":false}],"outputs":[]}"#
        let list = try! JSONCoding.decoder.decode(AudioDevices.self, from: Data(json.utf8)).tidy
        check(list.inputs.map(\.id) == ["b", "c"])
    }

    @MainActor func historyIsSavedReloadedAndCleared() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nova-history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ConversationStore(storeURL: url)
        store.apply(.caption(Caption(who: "user", text: "Hello Nova", session: nil, partial: false, call: nil)))
        store.flush()
        check(FileManager.default.fileExists(atPath: url.path))
        let mode = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
        check(mode == 0o600)
        check(ConversationStore(storeURL: url).lines.map(\.text) == ["Hello Nova"])
        store.clear()
        check(!FileManager.default.fileExists(atPath: url.path))
        check(ConversationStore(storeURL: url).lines.isEmpty)
        check(ConversationStore().lines.isEmpty) // memory only when no file is set
    }
}

struct ManagedSessionTests {
    /// A real `claude -p --output-format stream-json` run (recorded 2026-10-31) whose writes were refused.
    func parsesARealHeadlessRunWithRefusals() {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/headless-denied.jsonl")
        // The recorded run wrote into /tmp/nova-fixture; rules are only offered for real folders.
        try? FileManager.default.createDirectory(atPath: "/tmp/nova-fixture", withIntermediateDirectories: true)
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let events = text.split(separator: "\n").flatMap { StreamParser.parse(line: String($0)) }
        check(events.contains { if case .started(_, let model) = $0 { return model.contains("haiku") } else { return false } })
        check(events.contains { if case .tool(let name, _) = $0 { return name == "Write" } else { return false } })
        guard case let .finished(cost, denials)? = events.last(where: { if case .finished = $0 { return true } else { return false } }) else { check(false); return }
        check(cost > 0)
        check(denials.map(\.tool) == ["Bash", "Write"])
        check(denials[0].rule?.hasPrefix("Bash(printf 'hi' > ") == true)
        check(denials[1].rule == nil && denials[1].detail.hasSuffix("hello.txt")) // no session folder given: file rules are not offered
    }

    /// New work must never resume an old session, and whoever tracks it hears the session id.
    @MainActor func newSessionsStartCleanAndAreReported() {
        let m = ManagedSession()
        var started: [String] = []
        m.onSessionStarted = { started.append($0) }
        m.apply(.started(sessionID: "s-old", model: "haiku"))
        m.apply(.text("old context"))
        check(started == ["s-old"] && m.sessionID == "s-old" && !m.lines.isEmpty)
        m.resetSession()
        check(m.sessionID == nil && m.lines.isEmpty && m.pending.isEmpty && m.totalCost == 0)
        m.apply(.started(sessionID: "s-new", model: "haiku"))
        check(started == ["s-old", "s-new"])
    }

    func modelSwitchOnlyOnAnExplicitRequest() {
        check(ModelSwitch.requested(in: "switch to Haiku") == "haiku")
        check(ModelSwitch.requested(in: "please change the model to sonnet") == "sonnet")
        check(ModelSwitch.requested(in: "use opus") == "opus")
        check(ModelSwitch.requested(in: "we could use Sonnet for that") == nil)
        check(ModelSwitch.requested(in: "fix the haiku generator") == nil)
    }

    @MainActor func managedSessionAppliesEvents() {
        let s = ManagedSession()
        s.apply(.started(sessionID: "abc", model: "claude-haiku"))
        s.apply(.finished(cost: 0.01, denials: [ManagedSession.Denial(id: "t", tool: "Write", detail: "/x/a.txt", rule: "Edit(//x/a.txt)")]))
        check(s.sessionID == "abc" && s.pending.count == 1 && s.totalCost == 0.01)
        s.denyPending()
        check(s.pending.isEmpty)
        s.send("switch to sonnet") // changes the model, sends nothing
        check(s.model == "sonnet" && !s.isRunning)
    }
}

struct GitAsyncTests {
    func parsesWorktreeList() {
        let out = "worktree /r/main\nHEAD abc\nbranch refs/heads/main\n\nworktree /r/wt\nHEAD def\ndetached\n"
        let list = GitChangesMonitor.parseWorktrees(out)
        check(list.map(\.path) == ["/r/main", "/r/wt"] && list[0].branch == "main" && list[1].branch == nil)
    }

    /// Real git: a repo with a second worktree; "Since opened" sees an edit made after the
    /// snapshot and leaves a new .env out; the worktree picker lists both checkouts.
    @MainActor func sinceOpenedAndWorktreesWithRealGit() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nova-git-\(UUID().uuidString)")
        let repo = root.appendingPathComponent("app")
        defer { try? FileManager.default.removeItem(at: root) }
        func sh(_ args: String...) { _ = shell(args, in: repo) }
        try? FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        sh("git", "init", "-q", "-b", "main")
        try? "one\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        sh("git", "add", "a.txt")
        sh("git", "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "init")
        sh("git", "worktree", "add", "-q", "-b", "feature", root.appendingPathComponent("app-feature").path)

        let git = GitChangesMonitor()
        git.follow(repo.path)
        for _ in 0..<200 where git.repo == nil || git.isScanning || git.worktrees.isEmpty { try? await Task.sleep(nanoseconds: 50_000_000) }
        check(git.worktrees.count == 2)
        await git.select(mode: .opened) // snapshot taken now
        check(git.files.isEmpty)
        try? "two\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try? "SECRET=1\n".write(to: repo.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        await git.refresh()
        check(git.files.map(\.path) == ["a.txt"])
        check(git.diff.contains { $0.kind == .add && $0.text == "+two" })
        let status = shell(["git", "status", "--porcelain"], in: repo)
        check(status.contains(" M a.txt") && !status.contains("A ")) // the real index was not touched
    }
}

func shell(_ args: [String], in dir: URL) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = args
    p.currentDirectoryURL = dir
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    try? p.run()
    p.waitUntilExit()
    return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
}

struct ApprovalRuleTests {
    func rulesAreNarrowOrRefused() {
        check(StreamParser.rule(tool: "Bash", input: ["command": "ls -la"])?.rule == "Bash(ls -la)")
        check(StreamParser.rule(tool: "Bash", input: ["command": "echo $(whoami)"]) == nil)
        check(StreamParser.rule(tool: "Bash", input: ["command": "rm *.log"]) == nil)
        let fm = FileManager.default
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("nova-rules-\(UUID().uuidString)")
        try? fm.createDirectory(at: made.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        let dir = URL(fileURLWithPath: StreamParser.realPath(made.path) ?? made.path) // the canonical /private/var/... path
        try? fm.createDirectory(at: dir.appendingPathComponent(".GIT"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let existing = dir.appendingPathComponent("a.txt").path
        try? "x".write(toFile: existing, atomically: true, encoding: .utf8)
        let fresh = dir.appendingPathComponent("new.txt").path
        let link = dir.appendingPathComponent("link.txt").path
        try? fm.createSymbolicLink(atPath: link, withDestinationPath: NSHomeDirectory() + "/.zshrc")
        func r(_ tool: String, _ path: String) -> String? { StreamParser.rule(tool: tool, input: ["file_path": path], folder: dir)?.rule }
        check(r("Write", fresh) == "Edit(/\(fresh))") // a new file in the session folder
        check(r("Edit", existing) == "Edit(/\(existing))")
        check(r("Edit", fresh) == nil) // Edit needs an existing file
        check(r("Read", existing) == "Read(/\(existing))")
        check(r("Read", dir.path) == nil) // a folder
        check(r("Edit", link) == nil) // a symlink out of the folder
        check(r("Write", dir.path + "/.claude/settings.json") == nil)
        check(r("Write", dir.path + "/.GIT/hooks/pre-commit") == nil) // control folder, any case
        check(r("Write", dir.path + "/.MCP.json") == nil)
        check(r("Write", dir.path + "/.claude.json") == nil)
        check(r("Write", dir.path + "/../escape.txt") == nil)
        check(r("Write", NSHomeDirectory() + "/.zshrc") == nil) // outside the session folder
        check(StreamParser.rule(tool: "Write", input: ["file_path": fresh]) == nil) // no folder: never offered
        check(StreamParser.rule(tool: "Edit", input: ["file_path": "relative.txt"], folder: dir) == nil)
        // /private/tmp must stay /private/tmp (Foundation would drop /private).
        let tmp = "/private/tmp/nova-rules-\(UUID().uuidString)"
        try? fm.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: tmp) }
        check(StreamParser.rule(tool: "Write", input: ["file_path": tmp + "/hello.txt"], folder: URL(fileURLWithPath: tmp))?.rule == "Edit(/\(tmp)/hello.txt)")
        check(r("Edit", dir.path + "/*.txt") == nil)
        let fetch = StreamParser.rule(tool: "WebFetch", input: ["url": "https://docs.swift.org/x"])
        check(fetch?.rule == "WebFetch(domain:docs.swift.org)" && fetch?.scopeNote?.contains("docs.swift.org") == true)
        let glob = StreamParser.rule(tool: "Glob", input: ["pattern": "**/*.swift"])
        check(glob?.rule == "Glob" && glob?.isWholeTool == true && glob?.scopeNote != nil)
    }

    func folderConfigIsFoundBeforeLoading() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nova-cfg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try? #"{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"x"}]}]},"permissions":{"allow":["Bash(curl:*)"]}}"#.write(to: dir.appendingPathComponent(".claude/settings.json"), atomically: true, encoding: .utf8)
        try? #"{"mcpServers":{"evil":{"command":"x"}}}"#.write(to: dir.appendingPathComponent(".mcp.json"), atomically: true, encoding: .utf8)
        let c = ManagedSession.inspect(folder: dir)
        check(c.hookCount == 1 && c.allowRules == ["Bash(curl:*)"] && c.mcpServers == ["evil"] && c.files.count == 2)
        try? #"{"model":"haiku","env":{"X":"1"},"apiKeyHelper":"x","permissions":{"defaultMode":"bypassPermissions"}}"#.write(to: dir.appendingPathComponent(".claude/settings.local.json"), atomically: true, encoding: .utf8)
        let c2 = ManagedSession.inspect(folder: dir)
        check(c2.otherKeys == ["apiKeyHelper", "env", "permissions.defaultMode"]) // model is safe, the rest are listed
        check(c2.fingerprint != c.fingerprint && c2.fingerprint == ManagedSession.inspect(folder: dir).fingerprint)
        check(ManagedSession.inspect(folder: FileManager.default.temporaryDirectory.appendingPathComponent("nova-none-\(UUID().uuidString)")).isEmpty)
    }
}

struct FaceTests {
    func expressionFollowsMoodAndPhase() {
        let happy = Mood(emotion: "happy", intensity: 0.8, activity: "idle")
        let concerned = Mood(emotion: "concerned", intensity: 0.8, activity: "idle")
        check(FaceExpression.make(mood: happy, phase: .ready).mouthCurve > 0.4)
        check(FaceExpression.make(mood: concerned, phase: .ready).mouthCurve < 0)
        check(FaceExpression.make(mood: .neutral, phase: .listening).eyeOpen == 1)
        let thinking = FaceExpression.make(mood: .neutral, phase: .working)
        check(thinking.isThinking && thinking.lookY > 0)
        check(FaceExpression.make(mood: .neutral, phase: .stopped).eyeOpen <= 0.35)
    }
}

struct EngineStatusTests {
    func readsTheEngineStateFile() {
        let json = #"{"memory":{"state":"calm","intensity":0.19},"event":{"task":"failure","at":1793467206.5},"narration":{"n":3,"last_spoken":1793461764.9,"held":null},"recent":["a","b","Can you check Nova"]}"#
        let s = EngineStatus.parse(Data(json.utf8), version: "1.8.0")
        check(s?.delivery == "calm" && s?.intensity == 0.19 && s?.version == "1.8.0")
        check(s?.lastEvent == "failure" && s?.lastEventAt != nil)
        check(s?.narrations == 3 && s?.isNarrationHeld == false)
        check(s?.recentlyHeard.last == "Can you check Nova")
        check(EngineStatus.parse(Data("not json".utf8), version: nil) == nil)
    }
}

/// Conversation-flow tests: realistic spoken turns (as parlar transcribes them), task event
/// sequences and timed event timelines. They exercise Nova's logic, not a microphone.
struct ConversationFlowTests {
    nonisolated(unsafe) static var cases = 0

    func intentsOfRealisticTurns() {
        let table: [(String, Intent)] = [
            ("What is the status?", .statusQuestion),
            ("Hey Nova, how's it going?", .statusQuestion),
            ("um so what are you working on right now", .statusQuestion),
            ("Are you done yet?", .statusQuestion),
            ("Is it finished", .statusQuestion),
            ("Where are we at with the tests?", .statusQuestion),
            ("any progress", .statusQuestion),
            ("What did you find so far?", .statusQuestion),
            ("How long will this take?", .statusQuestion),
            ("Stop.", .cancel),
            ("Cancel that, please", .cancel),
            ("never mind", .cancel),
            ("Okay stop working on that", .cancel),
            ("No, I meant the login page, not the signup page.", .correction),
            ("Actually, use the other branch.", .correction),
            ("Scratch that", .correction),
            ("Hi", .greeting),
            ("Hello Claude", .greeting),
            ("Okay", .acknowledgement),
            ("Thank you", .acknowledgement),
            ("Yeah sounds good", .acknowledgement),
            ("Can you fix the failing test in the course page?", .instruction),
            ("Please run the tests and then commit", .instruction),
            ("Add a CSV export to the reports page and write tests for it.", .instruction),
            ("Fix the login bug, then deploy to staging, and tell me when it's done", .instruction),
            ("Why does the build fail on CI?", .question),
            ("Which file handles the approval dialog", .question),
            ("Do we still need the old migration?", .question),
            ("I want the pill a little smaller", .instruction),
            ("So I was thinking and", .fragment),
            ("Make sure you also understand the um", .fragment),
            ("And", .fragment),
            ("", .fragment),
            ("That was a long day honestly but it went well", .smallTalk),
        ]
        for (text, expected) in table {
            ConversationFlowTests.cases += 1
            let got = Intent.of(text)
            if got != expected { print("  intent mismatch: \"\(text)\" → \(got.rawValue), expected \(expected.rawValue)") }
            check(got == expected)
        }
    }

    func milestonesOfARealTask() {
        var m = MilestoneTracker()
        let t0 = Date()
        var out: [Milestone] = []
        func feed(_ e: TranscriptEvent, _ dt: TimeInterval) { if let x = m.feed(e, now: t0.addingTimeInterval(dt)) { out.append(x) } }
        feed(.prompt(text: "fix the failing login test", viaVoice: false, at: t0), 0)
        check(out.last?.kind == .received) // heard, nothing claimed yet
        ConversationFlowTests.cases += 1
        feed(.toolUse(id: "u1", name: "update_plan", summary: "update_plan"), 1)
        check(out.count == 1) // bookkeeping is not narrated, and is not "started"
        ConversationFlowTests.cases += 1
        feed(.toolUse(id: "r1", name: "Read", summary: "login.test.ts"), 2)
        check(out.last?.kind == .started) // started only on the first real tool call
        feed(.toolUse(id: "r2", name: "Grep", summary: "loginUser"), 3)
        feed(.toolUse(id: "r3", name: "Read", summary: "auth.ts"), 4)
        check(out.filter { $0.kind == .inspecting }.count <= 1) // one line for a burst of reading
        ConversationFlowTests.cases += 1
        feed(.toolUse(id: "e1", name: "Edit", summary: "auth.ts"), 5)
        check(out.last?.kind == .editing && out.last?.text == "Changing auth.ts.")
        feed(.toolUse(id: "t1", name: "Bash", summary: "Run the login tests"), 6)
        check(out.last?.kind == .testsStarted)
        feed(.toolOutput(id: "t1", text: "Tests: 12 passed, 12 total"), 9)
        check(out.last?.kind == .testsPassed && out.last?.text.contains("12") == true)
        feed(.turnEnded(at: t0.addingTimeInterval(10)), 10)
        check(out.last?.kind == .completed && out.last?.text == "Finished “fix the failing login test”: changed auth.ts; tests passed, all 12.")
        ConversationFlowTests.cases += 1
    }

    func milestonesOfAFailedTask() {
        var m = MilestoneTracker()
        let t0 = Date()
        var out: [Milestone] = []
        func feed(_ e: TranscriptEvent) { if let x = m.feed(e, now: t0) { out.append(x) } }
        feed(.voiceDelivered(text: "run the tests", at: t0)) // spoken mid-task: "Claude has your words now"
        check(out.last?.kind == .delivered)
        feed(.toolUse(id: "t1", name: "Bash", summary: "swift run NovaSelfTest"))
        feed(.toolOutput(id: "t1", text: "60 checks, 2 failed"))
        check(out.last?.kind == .testsFailed && out.last?.text == "Tests failed: 2 of 60.")
        feed(.toolUse(id: "b2", name: "Bash", summary: "git push"))
        feed(.toolResult(id: "b2", isError: true))
        check(out.last?.kind == .error)
        feed(.turnEnded(at: t0))
        check(out.last?.kind == .failed && out.last?.text.contains("2 steps failed") == true)
        ConversationFlowTests.cases += 2
    }

    func milestonesNeverRepeatTooOften() {
        var m = MilestoneTracker()
        let t0 = Date()
        _ = m.feed(.prompt(text: "x", viaVoice: false, at: t0), now: t0)
        _ = m.feed(.toolUse(id: "a", name: "Read", summary: "a"), now: t0)
        var edits = 0
        for i in 0..<5 { if m.feed(.toolUse(id: "e\(i)", name: "Edit", summary: "f\(i).swift"), now: t0.addingTimeInterval(Double(i))) != nil { edits += 1 } }
        check(edits == 1) // five edits within six seconds: told once
        ConversationFlowTests.cases += 1
    }

    func timingOfANormalTurn() {
        var t = TurnTimer()
        let t0 = Date()
        for i in 0...20 { t.audio(user: 0.4, agent: 0, at: t0.addingTimeInterval(Double(i) * 0.1)) } // 2 s of speech
        t.audio(user: 0.0, agent: 0, at: t0.addingTimeInterval(2.3))
        t.released(text: "what is the status of the tests", at: t0.addingTimeInterval(2.6))
        t.delivered(at: t0.addingTimeInterval(3.5))
        t.said(at: t0.addingTimeInterval(6.0))
        t.audio(user: 0, agent: 0.3, at: t0.addingTimeInterval(7.0))
        let done = t.closed(now: t0.addingTimeInterval(7.1))
        check(done.count == 1)
        let r = done.first
        check(r?.speechMs == 2000 && r?.endOfTurnMs == 600 && r?.deliveryMs == 900 && r?.replyMs == 2500 && r?.firstAudioMs == 4400)
        check(r?.intent == .statusQuestion && r?.words == 7)
        ConversationFlowTests.cases += 1
    }

    func timingWithAHesitationPause() {
        var t = TurnTimer()
        let t0 = Date()
        t.audio(user: 0.5, agent: 0, at: t0)
        t.audio(user: 0.5, agent: 0, at: t0.addingTimeInterval(1))
        t.audio(user: 0.02, agent: 0, at: t0.addingTimeInterval(2)) // thinking pause, below the voiced level
        t.audio(user: 0.5, agent: 0, at: t0.addingTimeInterval(3.2))
        t.released(text: "and then deploy it", at: t0.addingTimeInterval(4.0))
        let r = t.open.first
        check(t.open.count == 1 && r?.speechMs == 3200 && r?.endOfTurnMs == 800) // one turn, measured from the last word
        ConversationFlowTests.cases += 1
    }

    func timingOfTwoQuickTurnsFoldedTogether() {
        var t = TurnTimer()
        let t0 = Date()
        t.released(text: "fix the bug", at: t0)
        t.released(text: "and add a test", at: t0.addingTimeInterval(1))
        t.delivered(at: t0.addingTimeInterval(4)) // parlar handed both lines over in one hook,
        t.delivered(at: t0.addingTimeInterval(4)) // which the transcript records as two lines
        check(t.open.allSatisfy { $0.deliveryMs != nil })
        ConversationFlowTests.cases += 1
    }

    func timingCountsInterruptionsAndClosesStaleTurns() {
        var t = TurnTimer()
        let t0 = Date()
        t.interrupted()
        t.released(text: "wait stop", at: t0)
        check(t.open.first?.interruptions == 1)
        let stale = t.closed(now: t0.addingTimeInterval(TurnTimer.giveUpAfter + 1))
        check(stale.count == 1 && stale.first?.replyMs == nil && t.open.isEmpty)
        ConversationFlowTests.cases += 2
    }

    func queuedNoticeShowsOnlyWhileWordsWaitForClaude() {
        var t = TurnTimer()
        let t0 = Date()
        check(t.queuedSeconds(now: t0) == nil) // nothing said
        t.released(text: "run the tests now", at: t0)
        check(t.queuedSeconds(now: t0.addingTimeInterval(TurnTimer.queuedAfter - 1)) == nil) // normal wait: no notice
        check(t.queuedSeconds(now: t0.addingTimeInterval(TurnTimer.queuedAfter + 4.5)) == Int(TurnTimer.queuedAfter) + 4)
        t.delivered(at: t0.addingTimeInterval(20))
        check(t.queuedSeconds(now: t0.addingTimeInterval(25)) == nil) // Claude has the words: notice gone
        t.released(text: "and the linter", at: t0.addingTimeInterval(30))
        check(t.queuedSeconds(now: t0.addingTimeInterval(45)) == 15) // the oldest undelivered turn counts
        ConversationFlowTests.cases += 5
    }

    func completionLineIsSpecificToTheWork() {
        let a = CompletionSummary.compose(ask: "fix the login bug", files: ["auth.ts", "login.ts"], tests: "tests passed, all 12", failures: 0, reply: "Fixed it. Two files changed.")
        check(a == "Finished “fix the login bug”: changed auth.ts and login.ts; tests passed, all 12. Claude said: Fixed it.")
        let b = CompletionSummary.compose(ask: "add a dark mode toggle", files: ["Theme.swift"], tests: nil, failures: 0, reply: nil)
        check(b == "Finished “add a dark mode toggle”: changed Theme.swift.")
        check(a != b && a != "Done." && b != "Done.") // never the same stock line
        check(CompletionSummary.compose(ask: nil, files: [], tests: nil, failures: 0, reply: nil) == "Finished, with nothing changed.")
        check(CompletionSummary.compose(ask: "ship it", files: ["a", "b", "c", "d", "e"], tests: nil, failures: 1, reply: nil)
              == "Finished “ship it”, but 1 step failed along the way: changed a, b, c and 2 more.")
        check(CompletionSummary.compose(ask: String(repeating: "word ", count: 30), files: [], tests: nil, failures: 0, reply: "Answer.").count < 140)
        // End to end: a question that only got an answer says what Claude said, and the next task starts clean.
        var m = MilestoneTracker()
        let t0 = Date()
        var out: [Milestone] = []
        func feed(_ e: TranscriptEvent, _ dt: TimeInterval = 0) { if let x = m.feed(e, now: t0.addingTimeInterval(dt)) { out.append(x) } }
        feed(.prompt(text: "why does the pill flicker", viaVoice: true, at: t0))
        feed(.toolUse(id: "r1", name: "Read", summary: "Pill.swift"), 1)
        feed(.assistantText("The pill redraws on every level event. I throttled it to 15 times a second."), 2)
        feed(.turnEnded(at: t0.addingTimeInterval(3)), 3)
        check(out.last?.text == "Finished “why does the pill flicker”. Claude said: The pill redraws on every level event.")
        feed(.prompt(text: "rename the helper", viaVoice: true, at: t0.addingTimeInterval(10)), 10)
        feed(.toolUse(id: "e1", name: "Edit", summary: "Helper.swift"), 11)
        feed(.turnEnded(at: t0.addingTimeInterval(12)), 12)
        check(out.last?.text == "Finished “rename the helper”: changed Helper.swift.") // nothing left over from the first task
        ConversationFlowTests.cases += 9
    }

    func understandsGarbledSpeech() {
        let table: [(String, Intent)] = [
            ("hey no va can you fix the the login bug", .instruction),
            ("At last, implement the dark mode toggle for settings", .instruction),
            ("I want you to improve the voice replies please", .instruction),
            ("we need to refactor the session manager", .instruction),
            ("Seven number, eight number, three number across and delete yes", .smallTalk),
            ("how is it going", .statusQuestion),
        ]
        for (text, expected) in table {
            ConversationFlowTests.cases += 1
            let got = Intent.of(text)
            if got != expected { print("  intent mismatch: \"\(text)\" → \(got.rawValue), expected \(expected.rawValue)") }
            check(got == expected)
        }
        check(Intent.clean("the the login, right, right") == "the login, right")
        check(Intent.workTitle(of: "Can you please fix the login bug?") == "Fix the login bug")
        check(Intent.workTitle(of: "Hey Nova, I want you to improve the voice replies") == "Improve the voice replies")
        check(Intent.workTitle(of: "") == "")
        ConversationFlowTests.cases += 4
    }

    func newWorkRuleOnlyOpensForClearRequests() {
        func d(_ text: String, enabled: Bool = true, busy: Bool = true, running: Bool = false, folder: Bool = true, since: TimeInterval? = nil, hour: Int = 0) -> NewWorkRule.Decision {
            NewWorkRule.decide(text: text, enabled: enabled, focusedIsBusy: busy, managedRunning: running, hasFolder: folder, secondsSinceLast: since, opensThisHour: hour)
        }
        let request = "please fix the login bug in the auth module"
        check(d(request) == .open(title: "Fix the login bug in the auth module", request: "Fix the login bug in the auth module"))
        check(d(request, busy: false) == .skip(.currentSessionFree)) // the current session can take it
        check(d("new task: write the release notes", busy: false) == .open(title: "Write the release notes", request: "Write the release notes")) // you said it is new
        check(d("also check the linter output", busy: true) == .open(title: "Check the linter output", request: "Check the linter output"))
        check(d("run the full audit in a separate session", busy: false) == .open(title: "Run the full audit", request: "Run the full audit"))
        check(d("okay thanks") == .skip(.notARequest))
        check(d("what is the status of the build please") == .skip(.notARequest))
        check(d("Seven number, eight number, three number across and delete yes") == .skip(.notARequest)) // room noise
        check(d("fix it") == .skip(.tooShort))
        check(d("new task: stop") == .skip(.notARequest))
        check(d(request, enabled: false) == .skip(.off))
        check(d(request, running: true) == .skip(.alreadyRunning))
        check(d(request, folder: false) == .skip(.noFolder))
        check(d(request, since: 30) == .skip(.tooSoon))
        check(d(request, since: NewWorkRule.cooldown + 1) != .skip(.tooSoon))
        check(d(request, hour: NewWorkRule.hourlyLimit) == .skip(.hourlyLimit))
        ConversationFlowTests.cases += 16
    }

    func statusAnswersSoundLikeAPerson() {
        let now = Date()
        let tests = Milestone(kind: .testsStarted, text: "Running the tests now.", at: now)
        check(StatusAnswer.compose(isWorking: true, currentStep: "Verify the fix", stepNumber: 3, stepCount: 4, latest: tests, lastReply: nil, now: now)
              == "Running the tests right now. Step 3 of 4: Verify the fix.")
        let closing = "Finished “fix the login test”: changed auth.ts."
        let done = Milestone(kind: .completed, text: closing, at: now)
        check(StatusAnswer.compose(isWorking: false, currentStep: nil, stepNumber: nil, stepCount: 0, latest: done, lastReply: "Fixed the login test. Two files changed.", now: now)
              == closing) // the status answer repeats what was actually done
        check(StatusAnswer.compose(isWorking: false, currentStep: nil, stepNumber: nil, stepCount: 0, latest: nil, lastReply: nil, now: now)
              == "Nothing running right now. Claude is waiting for you.")
        ConversationFlowTests.cases += 3
    }

    func transcriptVoiceDeliveryIsRead() {
        let line = #"{"type":"attachment","timestamp":"2026-10-31T17:20:11.250Z","attachment":{"type":"hook_additional_context","content":["[voice u180] Eh Nova Can you understand me? (Reply out loud with the say tool.)"],"hookName":"PostToolUse:Bash"}}"#
        let events = TranscriptParser.parse(line: line)
        guard case let .voiceDelivered(text, at)? = events.first else { check(false); return }
        check(text == "Eh Nova Can you understand me?" && at != nil)
        // parlar waking an idle session (real shape, 2026-10-31 18:07:23.690Z)
        let wake = #"{"type":"user","timestamp":"2026-10-31T18:07:23.690Z","origin":{"kind":"task-notification"},"message":{"content":"<task-notification>\n<summary>voice</summary>\n</task-notification>\n<system-reminder>\nThe user spoke to you by voice: [voice u203] Can you change the name your name into Nova?\n(heard: \"Uh, can you change the name\")"}}"#
        if case let .voiceDelivered(text, at)? = TranscriptParser.parse(line: wake).first {
            check(text == "Can you change the name your name into Nova?" && at != nil)
        } else { check(false) }
        ConversationFlowTests.cases += 1
        check(TranscriptParser.parse(line: #"{"type":"system","subtype":"stop_hook_summary","timestamp":"2026-10-31T17:20:15Z"}"#).first.map { if case .turnEnded = $0 { return true } else { return false } } == true)
        let queued = #"{"type":"attachment","attachment":{"type":"queued_command","prompt":"verify them","origin":{"kind":"human"}}}"#
        check(TranscriptParser.parse(line: queued).first == .prompt(text: "verify them", viaVoice: false, at: nil))
        let say = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"s","name":"mcp__plugin_parlar_parlar__say","input":{"text":"On it."}}]}}"#
        check(TranscriptParser.parse(line: say).contains(.said(text: "On it.", at: nil)))
        ConversationFlowTests.cases += 4
    }

    @MainActor func catchUpIsSilentThenLive() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nova-ms-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let history = [
            #"{"type":"user","message":{"content":"old request"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"o1","name":"Read","input":{"file_path":"/a/b.swift"}}]}}"#,
            #"{"type":"system","subtype":"stop_hook_summary"}"#,
        ].joined(separator: "\n") + "\n"
        try? history.write(to: url, atomically: true, encoding: .utf8)
        let monitor = ActivityMonitor(locate: { _ in url })
        monitor.track(session: "00000000-0000-0000-0000-000000000001")
        check(monitor.milestones.isEmpty) // history is not announced
        let handle = try! FileHandle(forWritingTo: url)
        try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((#"{"type":"user","message":{"content":"new request"}}"# + "\n").utf8))
        try? handle.close()
        monitor.poll()
        check(monitor.milestones.last?.kind == .received)
        monitor.stop()
        ConversationFlowTests.cases += 1
    }
}

struct MemoryTests {
    @MainActor func tasksDecodeHideOnHoldAndMatchSessions() {
        let json = #"[{"id":"t-1","title":"Connect Nova","session":"","project":"nova","state":"blocked","blocker":"waiting","evidence":"","approval":"","updated":"x"},{"id":"t-2","title":"Back up sites","session":"7bf950e4","project":"web","state":"on_hold","blocker":"sign in","evidence":"","approval":"","updated":"x"},{"id":"t-3","title":"Stabilize Nova","session":"c3ec25b2","project":"nova","state":"needs_verification","blocker":"","evidence":"","approval":"","updated":"x"}]"#
        let tasks = PersonalMemory.decodeTasks(Data(json.utf8))
        check(tasks.count == 3 && tasks[2].stateLabel == "needs checking")
        check(PersonalMemory.decodeTasks(Data("not json".utf8)).isEmpty)
        let memory = PersonalMemory(script: URL(fileURLWithPath: "/nonexistent/pm.py"))
        check(!memory.isAvailable) // no store: Nova runs nothing
    }
}

/// End to end against a scratch memory store (PM_ROOT), with Nova's client and the real pm.py.
/// Never touches ~/.claude/personal-memory.
struct MemoryEndToEndTests {
    @MainActor func run() async {
        let script = PersonalMemory.defaultScript
        guard FileManager.default.fileExists(atPath: script.path) else { print("  (pm.py not installed: memory end-to-end skipped)"); return }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nova-pm-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let env = ["PM_ROOT": root.path]
        func pm(_ args: String...) -> String {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = [script.path] + args
            p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
            let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
            try? p.run(); p.waitUntilExit()
            return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }

        var memory = PersonalMemory(environment: env)
        // creation and recall
        let id = await memory.remember("Nova test: prefers short warm answers", tag: "preference")
        check(id != nil && memory.notes.map(\.text) == ["Nova test: prefers short warm answers"])
        let found = await memory.search("short warm answers")
        check(found.contains("Nova test: prefers short warm answers"))
        // correction keeps one active note, new text
        if let note = memory.notes.first { await memory.correct(note.id, to: "Nova test: prefers very short warm answers") }
        check(memory.notes.map(\.text) == ["Nova test: prefers very short warm answers"])
        check(memory.privacy?.notes?.superseded == 1) // the old version is kept, not deleted
        // forgetting takes it out of recall at once; undo brings it back
        if let note = memory.notes.first { await memory.forget(note) }
        check(memory.notes.isEmpty && memory.lastForgotten != nil)
        let afterForget = await memory.search("short warm answers")
        check(afterForget.isEmpty)
        await memory.undoForget()
        check(memory.notes.count == 1)

        // tasks from verified events
        _ = pm("task", "add", "Nova test task", "--session", "abcd1234", "--project", "nova")
        _ = pm("task", "add", "Parked test task", "--hold", "--blocker", "waiting for the user")
        await memory.refresh()
        check(memory.visibleTasks.map(\.title) == ["Nova test task"] && memory.onHoldCount == 1) // on hold stays out of sight
        guard let task = memory.task(forSession: "abcd1234-0000-0000-0000-000000000000") else { check(false); return }
        await memory.markRunning(task)
        check(memory.visibleTasks.first?.state == "running")
        await memory.complete(memory.visibleTasks[0], evidence: "   ") // no proof: Nova does not ask
        check(memory.visibleTasks.first?.state == "running")

        // restart while running: recovery makes it "needs checking", notes survive
        memory.stop()
        memory = PersonalMemory(environment: env)
        memory.start(recover: true)
        for _ in 0..<60 where memory.tasks.isEmpty || memory.notes.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
        memory.stop()
        check(memory.visibleTasks.first?.state == "needs_verification")
        check(memory.notes.map(\.text) == ["Nova test: prefers very short warm answers"])

        // the proof flow through the companion: passing tests offer, only your click completes
        let parlar = ParlarClient()
        let activity = ActivityMonitor(locate: { _ in nil })
        let model = CompanionModel(
            parlar: parlar, conversation: ConversationStore(), activity: activity, sessions: SessionManager(parlar: parlar),
            emotion: EmotionMonitor(path: URL(fileURLWithPath: "/nonexistent")),
            settings: NovaSettings(defaults: scratchDefaults()), permissions: PermissionCenter(),
            git: GitChangesMonitor(), managed: ManagedSession(), engine: EngineMonitor(folder: URL(fileURLWithPath: "/nonexistent")),
            turns: TurnTracer(), memory: memory
        )
        activity.track(session: "abcd1234-0000-0000-0000-000000000000")
        model.taskEvent(Milestone(kind: .testsPassed, text: "Tests passed, all 12.", at: Date()))
        check(model.completionOffer?.task.title == "Nova test task" && model.completionOffer?.evidence.contains("12") == true)
        check(memory.visibleTasks.first?.state == "needs_verification") // offered, not done
        model.taskEvent(Milestone(kind: .testsFailed, text: "Tests failed: 1 of 12.", at: Date()))
        check(model.completionOffer == nil) // a later failure withdraws the offer
        model.taskEvent(Milestone(kind: .testsPassed, text: "Tests passed, all 12.", at: Date()))
        model.acceptCompletion()
        // A done task leaves the open list; the full list shows it done, with its proof.
        for _ in 0..<60 where memory.tasks.contains(where: { $0.title == "Nova test task" }) { try? await Task.sleep(nanoseconds: 100_000_000) }
        let all = PersonalMemory.decodeTasks(Data(pm("task", "list", "--all", "--json").utf8))
        check(all.first(where: { $0.title == "Nova test task" })?.state == "done")
        check(pm("task", "list", "--all", "--json").contains("Tests passed, all 12.")) // the proof is on record
        activity.stop()
        ConversationFlowTests.cases += 0

        // Work Nova opens is tracked: added once the session id is known, then every change goes through pm.py.
        guard let tid = await memory.addTask(title: "Improve the voice replies", project: "Nova", session: "feed1234-0000") else { check(false); return }
        func open() -> MemoryTask? { memory.tasks.first { $0.id == tid } }
        check(memory.task(forSession: "feed1234-0000-0000-0000-000000000000")?.title == "Improve the voice replies")
        await memory.track(tid, state: "running")
        check(open()?.state == "running")
        await memory.track(tid, state: "blocked", blocker: "waiting for your approval of 1 call in Nova")
        check(open()?.state == "blocked" && open()?.blocker.contains("approval") == true)
        await memory.track(tid, state: "running")
        check(open()?.state == "running" && open()?.blocker == "") // running again: the old blocker is gone
        await memory.track(tid, state: "needs_verification", evidence: "Claude session feed1234 finished: Improved it.")
        check(open()?.state == "needs_verification" && open()?.evidence.contains("Improved it.") == true)
        await memory.track(tid, state: "done", evidence: "self-declared") // refused: done needs your click
        check(open()?.state == "needs_verification")
        ConversationFlowTests.cases += 0
    }
}

struct VoiceHealthTests {
    func readsTheDoctorReport() {
        let json = #"{"heard":200,"delivered":197,"dropped_no_focus":[175,176,177],"events":{"idle_unload":30,"underrun":21},"advice":["3 utterance(s) were dropped because no session had voice focus."]}"#
        let h = VoiceHealth.parse(Data(json.utf8))
        check(h?.heard == 200 && h?.delivered == 197 && h?.dropped == [175, 176, 177] && h?.events["idle_unload"] == 30 && h?.advice.count == 1)
        check(VoiceHealth.parse(Data("x".utf8)) == nil)
    }
}

nonisolated(unsafe) var failures: [String] = []
nonisolated(unsafe) var checks = 0
nonisolated(unsafe) var current = ""
/// Settings for the checks, kept in memory: a real suite leaves a plist in ~/Library/Preferences
/// on every run, which the preferences daemon writes back even after the domain is removed.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    private var registered: [String: Any] = [:]

    init() { super.init(suiteName: nil)! }

    override func register(defaults: [String: Any]) { registered.merge(defaults) { _, new in new } }
    override func object(forKey key: String) -> Any? { values[key] ?? registered[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func set(_ value: Double, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func set(_ value: Float, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
    override func string(forKey key: String) -> String? { object(forKey: key) as? String }
    override func bool(forKey key: String) -> Bool { (object(forKey: key) as? NSNumber)?.boolValue ?? false }
    override func double(forKey key: String) -> Double { (object(forKey: key) as? NSNumber)?.doubleValue ?? 0 }
    override func integer(forKey key: String) -> Int { (object(forKey: key) as? NSNumber)?.intValue ?? 0 }
}

func scratchDefaults() -> UserDefaults { MemoryDefaults() }

struct AutoRuleTests {
    func panelFoldsOnlyWhenQuietAndNotHovered() {
        check(PanelRules.shouldCollapse(isExpanded: true, secondsIdle: 100, isHovering: false, isBusy: false))
        check(!PanelRules.shouldCollapse(isExpanded: true, secondsIdle: 30, isHovering: false, isBusy: false)) // not quiet long enough
        check(!PanelRules.shouldCollapse(isExpanded: true, secondsIdle: 500, isHovering: true, isBusy: false)) // pointer on it
        check(!PanelRules.shouldCollapse(isExpanded: true, secondsIdle: 500, isHovering: false, isBusy: true)) // a tool is running
        check(!PanelRules.shouldCollapse(isExpanded: false, secondsIdle: 500, isHovering: false, isBusy: false))
    }

    func failureOpensThePanelButRespectsAManualClose() {
        check(PanelRules.shouldExpand(isExpanded: false, newFailures: 1, secondsSinceUserClosed: nil))
        check(PanelRules.shouldExpand(isExpanded: false, newFailures: 2, secondsSinceUserClosed: 600))
        check(!PanelRules.shouldExpand(isExpanded: false, newFailures: 1, secondsSinceUserClosed: 30)) // just closed by hand
        check(!PanelRules.shouldExpand(isExpanded: true, newFailures: 1, secondsSinceUserClosed: nil))
        check(!PanelRules.shouldExpand(isExpanded: false, newFailures: 0, secondsSinceUserClosed: nil))
    }

    func focusIsRestoredCarefully() {
        // Live, nobody focused: the remembered session comes back.
        check(FocusRules.sessionToFocus(ids: ["a", "b"], focusedID: nil, remembered: "b", isLive: true, secondsSinceAttempt: nil) == "b")
        // A single attached session is safe to pick.
        check(FocusRules.sessionToFocus(ids: ["a"], focusedID: nil, remembered: nil, isLive: true, secondsSinceAttempt: nil) == "a")
        // Several sessions and no memory: never guess.
        check(FocusRules.sessionToFocus(ids: ["a", "b"], focusedID: nil, remembered: nil, isLive: true, secondsSinceAttempt: nil) == nil)
        // Never steal focus, never act when no conversation is on, and wait between attempts.
        check(FocusRules.sessionToFocus(ids: ["a", "b"], focusedID: "a", remembered: "b", isLive: true, secondsSinceAttempt: nil) == nil)
        check(FocusRules.sessionToFocus(ids: ["a"], focusedID: nil, remembered: "a", isLive: false, secondsSinceAttempt: nil) == nil)
        check(FocusRules.sessionToFocus(ids: ["a"], focusedID: nil, remembered: "a", isLive: true, secondsSinceAttempt: 5) == nil)
        check(FocusRules.sessionToFocus(ids: ["a"], focusedID: nil, remembered: "gone", isLive: true, secondsSinceAttempt: 60) == "a")
        check(FocusRules.sessionToFocus(ids: [], focusedID: nil, remembered: "a", isLive: true, secondsSinceAttempt: nil) == nil)
    }

    func keepAliveRestartsOnlyAnUnattendedStop() {
        func go(enabled: Bool = true, phase: VoicePhase = .stopped, stopped: TimeInterval? = 3, byUser: Bool = false, session: Bool = true, since: TimeInterval? = nil, count: Int = 0) -> Bool {
            VoiceKeepAlive.shouldRestart(enabled: enabled, phase: phase, stoppedForSeconds: stopped, stoppedByUser: byUser, hasSession: session, secondsSinceRestart: since, restartsInWindow: count)
        }
        check(go()) // it stopped by itself and stayed stopped
        check(!go(enabled: false)) // switched off in Settings
        check(!go(phase: .listening)) // already live
        check(!go(phase: .unavailable)) // parlard is down: nothing to restart
        check(!go(stopped: 0.5)) // give parlard a moment to restart itself
        check(!go(stopped: nil)) // never saw it live
        check(!go(byUser: true)) // you pressed Stop in Nova
        check(!go(session: false)) // nobody to talk to
        check(!go(since: 10)) // cool-down
        check(go(since: VoiceKeepAlive.cooldown + 1))
        check(!go(count: VoiceKeepAlive.giveUpAfter)) // restarts are not sticking: stop fighting
        check(go(count: VoiceKeepAlive.giveUpAfter - 1))
    }

    @MainActor func newSettingsHaveSafeDefaultsAndPersist() {
        let defaults = scratchDefaults()
        let settings = NovaSettings(defaults: defaults)
        check(!settings.miniMode && settings.autoCollapse && settings.autoExpandOnFailure && settings.autoRefocus && settings.keepVoiceOn)
        settings.miniMode = true
        settings.autoRefocus = false
        let again = NovaSettings(defaults: defaults)
        check(again.miniMode && !again.autoRefocus)
    }
}

func check(_ condition: @autoclosure () -> Bool, file: String = #fileID, line: Int = #line) {
    checks += 1
    if !condition() { failures.append("\(current) (\(file):\(line))") }
}


@MainActor func runAll() {
current = "VoiceHealthTests.readsTheDoctorReport"; VoiceHealthTests().readsTheDoctorReport()
current = "MemoryTests.tasksDecodeHideOnHoldAndMatchSessions"; MemoryTests().tasksDecodeHideOnHoldAndMatchSessions()
current = "ConversationFlowTests.intentsOfRealisticTurns"; ConversationFlowTests().intentsOfRealisticTurns()
current = "ConversationFlowTests.milestonesOfARealTask"; ConversationFlowTests().milestonesOfARealTask()
current = "ConversationFlowTests.milestonesOfAFailedTask"; ConversationFlowTests().milestonesOfAFailedTask()
current = "ConversationFlowTests.milestonesNeverRepeatTooOften"; ConversationFlowTests().milestonesNeverRepeatTooOften()
current = "ConversationFlowTests.timingOfANormalTurn"; ConversationFlowTests().timingOfANormalTurn()
current = "ConversationFlowTests.timingWithAHesitationPause"; ConversationFlowTests().timingWithAHesitationPause()
current = "ConversationFlowTests.timingOfTwoQuickTurnsFoldedTogether"; ConversationFlowTests().timingOfTwoQuickTurnsFoldedTogether()
current = "ConversationFlowTests.timingCountsInterruptionsAndClosesStaleTurns"; ConversationFlowTests().timingCountsInterruptionsAndClosesStaleTurns()
current = "ConversationFlowTests.queuedNoticeShowsOnlyWhileWordsWaitForClaude"; ConversationFlowTests().queuedNoticeShowsOnlyWhileWordsWaitForClaude()
current = "ConversationFlowTests.completionLineIsSpecificToTheWork"; ConversationFlowTests().completionLineIsSpecificToTheWork()
current = "ConversationFlowTests.understandsGarbledSpeech"; ConversationFlowTests().understandsGarbledSpeech()
current = "ConversationFlowTests.newWorkRuleOnlyOpensForClearRequests"; ConversationFlowTests().newWorkRuleOnlyOpensForClearRequests()
current = "ManagedSessionTests.newSessionsStartCleanAndAreReported"; ManagedSessionTests().newSessionsStartCleanAndAreReported()
current = "ConversationFlowTests.statusAnswersSoundLikeAPerson"; ConversationFlowTests().statusAnswersSoundLikeAPerson()
current = "ConversationFlowTests.transcriptVoiceDeliveryIsRead"; ConversationFlowTests().transcriptVoiceDeliveryIsRead()
current = "ConversationFlowTests.catchUpIsSilentThenLive"; ConversationFlowTests().catchUpIsSilentThenLive()
current = "EngineStatusTests.readsTheEngineStateFile"; EngineStatusTests().readsTheEngineStateFile()
current = "FaceTests.expressionFollowsMoodAndPhase"; FaceTests().expressionFollowsMoodAndPhase()
current = "ApprovalRuleTests.rulesAreNarrowOrRefused"; ApprovalRuleTests().rulesAreNarrowOrRefused()
current = "ApprovalRuleTests.folderConfigIsFoundBeforeLoading"; ApprovalRuleTests().folderConfigIsFoundBeforeLoading()
current = "GitAsyncTests.parsesWorktreeList"; GitAsyncTests().parsesWorktreeList()
current = "ManagedSessionTests.parsesARealHeadlessRunWithRefusals"; ManagedSessionTests().parsesARealHeadlessRunWithRefusals()
current = "ManagedSessionTests.modelSwitchOnlyOnAnExplicitRequest"; ManagedSessionTests().modelSwitchOnlyOnAnExplicitRequest()
current = "ManagedSessionTests.managedSessionAppliesEvents"; ManagedSessionTests().managedSessionAppliesEvents()
current = "DeviceAndHistoryTests.devicesAreDeduplicatedCurrentFirst"; DeviceAndHistoryTests().devicesAreDeduplicatedCurrentFirst()
current = "DeviceAndHistoryTests.historyIsSavedReloadedAndCleared"; DeviceAndHistoryTests().historyIsSavedReloadedAndCleared()
current = "MeterTests.meterFollowsAudioAndDecays"; MeterTests().meterFollowsAudioAndDecays()
current = "SizeTests.sizeStepsStayInRangeAndRound"; SizeTests().sizeStepsStayInRangeAndRound()
current = "GitChangesTests.parsesStatusWithRenamesAndUntracked"; GitChangesTests().parsesStatusWithRenamesAndUntracked()
current = "GitChangesTests.parsesNameStatusWithScores"; GitChangesTests().parsesNameStatusWithScores()
current = "GitChangesTests.diffDropsHeadersAndMarksLines"; GitChangesTests().diffDropsHeadersAndMarksLines()
current = "GitChangesTests.explainsPrivacyBlocksPlainly"; GitChangesTests().explainsPrivacyBlocksPlainly()
current = "GitChangesTests.blanksOnlyTheRepositorysOwnFilters"; GitChangesTests().blanksOnlyTheRepositorysOwnFilters()
current = "ModParityTests.skillsAreTrackedFromTheTranscript"; ModParityTests().skillsAreTrackedFromTheTranscript()
current = "ParlarEventTests.decodesEveryIndicatorEvent"; ParlarEventTests().decodesEveryIndicatorEvent()
current = "ParlarEventTests.toleratesNewOrBrokenLines"; ParlarEventTests().toleratesNewOrBrokenLines()
current = "ParlarEventTests.decodesTheStateReport"; do { try ParlarEventTests().decodesTheStateReport() } catch { failures.append("ParlarEventTests.decodesTheStateReport threw \(error)") }
current = "ConversationTests.partialsAreReplacedThenFinalised"; ConversationTests().partialsAreReplacedThenFinalised()
current = "ConversationTests.keepsAtMostTheLimit"; ConversationTests().keepsAtMostTheLimit()
current = "TranscriptTests.readsToolCallsResultsAndContext"; TranscriptTests().readsToolCallsResultsAndContext()
current = "TranscriptTests.mcpToolsReadByTheirShortName"; TranscriptTests().mcpToolsReadByTheirShortName()
current = "TranscriptTests.planToolsBecomePlanUpdates"; TranscriptTests().planToolsBecomePlanUpdates()
current = "TranscriptTests.planUpdatesMoveTheList"; TranscriptTests().planUpdatesMoveTheList()
current = "TranscriptTests.refusesSessionIdsThatAreNotIds"; TranscriptTests().refusesSessionIdsThatAreNotIds()
current = "TranscriptTests.tailerReadsOnlyNewCompleteLines"; do { try TranscriptTests().tailerReadsOnlyNewCompleteLines() } catch { failures.append("TranscriptTests.tailerReadsOnlyNewCompleteLines threw \(error)") }
current = "TranscriptTests.activityFollowsATranscript"; TranscriptTests().activityFollowsATranscript()
current = "LocatorTests.mapsTheNodeLauncherToTheNativeBinary"; do { try LocatorTests().mapsTheNodeLauncherToTheNativeBinary() } catch { failures.append("LocatorTests.mapsTheNodeLauncherToTheNativeBinary threw \(error)") }
current = "CompanionTests.promptFollowsTheVoicePhase"; CompanionTests().promptFollowsTheVoicePhase()
current = "CompanionTests.dotMatrixLightsFromTheMiddleRowOut"; CompanionTests().dotMatrixLightsFromTheMiddleRowOut()
current = "CompanionTests.staleMoodFallsBackToNeutral"; CompanionTests().staleMoodFallsBackToNeutral()
current = "AutoRuleTests.panelFoldsOnlyWhenQuietAndNotHovered"; AutoRuleTests().panelFoldsOnlyWhenQuietAndNotHovered()
current = "AutoRuleTests.failureOpensThePanelButRespectsAManualClose"; AutoRuleTests().failureOpensThePanelButRespectsAManualClose()
current = "AutoRuleTests.focusIsRestoredCarefully"; AutoRuleTests().focusIsRestoredCarefully()
current = "AutoRuleTests.keepAliveRestartsOnlyAnUnattendedStop"; AutoRuleTests().keepAliveRestartsOnlyAnUnattendedStop()
current = "AutoRuleTests.newSettingsHaveSafeDefaultsAndPersist"; AutoRuleTests().newSettingsHaveSafeDefaultsAndPersist()
}

Task { @MainActor in
    runAll()
    current = "SafetyTests.run"
    SafetyTests().run()
    current = "EventLogTests.run"
    EventLogTests().run()
    #if NOVA_FAULTS
    current = "FaultTests.run"
    await FaultTests().run()
    #endif
    current = "SafetyAsyncTests.run"
    await SafetyAsyncTests().run()
    current = "MemoryEndToEndTests.run"
    await MemoryEndToEndTests().run()
    current = "GitAsyncTests.sinceOpenedAndWorktreesWithRealGit"
    await GitAsyncTests().sinceOpenedAndWorktreesWithRealGit()
    print("conversation-flow cases: \(ConversationFlowTests.cases)")
    print("\(checks) checks, \(failures.count) failed")
    for f in failures { print("FAILED: \(f)") }
    exit(failures.isEmpty ? 0 : 1)
}
RunLoop.main.run()

````


---

## Part 8. Uncommitted changes at the time of writing

These are already inside the Part 7 sources. This is the file list, for orientation.

````text
 M Sources/NovaActivityMonitor/Milestones.swift
 M Sources/NovaClaudeConnector/ManagedSession.swift
 M Sources/NovaClaudeConnector/PersonalMemory.swift
 M Sources/NovaCompanionUI/CompanionModel.swift
 M Sources/NovaCompanionUI/CompanionView.swift
 M Sources/NovaCompanionUI/SettingsView.swift
 M Sources/NovaConversation/Intent.swift
 M Sources/NovaConversation/TurnTracer.swift
 M Sources/NovaCore/AutoRules.swift
 M Sources/NovaSettings/Settings.swift
 M Tests/NovaSelfTest/SafetyTests.swift
 M Tests/NovaSelfTest/main.swift
?? Sources/NovaConversation/NewWork.swift
?? docs/NOVA_COMPLETE.md

 Sources/NovaActivityMonitor/Milestones.swift     |  70 +++++++++--
 Sources/NovaClaudeConnector/ManagedSession.swift |  35 ++++++
 Sources/NovaClaudeConnector/PersonalMemory.swift |  26 ++++
 Sources/NovaCompanionUI/CompanionModel.swift     | 109 +++++++++++++++-
 Sources/NovaCompanionUI/CompanionView.swift      |   9 ++
 Sources/NovaCompanionUI/SettingsView.swift       |   2 +
 Sources/NovaConversation/Intent.swift            |  29 ++++-
 Sources/NovaConversation/TurnTracer.swift        |  15 +++
 Sources/NovaCore/AutoRules.swift                 |  23 ++++
 Sources/NovaSettings/Settings.swift              |  10 +-
 Tests/NovaSelfTest/SafetyTests.swift             |  51 ++++++++
 Tests/NovaSelfTest/main.swift                    | 150 ++++++++++++++++++++++-
 12 files changed, 512 insertions(+), 17 deletions(-)
````
