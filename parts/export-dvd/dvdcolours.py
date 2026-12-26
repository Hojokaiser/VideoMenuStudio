"""Shows what a DVD makes of the colours in a video's subtitles, and lets the user choose others."""
import shutil
import tempfile
import threading

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gdk, GLib, Gtk
from PIL import Image, ImageDraw

from . import dvd, dvdsubs
from .rules import BuildError
from .screen import texture


def swatch(c, tip):
    im = Image.new("RGBA", (104, 104))
    ImageDraw.Draw(im).ellipse((2, 2, 101, 101), fill=tuple(c) + (255,), outline=(128, 128, 128, 255), width=4)
    return Gtk.Picture(paintable=texture(im.resize((52, 52), Image.LANCZOS)), can_shrink=True, width_request=26, height_request=26,
                       valign=Gtk.Align.CENTER, tooltip_text=f"{tip}: {dvdsubs.code(c)}")


class ColoursDialog(Adw.PreferencesDialog):
    """use(picks) is called with every change. picks: {colour in the file: chosen colour}."""

    def __init__(self, t, use):
        super().__init__(title="Subtitle colours on a DVD", content_width=620, content_height=640)
        self.t, self.use, self.picks, self.tracks, self.rows = t, use, dict(t.get("dvd_colours") or {}), [], []
        page = Adw.PreferencesPage()
        self.add(page)
        self.info = Adw.PreferencesGroup(description="Reading the subtitles…")
        self.group = Adw.PreferencesGroup(title="Colours", visible=False,
                                          description="Left: in the subtitle file. Right: on the DVD. Click the right one to change it.")
        page.add(self.info)
        page.add(self.group)
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        tmp, notes = tempfile.mkdtemp(prefix="dvd-colours-"), set()
        try:
            tracks, err = dvd.subtitles(self.t, dvd.look(self.t["path"]), tmp, 0, notes)[0], None
        except (BuildError, OSError, ValueError, KeyError, StopIteration) as e:
            tracks, err = [], f"Could not read the subtitles: {e}"
        finally:
            shutil.rmtree(tmp, ignore_errors=True)
        GLib.idle_add(self.ready, tracks, err, sorted(notes))

    def ready(self, tracks, err, notes):
        self.tracks, self.notes = tracks, notes
        if err or not any(tracks):
            self.info.set_description(GLib.markup_escape_text("\n".join([err or "This video has no text subtitles.", *notes])))
        else:
            self.fill()
        return False

    def fill(self):
        rows, pal, crowded = dvdsubs.report(self.tracks, self.picks)
        used = len({r["to"] for r in rows})
        text = [f"{len(rows)} colour{'s' * (len(rows) != 1)} in the file, {used} on the disc. A DVD has room for 14 text colours in a movie "
                "and 2 in one caption. This changes only DVDs; an MKV keeps the original colours."]
        if crowded:
            text.append(f"{crowded:,} caption{'s have' if crowded != 1 else ' has'} more than 2 colours. "
                        "There, the two used most stay and the others become the closer of those two.")
        self.info.set_description(GLib.markup_escape_text("\n\n".join(text + self.notes)))
        for r in self.rows:
            self.group.remove(r)
        self.rows = [self.row(r) for r in rows]
        for r in self.rows:
            self.group.add(r)
        self.group.set_visible(True)

    def row(self, r):
        words = r["text"] if len(r["text"]) < 34 else r["text"][:32].rstrip() + "…"
        n = r["count"]
        row = Adw.PreferencesRow(activatable=False, title=dvdsubs.code(r["from"]))
        box = Gtk.Box(spacing=12, margin_start=12, margin_end=12, margin_top=8, margin_bottom=8)
        box.append(swatch(r["from"], "In the file"))
        box.append(Gtk.Image(icon_name="go-next-symbolic"))
        c = Gdk.RGBA()
        c.parse(dvdsubs.code(r["to"]))
        pick = Gtk.ColorDialogButton(dialog=Gtk.ColorDialog(title="Colour on the DVD", with_alpha=False), rgba=c, valign=Gtk.Align.CENTER,
                                     tooltip_text=f"On the DVD: {dvdsubs.code(r['to'])}. Click to change")
        pick.connect("notify::rgba", lambda b, _: self.choose(r["from"], b.get_rgba()))
        box.append(pick)
        mid = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4, hexpand=True, valign=Gtk.Align.CENTER)
        im = dvdsubs.sample(words, r["to"])
        im = im.crop(im.getbbox() or (0, 0, 1, 1))
        shade = Gtk.Box(halign=Gtk.Align.START)
        shade.add_css_class("osd")
        shade.append(Gtk.Picture(paintable=texture(im), can_shrink=True, content_fit=Gtk.ContentFit.SCALE_DOWN, height_request=20,
                                 width_request=round(im.width * 20 / im.height), margin_start=8, margin_end=8, margin_top=4, margin_bottom=4,
                                 alternative_text=words))
        mid.append(shade)
        l = Gtk.Label(label=f"{r['why']} · {n:,} caption{'s' * (n != 1)}", xalign=0, wrap=True)
        l.add_css_class("caption")
        l.add_css_class("dim-label")
        mid.append(l)
        box.append(mid)
        if r["picked"]:
            back = Gtk.Button(icon_name="edit-undo-symbolic", valign=Gtk.Align.CENTER, tooltip_text="Use the closest colour again")
            back.add_css_class("flat")
            back.connect("clicked", lambda *_: self.choose(r["from"], None))
            box.append(back)
        row.set_child(box)
        row.pick, row.why = pick, l
        return row

    def choose(self, source, c):
        """c: the user's colour, or None to go back to the closest one."""
        self.picks.pop(dvdsubs.code(source), None)
        if c:
            self.picks[dvdsubs.code(source)] = dvdsubs.code([round(v * 255) for v in (c.red, c.green, c.blue)])
        self.use(dict(self.picks))
        GLib.idle_add(lambda: self.fill() and False)
