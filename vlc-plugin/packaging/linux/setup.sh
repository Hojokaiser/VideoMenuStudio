#!/bin/bash
# MKV menus for VLC: adds the plugin to every VLC 3 on this PC (Flatpak, the system's own, AppImage, Snap, others).
#   install [-y]   install and check (-y answers yes to every question)
#   check          only check
#   remove         take everything out again
#   status, test   used by the window: what is there, and open the test menu
HERE=$(dirname "$(realpath "$0")"); cd "$HERE" || exit 1
APP=org.videolan.VLC EXT=org.videolan.VLC.Plugin.mkvmenu SO=libmkvmenu_plugin.so
DATA=${XDG_DATA_HOME:-$HOME/.local/share}; MINE=$DATA/vlc-mkv-menus; PLUG=$MINE/plugins; TEST="$MINE/Menu test.mkv"
CONF=${XDG_CONFIG_HOME:-$HOME/.config}/environment.d/60-vlc-mkv-menus.conf
SNAPICON=$DATA/applications/vlc_vlc.desktop MARK="# MKV menus for VLC"
MODE=install YES=
for a in "$@"; do case $a in -y) YES=1;; install|check|remove|status|test) MODE=$a;; *) sed -n '2,5s/^# *//p' "$0"; exit 1;; esac; done
ask() { [ -n "$YES" ] && return 0; local r; read -r -p "$1 [y/N] " r; [[ $r = [yY]* ]]; }
as_root() { if [ -n "$MENUS_GUI" ]; then pkexec "$@"; else sudo "$@"; fi; }   # in the window the desktop asks for the password

has_flatpak() { command -v flatpak > /dev/null && flatpak info $APP > /dev/null 2>&1; }
has_extension() { flatpak info --user $EXT > /dev/null 2>&1; }
has_snap() { [ -e /snap/vlc/current ] || [ -e /var/lib/snapd/snap/vlc/current ]; }
system_dir() {
  local p
  for p in /usr/lib/x86_64-linux-gnu /usr/lib64 /usr/lib; do
    [ -d "$p/vlc/plugins/demux" ] && echo "$p/vlc/plugins/demux" && return
  done
  return 1
}
system_vlc() { local p; for p in /usr/bin/vlc /usr/bin/vlc-wrapper; do [ -x $p ] && echo $p && return; done; return 1; }
appimages() {   # in the usual places, and those that have an icon in the menu
  { find "$HOME" "$HOME/Desktop" "$(xdg-user-dir DOWNLOAD 2> /dev/null || echo "$HOME/Downloads")" "$HOME"/{Applications,AppImages,Apps,bin,.local/bin} /opt \
      -maxdepth 2 -type f -iname '*vlc*.appimage' 2> /dev/null
    sed -nE 's/^Exec=("([^"]*)"|([^ ]*)).*/\2\3/p' "$DATA"/applications/*.desktop 2> /dev/null | grep -iE 'vlc[^/]*\.appimage$'
  } | grep -viE '(menus|castlive|setup)[^/]*$' | while read -r f; do [ -x "$f" ] && realpath "$f"; done | sort -u
}
others() { local p; for p in /usr/local/bin/vlc "$HOME/.nix-profile/bin/vlc" /run/current-system/sw/bin/vlc "$HOME/.local/bin/vlc" /home/linuxbrew/.linuxbrew/bin/vlc; do [ -x "$p" ] && echo "$p"; done; }

# plays the test menu for two seconds without a window, and looks whether VLC chose the plugin
play() {
  # without the plugin VLC would hang on this file, so its list of plugins comes first
  timeout -k 5 60 "$@" -I dummy --no-color --list 2> /dev/null | grep -aq mkvmenu || return 1
  timeout -k 5 60 "$@" -I dummy --vout dummy --aout dummy --ignore-config --no-one-instance --run-time 2 -vv "$TEST" vlc://quit 2>&1 |
    grep -aq 'using demux module "mkvmenu"'
}
check() {
  local name=$1; shift
  if play "$@"; then echo "OK: $name shows MKV menus."; else echo "PROBLEM: $name does not use the plugin. It is made for VLC 3.0."; return 1; fi
}
ALONE=(env DBUS_SESSION_BUS_ADDRESS=disabled:) WITH=(env VLC_PLUGIN_PATH="$PLUG" DBUS_SESSION_BUS_ADDRESS=disabled:)

[ "$(uname -m)" = x86_64 ] || { echo "This plugin is only for 64-bit PCs (x86_64)."; exit 1; }
[ "$(id -u)" != 0 ] || { echo "Start this as your normal user, without sudo. It asks for the password when it needs it."; exit 1; }

if [ $MODE = status ]; then   # one line for each VLC: what it is, and whether it has the plugin
  yes() { if "$@"; then echo yes; else echo no; fi; }
  has_flatpak && echo "flatpak $(yes has_extension)"
  D=$(system_dir) && echo "system $(yes test -e "$D/$SO" -o -e "$CONF")"
  has_snap && echo "snap $(yes test -e "$SNAPICON" -a -e "$HOME/snap/vlc/common/vlc-mkv-menus/$SO")"
  [ -n "$(appimages)" ] && echo "appimage $(yes test -e "$CONF")"
  [ -n "$(others)" ] && echo "other $(yes test -e "$CONF")"
  [ -e "$CONF" ] && echo "all yes"
  exit 0
fi

if [ $MODE = test ]; then   # opens the test menu in a VLC with the plugin, also before the next login
  if has_flatpak && has_extension; then exec flatpak run --file-forwarding $APP @@ "$TEST" @@; fi
  if has_snap && [ -x "$MINE/vlc-snap" ]; then cp "$TEST" "$HOME/snap/vlc/common/"; exec "$MINE/vlc-snap" "$HOME/snap/vlc/common/Menu test.mkv"; fi
  V=$(system_vlc || others | head -1); [ -n "$V" ] || V=$(appimages | head -1)
  [ -n "$V" ] || { echo "No VLC found."; exit 1; }
  VLC_PLUGIN_PATH=$PLUG exec "$V" "$TEST"
fi

if [ $MODE = install ] && ! has_flatpak && ! has_snap && ! system_dir > /dev/null && [ -z "$(appimages)$(others)" ]; then
  if command -v flatpak > /dev/null; then
    if ask "No VLC found. Download and install VLC from Flathub for your user?"; then
      flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo &&
        flatpak install --user -y flathub $APP || { echo "VLC could not be installed."; exit 1; }
      echo "If VLC is not in your menu yet, log out and in once."
    fi
  else echo "No VLC found yet. The plugin is put in place for a VLC that comes later."; fi
fi

BAD=0 LATER=0
# For every VLC of this user that is not handled below: a folder of ours that VLC also searches.
# The desktop reads the setting at login. Desktops without systemd's settings read ~/.profile instead.
if [ $MODE = install ]; then
  { mkdir -p "$PLUG" "$(dirname "$CONF")" && cp $SO "$PLUG/" && cp "Menu test.mkv" "$MINE/" &&
    printf '%s\nVLC_PLUGIN_PATH=%s${VLC_PLUGIN_PATH:+:$VLC_PLUGIN_PATH}\n' "$MARK" "$PLUG" > "$CONF"; } || { echo "PROBLEM: could not write to $MINE"; exit 1; }
  case ${XDG_CURRENT_DESKTOP:-} in *GNOME*|*KDE*) ;; *)
    grep -qF "$MARK" "$HOME/.profile" 2> /dev/null ||
      printf 'export VLC_PLUGIN_PATH="%s${VLC_PLUGIN_PATH:+:$VLC_PLUGIN_PATH}"  %s\n' "$PLUG" "$MARK" >> "$HOME/.profile";;
  esac
elif [ $MODE = remove ]; then
  rm -f "$CONF" "$PLUG/$SO" "$TEST" "$MINE/vlc-snap"; rmdir "$PLUG" "$MINE" 2> /dev/null
  grep -qF "$MARK" "$HOME/.profile" 2> /dev/null &&
    { sed -i "/$MARK\$/d" "$HOME/.profile"; [ -s "$HOME/.profile" ] || rm "$HOME/.profile"; }
elif [ ! -e "$PLUG/$SO" ]; then echo "The plugin is not installed."; exit 1
fi

if has_flatpak; then
  case $MODE in
    install) if has_extension; then again=--reinstall; else again=; fi
             flatpak install --user -y --noninteractive $again ./MKV-menus.flatpak || BAD=1;;
    remove)  if has_extension; then flatpak uninstall --user -y --noninteractive $EXT && echo "Removed from the Flatpak VLC." || BAD=1; fi;;
  esac
  [ $MODE = remove ] || check "The Flatpak VLC" flatpak run --filesystem="$MINE:ro" $APP || BAD=1
fi

if D=$(system_dir); then
  if [ $MODE = install ]; then
    cmp -s $SO "$D/$SO" || { echo "The VLC of the system needs your administrator password."
      as_root install -m 644 "$HERE/$SO" "$D/" || { echo "Without the password it starts working at your next login."; LATER=1; }; }
  elif [ $MODE = remove ] && [ -e "$D/$SO" ]; then as_root rm -f "$D/$SO" && echo "Removed from the VLC of the system." || BAD=1; fi
  if [ $MODE != remove ] && V=$(system_vlc); then
    if [ -e "$D/$SO" ]; then check "The VLC of the system" "${ALONE[@]}" "$V"; else check "The VLC of the system" "${WITH[@]}" "$V"; fi || BAD=1
  fi
fi

if has_snap; then   # it ignores the folder above, so its icon starts VLC inside the Snap with the folder set
  C=$HOME/snap/vlc/common; S=$C/vlc-mkv-menus
  if [ $MODE = install ]; then
    mkdir -p "$S" "$(dirname "$SNAPICON")"; cp $SO "$S/"
    cp vlc-snap "$MINE/"; chmod +x "$MINE/vlc-snap"
    for f in /var/lib/snapd/desktop/applications/vlc_vlc.desktop; do
      if [ -e $f ]; then sed -E "s#(/snap/bin/vlc|/var/lib/snapd/snap/bin/vlc|snap run vlc)( |\$)#\"$MINE/vlc-snap\"\2#; 1a $MARK" $f > "$SNAPICON"; else BAD=1; fi
    done
  elif [ $MODE = remove ]; then
    rm -f "$S/$SO" "$C/Menu test.mkv"; rmdir "$S" 2> /dev/null
    grep -qsF "$MARK" "$SNAPICON" && rm -f "$SNAPICON"; echo "Removed from the Snap VLC."
  fi
  if [ $MODE != remove ]; then
    cp "$TEST" "$C/"; KEEP=$TEST; TEST="$C/Menu test.mkv"; check "The Snap VLC, started from its icon," "$MINE/vlc-snap" || BAD=1; TEST=$KEEP
  fi
fi

if [ $MODE != remove ]; then
  while read -r V; do [ -n "$V" ] && { check "$(basename "$V")" "${WITH[@]}" "$V" || BAD=1; }; done < <(appimages; others)
  if [ -n "$(appimages)$(others)" ]; then LATER=1; fi
  # is the setting already active in this session?
  case ":${VLC_PLUGIN_PATH:-}:" in *":$PLUG:"*) LATER=0;; esac
  [ $LATER = 0 ] || echo "NOTE: Log out and in once, so that VLC AppImages and other separate copies of VLC find the plugin."
  [ $BAD = 0 ] && echo "Done. Close VLC and start it again."
else [ $BAD = 0 ] && echo "The plugin is removed."; fi
exit $BAD
