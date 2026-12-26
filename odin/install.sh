#!/bin/sh
# Adds Video Menu Studio, with its icon, to the app grid (this user only). The first start does this too. The AppImage does the same with:  ./VideoMenuStudio….AppImage --install
#   install.sh           add it
#   install.sh --remove  take it out again
set -e
id=io.github.hojokaiser.VideoMenuStudio
here=$(cd "$(dirname "$0")" && pwd)
data=${XDG_DATA_HOME:-$HOME/.local/share}
entry=$data/applications/$id.desktop
icon=$data/icons/hicolor/scalable/apps/$id.svg
if [ "$1" = --remove ]; then
  rm -f "$entry" "$icon"; echo "Video Menu Studio is no longer in the app grid."; exit
fi
program=${APPIMAGE:-$here/bin/video-menu-studio}
[ -x "$program" ] || { echo "Not found: $program" >&2; exit 1; }
svg=$here/../../$id.svg                                            # in the AppImage
[ -f "$svg" ] || svg=$here/../packaging/linux/$id.svg              # in the source folder
mkdir -p "$(dirname "$entry")" "$(dirname "$icon")"
cp "$svg" "$icon"
cat > "$entry" <<END
[Desktop Entry]
Type=Application
Name=Video Menu Studio
Comment=Clickable menus for MKV files and DVDs
Exec="$program" %F
Icon=$id
Terminal=false
Categories=AudioVideo;Video;AudioVideoEditing;
Keywords=dvd;menu;mkv;
MimeType=video/x-matroska;
StartupWMClass=$id
END
echo "Video Menu Studio is in your app grid now. If you move it, run this again."
