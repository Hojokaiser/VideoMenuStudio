"""The export window: choose MKV or DVD, then follow the progress."""
import os
import threading

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gio, GLib, Gtk

from . import host, model, rules

FORMATS = ("mkv", "dvd")


class Cancelled(Exception):
    pass


class ExportView:
    def export(self):
        problems = rules.check(self.p)
        if problems:
            return self.message("Not ready yet", "\n".join("• " + x for x in problems))
        from . import dvd            # only needed here, so a problem in it cannot stop the program
        d = Adw.Dialog(title="Export", content_width=460)
        view = Adw.ToolbarView()
        view.add_top_bar(Adw.HeaderBar())
        g = Adw.PreferencesGroup()
        saved = host.setting("export_format")
        kind = Adw.ComboRow(title="Format", model=Gtk.StringList.new(["MKV file with menu", "DVD disc image (ISO)"]),
                            selected=FORMATS.index(saved) if saved in FORMATS else 0)
        systems, discs = list(dvd.SYSTEMS), list(dvd.DISCS)
        tv = Adw.ComboRow(title="TV system", model=Gtk.StringList.new([n.split(" (")[0] for n in dvd.SYSTEMS.values()]),
                          selected=systems.index(host.setting("dvd_system")) if host.setting("dvd_system") in systems else 0)
        size = Adw.ComboRow(title="Disc", model=Gtk.StringList.new([n for n, _ in dvd.DISCS.values()]),
                            selected=discs.index(host.setting("dvd_disc")) if host.setting("dvd_disc") in discs else 0)
        for r in (kind, tv, size):
            g.add(r)
        note = Gtk.Label(wrap=True, xalign=0, margin_top=4)
        note.add_css_class("dim-label")
        go = Gtk.Button(label="Export…", halign=Gtk.Align.CENTER, margin_top=6)
        for c in ("pill", "suggested-action"):
            go.add_css_class(c)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12, margin_start=18, margin_end=18, margin_top=6, margin_bottom=22)
        for w in (g, note, go):
            box.append(w)
        view.set_content(box)
        d.set_child(view)
        turn = [0]
        p = model.copy_of(self.p)

        def refresh(*_):
            is_dvd = kind.get_selected() == 1
            tv.set_visible(is_dvd)
            size.set_visible(is_dvd)
            turn[0] += 1
            mine = turn[0]
            if not is_dvd:
                go.set_sensitive(True)
                return note.set_label("Keeps the full picture quality. The menu works in VLC on a computer.")
            tv.set_subtitle(dvd.SYSTEMS[systems[tv.get_selected()]].split("(")[1].rstrip(")"))
            note.set_label("Working out the quality…")
            go.set_sensitive(False)
            choice = systems[tv.get_selected()], discs[size.get_selected()]

            def work():
                try:
                    _, rate, secs = dvd.plan(p, *choice)
                    h, m = divmod(round(secs / 60), 60)
                    text = (f"{h} h {m:02} min of video. Expected picture quality: {dvd.verdict(rate)}. "
                            "The image works in VLC, and any disc burning program can write it to a DVD.")
                    ok = rate >= dvd.LOWEST
                    if not ok:
                        text = f"{h} h {m:02} min of video is too much for this disc. Choose the larger disc or use fewer videos."
                except (rules.BuildError, OSError, ValueError, KeyError, StopIteration) as e:
                    text, ok = f"Could not read the videos: {e}", False

                def show():
                    if turn[0] == mine:
                        note.set_label(text)
                        go.set_sensitive(ok)
                GLib.idle_add(show)
            threading.Thread(target=work, daemon=True).start()
        for r in (kind, tv, size):
            r.connect("notify::selected", refresh)
        refresh()

        def start(*_):
            fmt, choice = FORMATS[kind.get_selected()], (systems[tv.get_selected()], discs[size.get_selected()])
            for k, v in (("export_format", fmt), ("dvd_system", choice[0]), ("dvd_disc", choice[1])):
                host.setting(k, v)
            d.close()
            name = self.p["titles"][0]["name"]
            if fmt == "mkv":
                self.ask_save("Export MKV with menu", name + " (menu).mkv", ".mkv", self.export_to)
            else:
                self.ask_save("Export DVD image", name + ".iso", ".iso", lambda f: self.export_to(f, choice))
        go.connect("clicked", start)
        d.present(self)
        d.kind, d.tv, d.size, d.note, d.go = kind, tv, size, note, go
        return d

    def export_to(self, dest, disc=None):
        """disc: (TV system, disc size) for a DVD, None for an MKV."""
        bar = Gtk.ProgressBar(show_text=True, text="Starting")
        d = Adw.AlertDialog(heading="Exporting", extra_child=bar)
        d.add_response("cancel", "Cancel")
        d.set_can_close(False)
        state = {"stop": False, "last": 0}
        d.connect("response", lambda *_: state.update(stop=True))
        d.present(self)
        p = model.copy_of(self.p)

        def progress(f, text):
            if state["stop"]:
                raise Cancelled
            now = GLib.get_monotonic_time()
            if now - state["last"] > 60000:
                state["last"] = now
                GLib.idle_add(lambda: (bar.set_fraction(min(1, f)), bar.set_text(text)) and False)

        def finish(err, notes):
            d.force_close()
            if err is None:
                self.toast(f"Saved {os.path.basename(dest)}", "Play in VLC", lambda: self.play(dest))
                if notes:
                    self.message("Good to know about this disc", "\n".join("• " + n for n in notes))
            elif err:
                self.message("Export failed", err)

        def work():
            nonlocal dest
            notes = None
            try:
                if disc:
                    from . import dvd
                    notes = dvd.export(p, dest, *disc, progress)
                else:
                    from . import build
                    dest = build.export(p, dest, progress)
                err = None
            except Cancelled:
                err = ""
            except Exception as e:      # show it instead of a dialog that never ends
                err = str(e) or type(e).__name__
            GLib.idle_add(finish, err, notes)
        threading.Thread(target=work, daemon=True).start()

    def play(self, path):
        if not host.play(path):         # Flatpak, or VLC is somewhere unusual: let the user pick
            Gtk.FileLauncher(file=Gio.File.new_for_path(path), always_ask=True).launch(self, None, None)
