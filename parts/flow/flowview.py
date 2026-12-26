"""The Flow page of the window: its tool bar and what happens when cards are linked."""
import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Gdk, GLib, Gtk

from . import model, render
from .flow import KIND, Flow
from .screen import bar, texture, tool


class FlowView:
    def flow_page(self):
        self.flow = Flow(self.node_texture)
        self.flow.connect("selected", lambda _, i: self.select(i))
        self.flow.connect("opened", self.on_open_node)
        self.flow.connect("tested", lambda _, i: self.tryout(i))
        self.flow.connect("linked", self.on_linked)
        self.flow.connect("before-move", lambda *_: self.push())
        fbar = bar()
        fbar.append(tool("list-add-symbolic", "Add an empty menu page", self.add_menu, "Add menu"))
        fbar.append(tool("view-grid-symbolic", "Line the cards up again", self.arrange, "Tidy up"))
        fbar.append(tool("zoom-fit-best-symbolic", "Show everything", self.flow.fit))
        fbar.append(tool("zoom-out-symbolic", "Zoom out", lambda: self.flow.set_zoom(self.flow.zoom / 1.2)))
        fbar.append(tool("zoom-in-symbolic", "Zoom in", lambda: self.flow.set_zoom(self.flow.zoom * 1.2)))
        fbar.append(tool("media-playback-start-symbolic", "Click through your menus (F5)", self.tryout, "Test"))
        fbar.append(Gtk.Box(hexpand=True))
        for k, t in (("menu", "opens a menu"), ("title", "plays a video"), ("stop", "quits"), ("bad", "not connected")):
            l = Gtk.Label(use_markup=True, label=f'<span foreground="{KIND[k]}">●</span> {t}')
            l.add_css_class("caption")
            fbar.append(l)
        l = Gtk.Label(label="┄ happens by itself", margin_start=4)
        l.add_css_class("caption")
        fbar.append(l)
        fbox = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        fbox.append(fbar)
        fbox.append(self.flow)
        return fbox

    def node_texture(self, n):
        i = n["id"]
        if i not in self.tex:
            try:
                if "buttons" in n:
                    first = n["buttons"][0]["id"] if n["buttons"] else None
                    self.tex[i] = texture(render.page(n, first, self.video_bg(n)).resize((440, 248)))
                else:
                    self.tex[i] = Gdk.Texture.new_from_filename(n["thumb"]) if n.get("thumb") else None
            except (GLib.Error, OSError):
                self.tex[i] = None
        return self.tex[i]

    def on_open_node(self, _, i):
        if model.by_id(self.p["menus"], i):
            self.sel = i
            self.stack.set_visible_child_name("design")

    def on_linked(self, _, key, target):
        def go():
            if key[0] == "start":
                self.p["first"] = target
            elif key[0] == "button":
                m = model.by_id(self.p["menus"], key[1])
                model.by_id(m["buttons"], key[2])["target"] = target
            elif key[0] == "timeout":
                model.by_id(self.p["menus"], key[1])["timeout"] = target
            else:
                model.by_id(self.p["titles"], key[1])["end"] = target
        self.edit(go, True)

    def add_menu(self):
        def go():
            m = model.new_menu(f"Menu {len(self.p['menus']) + 1}")
            back = [("Back", model.to_menu(self.p["menus"][0]["id"]))] if self.p["menus"] else []
            m["buttons"] = model.stack(back or [("Button", None)])
            self.p["menus"].append(m)
            ys = [v[1] for v in self.p["pos"].values()] or [0]
            self.p["pos"][m["id"]] = [260, max(ys) + 260]
            self.sel = m["id"]
        self.edit(go, True)
        self.flow.fit()

    def arrange(self):
        self.edit(lambda: model.arrange(self.p))
        self.flow.fit()
