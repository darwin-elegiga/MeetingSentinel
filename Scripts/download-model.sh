#!/usr/bin/env bash
# Downloads the Whisper model Meeting Sentinel uses and checks its SHA-1.
# The model goes to the app's own data folder; nothing is added to the repository.
set -euo pipefail

MODEL="ggml-large-v3-turbo-q5_0.bin"
SHA1="e050f7970618a659205450ad97eb95a18d69c9ee"   # published in whisper.cpp/models/README.md
DEST_DIR="$HOME/Library/Application Support/Meeting Sentinel/Models"
DEST="$DEST_DIR/$MODEL"

mkdir -p "$DEST_DIR"
if [ ! -f "$DEST" ]; then
  curl -fL --progress-bar -o "$DEST.part" "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$MODEL"
  mv "$DEST.part" "$DEST"
fi

ACTUAL="$(shasum -a 1 "$DEST" | awk '{print $1}')"
if [ "$ACTUAL" != "$SHA1" ]; then
  echo "Checksum mismatch for $MODEL: $ACTUAL (expected $SHA1). Delete it and run again." >&2
  exit 1
fi
echo "Model ready: $DEST"
