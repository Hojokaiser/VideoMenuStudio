"""The subtitle window: search online or add a file."""
import os
import threading

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, GLib, Gtk

from . import chapters, host, subs


class SubsDialog(Adw.Dialog):
    def __init__(self, title, use, pick):
        super().__init__(title="Subtitles", content_width=680, content_height=600)
        self.t, self.use, self.pick = title, use, pick
        view = Adw.ToolbarView()
        bar = Adw.HeaderBar()
        f = Gtk.Button(label="From file…", tooltip_text="SRT, VTT, ASS or SSA")
        f.connect("clicked", lambda *_: pick(self.from_file))
        bar.pack_start(f)
        view.add_top_bar(bar)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12, margin_top=6, margin_bottom=14,
                      margin_start=14, margin_end=14)
        row = Gtk.Box(spacing=8)
        self.entry = Gtk.SearchEntry(hexpand=True, placeholder_text="Movie title", text=chapters.guess(title["name"]))
        self.entry.connect("activate", lambda *_: self.search())
        self.pick_lang = Gtk.DropDown(model=Gtk.StringList.new([l[2] for l in subs.LANGS]))
        code = host.setting("subtitle_language") or "en"
        self.pick_lang.set_selected(next((i for i, l in enumerate(subs.LANGS) if l[0] == code), 0))
        self.go = Gtk.Button(label="Search")
        self.go.add_css_class("suggested-action")
        self.go.connect("clicked", lambda *_: self.search())
        web = Gtk.Button(label="Website", tooltip_text="Look on the OpenSubtitles website instead")
        web.connect("clicked", lambda *_: Gtk.UriLauncher(uri=subs.website(self.entry.get_text())).launch(None, None, None))
        for w in (self.entry, self.pick_lang, self.go, web):
            row.append(w)
        box.append(row)
        self.note = Gtk.Label(xalign=0, wrap=True)
        self.note.add_css_class("dim-label")
        box.append(self.note)
        self.rows = Gtk.ListBox(selection_mode=Gtk.SelectionMode.NONE, valign=Gtk.Align.START)
        self.rows.add_css_class("boxed-list")
        box.append(Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER, vexpand=True, child=self.rows))
        g = Adw.PreferencesGroup()
        self.key = Adw.PasswordEntryRow(title="Your OpenSubtitles.com API key", show_apply_button=True)
        self.key.set_text(host.setting("opensubtitles_key") or "")
        self.key.connect("apply", self.save_key)
        g.add(self.key)
        box.append(g)
        view.set_content(box)
        self.set_child(view)
        self.ready()

    def say(self, text):
        self.note.set_label(text)

    def code(self):
        return subs.LANGS[self.pick_lang.get_selected()][0]

    def ready(self):
        has = bool(host.setting("opensubtitles_key"))
        self.go.set_sensitive(has)
        self.say("Search sends the title and a fingerprint of your video file to OpenSubtitles, to find an exact match."
                 if has else "To search here, make a free account on opensubtitles.com, create an API key and paste it below. "
                 "Without one, use “Website” to look there, then add the file with “From file”.")

    def save_key(self, *_):
        host.setting("opensubtitles_key", self.key.get_text().strip())
        self.ready()

    def later(self, work, then):
        def go():
            try:
                r = work()
            except (subs.SubsError, OSError, KeyError) as e:
                r = e
            GLib.idle_add(lambda: self.say(str(r)) if isinstance(r, Exception) else then(r))
        threading.Thread(target=go, daemon=True).start()

    def search(self):
        key = host.setting("opensubtitles_key")
        if not key or not self.entry.get_text().strip():
            return
        code, q = self.code(), self.entry.get_text()
        host.setting("subtitle_language", code)
        self.rows.remove_all()
        self.say("Searching…")
        self.later(lambda: subs.search(q, code, key, self.t["path"]), lambda r: self.show_hits(r, code, key))

    def show_hits(self, hits, code, key):
        self.rows.remove_all()
        self.say("“Exact match” was made for this very file. Others may need a timing change."
                 if hits else "Nothing found. Try another title or language.")
        for h in hits:
            bits = [h["movie"], f"{h['count']:,} downloads"] + ["for the hard of hearing"] * h["deaf"] + \
                   ["machine translated"] * h["machine"]
            row = Adw.ActionRow(title=GLib.markup_escape_text(h["release"]), title_lines=1,
                                subtitle=GLib.markup_escape_text(" · ".join(b for b in bits if b)))
            if h["exact"]:
                l = Gtk.Label(label="Exact match")
                l.add_css_class("success")
                row.add_suffix(l)
            b = Gtk.Button(label="Add", valign=Gtk.Align.CENTER)
            b.connect("clicked", lambda b, h=h: self.fetch(b, h, code, key))
            row.add_suffix(b)
            self.rows.append(row)

    def fetch(self, b, h, code, key):
        b.set_sensitive(False)
        self.say("Downloading…")
        self.later(lambda: subs.download(h, code, key), self.done)

    def from_file(self, path):
        # movie.de.srt says which language it is
        tag = os.path.splitext(os.path.splitext(path)[0])[1].lstrip(".").lower()
        code = next((l[0] for l in subs.LANGS if tag in (l[0], l[1], l[2].lower())), self.code())
        self.later(lambda: subs.from_file(path, code), self.done)

    def done(self, s):
        self.use(s)
        self.close()
