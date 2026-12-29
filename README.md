# Video Menu Studio

Put a real, clickable menu in your own videos: as MKV files that play in VLC, in a file for your TV, or on a DVD image (ISO). Free, for Linux and Windows.

[![A film menu with Play, Scenes and Download](docs/page/share.jpg)](https://hojokaiser.github.io/VideoMenuStudio/)

**[Web page and downloads](https://hojokaiser.github.io/VideoMenuStudio/)** · [Report a problem](https://github.com/Hojokaiser/VideoMenuStudio/issues)

![Flow: every film with its menus, and lines showing where each button leads](docs/page/flow.webp)

The program is in [`odin/`](odin) (see "Odin edition" below). The first version, in Python with GTK, is still here: some of its features, such as subtitle search, are not in the new one yet. Its export code is used by both. Start the Python version with `./video-menu-studio`.

1. **Add video.** You get a finished menu, with scene selection if the video has chapters. A second movie with chapters gets its own menus, and a first page lets you choose between them.
2. **Flow** shows where everything leads. Links leave on the right and arrive on the left. A video card lists its chapters, so a button can lead to an exact chapter: drag from a dot on the right to a chapter row. Click a menu card for **Edit** and **Test**.
3. **Menu design** is for placing buttons, pictures, moving backgrounds, animations and music.
4. **Test** (F5) lets you click through the menus before exporting.
5. **Export** writes MKV files or a DVD image. For MKV you get a new folder with a small menu file and each film as a normal MKV of its own. Keep them together and keep the file names: the menu finds its films there. The whole folder can be moved or renamed. Your originals are never changed, and their picture and sound are copied without re-encoding.

**The MKV files follow the Matroska standard** (RFC 9559): one segment in each file, linked by ordered chapters (section 17.2), with the menu commands of section 20.3. `odin/tools/check_mkv.py` checks this. Versions before this one wrote one big file, which the standard does not allow; those still play.

**Backgrounds:** right-click a page, in Flow or in Menu design, to change its background or that of all pages at once. A background can be a colour, a picture, a scene of the movie, or a moving video, in MKV, TV files and DVDs.

## Lining things up

- **Grid** shows or hides the grid, sets its size and turns snapping on or off. While you drag, pink lines show when a button lines up with the page or another button.
- Drag a box around several buttons, or click them with Ctrl held, to move or change them together. Ctrl+A chooses all.
- Double-click a button or the heading to type its text right on the page. Enter saves it, Esc cancels.
- **Align** lines the chosen buttons up, spaces them evenly, makes them the same size or arranges the page in columns.
- Arrow keys move by one grid line, Shift+arrow by one pixel. The heading can be dragged up and down.

## Animations

Click an empty part of a page. **Calm, Lively, Cinema** and **Winter** set everything at once; below them you can choose how the page appears, what the background does and what the chosen button does. **Preview** plays the page. Animated pages take longer to export.

## Chapter names and subtitles

Click a video card, then:

- **Find names…** searches the ChapterDB archive (user-written, frozen in June 2020) or reads a chapter file. The title list is downloaded once and searched on your computer.
- **Add…** next to Subtitles searches OpenSubtitles.com with your own free API key, or reads an SRT, VTT, ASS or SSA file. Searching sends the title and a fingerprint of the video file to OpenSubtitles. The key is stored in `~/.local/share/video-menu-studio/settings.json`, readable only by you.

To change a menu later, open its saved project. The Python version can also open an exported menu MKV.

**For a TV, choose DVD, then "TV file".** VLC for Android TV plays an MKV with menus as one long video, because it does not pass the remote's keys to MKV menus. The TV file is a DVD image without a disc size limit, and VLC does use its menus. Play it from a USB drive or the TV's own storage: over the network VLC shows no DVD menus. The picture has DVD resolution.

## Play with menu

After an MKV export, press **▶ Play with menu**. The film opens in your web browser and its menu works like on a DVD: hand pointer, highlight under the mouse, arrow keys and Enter that leave the volume alone, and M or Esc to go back to the menu during a film. Subtitles keep their colours. For a film you were given, use **Export → Play a menu MKV…**, or `video-menu-studio --play film.mkv`.

- The player is a small web server inside the app that only this computer can reach. It stops when you close the page.
- Films are not changed. What your browser cannot show, such as HEVC in some browsers or AC-3 sound, is converted while it plays.
- Picture subtitles (from DVD or Blu-ray) are not shown there yet.
- The menu is stored in the MKV as an ordinary attachment, `menu.html`, next to the DVD-style menu that VLC uses. Files from older versions of this app work too.

## In VLC

**The [MKV menus plugin for VLC](vlc-plugin/README.md) ([download](https://github.com/Hojokaiser/VideoMenuStudio/releases/tag/vlc-plugin-1.2))** makes MKV menus behave as on a DVD: a hand pointer, buttons that light up under the mouse, and arrow keys that leave the volume alone. One setup file for Windows, one for Linux; it finds your VLC by itself. The notes below are for VLC without the plugin.

- Mouse, Up, Down and Enter work on every page.
- Added subtitles do not come on by themselves after a menu, even when set to show by default. Press V, or choose your preferred subtitle language once in VLC's preferences.
- Left and Right work on pages with a loop of 8 seconds or less.
- VLC also changes its volume a little on Up and Down. That is VLC's own behaviour. Use Left and Right instead: they go through every button too, on pages that loop within 8 seconds.
- Shift+M goes back to the menu during a film.
- VLC reads the other MKV files in the same folder when it opens a file with menus. In a very large folder that can take a moment.
- Other players show the first video without the menu.

## Needs

Python 3 with GTK 4, libadwaita and Pillow, plus FFmpeg. The Components window shows versions and updates.

## Building the packages

`./package.sh` writes everything to `dist/`: Flatpak, AppImage, Windows portable app (`.paf.exe` for the PortableApps.com menu), Windows installer and Microsoft Store package. Add names to build only some: `./package.sh flatpak appimage portable installer store`. The first run downloads about 630 MB of parts into `~/.cache/video-menu-studio-build`.

The Store package stays a draft until `packaging/windows/identity.json` holds the three values from Partner Center (Product identity).

## DVD
**Export > DVD disc image** converts the videos to DVD format (PAL or NTSC) and writes an ISO. No other DVD program is needed.
- Text subtitles become DVD pictures and keep their colours: up to 14 text colours a movie and 2 in one caption. Very dark colours are made lighter.
- Subtitles that are pictures already, and Arabic, Hebrew, Chinese, Japanese and Korean ones, are left out for now.
- Movies with 24 pictures a second play 4 % faster on PAL, as on shop discs. The pitch of the sound stays the same.
- VLC goes straight to the menu, even if the disc is set to start with a video.

## Parts
The program is made of parts in `parts/`, each with its own version in `part.json`. A fix in one part can be released alone:
1. Change the files, and raise `version` in that part's `part.json` (1.0 to 1.1; use 2.0 if other parts must change with it).
2. Run `./package.sh parts`. It checks that everything fits together and writes the small update files to `dist/parts/`.
3. Upload that folder. `menustudio/source.json` holds the web address of its `index.json`.

Users see newer parts under **Components**, or add a `.vmspart` file there. If an updated part stops the program from starting, it goes back to the built-in one by itself. Flatpak and Microsoft Store editions are updated as a whole.

## Subtitle colours on a DVD

Click a video, then **Colours on a DVD → Show…**. The window lists every colour in the subtitles, the colour the disc will
show and why. Click the right-hand colour to choose another. An MKV keeps the original colours.

## Odin edition (`odin/`)

A new version written in Odin with an immediate-mode window. It reads and saves the same project files as the Python edition,
and keeps settings it does not know yet.

```bash
odin/build.sh run
```

Building needs Odin (set `ODIN=` to its program) and the Flatpak `org.freedesktop.Sdk//26.08` with its `llvm22` extension.
Running from the source folder needs SDL3, FFmpeg, Python and Pillow. The packages bring everything along.

### Packages

```bash
odin/package.sh                     # all five and the update files, into dist/
odin/package.sh flatpak appimage    # or only some: flatpak appimage portable installer store parts
```

GNOME shows an app's icon only if it has an entry in the app grid. The Flatpak, the installer and the Store add one. For the AppImage run
it once with `--install`, for this folder run `odin/install.sh`; `--remove` takes the entry out again.

The Windows version is built on Linux too: `odin/windows.sh` lets Odin make object files and links them with
[llvm-mingw](https://github.com/mstorsjo/llvm-mingw) (set `MINGW=`) against SDL3 from MSYS2 (set `SDL=`). Every package holds the
starter, `parts/`, `fonts/`, and, except the Flatpak, `tools/` with Python, Pillow and FFmpeg.

### Menu design

- **Toolbox (left):** drag a tool onto the page, double-click it, or click it and draw a box on the page. It has groups and a search field. ◂ hides it.
- **Properties (right):** every setting of what is selected, with an explanation below. The list at the top holds everything on the page.

## Movie flows and backgrounds

Every movie has its own band in **Flow**, with its pages and the video.

- **Move:** drag the band by its title bar, or use ▲ ▼. The buttons on the shared page follow the order. Movies added together are sorted by name.
- **Delete:** “Delete flow” removes the video, its pages and the buttons that led to it. ✕ or the Del key removes one card.
- **Auto connect:** gives every red link a place, by the button's text, and makes pages for a video that has none. Working links are left alone.
- **Background:** on a card, a band or in the settings. Pictures, scenes of the movie, colours, videos and movement, with a live preview, for one page, one movie or all pages.

## Open a DVD

**+ DVD** clones the menus of a DVD (an ISO, a disc in a drive or a `VIDEO_TS` folder) into a new project: every page, its buttons where the disc has them, all links, chapters and menu music. Videos are copied into MKV files without converting them.

- **Keep the disc's look:** the old picture stays, with see-through buttons on it. A template gives the page a new design with the same links.
- **Start with a clean look:** normal buttons in the old places on a plain page.
- Copy-protected discs are refused. Animated transitions between pages, language buttons and other camera angles are not taken over.
- The disc's subtitles are pictures: they stay in the videos and an exported MKV, but a new DVD needs text subtitles.

The code is in `parts/open-dvd/`: `dvdvm.py` reads the tables and follows the disc's commands, `opendvd.py` writes the project.

### Export

**Core and formats.** Core is the app itself, FFmpeg and `menu-video`, which draws the menu pages. Every format is a part with a
`format.json` and has its own components:

| Format | Its components |
|---|---|
| `format-mkv` | `export-mkv` |
| `format-dvd` (discs, and the file for VLC on a TV) | `export-dvd` (menus), `dvd-subtitles`, `iso` |

The Export page knows no format: it shows the name, texts, choices and rules from `format.json` and says when a component, FFmpeg or
one of its encoders is missing. A new format is a new `format.json` and the components that don't exist yet; the app stays as it is.
A component that a second format needs too moves into Core (`"kind": "shared"` in its `part.json`, without `"of"`).
`"start"` in `format.json` names the Python module that does the work: its `make(project, file, choices, progress)` returns
`(text, notes)`, and its `plan(project, choices)` returns `(ok, text)`; see `odin/engine/make_dvd.py`.
`tools/engine.py` packs the code of the Python edition into these parts, so a fix in `../parts/export-dvd/dvd.py` only needs a new
version of `odin/parts/export-dvd/part.json`.

**FFmpeg** is updated by itself in the Windows installer, the portable app and the AppImage. `odin/tools/ffmpeg.sh dist/odin/parts linux windows`
makes its two files before `odin/package.sh parts`, which adds them to `index.json`. The original stays, so users can go back.
In the Flatpak it comes from the GNOME runtime, and in the Store edition with the whole app.

### Parts

The download is one folder: a small starter program, the fonts, and one library per part in `parts/`. Users update single
parts on the **Components** page, without a restart. If a new part stops the program within its first 10 seconds of use,
the program starts again with the version before it, and unsaved work comes back.

| Folder | What |
|---|---|
| `starter/` | Finds, checks and runs the parts. Not a part itself, so keep it small |
| `common/` | Types and tiny helpers that all parts share |
| `parts/<name>/` | One part: its source and `part.json` (name, version, notes) |
| `tools/parts.py` | Connects the parts and makes the update files |

To release a fix in one part: change its source, raise `version` and write `notes` in its `part.json`, then

```bash
odin/package.sh parts --release
```

Upload the folder `dist/odin/parts/` to one place on the web and put the `https://` address of its `index.json` into
`odin/updates.txt` before making the download. Changes that would break released parts are refused, with the reason.

There is no fixed number of parts (301 were tried at once). What is limited: 2048 functions that parts can call in each
other, and 32 kinds of shared state of 64 KB each.

### Page designer
`parts/design/` is the drag-and-drop page: a palette on the left, the page, and a strip of all pages and videos below it to connect
buttons with. `parts/elements/` holds texts, images, clips and shapes and the animation rules. They are saved in the project as
`menu["items"]`, lowest first: `id, type (text, image, clip, shape), x, y, w, h, text, size, bold, align, color, path, radius, opacity,
start, length`. Elements and buttons may have `appear` (fade, rise, slide, right, pop) with `delay` in seconds; elements also `move`
(float, sway, pulse, blink). The Python export draws the same in `parts/drawing/` (`pose` in motion.py = `pose_of` in elements.odin):
change both together.

### Templates

The part `templates/` has twelve ready-made designs and saves the user's own as `.menutemplate` files (JSON, with the picture
inside) in `~/.local/share/video-menu-studio/odin/templates/own/`. The pictures are drawn by `tools/pictures.py`.

Not there yet: subtitles, chapter name search, menu music and moving video backgrounds, several buttons at once.

## The sealed credit

`credit/credit.txt` holds the "Made with" line, the web page with its QR code and the coffee link. Its first line is a seal (RSA-4096 with SHA-512) that only the maker's private key can make; `credit/credit.key` is the public half. Both editions check it when they start, and a copy whose file was changed says so and opens nothing. The file comes with the source, so compiling needs no key: leave `credit/credit.txt` as it is. `credit/seal.py check` tells whether a copy is the maker's own.

## Licence

GPL-3.0 or later, see [LICENSE](LICENSE), with the credit terms in [NOTICE](NOTICE). The packages contain other programs with their own licences, listed in their `licenses` folder.

<sub>If you enjoy the program, you can [buy me a coffee](https://paypal.me/hojokaiser).</sub>
