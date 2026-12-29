#!/bin/bash
# build.sh linux | win64 | win32     makes build/out/<that>/libmkvmenu_plugin.so or .dll
#   linux    runs inside the Flatpak Sdk org.freedesktop.Sdk//25.08
#   win64    64-bit VLC, win32 the 32-bit one (also in VLCPortable); needs llvm-mingw: LLVM_MINGW=/folder ./build.sh win64
# The VLC headers come from the Flatpak VLC, or from the folder in VLC_FILES (with include/vlc/plugins).
set -e
cd "$(dirname "$(realpath "$0")")"; ./fetch.sh
H=$PWD; S=$H/build/src; T=$1; W=$H/build/obj-$T; M=$S/vlc/modules
if [ "$T" = linux ] && [ -z "$INSIDE" ]; then
  A=${VLC_FILES:-$(flatpak info --show-location org.videolan.VLC)/files}
  exec flatpak run --filesystem="$H" --filesystem="$A:ro" --env=INSIDE=1 --env=VLC_FILES="$A" --command=bash org.freedesktop.Sdk//25.08 "$H/build.sh" linux
fi
A=${VLC_FILES:-$(flatpak info --show-location org.videolan.VLC)/files}
rm -rf "$W"; mkdir -p "$W" "build/out/$T"; cd "$W"
F="-O2 -fvisibility=hidden -fvisibility-inlines-hidden -ffunction-sections -fdata-sections -ffile-prefix-map=$H=. -I$S/gen -I$S/libebml -I$S/libmatroska -w"
V="-D__PLUGIN__ -DHAVE_CONFIG_H=1 -DMODULE_STRING=\\\"mkvmenu\\\" -DMODULE_NAME=mkvmenu -DHAVE_ZLIB_H=1 -I$H/src -I$A/include/vlc/plugins -I$M/demux/mkv -I$M/demux -I$M"
if [ "$T" = linux ]; then CC=gcc CXX=g++ F="$F -fPIC -include $H/src/config.h" Z=
else
  B=${LLVM_MINGW:?set LLVM_MINGW to the llvm-mingw folder}/bin/$([ $T = win32 ] && echo i686 || echo x86_64)-w64-mingw32
  CC=$B-clang CXX=$B-clang++ F="$F -I$S/zlib -D_WIN32_WINNT=0x0601 -D__USE_MINGW_ANSI_STDIO=1" Z=$(ls "$S"/zlib/{adler32,crc32,inflate,inffast,inftrees,zutil}.c)
  { echo 'LIBRARY libvlccore.dll'; echo EXPORTS; cat "$S/vlc/src/libvlccore.sym"; } > core.def
  "$B-dlltool" -d core.def -l libvlccore.a
fi
{ for f in "$S"/libebml/src/*.cpp "$S"/libmatroska/src/*.cpp; do echo "$CXX -std=c++14 $F -include iterator -c $f -o m-$(basename "$f").o"; done
  for f in "$M"/demux/mkv/*.cpp; do echo "$CXX -std=gnu++17 $F $V -c $f -o v-$(basename "$f").o"; done
  for f in "$M/demux/mp4/libmp4.c" "$M/packetizer/dts_header.c"; do echo "$CC -std=gnu11 $F $V -c $f -o v-$(basename "$f").o"; done
  echo "$CXX -std=gnu++17 $F $V -c $H/src/hand.cpp -o v-hand.o"
  for f in $Z; do echo "$CC $F -c $f -o z-$(basename "$f").o"; done
  if [ "$T" = linux ]; then echo "gcc -O2 -fPIC -c $H/src/older_linux.c -o older.o"; else echo "$CC $F -c $H/src/heap_win.c -o heap.o"; fi; } | xargs -P8 -d '\n' -I{} sh -c '{}'
if [ "$T" = linux ]; then
  g++ -shared -static-libstdc++ -static-libgcc -Wl,--gc-sections -Wl,-Bsymbolic -Wl,--exclude-libs,ALL -Wl,-s -o "$H/build/out/$T/libmkvmenu_plugin.so" *.o -L"$A/lib" -lvlccore -lz -ldl -Wl,--unresolved-symbols=ignore-in-shared-libs
else
  "$CXX" -shared -static -Wl,--gc-sections -Wl,-s -o "$H/build/out/$T/libmkvmenu_plugin.dll" *.o -L. -lvlccore -lws2_32 -luser32
fi
ls -l "$H/build/out/$T"
