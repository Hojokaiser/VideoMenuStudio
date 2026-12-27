#!/bin/bash
# Builds everything people download, into dist/:  ./package.sh [flatpak] [appimage] [portable] [store] [installer] [parts]
# The parts (Python, GTK, FFmpeg ...) are kept in $PARTS and fetched by packaging/fetch.py when they are missing.
set -euo pipefail
cd "$(dirname "$0")"
ID=io.github.hojokaiser.VideoMenuStudio
export PARTS=${PARTS:-$HOME/.cache/video-menu-studio-build/parts}
# the version is the time of the build: year.month.day.hour.minute
V=${VERSION:-$(date +%Y.%m.%d.%H.%M)}
N=VideoMenuStudio-$V
W=$(mktemp -d); trap 'chmod -R u+w "$W"; rm -rf "$W"' EXIT; chmod 755 "$W"
credit/seal.py check
mkdir -p dist
[ $# -gt 0 ] || set -- flatpak appimage portable store installer parts
[ -f "$PARTS/list.json" ] || python3 -I packaging/fetch.py

program() { # the program itself with its fonts and licences, in $1
  mkdir -p "$1/fonts" "$1/licenses"
  cp -r menustudio parts "$1/"; mkdir -p "$1/credit"; cp credit/credit.txt credit/credit.key "$1/credit/"; find "$1" -name __pycache__ -prune -exec rm -r {} +
  local f=/usr/share/fonts/truetype
  cp $f/lato/Lato-{Regular,Bold}.ttf $f/dejavu/DejaVu{Sans,Sans-Bold,Serif,Serif-Bold}.ttf \
     $f/liberation/Liberation{Sans,Serif}-{Regular,Bold}.ttf "$1/fonts/"
  local p; for p in fonts-lato fonts-dejavu-core fonts-liberation; do cp "/usr/share/doc/$p/copyright" "$1/licenses/$p.txt"; done
  cp packaging/THIRD-PARTY.txt "$1/licenses/"; cp LICENSE NOTICE "$1/licenses/"; cp README.md "$1/"; echo "$V" > "$1/VERSION"
}

desktop_files() { # app entry, icon and store page, under $1
  install -Dm644 packaging/linux/$ID.desktop "$1/share/applications/$ID.desktop"
  install -Dm644 packaging/linux/$ID.svg "$1/share/icons/hicolor/scalable/apps/$ID.svg"
  mkdir -p "$1/share/metainfo"
  sed "s/@VERSION@/$V/; s/@DATE@/$(echo "$V" | cut -d. -f1-3 | tr . -)/" packaging/linux/$ID.metainfo.xml > "$1/share/metainfo/$ID.metainfo.xml"
}

flatpak() { # GTK, Python and FFmpeg come from the GNOME runtime, which Flathub keeps up to date
  local a=$W/flatpak f=$W/flatpak/files
  command flatpak build-init "$a" $ID org.gnome.Platform org.gnome.Platform 51
  program "$f/share/video-menu-studio"
  (cd "$f/share/video-menu-studio" && python3 -m zipfile -e "$PARTS"/pypi/pillow-*.whl .)
  desktop_files "$f"
  mkdir -p "$f/bin"
  printf '#!/bin/sh\nexport PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=/app/share/video-menu-studio\nexec python3 -c "import sys; from menustudio.app import main; sys.exit(main())" "$@"\n' > "$f/bin/video-menu-studio"
  chmod 755 "$f/bin/video-menu-studio"
  # filesystem=host: a project names videos anywhere on the PC, and the export is written next to them
  command flatpak build-finish "$a" --command=video-menu-studio --share=network --share=ipc \
    --socket=wayland --socket=fallback-x11 --device=dri --filesystem=host
  command flatpak build-export "$W/repo" "$a" stable
  command flatpak build-bundle --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo "$W/repo" "dist/$N.flatpak" $ID stable
}

appimage() {
  local a=$W/AppDir
  python3 -I packaging/tree.py linux "$PARTS" "$a/usr"
  program "$a/usr/app"; cp packaging/start.py "$a/usr/app/"
  desktop_files "$a/usr"
  install -m755 packaging/appimage/AppRun "$a/AppRun"
  cp packaging/linux/$ID.svg packaging/linux/$ID.desktop "$a/"
  chmod +x "$PARTS/appimage/appimagetool-x86_64.AppImage"
  ARCH=x86_64 "$PARTS/appimage/appimagetool-x86_64.AppImage" --appimage-extract-and-run --no-appstream --comp zstd \
    --runtime-file "$PARTS/appimage/runtime-x86_64" "$a" "dist/$N-linux-x86_64.AppImage" > "$W/log" 2>&1 || { tail -20 "$W/log"; exit 1; }
}

nsis() { # the program that makes Windows setup files; it runs on Linux
  local m; m=$(command -v makensis || echo "$PARTS/nsis/usr/bin/makensis")
  [ -x "$m" ] || { echo "error: this needs NSIS: sudo apt install nsis" >&2; exit 1; }
  NSISDIR=$([ "$m" = "$PARTS/nsis/usr/bin/makensis" ] && echo "$PARTS/nsis/usr/share/nsis" || echo /usr/share/nsis) "$m" -V2 "$@"
}

windows() { # the Windows program folder, made once and shared by the three Windows files
  [ -d "$W/win" ] && return
  python3 -I packaging/tree.py windows "$PARTS" "$W/win"
  program "$W/win/app"; cp packaging/start.py "$W/win/app/"
  mv "$W/win/share/licenses" "$W/win/licenses"; mv "$W/win/app/licenses"/* "$W/win/licenses/"; rmdir "$W/win/app/licenses"
  cp packaging/windows/video-menu-studio.ico "$W/win/"
  nsis -DVERSION="$V" -DVERSION4="$(echo "$V" | awk -F. '{print $1"."$2*100+$3"."$4*100+$5".0"}')" -DICON="$PWD/packaging/windows/video-menu-studio.ico" \
    -DOUT="$W/win/Video Menu Studio.exe" packaging/windows/launcher.nsi
}

portable() { # unpack anywhere and start "Video Menu Studio.exe"
  windows
  mkdir -p "$W/zip"; cp -r "$W/win" "$W/zip/Video Menu Studio"
  rm -f "dist/$N-windows-portable.zip"
  (cd "$W/zip" && python3 -m zipfile -c out.zip "Video Menu Studio") && mv "$W/zip/out.zip" "dist/$N-windows-portable.zip"
}

store() { # the package for the Microsoft Store
  windows
  python3 packaging/windows/msix.py pack "$W/win" "$V" "dist/$N-store.msix"
}

installer() { # a normal setup program
  windows
  nsis -DVERSION="$V" -DSOURCE="$W/win" -DICON="$PWD/packaging/windows/video-menu-studio.ico" -DOUT="$PWD/dist/$N-windows-setup.exe" packaging/windows/installer.nsi
}

parts() { # small update files, one per part, and their list
  python3 packaging/parts.py "dist/parts"
}

for x in "$@"; do "$x"; done
(cd dist && ls *"$V"* >/dev/null 2>&1 && sha256sum -- *"$V"* > SHA256SUMS; ls -lh)
