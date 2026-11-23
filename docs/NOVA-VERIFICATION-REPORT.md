# Nova verification report

Checked 2026-11-17 against `Toplet/NovaKit` on branch `feat/nova-in-toplet` (working tree, including uncommitted work).
Method: reading the source and searching it. Nothing here was run end to end in this pass unless the row says so.
Classes: **Implemented**, **Partial**, **Missing**, **Failed testing**.

Totals: 1 Implemented, 14 Partial, 17 Missing. One Partial row also carries a failed test (Telugu).

## Apple ecosystem

| # | Item | Class | Evidence |
|---|---|---|---|
| 1 | Create, search and update Apple Notes | Missing | No Notes code anywhere in `NovaKit/Sources` (no AppleScript to Notes, no tool). |
| 2 | Create folders and subfolders (Notes) | Missing | Same. |
| 3 | Create and update Apple Calendar events | Partial | `NovaTools/CalendarTools.swift`: `calendar.today`, `calendar.tomorrow`, `calendar.next`, `calendar.add` (EventKit, spoken yes first). No update, move, cancel, conflict check, recurrence or alerts. `CalendarItem` has no event id. |
| 4 | Create and complete Apple Reminders | Partial | `reminder.create`, `reminders.list` in the same file. No complete, update, lists, subtasks or priority. |

## Google ecosystem

| # | Item | Class | Evidence |
|---|---|---|---|
| 5 | Google OAuth authentication | Missing | No OAuth or PKCE code in NovaKit. |
| 6 | Google Calendar read and write | Missing | None. Google calendars show up only if the account is added to macOS Calendar (EventKit reads them). |
| 7 | Gmail reading and approved sending | Missing | Only `mail.draft` (`FileTools.swift`): a `mailto:` draft in the default mail app, never sent, nothing read. |
| 8 | Google Drive document operations | Missing | None. |
| 9 | Google Tasks integration | Missing | None. |

## Voice intelligence

| # | Item | Class | Evidence |
|---|---|---|---|
| 10 | Local multilingual speech recognition | Partial, with a failed test | Live voice is parlard (Moonshine, English only). whisper.cpp runs only for meeting audio files (`NovaMeeting`). Telugu detection failed the 44-line check (`docs/NOVA-PHASE1-SPIKE.md`, `NovaKit/Helpers/lang-eval`). Kannada and Malayalam untested. |
| 11 | Whispered speech recognition | Missing | No code and no test. |
| 12 | Genuine whisper-style response | Missing | Speech is `parlar ctl speak` (Kokoro). No voice style control. |
| 13 | Soft and louder speech | Missing | `volume.set` changes the Mac's output volume, not Nova's delivery. |
| 14 | Tone and urgency recognition | Partial | `NovaEmotion/EmotionMonitor.swift` reads a mood written by the voice-engine hooks from text. Nothing listens to the audio itself. |
| 15 | Natural interruptions and conversation continuity | Partial | parlard owns barge-in and the wake gate; Nova switches the gate (`ParlarClient.setWakeGate`) and keeps a 20 s answer window for approvals. Not measured in this pass. |
| 16 | Mixed-language conversations | Missing | Live voice is English only. Hindi-English mix was seen to work in meeting files only. |

## Agentic intelligence

| # | Item | Class | Evidence |
|---|---|---|---|
| 17 | Multistep task planning | Missing | `SecondBrain.decide` returns one tool call per turn. Multistep work happens only inside a Claude session. |
| 18 | Actual application execution | Partial | 35 real tools in `NovaTools.all` (apps, Shortcuts, volume, clipboard, timers, files, mail draft, calendar, reminders, system status). Notes, Google and file organising are absent. |
| 19 | Result verification | Partial | Tools report what the system call returned. No tool reads the result back after a write. |
| 20 | Duplicate prevention and retry handling | Missing | `calendar.add` and `reminder.create` add without looking for an existing one. No retry. |
| 21 | Persistent personal memory | Partial | `PersonalMemory.swift` over `~/.claude/personal-memory/pm.py` (notes, tasks, forget, undo). Meaning search has been dead since Ollama was removed on 2026-11-14; recall is keyword only. No people, project or routine records. |
| 22 | Proactive reminders and follow-ups | Missing | Only timers that finish and task-completion offers. No daily brief, no deadline or conflict watch, no quiet hours. |

## Meeting intelligence

| # | Item | Class | Evidence |
|---|---|---|---|
| 23 | Live physical meeting transcription | Partial | `NovaCLI --meeting-transcribe <file>` transcribes an audio file offline. No live microphone capture; not linked into the app. |
| 24 | Speaker separation | Partial | `SpeakerHelper.swift` (sherpa-onnx helper) with "my voice" enrolment. Similar voices merged in the spike. |
| 25 | Meeting summaries and decision extraction | Missing | Spike notes only; no code in `NovaMeeting`. |
| 26 | Task ownership and deadline extraction | Missing | Same. |
| 27 | Automatic Notes and Reminders organisation | Missing | Depends on rows 1, 2 and 25. |

## Security and reliability

| # | Item | Class | Evidence |
|---|---|---|---|
| 28 | Offline AI processing | Partial | `NovaBrain/LlamaModels.swift` runs llama.cpp with `--offline` on 127.0.0.1 (37/37 brain check with the network denied, 2026-11-15). By default Claude still answers spoken turns (`claudeFirst`). |
| 29 | Secure credential storage | Partial | Nova holds no outside credentials yet. The local model servers use a per-launch key kept in memory (`LocalServerAuth.swift`). No Keychain use in NovaKit. |
| 30 | Permission and approval controls | Implemented | `VoicePermission` tiers; a tool with no tier is critical; sensitive tools are read back for a strict spoken yes (`CompanionModel.resolveApproval`); covered by `SafetyTests.swift` and `ToolTests.swift`. |
| 31 | Audit history and failure recovery | Partial | `RunMetrics`, `TurnTracer`, `DropRecovery` record runs, turns and dropped speech. There is no log of the Mac actions Nova took. |
| 32 | Mac sleep and restart recovery | Partial | LaunchAgent with KeepAlive and an orphaned model-server reaper. No sleep or wake handling in NovaKit. |

## Decisions that shape the build order

- 2026-11-17: Mac actions (calendar, reminders, notes) are handled locally by Nova before Claude. Claude answers everything else.
- The plan's Qwen3-TTS and MLX choices need checking on this Mac: it has Command Line Tools only (no Metal compiler), which ruled out MLX on 2026-11-15.
- Suggested order: calendar skill (row 3), reminders complete (4), action log and read-back (19, 31), Notes (1, 2), meeting notes (25 to 27), then Google (5 to 9).
