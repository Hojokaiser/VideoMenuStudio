#!/bin/bash
# Builds the small FFmpeg of Video Menu Studio: every decoder and file format that FFmpeg itself has, and only the
# encoders and filters that the program uses. "http" is for the menu player, which gets the films from this PC itself.
# Conda's and MSYS2's FFmpeg need more than 100 libraries; this one needs two.
#   packaging/ffmpeg/build.sh [linux] [windows]     -> $CACHE/ffmpeg/<platform>/{bin,lib}
# Needs the Flatpak SDK (gcc, nasm) and, for Windows, llvm-mingw in $LLVM_MINGW.
# FFmpeg 9.1 with its fixes up to 17 December 2026, x264 r3108, zimg 3.0.6, dav1d 1.5.5
set -euo pipefail
cd "$(dirname "$0")/../.."
CACHE=${CACHE:-$PWD/VideoMenuStudio-Build}
PARTS=$(realpath "${PARTS:-$HOME/.cache/video-menu-studio-build/parts}")
LLVM_MINGW=$(realpath "${LLVM_MINGW:-$HOME/.cache/audiodeck-build/llvm-mingw}" 2>/dev/null || true)
SDK=${SDK:-org.freedesktop.Sdk//26.08}
B=$CACHE/ffmpeg; S=$B/src; D=$B/deps
FFMPEG=7b146437302f8fa39c94e26a088cc1b9ca0483fc
X264=31e19f92f00c7003fa115047ce50978bc98c3a0d
ZIMG=release-3.0.6

# ---- sources; GIT can be a folder with mirrors named like https_github.com_FFmpeg_FFmpeg.git
get() {   # folder, address, commit
  [ -f "$S/$1/.got-$3" ] && return
  local m="${GIT:-/nowhere}/$(echo "$2" | sed 's|://|_|; s|/|_|g').git"
  rm -rf "$S/$1"; mkdir -p "$S/$1"
  if [ -d "$m" ]; then git -C "$m" archive "$3" | tar -x -C "$S/$1"
  else git -C "$S/$1" init -q; git -C "$S/$1" fetch -q --depth 1 "$2" "$3"; git -C "$S/$1" checkout -q FETCH_HEAD; fi
  touch "$S/$1/.got-$3"
}
get ffmpeg https://github.com/FFmpeg/FFmpeg "$FFMPEG"
get x264 https://github.com/mirror/x264 "$X264"
get zimg https://github.com/sekrit-twc/zimg "$ZIMG"

# ---- the AV1 decoder and zlib come ready made, from the same places as Python
if [ ! -f "$D/ready" ]; then
  rm -rf "$D"; mkdir -p "$D"/{msys,conda,linux,windows}
  for x in dav1d-1 zlib-1; do tar --zstd -xf "$(ls "$PARTS"/msys/mingw-w64-ucrt-x86_64-$x*.zst)" -C "$D/msys"; done
  for x in libdav1d7 libzlib; do
    f=$(ls "$PARTS"/conda/$x-*.conda); n=$(basename "$f" .conda)
    unzip -p "$f" "pkg-$n.tar.zst" | tar --zstd -x -C "$D/conda"
  done
  for k in linux windows; do
    mkdir -p "$D/$k"/{include,lib/pkgconfig}
    cp -r "$D"/msys/ucrt64/include/{dav1d,zlib.h,zconf.h} "$D/$k/include/"
    printf 'Name: dav1d\nDescription: AV1\nVersion: 1.5.5\nLibs: -L%s -ldav1d\nCflags: -I%s\n' "$D/$k/lib" "$D/$k/include" > "$D/$k/lib/pkgconfig/dav1d.pc"
  done
  cp -P "$D"/conda/lib/libdav1d.so.7* "$D"/conda/lib/libz.so.1* "$D/linux/lib/"
  ln -s libdav1d.so.7 "$D/linux/lib/libdav1d.so"; ln -s libz.so.1 "$D/linux/lib/libz.so"
  cp "$D/msys/ucrt64/lib/libdav1d.a" "$D/windows/lib/"; cp "$D/msys/ucrt64/lib/libz.dll.a" "$D/windows/lib/"
  touch "$D/ready"
fi

ENCODERS=libx264,mpeg2video,aac,ac3,flac,pcm_s16le,pcm_s24le,mp2,subrip,srt,ass,ssa,webvtt,mov_text,dvdsub,png,mjpeg,bmp,rawvideo,wrapped_avframe
MUXERS=matroska,matroska_audio,mp4,mov,webm,mpeg2dvd,mpeg2vob,mpeg2video,mpegts,ac3,adts,flac,wav,srt,ass,webvtt,ffmetadata,image2,image2pipe,mjpeg,rawvideo,pcm_s16le,null,framehash,framemd5,hash
FILTERS=null,format,noformat,scale,scale2ref,zscale,tonemap,colorspace,fps,framerate,settb,setpts,setsar,setdar,setfield,setparams,crop,cropdetect,pad,overlay,blend,alphaextract,alphamerge,premultiply,unpremultiply,\
split,concat,trim,loop,reverse,select,thumbnail,tile,fade,xfade,rotate,transpose,hflip,vflip,hue,eq,lut,lutrgb,lutyuv,colorchannelmixer,colorlevels,curves,gblur,boxblur,avgblur,unsharp,vignette,zoompan,drawbox,drawgrid,\
chromakey,colorkey,yadif,bwdif,idet,telecine,fieldorder,interlace,separatefields,weave,freezedetect,blackdetect,sidedata,metadata,movie,showinfo,color,nullsrc,testsrc2,smptebars,\
anull,aformat,aresample,asettb,asetpts,atrim,atempo,afade,acrossfade,volume,volumedetect,amix,amerge,pan,channelmap,channelsplit,join,adelay,aloop,areverse,asplit,aselect,apad,alimiter,dynaudnorm,loudnorm,silencedetect,ashowinfo,anullsrc,sine

COMMON="--disable-autodetect --disable-doc --disable-debug --disable-ffplay --disable-static --enable-shared
 --enable-gpl --enable-version3 --enable-libx264 --enable-libzimg --enable-libdav1d --enable-zlib --optflags=-O2
 --disable-encoders --enable-encoder=$ENCODERS --disable-muxers --enable-muxer=$MUXERS --disable-filters --enable-filter=$FILTERS
 --disable-indevs --enable-indev=lavfi --disable-outdevs --disable-protocols --enable-protocol=http,tcp,file,pipe,fd,data,concat,subfile"
COMMON=$(echo $COMMON)

inside() { flatpak run --user --no-documents-portal --unshare=network --filesystem="$B" --filesystem="$PWD/odin/tools:ro" ${LLVM_MINGW:+--filesystem="$LLVM_MINGW:ro"} \
  --command=bash "$SDK" -c "set -euo pipefail; $1"; }
JOBS=${JOBS:-$(nproc)}

# no folder names of this PC in the files: the compiler shortens them, build() cleans the text that FFmpeg shows about itself
FLAGS="-ffunction-sections -fdata-sections -fmacro-prefix-map=$B/="

libraries() { # x264 and zimg, into $W/p; $1: more options for both, $2: options for x264, $3: C++ library
  echo "
  (cd $W/x264 && $S/x264/configure --prefix=$W/p --enable-static --enable-pic --disable-cli --disable-opencl --extra-cflags='$FLAGS' $1 $2 >/dev/null && nice make -s -j$JOBS && make -s install) &
  (cd $W/zimg && $S/zimg/configure --prefix=$W/p --disable-shared --enable-static --with-pic CXXFLAGS='-O2 -include exception $FLAGS -fvisibility=hidden' CFLAGS='-O2 $FLAGS' $1 >/dev/null && nice make -s -j$JOBS >/dev/null && make -s install >/dev/null) &
  wait %1; wait %2
  sed -i 's/^Libs:.*/Libs: -L\${libdir} -lzimg -l:$3 -lm/; /^Libs.private/d' $W/p/lib/pkgconfig/zimg.pc
  "
}
build() { # FFmpeg itself; the other options as arguments
  echo "cd $W/ffmpeg && $S/ffmpeg/configure --prefix=$P $COMMON $* >$W/configure.txt || { tail -20 ffbuild/config.log; exit 1; }
  sed -i 's|$B/||g; s|$PWD/||g' config.h
  nice make -s -j$JOBS >$W/make.txt 2>&1 || { tail -30 $W/make.txt; exit 1; }
  make -s install >/dev/null 2>&1"
}
start() {
  P=$B/$1; W=$B/work-$1; rm -rf "$P" "$W"; mkdir -p "$W"/{x264,zimg,ffmpeg}
  [ -f "$S/zimg/configure" ] || inside "cd $S/zimg && ./autogen.sh >/dev/null 2>&1"
}

linux() { # runs on every Linux from 2013 on: compat.c asks for the C library's functions as they were then
  start linux
  # the linker takes the place of the libraries, beside the program's folder, from LD_RUN_PATH
  inside "export PKG_CONFIG_PATH=$W/p/lib/pkgconfig:$D/linux/lib/pkgconfig LD_RUN_PATH='\$ORIGIN/../lib'
  for x in compat start; do gcc -O2 -fPIC -fno-builtin -fvisibility=hidden $FLAGS -c $PWD/odin/tools/\$x.c -o $W/\$x.o; done
  $(libraries "" "" libstdc++.a)
  $(build --enable-pthreads "--extra-cflags='$FLAGS -I$D/linux/include'" \
    "--extra-ldflags='$W/compat.o -static-libgcc -L$D/linux/lib -Wl,--gc-sections -Wl,-O1 -Wl,--no-as-needed -l:libpthread.so.0 -Wl,--as-needed'" \
    "--extra-ldexeflags='$W/start.o'")"
  cp -L "$D/linux/lib/libdav1d.so.7" "$D/linux/lib/libz.so.1" "$P/lib/"
  finish "$P"
}

windows() {
  start windows
  local X=x86_64-w64-mingw32
  inside "export PATH=$LLVM_MINGW/bin:\$PATH PKG_CONFIG_LIBDIR=$W/p/lib/pkgconfig:$D/windows/lib/pkgconfig
  $(libraries "--host=$X" "--cross-prefix=$X-" "libc++.a -l:libunwind.a")
  $(build --enable-w32threads --enable-cross-compile --target-os=mingw32 --arch=x86_64 --cross-prefix=$X- --cc=$X-clang --cxx=$X-clang++ --pkg-config=pkg-config \
    "--extra-cflags='$FLAGS -I$D/windows/include'" "--extra-ldflags='-L$D/windows/lib -Wl,--gc-sections'")"
  rm -f "$P"/lib/*.{a,def,lib}
  cp "$D"/msys/ucrt64/bin/libz-1.dll "$P/bin/"
  finish "$P"
}
finish() {
  rm -rf "$1"/{include,share,lib/pkgconfig}
  find "$1" -type l | while read -r f; do [ "$(readelf -d "$(realpath "$f")" | grep -c "soname: \[$(basename "$f")\]")" = 1 ] && cp --remove-destination "$(realpath "$f")" "$f" || rm "$f"; done
  find "$1/lib" -name '*.so.*.*' -delete 2>/dev/null || true
  rmdir "$1/lib" 2>/dev/null || true
  rm -f "$1"/bin/*.lib
  local l=$1/share/licenses x f
  if grep -rlaF -e "$HOME/" -e "$PWD/" "$1"; then echo "These files name folders of this PC."; exit 1; fi
  mkdir -p "$l"/{ffmpeg,x264,zimg,dav1d}
  cp "$S"/ffmpeg/{LICENSE.md,COPYING.GPLv2,COPYING.GPLv3} "$l/ffmpeg/"
  for x in x264 zimg; do cp "$S/$x/COPYING" "$l/$x/"; done
  cp "$D"/msys/ucrt64/share/licenses/dav1d/* "$l/dav1d/"
  ls -la "$1"/*; du -sh "$1"
}

for x in "${@:-linux}"; do "$x"; done
