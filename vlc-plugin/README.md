# MKV menus for VLC

A plugin for VLC 3.0 that makes DVD-style menus in MKV files work the way they do on a DVD.

- The button under the mouse lights up, the pointer becomes a hand, and a click runs the button.
- The arrow keys only move through the menu: they no longer change the volume or skip.
- The menu key (Shift+M) goes back to the first menu.
- One MKV can hold films with different picture formats. Each chapter names its tracks (`ChapterTrack` in the
  Matroska standard), and the plugin switches to them.

MKV files without a menu still go to VLC's own reader.
VLC on Android can't load plugins.

Button packets are read as MKVToolNix writes them, and also with the "butonDVD" header the codec draft describes.

## Install

One file, one button. It finds every VLC on the PC, adds the right plugin to each, and checks in VLC that it works.

- **Windows:** run `MKV-menus-for-VLC-1.2-Windows.exe` and press **Install**.
- **Linux:** double-click `MKV-menus-for-VLC-1.2-Linux.AppImage` and press **Install**. If nothing opens, right-click it,
  choose Properties, and allow it to run as a program.

| VLC | |
|---|---|
| Windows, installed | 64-bit and 32-bit |
| Windows, portable | PortableApps.com and unpacked zips; **Another VLC...** adds one that wasn't found |
| Linux, Flatpak | works at once |
| Linux, from the system's packages | works at once, asks for your password |
| Linux, AppImage and others | log out and in once |
| Linux, Snap | works from VLC's icon, not when started with `vlc` in a terminal |

Without VLC, the setup offers to get it. The same file also takes the plugin out again. Not possible: VLC from the
Microsoft Store and VLC on phones and TVs. After an update of VLC Portable, run the setup once more.

In a terminal: `MKV-menus-for-VLC-1.2-Linux.AppImage install`, `check` or `remove`; on Windows `/S`, and `/REMOVE /S`.

Tested with VLC 3.0.23 and 3.0.24 on Linux (Flatpak, Ubuntu's package, AppImage, and the Snap without its sandbox), and
with the Windows VLC 3.0.21 and 3.0.24 running through Proton on Linux, not yet on a Windows PC.

## Build

`./build.sh linux`, `LLVM_MINGW=/folder ./build.sh win64`, the same with `win32`, then `./package.sh`. `fetch.sh` gets the
public sources of VLC's MKV reader, libebml, libmatroska and zlib, and applies `src/menus.patch`, which holds all the changes.

Licence: LGPL 2.1 or later, like VLC's reader (`packaging/COPYING.LIB`).
