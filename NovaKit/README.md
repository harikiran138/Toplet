# Nova

A native macOS companion for Claude Code voice, running inside Toplet. Nova shows itself in
the Nova tab of Toplet's notch: what you are saying, what Claude says back, a live voice-level
meter, and one click to start, stop or mute. The details panel, opened from the notch or with
⌃⌥Space, has the followed session's plan, tool activity, skills, git changes and the conversation.

Nova replaces the Claude Code mods that drew this inside the terminal (voice-switch,
skill-tracker, multirepo-diff, merged as `nova`). See [docs/VALIDATION.md](docs/VALIDATION.md)
for what moved over and what did not.

## What you need

- macOS 14 or later. Liquid Glass needs macOS 26; older systems get the frosted look.
- [parlar](https://github.com/agent-sh/parlar) installed and its daemon running
  (`npm install -g @agent-sh/parlar`, `parlard fetch`, `parlard service`), with the parlar
  Claude Code plugin enabled. Nova finds parlar by itself, including under nvm.
- Swift 6 (the Command Line Tools are enough; Xcode is not needed).

## Build, run and check

NovaKit is Nova's only home (the standalone Nova repo and Nova.app were retired on 2026-11-14).
Toplet links it and runs Nova in-process when Settings › Nova › "Run Nova inside Toplet" is on.

```bash
swift run NovaSelfTest                 # Nova's checks
swift run NovaCLI --probe 4            # what Nova sees right now, read-only (safe while Toplet runs)
swift run NovaCLI --turn-report        # timing of your recent spoken turns (turns.jsonl)
swift run NovaCLI --metrics            # cost and latency of the Claude runs Nova starts (metrics.jsonl)
```

Both reports are read-only and numbers only. Each finished managed run appends one line to
`~/Library/Application Support/Nova/metrics.jsonl` (0600, last 2,000 runs): model, wall-clock and API
time, cost, token counts, tool calls, permission refusals and whether it failed. Prompts sent to
`claude -p` and saved conversation history pass through `SecretRedactor` first, so API keys, tokens,
passwords, private keys and card numbers are replaced with `[redacted: ...]`.

Toplet's `local/build.sh` builds the app; `local/tests/run.sh` also runs NovaSelfTest.

## Using it

| Do | How |
|---|---|
| See Nova | the Nova tab in Toplet's notch: captions, face, voice meter, Talk, Mute and Details |
| Show or hide the details panel | Details in the notch, ⌃⌥Space, or the menu bar icon |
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
