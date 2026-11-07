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

