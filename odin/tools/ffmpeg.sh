#!/bin/bash
# Packs FFmpeg by itself, as an update for people who have the program: ffmpeg-<version>-<platform>.zip, into the folder $1.
# The files come from the parts folder, like those in the packages. "parts.py pack" puts them into the list of updates.
#   tools/ffmpeg.sh <folder> [linux] [windows]
set -euo pipefail
cd "$(dirname "$0")/.."
export PARTS=${PARTS:-$HOME/.cache/video-menu-studio-build/parts}
mkdir -p "$1"; OUT=$(realpath "$1"); shift
W=$(mktemp -d -p "$OUT"); trap 'rm -rf "$W"' EXIT
one() {
  local f v p
  python3 -I ../packaging/tree.py "$1" "$PARTS" "$W/$1" --ffmpeg
  if [ "$1" = linux ]; then p=linux-x64; f=$(ls "$PARTS"/conda/ffmpeg-[0-9]*.conda); v=${f##*/ffmpeg-}
  else p=windows-x64; f=$(ls "$PARTS"/msys/*-ffmpeg-[0-9]*.zst); v=${f##*-ffmpeg-}; fi
  (cd "$W/$1" && python3 -c '
import os, sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
    for d, _, files in sorted(os.walk(".")):
        for n in sorted(files):
            z.write(os.path.join(d, n))' "$W/$1.zip")
  mv "$W/$1.zip" "$OUT/ffmpeg-${v%%-*}-$p.zip"
}
jobs=()
for x in "${@:-linux}"; do one "$x" & jobs+=($!); done
for j in "${jobs[@]}"; do wait "$j"; done
ls -l "$OUT"/ffmpeg-*.zip
