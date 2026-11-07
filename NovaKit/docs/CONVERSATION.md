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
