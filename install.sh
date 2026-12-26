#!/bin/sh
# Adds Video Menu Studio to your app grid (this user only). Undo: delete the file below.
here=$(cd "$(dirname "$0")" && pwd)
out="${XDG_DATA_HOME:-$HOME/.local/share}/applications/io.github.hojokaiser.VideoMenuStudio.desktop"
mkdir -p "$(dirname "$out")"
cat > "$out" <<END
[Desktop Entry]
Type=Application
Name=Video Menu Studio
Comment=Clickable menus for MKV files and DVDs
Exec="$here/video-menu-studio" %F
Icon=$here/packaging/linux/io.github.hojokaiser.VideoMenuStudio.svg
Categories=AudioVideo;Video;GTK;
MimeType=video/x-matroska;
StartupWMClass=io.github.hojokaiser.VideoMenuStudio
END
echo "Added $out"
