"""The panel on the right: settings of whatever is chosen."""
import os
import threading

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gdk, GLib, Gtk

from . import chapters, host, model, motion, rules
from .names import NamesDialog
from .rules import AUDIO, IMAGE, VIDEO
from .subs import EXTS
from .subsui import SubsDialog

FONTS = list(host.FONTS)


def hexcolor(c):
    return "#%02x%02x%02x" % tuple(round(v * 255) for v in (c.red, c.green, c.blue))


class Panel:
    def inspector(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=18, margin_top=14, margin_bottom=18,
                      margin_start=14, margin_end=14)
        p, s = self.p, self.sel
        m, t = model.by_id(p["menus"], s), model.by_id(p["titles"], s)
        opts = model.targets(p)

        def group(title, desc=None):
            g = Adw.PreferencesGroup(title=title, description=desc)
            box.append(g)
            return g

        def entry(g, title, obj, key, hook=None):
            r = Adw.EntryRow(title=title, text=obj.get(key) or "")
            state = {"pushed": False}

            def upd(*_):
                if not state["pushed"]:
                    self.push()
                    state["pushed"] = True
                if hook:
                    hook(r.get_text())
                obj[key] = r.get_text()
                self.changed(False)
            r.connect("changed", upd)
            g.add(r)

        def combo(g, title, names, current, fn, subtitle=None):
            r = Adw.ComboRow(title=title, model=Gtk.StringList.new(names), selected=current)
            if subtitle:
                r.set_subtitle(subtitle)
            r.connect("notify::selected", lambda *_: fn(r.get_selected()))
            g.add(r)

        def goes(g, title, obj, key, none="Not connected"):
            names = [none] + [n for n, _ in opts[1:]]
            cur = next((i for i, (_, x) in enumerate(opts) if x == obj.get(key)), 0)
            combo(g, title, names, cur, lambda i: self.edit(lambda: obj.__setitem__(key, opts[i][1])))

        def spin(g, title, obj, key, default, lo, hi, step=1, sub=None):
            r = Adw.SpinRow.new_with_range(lo, hi, step)
            r.set_title(title)
            if sub:
                r.set_subtitle(sub)
            r.set_value(obj.get(key, default))
            r.connect("notify::value", lambda *_: self.edit(lambda: obj.__setitem__(key, int(r.get_value()))))
            g.add(r)

        def colour(g, title, obj, key, default):
            c = Gdk.RGBA()
            c.parse(obj.get(key, default))
            b = Gtk.ColorDialogButton(dialog=Gtk.ColorDialog(with_alpha=False), rgba=c, valign=Gtk.Align.CENTER)
            b.connect("notify::rgba", lambda *_: self.edit(lambda: obj.__setitem__(key, hexcolor(b.get_rgba()))))
            r = Adw.ActionRow(title=title)
            r.add_suffix(b)
            g.add(r)

        def file(g, title, obj, key, kind, exts):
            r = Adw.ActionRow(title=title, subtitle=GLib.markup_escape_text(os.path.basename(obj.get(key) or "None")))
            b = Gtk.Button(icon_name="document-open-symbolic", tooltip_text=f"Choose {title.lower()}", valign=Gtk.Align.CENTER)
            b.add_css_class("flat")
            b.connect("clicked", lambda *_: self.pick(kind, exts, lambda f: self.edit(lambda: obj.__setitem__(key, f), True)))
            r.add_suffix(b)
            if obj.get(key):
                x = Gtk.Button(icon_name="edit-clear-symbolic", tooltip_text="Remove", valign=Gtk.Align.CENTER)
                x.add_css_class("flat")
                x.connect("clicked", lambda *_: self.edit(lambda: obj.__setitem__(key, None), True))
                r.add_suffix(x)
            g.add(r)

        def remove(text):
            b = Gtk.Button(label=text, halign=Gtk.Align.CENTER)
            b.add_css_class("destructive-action")
            b.connect("clicked", lambda *_: self.delete())
            box.append(b)

        b = m and model.by_id(m["buttons"], self.bsel)
        some = self.designer.chosen() if b else []
        if len(some) > 1:
            g = group(f"{len(some)} buttons chosen", "Drag one to move them all. Align lines them up. Changes here go to all of them.")

            def all_spin(title, key, default, lo, hi, step):
                r = Adw.SpinRow.new_with_range(lo, hi, step)
                r.set_title(title)
                r.set_value(b.get(key, default))
                r.connect("notify::value", lambda *_: self.edit(lambda: [x.__setitem__(key, int(r.get_value())) for x in some]))
                g.add(r)
            all_spin("Width", "w", 300, 48, 600, 8)
            all_spin("Height", "h", 54, 24, 400, 8)
            all_spin("Text size", "size", 28, 12, 80, 2)
            remove("Delete buttons")
        elif b:
            g = group("Button")
            entry(g, "Label", b, "label")
            goes(g, "Goes to", b, "target")
            spin(g, "Text size", b, "size", 28, 12, 80, 2)
            file(g, "Picture", b, "thumb", "Pictures", IMAGE)
            remove("Delete button")
        elif m:
            if self.stack.get_visible_child_name() == "flow":
                row = Gtk.Box(spacing=8, homogeneous=True)
                for label, css, fn in (("Edit design", "suggested-action", lambda *_: self.on_open_node(None, m["id"])),
                                       ("Test from here", "", lambda *_: self.tryout(m["id"]))):
                    x = Gtk.Button(label=label)
                    if css:
                        x.add_css_class(css)
                    x.connect("clicked", fn)
                    row.append(x)
                box.append(row)
            g = group("Menu page")
            entry(g, "Name", m, "name")
            entry(g, "Heading", m, "heading")
            g = group("Look")
            colour(g, "Background colour", m, "bg_color", "#1b2540")
            file(g, "Background picture", m, "bg_image", "Pictures", IMAGE)
            file(g, "Background video", m, "bg_video", "Videos", VIDEO)
            colour(g, "Highlight colour", m, "accent", "#ffb347")
            combo(g, "Font", FONTS, FONTS.index(m["font"]) if m.get("font") in FONTS else 0,
                  lambda i: self.edit(lambda: m.__setitem__("font", FONTS[i])))
            g = group("Animation", "One click sets all three. Then change what you like.")
            row = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE, max_children_per_line=5, min_children_per_line=3,
                              column_spacing=4, row_spacing=4, homogeneous=True)
            now = tuple(m.get(k) or "" for k in motion.KEYS)
            for name, values in motion.STYLES.items():
                x = Gtk.Button(label=name)
                if values == now:
                    x.add_css_class("suggested-action")
                x.connect("clicked", lambda _, name=name: self.animate(m, lambda: motion.style(m, name), True))
                row.append(x)
            g.add(row)
            pair = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            box.remove(g)
            pair.append(g)
            g = Adw.PreferencesGroup()
            pair.append(g)
            box.append(pair)

            def moves(title, key, names, sub=None):
                ids = list(names)
                cur = ids.index(m.get(key)) if m.get(key) in ids else 0
                combo(g, title, list(names.values()), cur,
                      lambda i: self.animate(m, lambda: m.__setitem__(key, ids[i]), key == "enter"), sub)
            moves("Page appears", "enter", motion.ENTER)
            if m.get("enter"):
                moves("Speed", "enter_speed", motion.SPEED)
            still = m.get("bg_video") or not m.get("bg_image")
            moves("Background", "bg_move", motion.BACK, "Zoom and drift need a background picture" if still else None)
            moves("Chosen button", "glow", motion.GLOW)
            if len(p["menus"]) > 1:
                x = Gtk.Button(label="Use on every page", halign=Gtk.Align.CENTER, margin_top=8)

                def spread(*_):
                    self.edit(lambda: [o.__setitem__(k, m.get(k) or "") for o in p["menus"] for k in motion.KEYS])
                    self.toast(f"All {len(p['menus'])} pages now have these animations")
                x.connect("clicked", spread)
                g.add(x)
            g = group("Playback")
            file(g, "Music", m, "music", "Music", AUDIO + VIDEO)
            spin(g, "Loop length", m, "loop", rules.KEY_LOOP, 4, 120, 2,
                 f"Seconds. Left and Right keys work up to {rules.KEY_LOOP}; Up and Down always do.")
            goes(g, "After one loop", m, "timeout", "Repeat this page")
            g = group("Buttons", "Choose Edit to place them on the page.")
            for x in m["buttons"]:
                goes(g, GLib.markup_escape_text(x["label"]) or "Button", x, "target")
            if self.stack.get_visible_child_name() == "flow":
                remove("Delete menu")
        elif t:
            g = group("Video", GLib.markup_escape_text(t["path"]))
            entry(g, "Name", t, "name")
            sec = t.get("duration", 0) // 1000
            g.add(Adw.ActionRow(title="Length", subtitle=f"{sec // 3600}:{sec // 60 % 60:02}:{sec % 60:02}   {t.get('size', '')}"))
            goes(g, "When it ends", t, "end")
            g = group("Subtitles", None if t.get("subs") else "Added ones go into the exported file. Subtitles already in the video stay.")
            add = Gtk.Button(label="Add…", valign=Gtk.Align.CENTER, tooltip_text="Search online or choose a file")
            add.connect("clicked", lambda *_: self.find_subs(t))
            g.set_header_suffix(add)
            for x in t.get("subs") or ():
                r = Adw.ExpanderRow(title=GLib.markup_escape_text(x["name"]), subtitle=f"{x['lines']:,} lines")
                sw = Adw.SwitchRow(title="Show by default", subtitle="VLC ignores this after a menu. Press V there.",
                                   active=bool(x.get("default")))

                def main(sw, _, x=x):
                    def go():
                        for y in t["subs"]:
                            y["default"] = y is x and sw.get_active()
                    self.edit(go, True)
                sw.connect("notify::active", main)
                r.add_row(sw)
                sp = Adw.SpinRow.new_with_range(-600, 600, 0.1)
                sp.set_digits(1)
                sp.set_title("Delay")
                sp.set_subtitle("Seconds. Negative shows them earlier.")
                sp.set_value(x.get("delay", 0) / 1000)
                sp.connect("notify::value", lambda sp, _, x=x: self.edit(lambda: x.__setitem__("delay", round(sp.get_value() * 1000))))
                r.add_row(sp)
                rm = Gtk.Button(icon_name="user-trash-symbolic", tooltip_text="Remove", valign=Gtk.Align.CENTER)
                rm.add_css_class("flat")
                rm.connect("clicked", lambda *_, x=x: self.edit(lambda: t["subs"].remove(x), True))
                r.add_suffix(rm)
                g.add(r)
            r = Adw.ActionRow(title="Colours on a DVD", subtitle="See the closest colours, and change them if you like")
            see = Gtk.Button(label="Show…", valign=Gtk.Align.CENTER)
            see.connect("clicked", lambda *_: self.dvd_colours(t))
            r.add_suffix(see)
            g.add(r)
            g = group("Chapters", None if t["chapters"] else "This video has none. Add some to build scene selection.")
            find = Gtk.Button(label="Find names…", valign=Gtk.Align.CENTER, tooltip_text="Search online or read a chapter file")
            find.connect("clicked", lambda *_: self.find_names(t))
            g.set_header_suffix(find)
            for k, c in enumerate(t["chapters"]):
                entry(g, model.clock(c["start"]), c, "name",
                      lambda new, k=k: chapters.apply_names(p, t, [None] * k + [new]))
            row = Gtk.Box(spacing=8, halign=Gtk.Align.CENTER)
            if not t["chapters"] and t.get("duration", 0) > 20000:
                x = Gtk.Button(label="Add chapters")
                x.set_tooltip_text("Adds evenly spaced chapters")
                x.connect("clicked", lambda *_: self.auto_chapters(t))
                row.append(x)
            if len(t["chapters"]) > 1 and not any(model.owner(p, m) == t["id"] for m in p["menus"]):
                x = Gtk.Button(label="Make its own menus")
                x.set_tooltip_text("Adds a menu and scene pages for this video")
                x.connect("clicked", lambda *_: self.make_menus(t))
                row.append(x)
            box.append(row)
            remove("Remove video")
        else:
            g = group("What plays first")
            goes(g, "Start with", p, "first")
            problems = rules.check(p)
            if problems:
                g = group("To fix before exporting")
                for x in problems:
                    r = Adw.ActionRow(title=GLib.markup_escape_text(x), title_lines=0)
                    r.add_prefix(Gtk.Image(icon_name="dialog-warning-symbolic"))
                    g.add(r)
            else:
                group("Ready to export", "Every button leads somewhere.")
            group("How the flow works", "Links leave on the right and arrive on the left. Drag from a dot on the right "
                  "to a menu, or to a chapter in a video's list. Click a card to change it. A menu card then shows Edit and Test.")
        return box

    def auto_chapters(self, t):
        n = max(2, min(12, t["duration"] // 300000 + 1))
        times = [t["duration"] * i // n for i in range(n)]

        def work():
            chs = [{"name": f"Scene {i + 1}", "start": s, "thumb": model.frame(t["path"], s + 1000)}
                   for i, s in enumerate(times)]
            GLib.idle_add(lambda: self.edit(lambda: t.__setitem__("chapters", chs), True))
        threading.Thread(target=work, daemon=True).start()

    def find_subs(self, t):
        def use(s):
            self.edit(lambda: t.setdefault("subs", []).append(s), True)
            self.toast(f"{s['name']} subtitles added ({s['lines']:,} lines)")
        d = SubsDialog(t, use, lambda fn: self.pick("Subtitles", EXTS, fn))
        d.present(self)
        return d

    def dvd_colours(self, t):
        from .dvdcolours import ColoursDialog
        d = ColoursDialog(t, lambda picks: self.edit(lambda: t.__setitem__("dvd_colours", picks)))
        d.present(self)
        return d

    def find_names(self, t):
        def use(found, names):
            if names:
                self.edit(lambda: chapters.apply_names(self.p, t, names), True)
                return self.toast(f"{sum(map(bool, names))} chapters renamed")

            def work():
                model.stills(t["path"], t["duration"], found)
                GLib.idle_add(ready)

            def ready():
                def go():
                    chapters.replace(self.p, t, found)
                    model.arrange(self.p)
                self.edit(go, True)
                self.flow.fit()
                self.toast(f"{len(found)} chapters added")
            self.toast("Reading pictures…")
            threading.Thread(target=work, daemon=True).start()
        d = NamesDialog(t, use, lambda fn: self.pick("Chapter files", ["xml", "txt", "chapters", "ffmeta"], fn))
        d.present(self)
        d.search()
        return d

    def make_menus(self, t):
        def go():
            model.own_flow(self.p, t)
            model.arrange(self.p)
        self.edit(go, True)
        self.flow.fit()
