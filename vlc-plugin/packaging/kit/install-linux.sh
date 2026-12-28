#!/bin/bash
# MKV menus for VLC on Linux: installs the plugin into every VLC it finds, then checks in VLC that it works.
#   ./install-linux.sh           install and check      (add -y to answer yes to every question)
#   ./install-linux.sh check     only check
#   ./install-linux.sh remove    take the plugin out again
cd "$(dirname "$(realpath "$0")")" || exit 1
APP=org.videolan.VLC EXT=org.videolan.VLC.Plugin.mkvmenu TEST="$PWD/Menu test.mkv"
MODE=install YES=
for a in "$@"; do case $a in -y) YES=1;; check|remove) MODE=$a;; *) sed -n '2,5s/^# *//p' "$0"; exit 1;; esac; done
ask() { [ -n "$YES" ] && return 0; read -r -p "$1 [y/N] " r; [[ $r = [yY]* ]]; }
has_flatpak() { command -v flatpak >/dev/null && flatpak info $APP >/dev/null 2>&1; }
system_dir() { local p; for p in /usr/lib/x86_64-linux-gnu /usr/lib64 /usr/lib; do [ -d "$p/vlc/plugins/demux" ] && echo "$p/vlc/plugins/demux" && return; done; return 1; }
as_root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; }

# plays the test file for two seconds without a window and looks which reader VLC chose
check() {
  local name=$1; shift
  # without the plugin VLC would hang on the test file, so ask for its list of plugins first
  if ! timeout -k 5 30 "$@" -I dummy --no-color --list 2>/dev/null | grep -aq mkvmenu; then
    echo "PROBLEM: $name does not load the menu plugin."; return 1; fi
  if timeout -k 5 40 "$@" -I dummy --vout dummy --aout dummy --no-one-instance --run-time 2 -vv "$TEST" vlc://quit 2>&1 | grep -aq 'using demux module "mkvmenu"'
  then echo "OK: $name uses the menu plugin."; else echo "PROBLEM: $name did not use the menu plugin."; return 1; fi
}

[ "$(uname -m)" = x86_64 ] || { echo "This plugin is only for 64-bit PCs (x86_64)."; exit 1; }
if [ $MODE = install ] && ! has_flatpak && ! system_dir >/dev/null; then
  command -v flatpak >/dev/null || { echo "No VLC found. Install VLC first, then run this again."; exit 1; }
  ask "No VLC found. Install VLC from Flathub for your user?" || exit 1
  flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo &&
    flatpak install --user -y flathub $APP || { echo "VLC could not be installed."; exit 1; }
fi

BAD=0 FOUND=0
if has_flatpak; then
  FOUND=1
  case $MODE in
    install) flatpak install --user -y --noninteractive --reinstall ./VLC-MKV-menus-*.flatpak >/dev/null 2>&1 ||
             flatpak install --user -y --noninteractive ./VLC-MKV-menus-*.flatpak || BAD=1;;
    remove)  flatpak uninstall --user -y --noninteractive $EXT && echo "Removed from the Flatpak VLC.";;
  esac
  [ $MODE = remove ] || check "Flatpak VLC" flatpak run --filesystem="$PWD:ro" $APP || BAD=1
fi
if D=$(system_dir); then
  FOUND=1
  case $MODE in
    install) echo "The VLC of the system needs your administrator password."; as_root install -m 644 libmkvmenu_plugin.so "$D/" || BAD=1;;
    remove)  as_root rm -f "$D/libmkvmenu_plugin.so" && echo "Removed from the VLC of the system.";;
  esac
  if [ $MODE != remove ]; then
    V=$(command -v cvlc || command -v vlc)
    if [ "$(id -u)" = 0 ]; then echo "VLC does not run as root: run './install-linux.sh check' as a normal user."
    else check "The VLC of the system" "$V" || BAD=1; fi
  fi
fi
[ $FOUND = 1 ] || { echo "No VLC found. A VLC from the Snap store can't take plugins."; exit 1; }
[ $MODE = remove ] && exit 0
[ $BAD = 0 ] && echo "Now open \"Menu test.mkv\" in VLC: the button under the mouse should light up."
exit $BAD
