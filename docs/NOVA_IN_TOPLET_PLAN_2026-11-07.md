# Nova inside Toplet: plan (2026-11-07)

Status: **approved 2026-11-07, all decisions D1–D7 as recommended** (section 10). Work starts at step 0.

Goal, in the user's words: build Nova inside Toplet and make it run by itself, not through a mod. Nova
becomes a built-in Toplet feature, started by Toplet. The separate `Nova.app` and its login service are
retired. Claude Code stays the brain.

---

## 1. What exists today (read from both repos on 2026-11-07)

### Nova (`~/Desktop/github/Nova`)

A Swift 6 package, about 8,200 lines, built with the Command Line Tools (no Xcode). One executable
(`Nova`) and one test executable (`NovaSelfTest`, 62 named checks; NovaBench reports 272 assertions).

| Module | Lines | Job | Depends on |
|---|---|---|---|
| NovaCore | ~490 | models, `parlar ctl watch` event decoding, ProcessRunner, PipeStream, AutoRules, DropRecovery, Faults | — |
| NovaVoice | ~345 | ParlarLocator (finds the native `parlar`), ParlarClient (watch, state poll every 2 s, `ctl` commands) | **parlard daemon** |
| NovaConversation | ~670 | captions → conversation (200 lines), Intent, NewWork rules, TurnTracer (`turns.jsonl`), UtteranceLog (`events.jsonl`) | parlard captions |
| NovaEmotion | ~150 | mood from `~/.claude/voice-engine/avatar-state.json` and `state.json` | **voice-engine Claude Code hooks** |
| NovaClaudeConnector | ~1,020 | transcript reader (read-only), ManagedSession (`claude -p` stream-json, approval dialogs), PersonalMemory (`pm.py`) | `~/.claude/projects`, `claude`, `pm.py` |
| NovaSessionManager | ~90 | which sessions exist and what Nova may do to each | parlard + transcripts |
| NovaActivityMonitor | ~810 | plan, tools, skills, errors, Milestones, hardened GitChanges | transcripts, `git` |
| NovaSettings | ~90 | preferences in UserDefaults `dev.nova.app` (15 keys) | — |
| NovaPermissions | ~35 | Accessibility, only for hold-fn | — |
| NovaCompanionUI | ~2,090 | CompanionModel (the brain of the UI), floating pill, details tabs (Now, Changes, Talk, Run), face, settings, theme | all of the above |
| NovaApp | ~850 | menu bar item, floating panel, ⌃⌥Space, hold-fn, settings window, `nova.lock`, `--probe/--snapshot/--turn-report`, **LiveBridge** socket | everything |

Files Nova keeps in `~/Library/Application Support/Nova/`: `conversation.json`, `turns.jsonl`,
`events.jsonl` (NovaBench reads it), `nova.lock`, `live.sock`.
Login service: `~/Library/LaunchAgents/dev.nova.app.plist` (running now, pid 824).

Uncommitted work in the Nova repo right now: 13 modified files and 4 new ones (`DropRecovery`,
`NewWork`, `DropRecoveryTests`, `NOVA_COMPLETE.md`). This plan does not touch them; see decision D1.

### How Toplet talks to Nova today

- `Toplet/managers/NovaLiveClient.swift` connects to `~/Library/Application Support/Nova/live.sock`,
  receives one JSON frame ten times a second (phase, headline, status, mood, accent, levels, face, label)
  and sends back one of three words: `voice`, `mute`, `details`.
- `Toplet/components/Notch/NotchNovaView.swift` draws the Nova tab from that frame, or "Nova is not running".
- So Toplet is a **remote screen** for Nova. Everything else (details panel, settings, Run tab, approvals)
  still lives in the separate app.

### What depends on parlar or on Claude Code hooks

| Piece | Kind | Used for | Is it a "mod"? |
|---|---|---|---|
| `parlard` (`dev.agent-sh.parlard` LaunchAgent) | standalone Rust daemon | mic, speech recognition, speech, barge-in, session focus | No. It is a background service, like a printer driver. |
| `parlar@local-plugins` Claude Code plugin | Claude Code plugin (with `rows.tsx` / `strip.tsx` UI and hooks) | lets parlard deliver your words into a Claude session and gives Claude the `say` tool | **Yes, this is the mod-style piece.** |
| voice-engine (`~/.claude/voice-engine/voice.py`) | Claude Code hooks | delivery style, speech gate, narration, mood file | Hooks, not a mod; it shapes what Claude says. |
| Toplet's own hooks (`~/.atoll/run/agent.sock`, 17 events) | Claude Code hooks | AgentCenter: sessions, tools, approvals, completions | Hooks owned by Toplet. |
| `dev.atlas.mic-follow` | LaunchAgent from voice-engine | moves the mic with the default input | service |

### Toplet's build and layout facts that shape the plan

- Toplet is built **without Xcode**: `local/build.sh` → `local/prepare.py` copies `Toplet/**/*.swift`
  into one SwiftPM module (`Atoll`), rewrites `@State`, vendors packages, then `local/assemble.py`
  makes `dist/Toplet.app` (bundle id `app.toplet.Toplet`). The Xcode project is kept in step but not used here.
- **Everything in `Toplet/` compiles into one module.** Nova and Toplet both define `ProcessRunner`,
  transcript readers and approval types, so Nova must stay its **own Swift modules**, not loose files.
- Precedent: `AtollAgents/` (Core, Hooks, UI, Tests) is tested on its own and copied into
  `Toplet/managers/Agents/` by `local/sync-agents.sh`. Glue lives outside in `AgentsIntegration.swift`,
  and the whole feature is off until `enableAgentsFeature` is on.
- Toplet is not sandboxed, so it can run `parlar`, `claude`, `git` and read `~/.claude`, as Nova does.

### Duplication worth knowing

| Area | Nova | Toplet | Mod |
|---|---|---|---|
| Who is running, what tool, done/failed | ActivityMonitor (transcript polling, 1 s) | AgentCenter (live hook events, all sessions) | **agent-dashboard** (`/agents` pane, per subagent) |
| Permission approvals | ManagedSession dialogs, only for sessions Nova runs | ApprovalBroker, for **every** hooked session | — |
| Transcript reading | `NovaClaudeConnector/Transcript.swift` | `Agents/TranscriptTail.swift` | — |
| Child processes | `NovaCore/ProcessRunner`, `PipeStream` | `Agents/ProcessRunner` | — |
| Starting a session | ManagedSession (`claude -p` stream-json) | QuickTaskRunner (`claude --bg`) | pair-build (`/pair`) |

The agent-dashboard mod shows inside one Claude Code session; AgentCenter shows across all sessions.
Once Nova is inside Toplet, Nova's Now tab and AgentCenter should share one source (see step 6). The mod
can stay for in-terminal use or be retired; that is decision D6.

---

## 2. Target shape

```
Toplet/                                   (repo)
├── NovaKit/                              NEW: Nova's code as a local Swift package, tested on its own
│   ├── Package.swift                     library products only (+ NovaSelfTest, NovaCLI executables)
│   ├── Sources/NovaCore … NovaPermissions        moved as-is from the Nova repo
│   ├── Sources/NovaCompanionUI                   kept: CompanionModel, details tabs, face, theme
│   ├── Sources/NovaHost                          NEW: what NovaApp/main.swift did, minus the menu bar app
│   ├── Sources/NovaCLI                           NEW: --probe, --turn-report, --faults (NovaBench needs these)
│   └── Tests/NovaSelfTest                        moved as-is
├── Toplet/managers/NovaIntegration.swift NEW: glue, like AgentsIntegration.swift; starts/stops Nova
├── Toplet/managers/NovaLiveClient.swift  KEPT for one release as the fallback (old Nova.app still running)
├── Toplet/components/Notch/NotchNovaView.swift   CHANGED: reads NovaHost's model directly
├── Toplet/components/Notch/Nova/         NEW: details (Now, Changes, Talk, Run) in a Toplet flyout
└── Toplet/components/Settings/NovaSettings.swift  NEW: a "Nova" page in Toplet Settings
```

`local/prepare.py` and `local/package/Package.swift.in` get one more local dependency (`NovaKit`), the
same way the vendored packages are added. The Xcode project gets a matching local package reference so
both builds agree.

### What moves where

| From Nova | To | How |
|---|---|---|
| NovaCore, NovaVoice, NovaConversation, NovaEmotion, NovaClaudeConnector, NovaSessionManager, NovaActivityMonitor, NovaSettings, NovaPermissions | `NovaKit/Sources/…` | **Reused unchanged** (copied with the commit hash recorded). They already have no AppKit app shell and no macros, so they build with the CLT. |
| NovaCompanionUI: CompanionModel, CompanionFace, Theme, details tab views | `NovaKit/Sources/NovaCompanionUI` | **Reused**, with the floating-pill-only views left out of the Toplet build. |
| NovaCompanionUI: floating pill, resize grip, mini pill | — | **Dropped.** The notch is the pill. |
| NovaCompanionUI: SettingsView | Toplet Settings › Nova | **Rewritten** in Toplet's settings style, bound to the same `NovaSettings` object. |
| NovaApp/main.swift: module wiring, `nova.lock`, ⌃⌥Space, hold-fn, auto-rules timers | `NovaKit/Sources/NovaHost` + `NovaIntegration.swift` | **Rewritten** as a non-app host object (`NovaHost.start()/stop()`), using Toplet's KeyboardShortcuts for ⌃⌥Space. |
| NovaApp: menu bar item, NSApplication, floating NSPanel | — | **Dropped.** Toplet already has a menu bar item and windows. |
| NovaApp: `--probe`, `--snapshot`, `--turn-report`, fault switches | `NovaKit/Sources/NovaCLI` | **Moved** so NovaBench keeps working without Nova.app. |
| NovaApp/LiveBridge.swift | — | **Retired** after the fallback release. Toplet reads the model in-process. |
| Nova's README, ARCHITECTURE, CONVERSATION, EVENTS, VALIDATION docs | `NovaKit/docs/` | copied |

---

## 3. Voice: what changes and what stays

The honest picture: there are two separate things people call "the mod".

1. **parlard, the voice engine**, is a daemon. It is not a Claude Code mod. Rewriting its mic, speech
   recognition, turn-taking and barge-in in Swift is large and was rejected once already
   (ARCHITECTURE.md decision 1) because it works.
2. **The parlar Claude Code plugin** is the mod-style part. Today it is the only way your spoken words
   reach a Claude session, and the only way Claude speaks (`say` tool).

**Recommendation: keep parlard as the voice engine, and stop needing the plugin for Nova's own sessions.**

- **Nova's own conversation (new):** Toplet starts and owns one Claude Code session in headless mode
  (`claude -p --input-format stream-json --output-format stream-json`), using Nova's existing
  ManagedSession. When parlard hears you and no terminal session has focus, Nova takes the final caption
  (DropRecovery already sees these words) and writes it to that session's input. Claude's reply text comes
  back on the stream; Nova speaks it. No plugin, no hooks, no mod in this path.
- **Speaking the reply without the plugin:** parlard has no "speak this text" command (`ctl` has `hear`,
  which is input). So Nova needs its own speech output for its own session. Phase 1 uses macOS's built-in
  `AVSpeechSynthesizer` (on-device, a Premium or Personal Voice if installed). If you prefer parlar's
  voice, we ask parlar upstream for a `ctl say` command (decision D3).
- **Your terminal and desktop sessions (unchanged):** while the plugin is on, Nova keeps doing what it does
  today: shows captions and gives voice focus. Turning the plugin off later only removes voice from those
  sessions; Nova's own session keeps working.
- **Later, optional (step 9):** a fully built-in voice engine using Apple's on-device `SpeechAnalyzer`
  (macOS 26+) for listening, so parlard is not needed either. Only if the user wants it; it needs the
  microphone permission for Toplet and real-voice testing with the user's accent.

## 4. Claude Code stays the brain

- Every answer, plan and tool call still comes from Claude Code. Nova never calls a model directly.
- Nova's own session runs `claude` from PATH (found the same way ParlarLocator finds parlar, since an app
  from Finder has no shell PATH) with the user's normal login, so it uses their plan and model settings.
- Approvals: for Nova's own session, ManagedSession's existing narrow-permission dialogs (default button
  "Don't Allow", Allow disabled for the first moments). For terminal sessions, Toplet's ApprovalBroker
  already answers hooked permission requests; Nova only shows them, it does not add a second approver.
- The voice-engine hooks stay as they are; they keep shaping how Claude talks in hooked sessions.
  Nova's own headless session loads no settings or MCP servers unless the folder's config is shown and
  accepted, as ManagedSession already enforces.
- Personal memory: `pm.py` access stays read-mostly, exactly as now.

## 5. Settings migration (nothing lost)

| Today | After | Rule |
|---|---|---|
| UserDefaults `dev.nova.app` (15 keys; set now: autoStartVoice, companionScale 0.7, faceOnPill, glassStyle, glassTint, miniMode, parlarPath) | **the same domain, read in place** (changed during step 2) | Toplet is not sandboxed, so `NovaHost` opens `UserDefaults(suiteName: "dev.nova.app")` directly. Nothing is copied, so nothing can be lost or drift, and a rollback to Nova.app sees every change made in Toplet. The only new Toplet key is the switch `enableBuiltInNova`. |
| Keys that mean nothing in the notch (companionScale, miniMode, faceOnPill, glassStyle) | left in that domain, unused by Toplet | Still there for Nova.app. |
| `~/Library/Application Support/Nova/` (conversation, turns, events) | **same folder, same file names** | Not moved. NovaBench and the self-test keep reading the same paths. |
| `nova.lock` | same lock file | Toplet-Nova takes the same lock. If the old Nova.app holds it, Toplet-Nova does not start and the tab falls back to NovaLiveClient. This stops two Novas fighting over voice focus. |
| Accessibility for hold-fn | Toplet's existing grant | Ask only when hold-fn is turned on, as now. Ad hoc rebuilds still need re-granting. |

Step 3 therefore shrinks to the Settings › Nova page, bound to the same `NovaSettings` object.

## 6. Order of work (each step ships on its own and can be undone)

Every step: build with `local/build.sh debug`, run `swift run NovaSelfTest` in NovaKit, run
`local/tests/run.sh`, launch with `local/smoke.sh dist/Toplet.app 45`, and check the Nova tab by hand once.
Nothing is installed over `~/Applications/Toplet.app` without the user's yes.

| # | Step | Ships | Tests added | Undo |
|---|---|---|---|---|
| 0 | Nova repo: get the uncommitted work committed by its owner (decision D1). Record the commit to copy. | nothing | NovaSelfTest green on that commit | — |
| 1 | Add `NovaKit/` to the Toplet repo (library targets + NovaSelfTest + NovaCLI). Wire it into `prepare.py`, `Package.swift.in` and the Xcode project. **No Toplet code uses it yet.** | build only | `local/tests/run.sh` runs NovaSelfTest; a test that NovaKit and Toplet module names do not clash | delete the folder |
| 2 | `NovaHost` + `NovaIntegration.swift`, behind a new switch `enableBuiltInNova` (off by default). When on and `nova.lock` is free, Toplet runs Nova in-process. The Nova tab reads the in-process model; with the switch off it uses NovaLiveClient as today. | built-in Nova, opt-in | lock handover check; model→frame mapping check (same fields LiveBridge sent); idle CPU and memory measured against Nova.app's 0.3 % / 88 MB | turn the switch off |
| 3 | Settings import (section 5) and a Settings › Nova page. | settings | migration fixture check; defaults identical before/after | marker-guarded, old domain untouched |
| 4 | Details in Toplet: Now, Changes, Talk, Run in a notch flyout or panel, ⌃⌥Space via KeyboardShortcuts, hold-fn. | full feature parity | snapshot checks of each tab with fixtures; GitChanges hardening checks carried over | switch off |
| 5 | **Retire Nova.app** (with the user's yes): unload and remove `dev.nova.app.plist`, move `~/Applications/Nova.app` to the Trash, switch `enableBuiltInNova` on by default. Keep NovaLiveClient one more release. | Nova runs only inside Toplet | probe run shows parlard events reaching Toplet; NovaBench `adapters` passes using NovaCLI | reinstall with Nova's `scripts/install.sh` from the recorded commit |
| 6 | Join Nova and AgentCenter: Nova's Now tab takes tool, failure and approval events from AgentCenter's hook stream (live, all sessions) and keeps transcript reading only for the plan and skills. One ProcessRunner. | fewer pollers, faster updates | recorded hook sequences produce the same Milestones as recorded transcripts | revert to transcript-only source |
| 7 | **Nova's own session (no plugin):** Toplet keeps one headless Claude session for Nova; parlard captions go in, replies come out and are spoken with AVSpeechSynthesizer. Clear on-screen label "Nova's session" vs "your terminal session". | voice that works with the parlar plugin off | stream-json round trip with a fake `claude`; caption routing rules; speech stops on barge-in; NovaBench turn timing | turn the option off; plugin path still works |
| 8 | Remove LiveBridge and NovaLiveClient. | cleanup | build + smoke | git revert |
| 9 | Optional: built-in listening with SpeechAnalyzer, so parlard is not needed. Separate plan and approval. | — | needs consented real-voice recordings | keep parlard |

Steps 1–5 are the "move in" and can land in about the time it took to build the Nova tab. Steps 6–7 are
where "runs by itself" becomes true for Nova's own conversation.

### Step 2 live check (2026-11-07, debug build of 1419db3, user approved quitting both apps)

| Check | Result |
|---|---|
| Switch turned on while Toplet runs | Nova started within seconds, no relaunch needed (log `nova: start`) |
| Lock | Toplet held `nova.lock`; opening Nova.app then stepped aside on its own |
| Voice link | `parlar ctl watch` ran as Toplet's child, and stopped when Toplet quit |
| Toplet, switch off | 6–14 % CPU, ~227 MB |
| Toplet, switch on | 8–19 % CPU, 223–252 MB, no steady growth over ~1 min; no Nova errors in the log |
| Nova.app alone, for comparison | ~6 % CPU, **~1.4 GB** memory (README says 88 MB: worth a look in the Nova repo) |
| Restore | test build quit, switch key deleted, installed Toplet and Nova.app back, Nova.app under its login service again, OSDUIHelper not stopped |
| Not checked | the Nova tab on screen: the screen tools cannot reach Toplet from `~/Applications` (not indexed), and nothing switches the tab without a click. Frames are covered by `hostFrameHasEveryFieldTheNotchReads`. |

## 7. Risks

| Risk | Why it matters | Guard |
|---|---|---|
| Two Novas at once (old app + Toplet) | both send `ctl focus` / restart voice; voice focus flips | shared `nova.lock`; Toplet falls back to client mode |
| Name clashes in Toplet's single module | build fails or wrong type is used | Nova stays separate modules; clash check in step 1 |
| A Nova crash takes the notch down | today a Nova crash only kills Nova.app | Nova runs on the main actor only for UI; child processes and file reads stay off it; every Nova start is wrapped so a failure disables the feature, logs a count, and the notch keeps working |
| Toplet gets heavier | notch app must stay light | measure idle CPU/memory in step 2; Nova only polls while the feature is on; levels stay throttled to 15 Hz |
| Ad hoc signing | every rebuild asks for Accessibility again | known today for both apps; Developer ID signing is outside this plan |
| Nova's own session costs tokens | it is a real Claude session | starts only when you talk to it, ends after an idle limit, shows its model |
| Speech output differs from parlar's voice | the user is used to parlar's voice | decision D3; AVSpeech only for Nova's own session |
| parlar updates | `local-plugins/parlar` is a patched copy | Nova reads only `ctl watch` / `ctl state`, which are versioned events; unchanged by this plan |
| Toplet's `local/sync-agents.sh` pattern overwrites folders | a sync could wipe Nova files | NovaKit lives in its own top-level folder, never inside `managers/Agents/` |
| Nova repo's uncommitted work gets lost or copied half-done | it is another session's work | step 0; copy only from a commit |
| NovaBench breaks | it reads `events.jsonl` and runs Nova's flags | same file paths; NovaCLI keeps the flags |

## 8. Rollback

- **Steps 1–4:** turn `enableBuiltInNova` off; the Nova tab goes back to reading the old app's socket.
  Nova.app is still installed and running, so nothing else changes.
- **After step 5:** reinstall Nova from the recorded commit with `./scripts/install.sh` in the Nova repo
  (it rebuilds the app and the login service). Settings are still in `dev.nova.app` because the import
  never deletes them, and the conversation files never moved.
- **After step 7:** turn off "Nova's own session"; voice goes back through parlard and the plugin.
- Every step is its own commit on a branch, so `git revert` of that commit undoes it.

---

## 9. Improvements the merge makes possible

Analysis (Nova sees more and guesses less):
1. **Live events instead of polling.** AgentCenter's hooks arrive the moment a tool starts or fails;
   Nova's transcript poll is 1 s behind and misses sessions it does not follow. Milestones get faster and
   cover every session.
2. **"What's everyone doing?"** Ask by voice and Nova answers from all sessions, not just the followed one.
3. **Approvals by voice for every session.** Toplet's ApprovalBroker can already answer hooked permission
   requests; Nova can read the request aloud and take "allow" / "don't allow" from the notch buttons
   (voice approval only with a confirm step, never on a single word).
4. **Better turn analysis.** TurnTracer can add hook timestamps (prompt submitted, first tool, stop) to its
   voice timings, so a slow turn shows whether speech, Claude or a tool was slow.
5. **Drop detection across sessions.** DropRecovery can check AgentCenter's session list before deciding
   words were lost, instead of only parlard's focus.
6. **Daily summary in the notch:** what got done today per repo, from turns, tasks and git, numbers only.

Features:
7. **Notch-native Nova:** caption and face in the closed notch, details in the open notch, no extra window.
8. **One settings place** in Toplet Settings, one login item, one app to update.
9. **Nova's own Claude session** that works with the parlar plugin off (step 7).
10. **Task board link:** "add that as a task" puts it on Toplet's BoardStore and `pm.py`.
11. **Quiet hours and Focus mode:** Toplet already knows Do Not Disturb; Nova can stay silent then.
12. **Media ducking:** Toplet controls music; lower it while Nova or Claude speaks.
13. **Calendar-aware status:** "you have a meeting in 5 minutes" before starting a long task.
14. **One process tree to watch:** fewer helper processes (no Nova.app, no LiveBridge socket).

---

## 9b. Fitting the approved Nova upgrade (session "Reverse-engineer open-source Jarvis assistants vs Nova")

The user also approved five Nova features from
`~/Desktop/github/NovaBench/docs/OPEN_SOURCE_ASSISTANTS_COMPARISON_2026-11-07.md`. That session owns them.
To avoid two copies of Nova drifting apart:

- **One place to edit until step 5:** features are written in the Nova repo. `NovaKit/` is re-copied from a
  named Nova commit (a `local/sync-novakit.sh`, like `sync-agents.sh`). After Nova.app is retired, NovaKit
  becomes the only home and the Nova repo is archived (D2).
- **Nothing is restructured inside Nova's modules** while those features land; this plan only adds NovaHost
  and Toplet glue.

| Feature | Lands in (Nova) | What Toplet adds later |
|---|---|---|
| "Hey Nova" text wake word | NovaConversation rule + CompanionModel, using `parlar ctl focus` | step 7: "Hey Nova" routes to Nova's own headless session |
| Local fast path for simple commands | `Intent.swift` (already classifies) | answers shown in the notch at once; music, Do Not Disturb and volume commands use Toplet's managers |
| Latency tracing | `TurnTracer`, `events.jsonl` (additive fields only) | hook timestamps from AgentCenter (prompt, first tool, stop) |
| Voice-origin permission tiers | a pure rule in NovaCore, not a new Claude Code mod | Toplet's ApprovalBroker enforces it for every hooked session |
| Persona presets | voice-engine; the choice as a new NovaSettings key | picker in Settings › Nova; the key migrates with the others |

Status of coordination (2026-11-07): agreed. That session works on a branch off Nova's `fix/focus-on-launch`
(from 9432a12) and adds `NovaConversation/WakeGate.swift`, with small edits in CompanionModel and
ConversationStore. The real delivery gate goes into a local parlar fork. The merge renames nothing, and
`ctl watch` / `ctl state` changes stay additive. NovaKit is re-synced from the commit hashes it reports.

## 10. Decisions for the user

| # | Question | Recommended |
|---|---|---|
| D1 | The Nova repo has uncommitted work (13 changed, 4 new files). Commit it in Nova first, then copy? | Yes, commit first; copy from that commit |
| D2 | Where Nova's code lives afterwards: inside the Toplet repo as `NovaKit/` (Nova repo archived), or Nova repo stays and Toplet copies from it like AtollAgents? | Inside Toplet as `NovaKit/` |
| D3 | Voice for Nova's own session: macOS built-in speech now, or ask parlar for a `ctl say` command so it sounds the same? | macOS speech now, ask parlar in parallel |
| D4 | Keep parlard as the listening engine, or plan the fully built-in listener (step 9)? | Keep parlard |
| D5 | Keep the parlar Claude Code plugin for your terminal sessions after step 7? | Keep it for now; Nova's own session does not need it |
| D6 | agent-dashboard mod: keep it for inside-the-terminal use, or retire it once Toplet shows subagents? | Keep for now, review after step 6 |
| D7 | Is it fine that Nova's own session uses your Claude plan's usage when you talk to it? | Yes, with an idle limit |

---

## Handoff (2026-11-07, end of session)

Branch `feat/nova-in-toplet` in the Toplet repo, all committed, **not pushed**.

Done:
- Step 0: Nova repo commits d0d3c7d and 9432a12 (on `fix/focus-on-launch`).
- Step 1 (a1fb70c): `NovaKit/` added to the Toplet build; `local/tests/run.sh` runs NovaSelfTest.
- Step 2 (c05c8b7, 1419db3): `NovaHost` + `NovaIntegration`; "Run Nova inside Toplet" switch, off by default.
  Security fixes: hard links refused, git filter lookup uncached, approval answers only what was shown.
- Synced with the Nova upgrade session: NovaKit modules identical to Nova `feat/wake-word` 4e1eed5 (ced5b60).
- Live check: approved by the user in this session, run, and recorded above (ebbb040). Both apps restored;
  the switch key was deleted, so the installed Toplet is unchanged. Last NovaSelfTest: 432 checks, 0 failed.

Resumed after the limit reset (same day):
- Step 3 (34258c0): Settings › Nova page in the Developer group; the switch moved there from General.
- Step 4 (3b2a8c0): `DetailsPanel` (new NovaKit file, sent to the Nova session) shown under the notch by the
  Details button and ⌃⌥Space while Nova runs inside Toplet.
- NovaKit synced with Nova f437c0e (turn timing); NovaSelfTest 449 checks, 0 failed; Toplet debug build 0 errors.
- Steps 3 and 4 live check (user approved; debug build of f818e31): Nova started inside Toplet once the user
  answered macOS's Downloads prompt for the new build. ⌃⌥Space opened the details under the notch with live
  data (session, activity, tasks, timing, voice engine) and closed them again. The details' Settings button
  opened Settings › Nova with "Running inside Toplet" and the real dev.nova.app values. Found and fixed: the
  page header said "General" (missing navigationTitle). Toplet with Nova inside, details closed: 2–6 % CPU,
  ~155 MB; no Nova errors. Restored as before (switch key deleted; Nova.app under its login service).
- Seen in Nova's voice health: 123 of the last 228 heard lines were dropped with no session listening, mostly
  after voice went idle. Worth a look by the Nova upgrade session.

Next:
1. Step 6 (join with AgentCenter) can start without that; step 5 needs the user's typed yes.
3. Look at Nova.app's ~1.4 GB memory (Nova repo, owner: the Nova upgrade session).
4. See the Nova tab on screen once with the switch on (screen tools cannot reach Toplet; needs the user or a click).
5. Before step 5 (retiring Nova.app), the user approves removing the login service; NovaKit re-syncs from
   the Nova upgrade session's latest hash, applied as a diff.

Open approvals: step 5 retirement of Nova.app and its LaunchAgent; pushing the branch.

Notes for step 5 (from the Nova upgrade session, 2026-11-07):
- When installing a new Toplet build, copy it next to the target and `mv` it over. Copying onto a signed binary
  in place gets the app killed by macOS (OS_REASON_CODESIGNING).
- parlard now runs the local wake-word fork: `ctl state` has `awake`, `ctl watch` sends `{"ui":"wake"}`, and no
  captions arrive while asleep. NovaKit's ParlarClient handles this; Toplet reads parlar only through it.
- NovaKit is in step with Nova dcba2d4.

### Installed 2026-11-08 01:13 (user's yes): release build of f560b07

- Old app backed up to `~/Library/Application Support/Toplet-backups/Toplet-before-nova-switches-20261108.app`
  (unregistered from Launch Services). Roll back: quit Toplet, move the backup to `~/Applications/Toplet.app`.
- On screen in the notch's Nova tab (screenshot `docs/nova-notch-switches-2026-11-08.png`): the personality row
  with Butler lit and the wake switch reading "Always listening". Both match parlard: `persona = "butler"` in
  config.toml and `wake_gate: false`, `wake_phrase: "Hey Jarvis"` in `ctl state`.
- A tap on the switch reaches parlard: Toplet logged `wake gate off` at 01:13:51 (only a tap logs that), and
  parlard reported `wake_gate: false` afterwards. The notch's controls cannot be pressed by automation (System Events
  clicks or the accessibility tree), so the user tapped. A later tap did not show in the log.

### Step 5 done 2026-11-08 01:37 (user's yes: "Yes, retire it", "Install it now")

- Toplet release build of c368ef6 installed; previous one backed up to
  `~/Library/Application Support/Toplet-backups/Toplet-f560b07-20261108.app`.
- Nova.app retired: login service booted out; `dev.nova.app.plist` and the app (`Nova-e48b299.app`) moved to
  `~/Library/Application Support/Nova-backups/` (both kept, the app unregistered from Launch Services).
- `enableBuiltInNova` on. Verified: Toplet logged `nova: start`, holds `nova.lock`, and `parlar ctl watch` runs as
  Toplet's child. About 4 % CPU and 200 MB.
- Nova's settings (`dev.nova.app`) and files in `~/Library/Application Support/Nova/` are untouched.
- Undo: quit Toplet; `defaults write app.toplet.Toplet enableBuiltInNova -bool false`; move the backup app to
  `~/Applications/Nova.app` and the plist to `~/Library/LaunchAgents/`; `launchctl bootstrap gui/$(id -u)
  ~/Library/LaunchAgents/dev.nova.app.plist`; reopen Toplet.
- Still open: NovaCLI (NovaBench uses Nova's command-line flags; they still work from the Nova repo build, not from
  an installed app); pushing the branch.
