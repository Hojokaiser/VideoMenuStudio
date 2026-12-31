#!/bin/bash
# Packs FFmpeg by itself, as an update for people who have the program: ffmpeg-<version>-<platform>.zip, into the folder $1.
# packaging/ffmpeg/build.sh makes it. "parts.py pack" puts it into the list of updates.
#   tools/ffmpeg.sh <folder> <version> [linux] [windows]
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p "$1"; OUT=$(realpath "$1"); V=$2; shift 2
for x in "${@:-linux}"; do
  (cd "${CACHE:-$PWD/VideoMenuStudio-Build}/ffmpeg/$x" && rm -f "$OUT/ffmpeg-$V-$x-x64.zip" && python3 -m zipfile -c "$OUT/ffmpeg-$V-$x-x64.zip" *)
done
ls -l "$OUT"/ffmpeg-*.zip
