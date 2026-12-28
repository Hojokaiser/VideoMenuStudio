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

Unpack the zip, then:

- **Windows:** double-click `Install on Windows.cmd`.
- **Linux:** run `./install-linux.sh` (`./install-linux.sh remove` takes the plugin out).

Both find your VLC, offer to install VLC if there is none, put the plugin in and check in VLC that it loads. Then open
`Menu test.mkv` to try it. For a portable VLC on Windows, copy the `.dll` to `plugins\demux`.

Tested with VLC 3.0.24 from Flathub. The Windows version is built from the same code but hasn't been run yet.

## Build

`./build.sh linux`, `LLVM_MINGW=/folder ./build.sh windows`, then `./package.sh`. `fetch.sh` gets the public sources of
VLC's MKV reader, libebml, libmatroska and zlib, and applies `src/menus.patch`, which holds all the changes.

Licence: LGPL 2.1 or later, like VLC's reader (`packaging/COPYING.LIB`).
