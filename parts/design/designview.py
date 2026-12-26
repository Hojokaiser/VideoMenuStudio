"""The Menu design page of the window: tool bar, aligning, grid and animation preview."""
import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gtk

from . import host, model, motion, render, rules
from .designer import GRIDS, Designer, columns, line_up
from .screen import bar, tool


class DesignView:
    def design_page(self):
        self.designer = Designer()
        self.designer.connect("picked", self.on_picked)
        self.designer.connect("before-move", lambda *_: self.push())
        self.designer.connect("moved", lambda *_: self.changed())
        self.designer.connect("retitled", self.on_retitled)
        self.menu_pick = Gtk.DropDown()
        self.menu_pick.connect("notify::selected", self.on_menu_pick)
        dbar = bar()
        dbar.append(Gtk.Label(label="Page"))
        dbar.append(self.menu_pick)
        dbar.append(tool("list-add-symbolic", "Add a button to this page", self.add_button, "Add button"))
        dbar.append(self.align_button())
        dbar.append(self.grid_button())
        dbar.append(Gtk.Box(hexpand=True))
        self.play_b = Gtk.ToggleButton(tooltip_text="Play this page's animations")
        self.play_b.set_child(Adw.ButtonContent(icon_name="media-playlist-repeat-symbolic", label="Preview"))
        self.play_b.connect("toggled", self.on_play)
        self.designer.connect("playing", lambda _, on: self.play_b.set_active(on))
        dbar.append(self.play_b)
        dbar.append(tool("media-playback-start-symbolic", "Click through your menus (F5)", self.tryout, "Test"))
        dbox = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        dbox.append(dbar)
        dbox.append(self.designer)
        return dbox

    def grid_button(self):
        d = self.designer
        g = Adw.PreferencesGroup(width_request=300)
        for title, sub, attr, key in (("Show grid", None, "grid", "grid_shown"),
                                      ("Snap", "To the grid, the page and other buttons", "snap", "grid_snap")):
            r = Adw.SwitchRow(title=title, active=getattr(d, attr))
            if sub:
                r.set_subtitle(sub)

            def flip(r, _, attr=attr, key=key):
                setattr(d, attr, r.get_active())
                host.setting(key, r.get_active())
                d.queue_draw()
            r.connect("notify::active", flip)
            g.add(r)
        r = Adw.ComboRow(title="Grid size", model=Gtk.StringList.new(["Very fine", "Fine", "Normal", "Wide"]),
                         selected=GRIDS.index(d.step))

        def size(r, _):
            d.step = GRIDS[r.get_selected()]
            host.setting("grid_size", d.step)
            d.queue_draw()
        r.connect("notify::selected", size)
        g.add(r)
        b = Gtk.MenuButton(popover=Gtk.Popover(child=g), tooltip_text="Grid and snapping")
        b.set_child(Adw.ButtonContent(icon_name="view-grid-symbolic", label="Grid"))
        return b

    def align_button(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        self.align_note = Gtk.Label(xalign=0, wrap=True, max_width_chars=36)
        self.align_note.add_css_class("dim-label")
        box.append(self.align_note)
        pop = Gtk.Popover(child=box)
        rows = (("Line up", (("Left", "left"), ("Centre", "center"), ("Right", "right"))),
                ("", (("Top", "top"), ("Middle", "middle"), ("Bottom", "bottom"))),
                ("Space evenly", (("Across", "across"), ("Down", "down"))),
                ("Whole group", (("Centre on page", "page"), ("Same size", "size"))),
                ("Arrange", (("List", 0), ("2 columns", 2), ("3 columns", 3), ("4 columns", 4))))
        for title, items in rows:
            if title:
                l = Gtk.Label(label=title, xalign=0, margin_top=4)
                l.add_css_class("heading")
                box.append(l)
            row = Gtk.Box(homogeneous=True)
            row.add_css_class("linked")
            for label, how in items:
                x = Gtk.Button(label=label)
                x.connect("clicked", lambda _, how=how: self.line_up(how))
                row.append(x)
            box.append(row)
        pop.connect("map", lambda *_: self.align_note.set_label(self.align_text()))
        b = Gtk.MenuButton(popover=pop, tooltip_text="Line up and space buttons")
        b.set_child(Adw.ButtonContent(icon_name="view-list-symbolic", label="Align"))
        return b

    def align_text(self):
        n = len(self.designer.chosen())
        return (f"Works on the {n} chosen buttons." if n > 1 else "Lines the chosen button up with the page." if n else
                "Works on all buttons. To choose some, drag a box around them or click them with Ctrl held.")

    def line_up(self, how):
        m = model.by_id(self.p["menus"], self.sel)
        if not m or not m["buttons"]:
            return
        if how == 0:
            return self.stack_buttons()
        if isinstance(how, int):
            return self.edit(lambda: columns(m["buttons"], how), True)
        some = self.designer.chosen() or m["buttons"]
        if how == "size":            # the button clicked last sets the size
            some = sorted(some, key=lambda b: b["id"] != self.bsel)
        self.edit(lambda: line_up(some, how), True)

    def on_play(self, b):
        d = self.designer
        if b.get_active() and not d.timer:
            m = d.menu
            if m and not motion.entering(m) and not motion.looping(m):
                b.set_active(False)
                return self.toast("This page has no animations yet. Choose a style on the right.")
            d.play()
        elif not b.get_active() and d.timer:
            d.stop()

    def animate(self, m, fn, rebuild=False):
        """Change an animation and show it at once."""
        self.edit(fn, rebuild)
        if self.stack.get_visible_child_name() == "design" and (motion.entering(m) or motion.looping(m)):
            self.designer.play(once=not self.play_b.get_active() or self.designer.once)
        else:
            self.designer.stop()

    def on_retitled(self, _, bid, text):
        m = self.designer.menu
        b = next((b for b in m["buttons"] if b["id"] == bid), None)
        if b or not bid:
            self.edit(lambda: (b or m).__setitem__("label" if b else "heading", text), True)

    def on_picked(self, _, b):
        self.bsel = b
        self.side.set_child(self.inspector())

    def on_menu_pick(self, d, _):
        if not getattr(self, "filling", False) and d.get_selected() < len(self.p["menus"]):
            self.select(self.p["menus"][d.get_selected()]["id"])

    def add_button(self):
        m = model.by_id(self.p["menus"], self.sel)
        if not m:
            return
        if len(m["buttons"]) >= rules.MAX_BUTTONS:
            self.toast(f"A page can hold {rules.MAX_BUTTONS} buttons. Add another menu for more.")
            return

        def go():
            y = max([b["y"] + b["h"] for b in m["buttons"]] or [130]) + 16
            b = model.button("New button", None, 362, min(y, render.H - 60))
            m["buttons"].append(b)
            self.bsel = b["id"]
        self.edit(go, True)

    def stack_buttons(self):
        m = model.by_id(self.p["menus"], self.sel)
        if m and m["buttons"]:
            def go():
                for b, s in zip(m["buttons"], model.stack([(0, 0)] * len(m["buttons"]))):
                    b.update(x=s["x"], y=s["y"], w=s["w"], h=s["h"])
            self.edit(go, True)
