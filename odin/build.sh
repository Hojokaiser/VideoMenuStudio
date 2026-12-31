#!/bin/bash
# Builds the Odin edition inside the Flatpak SDK, the way VideoEditor does. The result is bin/:
# the starter program, its fonts, and one library per part.
#   ./build.sh            build everything
#   ./build.sh flow test  build only these parts
#   ./build.sh run        build everything and start
set -e
cd "$(dirname "$0")"
mkdir -p build; exec 9> build/lock; flock 9        # one build at a time: they share a working folder
ODIN=${ODIN:-$(realpath -m ../../../../tools/odin/odin)}
W=$PWD/build
RUN=; [ "$1" = run ] && { RUN=1; shift; }
OLD=$(cksum functions.json)
python3 tools/engine.py
python3 tools/parts.py prepare "$W/src" $NEW_CONTRACT
[ "$OLD" = "$(cksum functions.json)" ] || set --      # the function numbers changed: every part needs them
WHAT=${*:-starter $(ls parts)}
mkdir -p bin/parts bin/fonts "$W/out"
cp assets/* bin/fonts/; cp updates.txt bin/
flatpak run --user --no-documents-portal --filesystem="$PWD" --filesystem="$(dirname "$ODIN")":ro --command=bash org.freedesktop.Sdk//26.08 -c '
  export PATH=/usr/lib/sdk/llvm22/bin:$PATH; ODIN=$1; W=$2; shift 2
  for x in compat start; do gcc -O2 -fPIC -fno-builtin -fvisibility=hidden -ffunction-sections -c tools/$x.c -o "$W/out/$x.o"; done
  gcc -O2 -fPIC -shared -s -Wl,-soname,libiconv.so.2 tools/iconv.c -o "$W/out/libiconv.so.2"
  LINK="-s $W/out/compat.o -Wl,--gc-sections -Wl,--no-as-needed -l:libpthread.so.0 -l:libdl.so.2 -Wl,--as-needed"
  one() { # each in its own folder: the compiler names its working files after the package
    rm -rf "$W/out/$1"; mkdir -p "$W/out/$1"; cd "$W/out/$1"
    if [ $1 = starter ]; then "$ODIN" build "$W/src/$1" -o:speed -microarch:x86-64 -source-code-locations:filename -vet-shadowing -out:starter.new "-extra-linker-flags:$LINK $W/out/start.o"
    else "$ODIN" build "$W/src/$1" -build-mode:shared -o:speed -microarch:x86-64 -source-code-locations:filename -vet-shadowing -out:$1.so "-extra-linker-flags:$LINK"; fi || touch failed
  }
  export -f one; export ODIN W LINK
  printf "%s\n" "$@" | xargs -P 4 -I{} bash -c "one {}"' _ "$ODIN" "$W" $WHAT
for p in $WHAT; do
  [ -e "$W/out/$p/failed" ] && { echo "$p was not built"; exit 1; }
  if [ $p = starter ]; then mv "$W/out/$p/starter.new" bin/video-menu-studio
  else mv "$W/out/$p/$p.so" bin/parts/; fi          # moved, not copied: a running program keeps the old file
done
[ -z "$RUN" ] || exec bin/video-menu-studio 9>&-
