#!/bin/bash
# Makes the packages from build/out into ../VideoMenuStudio-VLC. MAKENSIS and NSISDIR can point to an unpacked NSIS.
set -e
cd "$(dirname "$(realpath "$0")")"; V=${1:-1.1}; O=$(realpath -m ../VideoMenuStudio-VLC); N=VLC-MKV-menus-$V; W=build/pack
rm -rf $W; mkdir -p "$O" $W/fp/files/{plugins,share/metainfo,share/licenses/org.videolan.VLC.Plugin.mkvmenu} $W/$N
cp packaging/metadata $W/fp/; cp build/out/libmkvmenu_plugin.so $W/fp/files/plugins/
cp packaging/*.metainfo.xml $W/fp/files/share/metainfo/; cp packaging/COPYING.LIB $W/fp/files/share/licenses/org.videolan.VLC.Plugin.mkvmenu/
flatpak build-export --runtime $W/repo $W/fp 3-25.08 >/dev/null
flatpak build-bundle --runtime $W/repo "$O/$N.flatpak" org.videolan.VLC.Plugin.mkvmenu 3-25.08
"${MAKENSIS:-makensis}" -V2 -DOUT="$O/$N-Setup.exe" -DDLL="$PWD/build/out/libmkvmenu_plugin.dll" -DVERSION="$V" packaging/installer.nsi
# one folder for Windows and Linux, with scripts that install the plugin and check it
cp packaging/kit/* README.md packaging/COPYING.LIB build/out/libmkvmenu_plugin.{so,dll} "$O/$N.flatpak" "$O/$N-Setup.exe" $W/$N/
rm -f "$O/$N.zip"; (cd $W; python3 -c "import shutil,sys; shutil.make_archive(sys.argv[1],'zip','.',sys.argv[2])" "$O/$N" $N)
cp packaging/kit/* build/out/libmkvmenu_plugin.{so,dll} README.md "$O/"
ls -l "$O"
