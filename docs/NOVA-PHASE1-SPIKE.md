# Nova Phase 1 — feasibility spike (2026-11-16)

Scope: in-person meetings through the Mac microphone; English, Hindi, Tamil, Telugu; everything offline.
Machine: Apple M2, 16 GB RAM, Command Line Tools only (no Xcode, no Metal compiler).
Test input: a 41 s, 6-line meeting built from macOS voices Rishi (en), Lekha (hi), Vani (ta), Geeta (te),
with known text and speakers. Synthetic voices are cleaner than a real room — a real recording is still needed.

## Installed

| What | Where | Size |
|---|---|---|
| whisper.cpp 1.9.5 (Homebrew `whisper-cpp`) | /opt/homebrew/bin/whisper-cli, whisper-server | small |
| ggml-large-v3-turbo-q5_0 (multilingual) | ~/Library/Application Support/Toplet/nova-models | 574 MB |
| Silero VAD v5.1.2 | same folder | 0.9 MB |
| sherpa-onnx 2.0.1 + pyannote-seg-3.0 + 3D-Speaker eres2net | scratch venv only (not installed for Nova yet) | ~46 MB models |

Existing: Qwen3-4B-Instruct Q4_K_M + EmbeddingGemma (llama.cpp), macOS voices for en_IN, hi_IN (Lekha), ta_IN (Vani), te_IN (Geeta).

## Results

### Speech recognition (whisper large-v3-turbo q5)
- Speed: 18 s for 41 s audio including model load (real-time factor ~0.44) — fine for live use with a warm server.
- **Whole-file `-l auto` fails**: it locks onto one language, translates Hindi to English and drops the Tamil and Telugu lines.
- **Per segment it works**: en, hi, ta good. Telugu was auto-detected as Hindi (p = 0.34) and written in Devanagari;
  forcing `-l te` gives correct Telugu script.
- Rule for Nova: VAD-split segments, detect language per segment, restrict to the user's languages {en, hi, ta, te};
  when the top language is outside the set or p < 0.6, decode with the candidates and keep the best log-probability.
- Code-mixed Hindi-English stays mostly right (English words come out in Devanagari: "स्टिजिंग सर्वर").
- Names: "Hari" was heard as "Hurry" even with `--prompt`. Known names/terms need a vocabulary list fed to both STT and the summariser.

### Speaker separation (sherpa-onnx, offline, CPU)
- Turn boundaries are accurate (within ~0.1 s).
- **"My voice" recognition is strong**: enrolled from one 6 s clip, same-voice similarity 0.93; other voices 0.17–0.26.
- Clustering of the three female synthetic voices (hi/ta/te) merged at every threshold tried (0.35–0.8). Male vs female and
  me vs others are always right. Needs a real recording to judge; fallback is per-person enrolment ("this is Priya").
- Speed: 13.9 s for 41 s (RTF ~0.34) — run on rolling windows, not per word.
- Runtime is Python (sherpa-onnx wheel). For the app: ship the sherpa-onnx C API dylib, or run a small local helper process.

### Notes and tasks (Qwen3-4B, local)
- Single prompt on the raw mixed transcript: **not good enough** — copied template text into fields, wrong owners,
  Monday→Sunday, invented a quote.
- **Two stages work**: (1) translate each segment to English (6 lines in 6.4 s), (2) extract with a strict JSON schema whose
  owner field is an enum of known speakers (13.4 s). Owners, weekdays and "mine" came out right.
- Remaining errors: one tense flip in Telugu translation ("must show on Monday" → "showed"); name mishearing propagates.
  Keep the original-language quote beside each extracted item so the user can check it.

### Voice
- parlard (current voice path) is offline but uses Moonshine STT (English only) and Kokoro TTS. Meeting mode cannot use it
  for Hindi/Tamil/Telugu; it needs its own whisper pipeline. Spoken replies: Kokoro/`say` for English, `say -v Lekha|Vani|Geeta`
  for hi/ta/te (all offline).

## Verdict
Fully local Phase 1 is feasible on this Mac. Weakest parts: telling similar voices apart and Telugu accuracy. Memory budget:
Whisper (~0.8 GB) + Qwen (~3 GB) + embeddings (~0.4 GB) + diarization (~0.2 GB) ≈ 4.5 GB while a meeting runs.

## Proposed build order (each slice testable from NovaCLI on audio files before any UI)
1. NovaMeeting module: audio file → VAD segments → per-segment language → speaker labels (+ enrolled "me") → transcript JSONL.
2. Notes: rolling summary every N minutes, final summary (decisions, requirements, corrections, open questions) via translate-then-extract.
3. Tasks: mine vs others, deadlines, evidence quote.
4. Reminders: extend EventStore (lists, update, complete), confirm before writing.
5. Apple Notes: AppleScript with find-before-create (no public API), confirm before writing.
6. Memory: through PersonalMemory / pm.py (owner: pm.py is the only store).
7. Live mic: start/pause/resume/stop, visible listening indicator, capture paused while Nova speaks, replies only when addressed.

## Reproduce
Scripts live in the session scratchpad (`spike/`): lines.tsv (test meeting), diar.py, extract2.py.

## Slice 1 status (2026-11-16): meeting transcript from an audio file — built
- Module `NovaKit/Sources/NovaMeeting`; setup `NovaKit/Helpers/setup-meeting.sh`; speaker helper `NovaKit/Helpers/nova_speakers.py`.
- Commands: `NovaCLI --meeting-check`, `--meeting-enroll <audio>`, `--meeting-transcribe <audio> [--languages en,hi,ta,te] [--speakers n]`.
- Data: `~/Library/Application Support/Toplet/nova-meeting/` (voice print `me.json`, `vocabulary.txt`, `meetings/<time>/`
  with `audio.wav`, `transcript.jsonl`, `meeting.json`), folders 0700, files 0600. `NOVA_MEETING_DATA` redirects it for checks.
- Pieces split at pauses (≥0.3 s); a speaker change inside speech counts only if it lasts ≥2 s (gluing across pauses had
  merged three languages into one Hindi decode).
- Language: Whisper detection if ≥0.8 among the meeting's languages and the text is in that script; otherwise decode each
  candidate, drop wrong-script decodes, keep the best mean log-probability.
- Checks: `swift run NovaSelfTest` (MeetingTests, 48 checks); `NovaKit/Helpers/meeting-check.sh` end to end:
  lines 6/6, language 6/6, me 6/6.
- Known limits: similar voices share a speaker label; "Hari" heard as "Hurry" (vocabulary hint not yet proven);
  ~55 s of processing for 41 s of audio (fine after a meeting, too slow for live — slice 7 needs a faster path);
  a crash of the host could leave whisper-server running (no parent-death kill on macOS yet); `audio.wav` is kept.
