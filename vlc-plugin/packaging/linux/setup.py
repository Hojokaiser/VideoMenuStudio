#!/usr/bin/env python3
"""The window of the Linux installer. The work is done by setup.sh in the same folder."""
import os, subprocess, sys, threading
import gi
gi.require_version("Gtk", "4.0")
from gi.repository import Gio, GLib, Gtk, Pango

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "setup.sh")
ENV = dict(os.environ, MENUS_GUI="1")
NAMES = {"flatpak": "VLC from Flathub (Flatpak)", "system": "VLC of the system", "snap": "VLC from the Snap store",
         "appimage": "VLC AppImage", "other": "another copy of VLC"}


class Window(Gtk.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title="MKV menus for VLC", default_width=520, resizable=False)
        self.busy, self.notes = False, []
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
        for side in ("top", "bottom", "start", "end"):
            getattr(box, f"set_margin_{side}")(24)
        self.set_child(box)
        self.title = self.label(box, "", "title-2")
        self.text = self.label(box, "")
        self.bar = Gtk.ProgressBar(visible=False)
        box.append(self.bar)
        self.log = Gtk.TextView(editable=False, cursor_visible=False, monospace=True, wrap_mode=Gtk.WrapMode.WORD_CHAR)
        self.details = Gtk.Expander(label="Details", visible=False, child=Gtk.ScrolledWindow(
            child=self.log, min_content_height=150, has_frame=True))
        box.append(self.details)
        row = Gtk.Box(spacing=10, halign=Gtk.Align.END)
        box.append(row)
        self.remove = self.button(row, "Remove", lambda *_: self.run("remove"))
        self.test = self.button(row, "Open the test menu", lambda *_: self.open_test())
        self.close_button = self.button(row, "Close", lambda *_: self.close())
        self.main = self.button(row, "Install", lambda *_: self.run("install"))
        self.main.add_css_class("suggested-action")
        self.connect("close-request", lambda *_: self.busy)   # no closing halfway
        self.refresh()

    def label(self, box, text, css=None):
        w = Gtk.Label(label=text, xalign=0, wrap=True, wrap_mode=Pango.WrapMode.WORD_CHAR, max_width_chars=56)
        if css:
            w.add_css_class(css)
        box.append(w)
        return w

    def button(self, row, text, action):
        w = Gtk.Button(label=text)
        w.connect("clicked", action)
        row.append(w)
        return w

    def refresh(self, title=None, text=None):
        """Shows what is there now; title and text replace the usual words after an action."""
        out = subprocess.run([SCRIPT, "status"], env=ENV, capture_output=True, text=True).stdout
        found = dict(line.split() for line in out.splitlines() if len(line.split()) == 2)
        ready = found.pop("all", "no") == "yes"      # also set when no VLC was found yet
        done = ready or "yes" in found.values()
        whole = bool(found) and "no" not in found.values()
        self.remove.set_visible(done)
        self.test.set_visible("yes" in found.values())
        self.main.set_label("Install again" if whole and done else "Install" if found else "Install VLC and the plugin")
        if not title:
            title = "MKV menus are installed" if whole and done else "Menus like on a DVD, for MKV files in VLC"
            if found:
                text = "Found: " + ", ".join(NAMES[k] + (", ready" if v == "yes" else "") for k, v in found.items()) + "."
                if not whole:
                    text += "\n\nPress Install. Everything is set up by itself. Close VLC first."
            else:
                text = ("VLC was not found. It can be downloaded from Flathub now, which needs the internet and "
                        "takes some minutes. An AppImage of VLC works too, wherever you keep it.")
        self.title.set_label(title)
        self.text.set_label(text)

    def open_test(self):
        subprocess.Popen([SCRIPT, "test"], env=ENV, start_new_session=True,
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def run(self, mode):
        if self.busy:
            return
        self.busy, self.notes = True, []
        self.buttons(False)
        self.title.set_label("Installing…" if mode == "install" else "Removing…")
        self.text.set_label("Please wait. Your password may be asked for.")
        self.log.get_buffer().set_text("")
        self.details.set_visible(True)
        self.bar.set_visible(True)
        GLib.timeout_add(120, self.pulse)
        threading.Thread(target=self.work, args=(mode,), daemon=True).start()

    def buttons(self, on):
        for w in (self.main, self.remove, self.test, self.close_button):
            w.set_sensitive(on)

    def pulse(self):
        self.bar.pulse()
        return self.busy

    def work(self, mode):
        try:
            p = subprocess.Popen([SCRIPT, mode, "-y"], env=ENV, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, text=True, errors="replace")
            for line in p.stdout:
                GLib.idle_add(self.add, line)
            code = p.wait()
        except OSError as e:
            GLib.idle_add(self.add, f"{e}\n")
            code = 1
        GLib.idle_add(self.finished, mode, code)

    def add(self, line):
        if line.startswith("NOTE: "):
            self.notes.append(line[6:].strip())
        b = self.log.get_buffer()
        b.insert(b.get_end_iter(), line)
        self.log.scroll_to_mark(b.get_insert(), 0, False, 0, 0)

    def finished(self, mode, code):
        self.busy = False
        self.bar.set_visible(False)
        self.buttons(True)
        if code:
            self.details.set_expanded(True)
            self.refresh("That did not work", "The reason is under Details.")
        elif mode == "install":
            self.refresh("MKV menus are installed", "\n\n".join(
                ["Close VLC and start it again. In a menu the pointer becomes a hand over a button."] + self.notes))
        else:
            self.refresh("The plugin was removed", "VLC is as it was before.")


app = Gtk.Application(application_id="io.github.hojokaiser.VlcMenusSetup", flags=Gio.ApplicationFlags.NON_UNIQUE)
app.connect("activate", lambda a: Window(a).present())
sys.exit(app.run([]))
