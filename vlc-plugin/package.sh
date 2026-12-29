#!/bin/bash
# Makes the two installers in ../VideoMenuStudio-VLC: one file for Linux, one for Windows.
#   package.sh [version]     Run build.sh linux, win64 and win32 first. MAKENSIS and NSISDIR can point to an unpacked
#                            NSIS, APPIMAGETOOL to an appimagetool.
set -e
cd "$(dirname "$(realpath "$0")")"; V=${1:-1.2}; O=$(realpath -m ../VideoMenuStudio-VLC); N=MKV-menus-for-VLC-$V; W=build/pack; ID=org.videolan.VLC.Plugin.mkvmenu
rm -rf $W; mkdir -p "$O" $W/fp/files/{plugins,share/metainfo,share/licenses/$ID} $W/AppDir/setup
cp packaging/metadata $W/fp/; cp build/out/linux/libmkvmenu_plugin.so $W/fp/files/plugins/
cp packaging/$ID.metainfo.xml $W/fp/files/share/metainfo/; cp packaging/COPYING.LIB $W/fp/files/share/licenses/$ID/
flatpak build-export --runtime $W/repo $W/fp 3-25.08 > /dev/null
flatpak build-bundle --runtime $W/repo $W/AppDir/setup/MKV-menus.flatpak $ID 3-25.08
cp packaging/linux/{AppRun,mkv-menus-setup.desktop,mkv-menus-setup.svg} $W/AppDir/; ln -s mkv-menus-setup.svg $W/AppDir/.DirIcon
cp packaging/linux/{setup.sh,setup.py,vlc-snap} "packaging/Menu test.mkv" packaging/COPYING.LIB build/out/linux/libmkvmenu_plugin.so $W/AppDir/setup/
"${APPIMAGETOOL:-appimagetool}" "$PWD/$W/AppDir" "$O/$N-Linux.AppImage" > /dev/null
"${MAKENSIS:-makensis}" -V2 -DOUT="$O/$N-Windows.exe" -DDLLS="$PWD/build/out" -DTEST="$PWD/packaging/Menu test.mkv" -DVERSION="$V" packaging/installer.nsi
(cd "$O"; sha256sum $N-*) ; ls -l "$O"
