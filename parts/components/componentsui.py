"""The Components window: parts of this program, and the other programs it uses."""
import threading

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, GLib, Gtk

import menustudio

from . import components, host, updates

LOOK = {"ok": ("object-select-symbolic", "success"), "missing": ("dialog-warning-symbolic", "warning"),
        "update": ("software-update-available-symbolic", "accent"),
        "upstream": ("dialog-information-symbolic", "accent"), "unknown": ("dialog-question-symbolic", "dim-label")}


def button(label, fn, tip=None, css=None):
    b = Gtk.Button(label=label, valign=Gtk.Align.CENTER, tooltip_text=tip)
    if css:
        b.add_css_class(css)
    b.connect("clicked", lambda *_: fn(b))
    return b


class ComponentsView:
    def components(self):
        d = Adw.PreferencesDialog(title="Components", content_width=600, content_height=640)
        page = Adw.PreferencesPage()
        d.add(page)
        d.say = lambda text: d.add_toast(Adw.Toast(title=GLib.markup_escape_text(text), timeout=6))
        if updates.allowed():
            self.updates_group(d, page)
        self.programs_group(d, page)
        g = Adw.PreferencesGroup(title="Parts of this program", description="Each part has its own version."
                                 if updates.allowed() else "This edition is updated as a whole.")
        page.add(g)
        for p in sorted(menustudio.PARTS.values(), key=lambda p: p["name"]):
            r = Adw.ActionRow(title=f"{p['name']} {p['version']}", subtitle=GLib.markup_escape_text(p.get("about", "")))
            if menustudio.is_added(p):
                l = Gtk.Label(label="Updated")
                l.add_css_class("accent")
                r.add_suffix(l)
                r.add_suffix(button("Go back", lambda b, p=p: (updates.remove(p["id"]), b.set_sensitive(False),
                                                               d.say("The built-in version is used from the next start.")),
                                    "Use the version that came with the program"))
            g.add(r)
        d.present(self)
        return d

    def updates_group(self, d, page):
        g = Adw.PreferencesGroup(title="Updates", description="Only the parts that changed are downloaded.")
        page.add(g)
        r = Adw.ActionRow(title="Newer parts", subtitle="Not checked yet" if updates.index_address() else
                          "No update address is set for this version yet")
        g.add(r)
        rows = []

        def later(b, fn, done):
            """Run fn beside the window, then done with its result, or say what went wrong."""
            b.set_sensitive(False)

            def finish(res, err):
                b.set_sensitive(True)
                if err:
                    r.set_subtitle(GLib.markup_escape_text(err))
                else:
                    done(res)

            def work():
                try:
                    out = fn(), None
                except (updates.PartError, OSError) as e:
                    out = None, str(e)
                GLib.idle_add(finish, *out)
            threading.Thread(target=work, daemon=True).start()

        def installed(new):
            names = ", ".join(f"{p['name']} {p['version']}" for p in new)
            r.set_subtitle(GLib.markup_escape_text(f"Ready: {names}. Close and open the program to use it."))
            for x in rows:
                g.remove(x)
            rows.clear()

        def show(items):
            for x in rows:
                g.remove(x)
            rows.clear()
            r.set_subtitle(f"{len(items)} found" if items else "Everything is up to date")
            for x in items:
                size = f"{x['size'] / 1e6:.1f} MB" if x["size"] > 1e6 else f"{max(1, x['size'] // 1000)} KB"
                row = Adw.ActionRow(title=GLib.markup_escape_text(f"{x['name']} {x['version']}"),
                                    subtitle=GLib.markup_escape_text(f"{size}   {x.get('notes', '')}"))
                rows.append(row)
                g.add(row)
            if items:
                row = Adw.ActionRow(title="Install all of these")
                row.add_suffix(button("Update", lambda b: later(b, lambda: updates.install(updates.download(
                    items, lambda n, t: GLib.idle_add(r.set_subtitle, f"Downloading… {100 * n // t} %"))), installed),
                    css="suggested-action"))
                rows.append(row)
                g.add(row)
        check = button("Check", lambda b: (r.set_subtitle("Checking…"), later(b, updates.look, show)))
        check.set_visible(bool(updates.index_address()))
        r.add_suffix(check)
        f = Adw.ActionRow(title="Add a part from a file", subtitle="Parts contain program code. Only use files from someone you trust.")
        f.add_suffix(button("Choose…", lambda b: self.pick("Program parts", [updates.EXT[1:]], lambda path: later(
            b, lambda: updates.install_file(path), installed))))
        g.add(f)

    def programs_group(self, d, page):
        g = Adw.PreferencesGroup(title="Other programs", description="Checking for newer versions…")
        page.add(g)

        def fill(rows):
            g.set_description("FFmpeg comes with Video Menu Studio." if host.PACKAGE else
                              "Nothing is installed without you. Copy a command and run it in a terminal.")
            for r in rows:
                kind, text = r["status"]
                ver = f" {r['installed']}" if r["installed"] else ""
                row = Adw.ActionRow(title=r["name"] + ver, subtitle=GLib.markup_escape_text(f"{r['purpose']}\n{text}"))
                im = Gtk.Image(icon_name=LOOK[kind][0])
                im.add_css_class(LOOK[kind][1])
                row.add_prefix(im)
                if r["command"]:
                    row.add_suffix(button("Copy command", lambda _, c=r["command"]: (self.get_clipboard().set(c),
                                                                                    d.say("Copied: " + c)), r["command"]))
                g.add(row)
        threading.Thread(target=lambda: GLib.idle_add(fill, components.check_all()), daemon=True).start()
