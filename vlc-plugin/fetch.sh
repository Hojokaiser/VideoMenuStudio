#!/bin/bash
# Gets the public sources the plugin is made from, into build/src: VLC's MKV reader, libebml and libmatroska.
set -e
cd "$(dirname "$0")"; mkdir -p build; cd build
VLC=3.0.24
[ -f src/done ] && exit 0
rm -rf src; mkdir -p src/vlc
get() { curl -sfL --retry 3 -m 60 -o "src/vlc/$1" --create-dirs "https://raw.githubusercontent.com/videolan/vlc/$VLC/$1"; }
for f in Ebml_dispatcher.hpp Ebml_parser.{cpp,hpp} chapter_command.{cpp,hpp} chapters.{cpp,hpp} demux.{cpp,hpp} dispatcher.hpp \
         matroska_segment.{cpp,hpp} matroska_segment_parse.cpp matroska_segment_seeker.{cpp,hpp} mkv.{cpp,hpp} \
         stream_io_callback.{cpp,hpp} string_dispatcher.hpp util.{cpp,hpp} virtual_segment.{cpp,hpp}; do get modules/demux/mkv/$f & done
for f in modules/demux/{av1_unpack,vobsub,windows_audio_commons,xiph}.h modules/demux/mp4/{libmp4.c,libmp4.h,languages.h} \
         modules/codec/webvtt/helpers.h modules/packetizer/{av1_obu.h,dts_header.c,dts_header.h} include/vlc_codecs.h \
         src/libvlccore.sym COPYING.LIB; do get $f & done
for p in $(jobs -p); do wait "$p"; done
tag() { git clone -q --depth 1 -b "$2" "https://github.com/Matroska-Org/$1" "src/$1" 2>/dev/null; [ "$(git -C "src/$1" rev-parse HEAD)" = "$3" ]; }
tag libebml release-1.4.5 1878e784321673561039a6a37076b2736f4dc98f
tag libmatroska release-1.7.1 f5315fddda2d434e47035c038549a808d8b8eac7
tagz() { git clone -q --depth 1 -b "$2" "https://github.com/madler/$1" "src/$1" 2>/dev/null; }
tagz zlib v1.3.1
mkdir -p src/gen
printf '#pragma once\n#define EBML_DLL_API\n#define EBML_NO_EXPORT\n#define EBML_DEPRECATED\n' > src/gen/ebml_export.h
printf '#pragma once\n#define MATROSKA_DLL_API\n#define MATROSKA_NO_EXPORT\n#define MATROSKA_DEPRECATED\n' > src/gen/matroska_export.h
cp src/vlc/include/vlc_codecs.h src/gen/
patch -s -p1 -d src/vlc/modules < ../src/menus.patch
touch src/done
