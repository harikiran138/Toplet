#!/bin/bash
# End-to-end check of meeting mode on a synthetic 4-language meeting built from macOS voices.
# Uses a scratch data folder (NOVA_MEETING_DATA), so the user's own voice print and meetings are never touched.
# Scores: language per line, "Me" per line, and how many lines came back. Exit 0 only if all pass.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product NovaCLI >/dev/null
CLI="$PWD/.build/debug/NovaCLI"
W="$(mktemp -d -t nova-meeting-check)"
trap 'rm -rf "$W"' EXIT
export NOVA_MEETING_DATA="$W/data"

# voice  language  me  text
cat > "$W/lines.tsv" <<'EOF'
Rishi	en	1	Good morning everyone. Let's review the login page redesign. We need it finished by Friday.
Lekha	hi	0	ठीक है, मैं डेटाबेस माइग्रेशन का काम गुरुवार तक पूरा कर दूँगी।
Vani	ta	0	நான் சோதனை அறிக்கையை நாளை அனுப்புகிறேன். ஆனால் சர்வர் பிரச்சினை இன்னும் தீரவில்லை.
Geeta	te	0	మనం కొత్త డిజైన్‌ను క్లయింట్‌కు సోమవారం చూపించాలి. బడ్జెట్ ఇంకా ఆమోదించలేదు.
Rishi	en	1	Okay, decision: we will use PostgreSQL, not MongoDB. Hari, please send the API documentation to the client by Wednesday.
Lekha	hi	0	Deployment के लिए हमें staging server चाहिए, उसका budget अभी pending है।
EOF
ffmpeg -loglevel error -y -f lavfi -i anullsrc=r=16000:cl=mono -t 0.8 "$W/gap.wav"
: > "$W/list.txt"; i=0
while IFS=$'\t' read -r voice _ _ text; do
  i=$((i + 1))
  say -v "$voice" -o "$W/s$i.aiff" "$text"
  ffmpeg -loglevel error -y -i "$W/s$i.aiff" -ar 16000 -ac 1 "$W/s$i.wav"
  printf "file '%s'\nfile '%s'\n" "$W/s$i.wav" "$W/gap.wav" >> "$W/list.txt"
done < "$W/lines.tsv"
ffmpeg -loglevel error -y -f concat -safe 0 -i "$W/list.txt" "$W/meeting.wav"
say -v Rishi -o "$W/enroll.aiff" "This is my voice for Nova. I usually talk about software projects, deadlines and the people on my team."

"$CLI" --meeting-enroll "$W/enroll.aiff"
"$CLI" --meeting-transcribe "$W/meeting.wav" | tee "$W/out.txt"
python3 - "$W/lines.tsv" "$NOVA_MEETING_DATA"/meetings/*/transcript.jsonl <<'EOF'
import json, sys
truth = [l.rstrip("\n").split("\t") for l in open(sys.argv[1], encoding="utf-8")]
got = [json.loads(l) for l in open(sys.argv[2], encoding="utf-8")]
# Interim rule: only English is trusted from detection; with several Indian languages the rest is "uncertain".
lang = sum((g["language"] == "en" and g["languageBy"] == "detected") if t[1] == "en" else g["languageBy"] == "uncertain"
           for g, t in zip(got, truth))
me = sum(g["isMe"] == (t[2] == "1") for g, t in zip(got, truth))
right = sum(g["language"] == t[1] for g, t in zip(got, truth))
print(f"lines {len(got)}/{len(truth)}, labelling rule {lang}/{len(truth)}, me {me}/{len(truth)}, "
      f"language actually right {right}/{len(truth)} (not a pass condition: Indian languages are unreliable)")
sys.exit(0 if len(got) == len(truth) and lang == len(truth) and me == len(truth) else 1)
EOF
