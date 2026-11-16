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
- (Superseded) The rule first proposed here — detect per segment, rescore by log-probability when unsure — failed on a
  larger set; see "Indian-language check".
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

## Verdict (corrected later on 2026-11-16 — see "Indian-language check" below)
English, speaker turns and "my voice" work fully locally. **Telling Hindi, Tamil and Telugu apart does not work with
Whisper large-v3-turbo, and Telugu transcription itself is weak.** The first 6-line test passed by luck. Weak parts:
Indian-language identification, Telugu accuracy, similar voices. Memory budget:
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
- Language (interim rule after the check below): detection is trusted for English only; with one Indian language in
  the meeting it is forced; with several, the piece keeps Whisper's guess and is marked `uncertain`.
- Checks: `swift run NovaSelfTest` (MeetingTests); `NovaKit/Helpers/meeting-check.sh` end to end: lines 6/6,
  labelling rule 6/6, me 6/6, language actually right 5/6 (the Telugu line comes out as Tamil).
- Known limits: similar voices share a speaker label; "Hari" heard as "Hurry" (vocabulary hint not yet proven);
  ~55 s of processing for 41 s of audio (fine after a meeting, too slow for live — slice 7 needs a faster path);
  a crash of the host could leave whisper-server running (no parent-death kill on macOS yet); `audio.wav` is kept.

## Indian-language check (2026-11-16, after slice 1)
34 more synthetic lines (24 Telugu, 10 Tamil, one voice each) plus 10 Hindi, large-v3-turbo q5:
- Detection never chose Telugu (te ≤ 0.005 on all 24). 12/24 Telugu lines scored ≥ 0.8 for Hindi or Tamil among
  {en, hi, ta, te}; one Tamil line scored 0.91 Hindi. The "sure" shortcut was wrong for them.
- Rescoring forced decodes by mean log-probability: 12/34 right. The Hindi decode is a confident Devanagari spelling of
  whatever was said, so it wins.
- Forced Telugu decodes often collapse (≈10/24 below −0.6 mean log-prob, nonsense or other scripts).
- Interim rule committed (see slice 1 status). Next: character error rates, the full large-v3 model, and a real recording
  before any Tamil/Telugu claim.

### Reproducible language check (NovaKit/Helpers/lang-eval)
`python3 NovaKit/Helpers/lang-eval/eval.py <model.bin> [--translate]` — 44 lines (24 te, 10 ta, 10 hi) spoken by
macOS voices; audio cached in ~/Library/Caches/nova-lang-eval. Character error rate (CER) ignores punctuation and spaces.

| model | te detected / wrong-and-sure | te forced CER | te via Hindi script | ta detected / forced CER | hi detected / forced CER | s per line (auto) |
|---|---|---|---|---|---|---|
| large-v3-turbo q5_0 | 0/24 / 11/24 | 0.48 (7 lines > 0.5) | **0.17** (0 > 0.5) | 9/10 / 0.09 | 10/10 / 0.06 | ~5.5 |
| large-v3 q5_0 (1.08 GB) | **20/24 / 0/24** | 0.33 (5 > 0.5) | 0.23 (1 > 0.5) | 8/10 / **0.05** | 10/10 / **0.04** | 7.5–14 |

Turbo's speech-to-English for Telugu is unusable (mostly "?" or Telugu written in other scripts) — as expected, turbo
was not trained for translation.

Full large-v3 (not turbo): language detection becomes usable (Telugu 20/24, never wrong-and-sure on any language), and its
speech-to-English works for most Telugu lines ("Tomorrow morning at 10:00 AM, there is a meeting.", "We need two more
developers.") with some misses ("E-Project Vachai Varang Purthi Kawali", Thursday heard as Sunday). Cost: 2-3x slower
than turbo on this M2. Candidate design: large-v3 for language ID + translation after the meeting, turbo for the live view.
Still synthetic voices only; a real recording decides.
