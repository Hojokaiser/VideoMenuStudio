#!/bin/bash
# Builds the Windows version on Linux, into bin-windows/. Odin makes the object files, llvm-mingw links them.
#   ./windows.sh            everything
#   ./windows.sh flow test  only these parts
# MINGW: llvm-mingw (github.com/mstorsjo/llvm-mingw), SDL: the MSYS2 package mingw-w64-ucrt-x86_64-sdl3
set -e
cd "$(dirname "$0")"
mkdir -p build; exec 9> build/lock; flock 9        # one build at a time: they share a working folder
ODIN=${ODIN:-$(realpath -m ../../../../tools/odin/odin)}
MINGW=${MINGW:-$HOME/.cache/audiodeck-build/llvm-mingw}
SDL=${SDL:-$(ls "$HOME"/.cache/audio-book-studio-build/pkg/mingw-w64-ucrt-x86_64-sdl3-3*.zst | tail -1)}
MSYS=${MSYS:-$HOME/.cache/video-menu-studio-build/parts/msys}
W=$PWD/build; R=$W/odin-windows; O=$W/windows; OUT=$PWD/bin-windows; CC=$MINGW/bin/x86_64-w64-mingw32-clang
[ -d "$W/src/starter" ] || { echo "run ./build.sh first"; exit 1; }
WHAT=${*:-starter $(ls parts)}
mkdir -p "$O" "$OUT/parts" "$OUT/fonts"

if [ ! -f "$R/ready" ]; then # the compiler's library, with three changes: helper programs open no console window, object files can become a DLL, and stb is built here
  rm -rf "$R"; mkdir -p "$R/core" "$R/vendor"
  F=$(dirname "$ODIN")
  ln -s "$F"/shared "$R/"; cp -r "$F/base" "$R/base"; ln -s "$F"/core/* "$R/core/"; ln -s "$F"/vendor/* "$R/vendor/"
  rm "$R/core/os" "$R/vendor/stb"; cp -r "$F/core/os" "$R/core/os"; cp -r "$F/vendor/stb" "$R/vendor/stb"; chmod -R u+w "$R/base" "$R/core/os" "$R/vendor/stb"
  sed -i 's/win32\.CREATE_UNICODE_ENVIRONMENT|win32\.NORMAL_PRIORITY_CLASS/&|0x08000000/' "$R/core/os/process_windows.odin"
  grep -q '|0x08000000' "$R/core/os/process_windows.odin"
  sed -i 's/^when ODIN_BUILD_MODE == .Dynamic {/when ODIN_BUILD_MODE == .Dynamic || #config(PART, false) {/' "$R/base/runtime/entry_windows.odin"
  grep -q 'config(PART' "$R/base/runtime/entry_windows.odin"
  for f in "$R"/vendor/stb/src/*.c; do "$CC" -c -Os -DSTBI_WINDOWS_UTF8 -ffile-prefix-map="$R"=. "$f" -o "$R/vendor/stb/lib/$(basename "$f" .c).lib"; done
  touch "$R/ready"
fi
if [ ! -f "$O/SDL3.dll" ]; then
  tar --zstd -xf "$SDL" -C "$O" --strip-components=2 ucrt64/bin/SDL3.dll
  tar --zstd -xf "$(ls "$MSYS"/*-libiconv-1*.zst | tail -1)" -C "$O" --strip-components=2 ucrt64/bin/libiconv-2.dll
fi

[ -n "$LINK_ONLY" ] || flatpak run --user --no-documents-portal --filesystem="$PWD" --filesystem="$(dirname "$ODIN")":ro --command=bash org.freedesktop.Sdk//26.08 -c '
  export PATH=/usr/lib/sdk/llvm22/bin:$PATH ODIN_ROOT=$3; ODIN=$1; W=$2; shift 3
  one() {
    rm -rf "$W/windows/$1"; mkdir -p "$W/windows/$1"; cd "$W/windows/$1"
    M=-build-mode:obj; [ $1 = starter ] || M="$M -define:PART=true"
    "$ODIN" build "$W/src/$1" -target:windows_amd64 $M -o:speed -microarch:x86-64 -source-code-locations:filename -use-single-module -out:$1.obj || touch failed
  }
  export -f one; export ODIN W
  printf "%s\n" "$@" | xargs -P 4 -I{} bash -c "one {}"' _ "$ODIN" "$W" "$R" $WHAT

LIBS="-lbcrypt -lole32 -lshell32 -luser32 -ladvapi32 -lws2_32 -luserenv -lnetapi32 -lwinmm -lntdll"
[ -f "$O/icon.o" ] || { echo '1 ICON "../../../packaging/windows/video-menu-studio.ico"' > "$O/icon.rc"; (cd "$O" && "$MINGW/bin/x86_64-w64-mingw32-windres" icon.rc icon.o); }
# two names that Microsoft's own C library would bring
printf '.globl __chkstk\n__chkstk:\n jmp ___chkstk_ms\n.data\n.globl _fltused\n_fltused: .long 0x9875\n' > "$O/names.s"; "$CC" -c "$O/names.s" -o "$O/names.o"
link() {
  p=$1
  [ -e "$O/$p/failed" ] && { echo "$p was not built"; exit 1; }
  if [ $p = starter ]; then "$CC" -s -municode -mwindows -o "$OUT/Video Menu Studio.exe" "$O/$p"/*.obj "$O/names.o" "$O/icon.o" $LIBS
  else "$CC" -s -shared -o "$OUT/parts/$p.dll" "$O/$p"/*.obj "$O/names.o" "$R"/vendor/stb/lib/stb_{image,image_resize2,image_write,truetype,rect_pack}.lib "$O/SDL3.dll" $LIBS; fi
}
export -f link; export O OUT CC R LIBS
printf "%s\n" $WHAT | xargs -P 4 -I{} bash -c "set -e; link {}"
cp "$O/SDL3.dll" "$O/libiconv-2.dll" "$OUT/"; cp assets/* "$OUT/fonts/"; cp updates.txt "$OUT/"
ls "$OUT" "$OUT/parts"
