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
