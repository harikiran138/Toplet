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
