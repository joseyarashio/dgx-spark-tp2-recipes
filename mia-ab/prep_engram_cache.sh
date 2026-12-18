#!/bin/bash
# Phase A prep (offline, no GPU, no download): expose our existing 1214 Engram shards 47/48 (deepseek-ai rev 1589ebaa,
# byte sizes = Mia config.sh ENGRAM_SHARD_SIZE) in the HF-cache layout Mia's prepare.sh expects, via hardlinks
# (same filesystem, 0 extra bytes). Does not touch /home/joseyarashio/dsv41-engram-1214's contents.
set -euo pipefail
SRC=/home/joseyarashio/dsv41-engram-1214
REV=1589ebaad349c28fa53ee02584ff0b48c1728522
HUB=/home/joseyarashio/mia-ab/hf-cache/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1214
SNAP=$HUB/snapshots/$REV
mkdir -p "$SNAP" "$HUB/refs"
echo "$REV" > "$HUB/refs/main"
for f in config.json model.safetensors.index.json model-00047-of-00048.safetensors model-00048-of-00048.safetensors; do
  [ -e "$SNAP/$f" ] || ln "$SRC/$f" "$SNAP/$f"
done
stat -c '%s %h %n' "$SNAP"/*
test "$(stat -c %s "$SNAP/model-00047-of-00048.safetensors")" = 101535150936
test "$(stat -c %s "$SNAP/model-00048-of-00048.safetensors")" = 101537926640
echo "engram HF-cache view ready at $SNAP"
