#!/bin/bash
# Makes everything people download, into ../dist/:
#   ./package.sh [flatpak] [appimage] [portable] [installer] [store] [parts]     without a name: all of them
#   ./package.sh parts --release    update files that users get: later changes must then raise a part's version
# NOBUILD=1 packs what ./build.sh and ./windows.sh made before.
set -euo pipefail
cd "$(dirname "$0")"
ID=io.github.hojokaiser.VideoMenuStudio
export CACHE=${CACHE:-$(realpath ..)/VideoMenuStudio-Build}
export PARTS=${PARTS:-$HOME/.cache/video-menu-studio-build/parts}
V=${VERSION:-$(date +%Y.%m.%d.%H.%M)}
N=VideoMenuStudio-$V
DIST=$PWD/../dist; P=$PWD/../packaging
W=$(mktemp -d); trap 'chmod -R u+w "$W"; rm -rf "$W"' EXIT; chmod 755 "$W"
RELEASE=; WHAT=()
for x in "$@"; do [ "$x" = --release ] && RELEASE=$x || WHAT+=("$x"); done
[ ${#WHAT[@]} -gt 0 ] || WHAT=(flatpak appimage portable installer store parts)
../credit/seal.py check
mkdir -p "$DIST/odin/parts"
[ -f "$PARTS/list.json" ] || python3 -I "$P/fetch.py"
for k in linux windows; do [ -d "$CACHE/ffmpeg/$k" ] || "$P/ffmpeg/build.sh" $k; done
if [ -z "${NOBUILD:-}" ]; then ./build.sh; ./windows.sh; fi

texts() { # licences and the like, in $1
  mkdir -p "$1/licenses"
  mv "$1"/fonts/*-licence.txt "$1/licenses/"
  cp packaging/THIRD-PARTY.txt "$1/licenses/"; cp "$(dirname "${ODIN:-../../../../tools/odin/odin}")/LICENSE" "$1/licenses/Odin.txt" 2>/dev/null || true
  tar --zstd -xOf "$(ls "$HOME"/.cache/audio-book-studio-build/pkg/mingw-w64-ucrt-x86_64-sdl3-3*.zst | tail -1)" ucrt64/share/licenses/SDL3/LICENSE.txt > "$1/licenses/SDL3.txt"
  cp ../README.md "$1/"; cp ../LICENSE "$1/licenses/VideoMenuStudio.txt"; cp ../NOTICE "$1/licenses/VideoMenuStudio-NOTICE.txt"; echo "$V" > "$1/VERSION"
}
linux() { mkdir -p "$1"; cp -r bin/video-menu-studio bin/parts bin/fonts bin/updates.txt "$1/"; texts "$1"; }

clean() { # nothing people download may name folders of this PC
  if grep -rlaF -e "$HOME/" -e "$(realpath ..)/" "$1"; then echo "These files name folders of this PC."; exit 1; fi
}

desktop_files() { # app entry, icon and store page, under $1
  install -Dm644 "$P/linux/$ID.desktop" "$1/share/applications/$ID.desktop"
  install -Dm644 "$P/linux/$ID.svg" "$1/share/icons/hicolor/scalable/apps/$ID.svg"
  mkdir -p "$1/share/metainfo"
  sed "s/@VERSION@/$V/; s/@DATE@/$(echo "$V" | cut -d. -f1-3 | tr . -)/" packaging/$ID.metainfo.xml > "$1/share/metainfo/$ID.metainfo.xml"
}

flatpak() { # SDL, Python and FFmpeg come from the GNOME runtime, which Flathub keeps up to date
  local a=$W/flatpak f=$W/flatpak/files
  command flatpak build-init "$a" $ID org.gnome.Platform org.gnome.Platform 51
  linux "$f/lib/video-menu-studio"
  mkdir -p "$f/lib/video-menu-studio/tools/site" "$f/bin"
  python3 -I "$P/tree.py" pillow "$PARTS" "$f/lib/video-menu-studio/tools/site"
  ln -s ../lib/video-menu-studio/video-menu-studio "$f/bin/video-menu-studio"
  desktop_files "$f"; clean "$f"
  # filesystem=host: a project names videos anywhere on the PC, and the export is written next to them
  command flatpak build-finish "$a" --command=video-menu-studio --share=network --share=ipc \
    --socket=wayland --socket=fallback-x11 --device=dri --filesystem=host
  command flatpak build-export "$W/repo" "$a" stable
  command flatpak build-bundle --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo "$W/repo" "$DIST/$N.flatpak" $ID stable
}

appimage() {
  local a=$W/AppDir
  linux "$a/usr/app"
  python3 -I "$P/tree.py" linux "$PARTS" "$CACHE/ffmpeg/linux" "$a/usr/app/tools"
  mv "$a/usr/app/tools/share/licenses" "$a/usr/app/licenses/tools"
  mkdir -p "$a/usr/app/lib" "$W/sdl"
  python3 -m zipfile -e "$(ls "$PARTS"/conda/sdl3-*.conda)" "$W/sdl"; tar --zstd -xf "$W"/sdl/pkg-*.tar.zst -C "$W/sdl"
  cp -L "$W/sdl/lib/libSDL3.so.0" "$a/usr/app/lib/"
  strip --strip-unneeded "$a/usr/app/lib/libSDL3.so.0"
  cp build/out/libiconv.so.2 "$a/usr/app/lib/"
  if env -i LD_LIBRARY_PATH="$a/usr/app/lib" /usr/bin/ldd "$a/usr/app/parts/window.so" | grep 'not found'; then exit 1; fi
  desktop_files "$a/usr"
  install -m755 packaging/AppRun "$a/AppRun"
  cp "$P/linux/$ID.svg" "$P/linux/$ID.desktop" "$a/"
  cp packaging/icon.png "$a/.DirIcon"
  install -m755 install.sh "$a/usr/app/install.sh"
  clean "$a"
  chmod +x "$PARTS/appimage/appimagetool-x86_64.AppImage"
  ARCH=x86_64 "$PARTS/appimage/appimagetool-x86_64.AppImage" --appimage-extract-and-run --no-appstream --comp zstd \
    --runtime-file "$PARTS/appimage/runtime-x86_64" "$a" "$DIST/$N-linux-x86_64.AppImage" > "$W/log" 2>&1 || { tail -20 "$W/log"; exit 1; }
}

windows() { # the Windows program folder, made once and shared by the three Windows files
  [ -d "$W/win" ] && return
  cp -r bin-windows "$W/win.part"; texts "$W/win.part"
  python3 -I "$P/tree.py" windows "$PARTS" "$CACHE/ffmpeg/windows" "$W/win.part/tools"
  mv "$W/win.part/tools/share/licenses" "$W/win.part/licenses/tools"
  cp "$P/windows/video-menu-studio.ico" "$W/win.part/"
  clean "$W/win.part"
  mv "$W/win.part" "$W/win"
}

nsis() { # NSIS makes Windows programs on Linux
  local m; m=$(command -v makensis || echo "$PARTS/nsis/usr/bin/makensis")
  NSISDIR=$([ "$m" = "$PARTS/nsis/usr/bin/makensis" ] && echo "$PARTS/nsis/usr/share/nsis" || echo /usr/share/nsis) "$m" -V2 "$@"
}

portable() { # for the PortableApps.com menu: made by the PortableApps.com Installer itself, unchanged, which runs in Wine
  windows
  local b=$W/paf; local a=$b/VideoMenuStudioPortable t=$b/tool q=$P/windows/portableapps ico=$P/windows/video-menu-studio.ico
  local v4 f=VideoMenuStudioPortable_${V}_English.paf.exe; v4=$(echo "$V" | awk -F. '{print $1"."$2"."$3"."$4*100+$5}')
  [ -f "$PARTS/portableapps/PortableApps.comInstaller.exe" ] || { echo "Unpack https://portableapps.com/apps/development/portableapps.com_installer in $PARTS/portableapps"; exit 1; }
  mkdir -p "$a/App/AppInfo" "$a/Other/Source"
  cp -r "$W/win" "$a/App/VideoMenuStudio"
  sed "s/@VERSION4@/$v4/; s/@VERSION@/$V/; s/$/\r/" "$q/appinfo.ini" > "$a/App/AppInfo/appinfo.ini"
  sed 's/$/\r/' "$q/installer.ini" > "$a/App/AppInfo/installer.ini"
  python3 "$P/icons.py" --portable "$P/linux/$ID.svg" "$a/App/AppInfo"
  cp "$ico" "$a/App/AppInfo/appicon.ico"
  cp "$q/help.html" "$a/"; cp "$q/launcher.nsi" "$a/Other/Source/"
  nsis -DVERSION="$V" -DVERSION4="$v4" -DICON="$ico" -DOUT="$a/VideoMenuStudioPortable.exe" "$q/launcher.nsi"
  cp -r "$PARTS/portableapps" "$t"; mkdir -p "$t/Data"
  ( unset DISPLAY WAYLAND_DISPLAY; export WINEPREFIX=$b/wine WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml,winemenubuilder.exe=d"
    wineboot -i; wine reg add 'HKCU\Software\Wine\Drivers' /v Graphics /d null /f
    timeout 600 wine "$t/PortableApps.comInstaller.exe" "$(winepath -w "$a")" & n=$!
    # without a screen its window sometimes stays open; it has finished when it takes its own files out of Other/Source again
    while kill -0 $n 2>/dev/null; do sleep 1; [ -f "$b/$f" ] && [ ! -f "$a/Other/Source/PortableApps.comInstaller.nsi" ] && sleep 3 && break; done
    wineboot -k; wait $n ) > "$b/log" 2>&1 || true
  [ -f "$b/$f" ] && tail -c 300 "$t/Data/PortableApps.comInstallerLog.txt" | grep -qa 'Total size' || { cat "$b/log" "$t"/Data/*.txt; exit 1; }
  install -m644 "$b/$f" "$DIST/$f"
  rm -rf "$b"
}

installer() { # a normal setup program; NSIS runs on Linux
  windows
  nsis \
    -DVERSION="$V" -DSOURCE="$W/win" -DICON="$P/windows/video-menu-studio.ico" -DOUT="$DIST/$N-windows-setup.exe" "$P/windows/installer.nsi"
}

store() { # the package for the Microsoft Store
  windows
  cp -r "$W/win" "$W/store"; : > "$W/store/updates.txt"   # the Store updates its programs itself
  python3 "$P/windows/msix.py" pack "$W/store" "$V" "$DIST/$N-store.msix"
}

parts() { clean bin/parts; clean bin-windows/parts; VERSION=$V python3 tools/parts.py pack bin/parts "$DIST/odin/parts" $RELEASE; } # small update files, one per part, and their list

for x in "${WHAT[@]}"; do "$x"; done
cd "$DIST"; ls *"$V"* >/dev/null 2>&1 && sha256sum -- *"$V"* > SHA256SUMS; ls -lh *"$V"* 2>/dev/null || true
