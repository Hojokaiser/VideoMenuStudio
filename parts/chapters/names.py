"""The chapter names window: search, compare, use."""
import threading

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, GLib, Gtk, Pango

from . import chapters
from .model import clock


class NamesDialog(Adw.Dialog):
    """Finds chapter names for one video. `use(found, names)` gets the list and, when only the
    names are wanted, one new name (or None) per existing chapter."""

    def __init__(self, title, use, pick):
        super().__init__(title="Chapter names", content_width=860, content_height=600)
        self.t, self.use, self.found, self.names, self.job = title, use, None, None, 0
        view = Adw.ToolbarView()
        bar = Adw.HeaderBar()
        f = Gtk.Button(label="From file…", tooltip_text="Matroska XML, OGM text, FFmpeg metadata or ChapterGrabber")
        f.connect("clicked", lambda *_: pick(self.from_file))
        bar.pack_start(f)
        view.add_top_bar(bar)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12, margin_top=6, margin_bottom=14,
                      margin_start=14, margin_end=14)
        row = Gtk.Box(spacing=8)
        self.entry = Gtk.SearchEntry(hexpand=True, placeholder_text="Movie title", text=chapters.guess(title["name"]))
        self.entry.connect("activate", lambda *_: self.search())
        go = Gtk.Button(label="Search")
        go.add_css_class("suggested-action")
        go.connect("clicked", lambda *_: self.search())
        row.append(self.entry)
        row.append(go)
        box.append(row)
        self.note = Gtk.Label(xalign=0, wrap=True)
        self.note.add_css_class("dim-label")
        box.append(self.note)
        self.hits, self.rows = [], Gtk.ListBox(selection_mode=Gtk.SelectionMode.SINGLE)
        self.rows.connect("row-selected", self.on_row)
        self.preview = Gtk.ListBox(selection_mode=Gtk.SelectionMode.NONE)
        panes = Gtk.Box(spacing=12, homogeneous=True, vexpand=True)
        for w in (self.rows, self.preview):
            w.add_css_class("boxed-list")
            w.set_valign(Gtk.Align.START)
            sc = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER, vexpand=True, child=w)
            panes.append(sc)
        box.append(panes)
        end = Gtk.Box(spacing=8, halign=Gtk.Align.END)
        self.b_all = Gtk.Button(label="Use names and times")
        self.b_all.connect("clicked", lambda *_: self.done(None))
        self.b_names = Gtk.Button(label="Use names")
        self.b_names.set_tooltip_text("Keeps your chapter times")
        self.b_names.add_css_class("suggested-action")
        self.b_names.connect("clicked", lambda *_: self.done(self.names))
        end.append(self.b_all)
        if title["chapters"]:
            end.append(self.b_names)
        box.append(end)
        view.set_content(box)
        self.set_child(view)
        self.show_found(None)
        n = len(title["chapters"])
        self.say(f"Your video runs {clock(title['duration'])} and has {n} chapter{'' if n == 1 else 's'}. "
                 "The best match has the same length.")

    def say(self, text):
        self.note.set_label(text)

    def later(self, work, then):
        """Run work in the background and hand its result over, unless something newer started."""
        self.job += 1
        job = self.job

        def go():
            try:
                r = work()
            except Exception as e:
                r = e
            GLib.idle_add(lambda: then(r) if job == self.job else None)
        threading.Thread(target=go, daemon=True).start()

    def search(self):
        q = self.entry.get_text()
        self.say("Searching…")
        self.show_found(None)
        self.later(lambda: chapters.search(q, self.t["duration"]), self.show_hits)

    def show_hits(self, r):
        self.hits = []
        self.rows.remove_all()
        if isinstance(r, Exception):
            return self.say("Could not reach the chapter archive. Check your connection, or use “From file”.")
        self.hits = r
        for h in r:
            d = h["duration"]
            diff = abs(d - self.t["duration"]) // 1000
            fit = ("same length" if diff <= 5 else f"{clock(diff * 1000)} {'longer' if d > self.t['duration'] else 'shorter'}"
                   ) if d else "length unknown"
            row = Adw.ActionRow(title=GLib.markup_escape_text(h["title"]), title_lines=1, activatable=True,
                                subtitle=f"{h['kind']} · {fit} · {h['votes']} confirmed")
            if d and diff <= 5:
                im = Gtk.Image(icon_name="object-select-symbolic")
                im.add_css_class("success")
                row.add_suffix(im)
            self.rows.append(row)
        self.say("Names come from the ChapterDB archive, written by its users up to June 2020. Check them before use."
                 if r else "Nothing found. Try fewer words, or the original title. Movies after June 2020 are not in the archive.")
        if r:
            self.rows.select_row(self.rows.get_row_at_index(0))

    def on_row(self, _, row):
        if row and row.get_index() < len(self.hits):
            h = self.hits[row.get_index()]
            self.show_found(None)
            self.later(lambda: chapters.fetch(h["id"]), lambda r: self.show_found(r, h["duration"]))

    def from_file(self, path):
        try:
            with open(path, "rb") as f:
                raw = f.read(5 << 20)
            try:
                text = raw.decode("utf-8")
            except UnicodeDecodeError:
                text = raw.decode("cp1252", "replace")
            found = chapters.parse(text)
        except (OSError, ValueError, KeyError, SyntaxError):
            return self.say("This file has no chapters that can be read.")
        self.job += 1
        self.rows.unselect_all()
        self.show_found(found)
        self.say(f"{len(found)} chapters read from the file.")

    def show_found(self, found, length=0):
        self.preview.remove_all()
        if isinstance(found, Exception):
            self.say("Could not read this entry. Try another one.")
            found = None
        if found and self.t["duration"]:
            found = [c for c in found if c["start"] < self.t["duration"]] or None
        self.found = found
        have = self.t["chapters"]
        self.names = chapters.rename(have, found, self.t["duration"], length) if found and have else None
        self.b_all.set_sensitive(bool(found))
        self.b_names.set_sensitive(bool(self.names and any(self.names)))
        if not found:
            return
        for i, c in enumerate(have or found):
            new = self.names[i] if have else c["name"]
            row = Gtk.Box(spacing=10, margin_top=7, margin_bottom=7, margin_start=12, margin_end=12)
            a = Gtk.Label(label=clock(c["start"]), xalign=0, width_chars=7)
            a.add_css_class("dim-label")
            b = Gtk.Label(label=new or f"{c['name']} (no match, stays)", xalign=0, hexpand=True,
                          ellipsize=Pango.EllipsizeMode.END)
            if not new:
                b.add_css_class("dim-label")
            row.append(a)
            row.append(b)
            self.preview.append(row)
        if have and len(have) != len(found):
            self.say(f"This entry has {len(found)} chapters and your video has {len(have)}, so names are matched by time.")

    def done(self, names):
        self.use(self.found, names)
        self.close()
