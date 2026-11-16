#!/bin/bash
# Installs what Nova's meeting mode needs, once, while online. Afterwards everything runs offline.
#   whisper.cpp (Homebrew), ffmpeg (Homebrew), Whisper large-v3-turbo q5 (574 MB), sherpa-onnx speaker models (~46 MB),
#   a Python venv with sherpa-onnx, and the speaker helper.
# Re-running is safe: finished downloads are kept (checked by size).
set -euo pipefail

SUPPORT="$HOME/Library/Application Support/Toplet"
MODELS="$SUPPORT/nova-models"
SPK="$MODELS/speakers"
HOME_DIR="$SUPPORT/nova-meeting"
HERE="$(cd "$(dirname "$0")" && pwd)"

need_free_gb=2
free_gb=$(df -g "$HOME" | awk 'NR==2 {print $4}')
if [ "$free_gb" -lt "$need_free_gb" ]; then echo "Need ${need_free_gb} GB free, have ${free_gb} GB." >&2; exit 1; fi

for tool in whisper-cpp ffmpeg; do brew list --formula "$tool" >/dev/null 2>&1 || brew install "$tool"; done

fetch() { # url dest min_bytes
  local size=0
  [ -f "$2" ] && size=$(stat -f %z "$2")
  if [ "$size" -lt "$3" ]; then curl -fL --retry 3 -o "$2.part" "$1" && mv "$2.part" "$2"; fi
  size=$(stat -f %z "$2")
  [ "$size" -ge "$3" ] || { echo "Download incomplete: $2 ($size bytes)" >&2; exit 1; }
}

mkdir -p "$MODELS" "$SPK" "$HOME_DIR"
fetch https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin "$MODELS/ggml-large-v3-turbo-q5_0.bin" 574000000
fetch https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx \
  "$SPK/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx" 39000000
if [ ! -f "$SPK/sherpa-onnx-pyannote-segmentation-3-0/model.onnx" ]; then
  fetch https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2 \
    "$SPK/seg.tar.bz2" 6000000
  tar xjf "$SPK/seg.tar.bz2" -C "$SPK" && rm "$SPK/seg.tar.bz2"
fi

[ -x "$HOME_DIR/venv/bin/python" ] || /usr/bin/python3 -m venv "$HOME_DIR/venv"
"$HOME_DIR/venv/bin/pip" -q install --disable-pip-version-check "sherpa-onnx==2.0.1" numpy soundfile
install -m 0755 "$HERE/nova_speakers.py" "$HOME_DIR/nova_speakers.py"
chmod 700 "$HOME_DIR"
echo "Meeting mode ready: $HOME_DIR"
