"""Try the menus inside the app, with the mouse or the keys a player uses."""
import time

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gdk, GLib, Gtk, Pango

from . import model, motion, render, rules
from .screen import Pace, moment, texture


class Tryout(Adw.Window):
    """Follows the same links as the exported file. Videos are shown as a still picture."""

    def __init__(self, parent, p, video_bg, start=None):
        super().__init__(transient_for=parent, modal=True, title="Test menus", default_width=1100, default_height=680)
        self.p, self.video_bg = model.copy_of(p), video_bg
        self.now, self.sel, self.timer, self.since, self.visited = None, None, 0, 0, set()
        self.cache = {}
        self.film, self.clock, self.began, self.entering = None, 0, 0, False
        self.pace = Pace()
        view = Adw.ToolbarView()
        bar = Adw.HeaderBar()
        again = Gtk.Button(icon_name="view-refresh-symbolic", tooltip_text="Start again")
        again.connect("clicked", lambda *_: self.restart())
        bar.pack_start(again)
        view.add_top_bar(bar)
        self.pic = Gtk.Picture(content_fit=Gtk.ContentFit.CONTAIN, hexpand=True, vexpand=True, can_shrink=True)
        over = Gtk.Overlay(child=self.pic, focusable=True, margin_start=12, margin_bottom=12, margin_top=6)
        self.stage = over
        self.info = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, halign=Gtk.Align.CENTER,
                            valign=Gtk.Align.CENTER)
        self.info.add_css_class("osd")
        self.info.add_css_class("toolbar")
        self.line = Gtk.Label(justify=Gtk.Justification.CENTER, wrap=True, max_width_chars=50)
        self.line.add_css_class("title-3")
        self.skip = Gtk.Button(halign=Gtk.Align.CENTER)
        self.skip.connect("clicked", lambda *_: self.advance())
        self.info.append(self.line)
        self.info.append(self.skip)
        over.add_overlay(self.info)
        side = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8, width_request=280, margin_end=12,
                       margin_top=6, margin_bottom=12, margin_start=12)
        h = Gtk.Label(label="Your path", xalign=0)
        h.add_css_class("heading")
        side.append(h)
        self.trail = Gtk.ListBox(selection_mode=Gtk.SelectionMode.NONE, valign=Gtk.Align.START)
        self.trail.add_css_class("boxed-list")
        self.scroll = Gtk.ScrolledWindow(vexpand=True, hscrollbar_policy=Gtk.PolicyType.NEVER, child=self.trail)
        side.append(self.scroll)
        self.count = Gtk.Label(xalign=0, wrap=True)
        self.count.add_css_class("dim-label")
        side.append(self.count)
        tip = Gtk.Label(label="Click a button, or use the arrow keys and Enter.", xalign=0, wrap=True)
        tip.add_css_class("dim-label")
        side.append(tip)
        box = Gtk.Box()
        box.append(over)
        box.append(side)
        view.set_content(box)
        self.set_content(view)
        k = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
        k.connect("key-pressed", self.on_key)
        self.add_controller(k)
        c = Gtk.GestureClick()
        c.connect("released", lambda _, n, x, y: self.on_click(x, y))
        self.pic.add_controller(c)
        m = Gtk.EventControllerMotion()
        m.connect("motion", lambda _, x, y: self.on_move(x, y))
        self.pic.add_controller(m)
        self.connect("close-request", lambda *_: self.stop_timer())
        self.total = {(m["id"], b["id"]) for m in self.p["menus"] for b in m["buttons"]}
        self.restart(start)

    # ------------------------------------------------------------ moving about
    def restart(self, at=None):
        self.trail.remove_all()
        self.go(at or self.p["first"], "Start")

    def stop_timer(self):
        self.stop_film()
        if self.timer:
            GLib.source_remove(self.timer)
            self.timer = 0

    def go(self, t, why):
        self.stop_timer()
        self.now, self.sel, self.since = t, None, time.monotonic()
        where = model.describe(self.p, t)
        self.info.set_visible(False)
        good = rules.target_exists(self.p, t)
        if good and t["type"] == "menu":
            m = self.menu()
            self.sel = m["buttons"][0]["id"]
            self.draw(True)
            if m.get("timeout"):
                self.timer = GLib.timeout_add(m.get("loop", rules.KEY_LOOP) * 1000, self.timed_out)
        elif good and t["type"] == "title":
            v = model.by_id(self.p["titles"], t["id"])
            c = v["chapters"][t.get("chapter", 0)] if v["chapters"] else {"name": "Beginning", "start": 0}
            still = c.get("thumb") or v.get("thumb")
            self.pic.set_paintable(self.still(still))
            where = f"{v['name']} › {c['name']}"
            self.line.set_label(f"▶ {where}\nplays from {model.clock(c['start'])}")
            self.skip.set_label("Skip to the end")
            self.info.set_visible(True)
        else:
            self.pic.set_paintable(None)
            self.line.set_label("■ Playback stops" if good else "This leads nowhere. Connect it in the flow.")
            self.skip.set_label("Start again")
            self.info.set_visible(True)
        r = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, margin_top=6, margin_bottom=6, margin_start=10, margin_end=10)
        for text, css in ((why, "caption"), (where if good else "⚠ Not connected", "heading")):
            l = Gtk.Label(label=text, xalign=0, ellipsize=Pango.EllipsizeMode.END)
            l.add_css_class(css)
            r.append(l)
        self.trail.append(r)
        GLib.idle_add(lambda: self.scroll.get_vadjustment().set_value(1e9) and False)
        self.count.set_label(f"{len(self.visited & self.total)} of {len(self.total)} buttons tried")

    def still(self, path):
        try:
            return Gdk.Texture.new_from_filename(path) if path else None
        except GLib.Error:
            return None

    def menu(self):
        return model.by_id(self.p["menus"], self.now["id"]) if self.now and self.now["type"] == "menu" else None

    def timed_out(self):
        self.timer = 0
        self.go(self.menu()["timeout"], "After one loop")
        return False

    def advance(self):
        """Skip to the end of a video, or start again after Quit."""
        if self.now and self.now["type"] == "title" and rules.target_exists(self.p, self.now):
            v = model.by_id(self.p["titles"], self.now["id"])
            self.go(v["end"], f"{v['name']} ended")
        else:
            self.restart()

    def press(self):
        m = self.menu()
        b = m and model.by_id(m["buttons"], self.sel)
        if b:
            self.visited.add((m["id"], b["id"]))
            self.go(b["target"], f"{m['name']} › {b['label']}")

    # ------------------------------------------------------------ picture and input
    def stop_film(self):
        if self.clock:
            self.pic.remove_tick_callback(self.clock)
        self.film, self.clock = None, 0

    def next_frame(self, _=None, clock=None):
        t = max(0, clock.get_frame_time() / 1e6 - self.began) if clock else 0
        if self.pace.due() or not clock:
            with self.pace:
                self.pic.set_paintable(moment(self.film, t, self.entering and t < self.film.T))
        return True

    def draw(self, fresh=False):
        """fresh: the page was just opened, so it appears with its entrance."""
        m = self.menu()
        self.stop_film()
        if motion.looping(m) or fresh and motion.entering(m):
            self.film = motion.Page(m, self.sel, rules.loop_ms(m), self.video_bg(m))
            self.began, self.entering = time.monotonic(), fresh
            self.next_frame()
            self.clock = self.pic.add_tick_callback(self.next_frame)
            return
        key = (m["id"], self.sel)
        if key not in self.cache:
            self.cache[key] = texture(render.page(m, self.sel, self.video_bg(m)))
        self.pic.set_paintable(self.cache[key])

    def at(self, x, y):
        m = self.menu()
        w, h = self.pic.get_width(), self.pic.get_height()
        k = min(w / render.W, h / render.H)
        if not m or k <= 0:
            return None
        x, y = (x - (w - render.W * k) / 2) / k, (y - (h - render.H * k) / 2) / k
        return next((b["id"] for b in reversed(m["buttons"])
                     if b["x"] <= x <= b["x"] + b["w"] and b["y"] <= y <= b["y"] + b["h"]), None)

    def on_move(self, x, y):
        b = self.at(x, y)
        self.pic.set_cursor_from_name("pointer" if b else None)
        if b and b != self.sel:
            self.sel = b
            self.draw()

    def on_click(self, x, y):
        b = self.at(x, y)
        if b:
            self.sel = b
            self.press()

    def on_key(self, _, v, *a):
        if v == Gdk.KEY_Escape:
            self.close()
            return True
        m = self.menu()
        enter = v in (Gdk.KEY_Return, Gdk.KEY_KP_Enter)
        if not m:
            if enter:
                self.advance()
            return enter
        side = {Gdk.KEY_Up: 0, Gdk.KEY_Down: 1, Gdk.KEY_Left: 2, Gdk.KEY_Right: 3}.get(v)
        if enter:
            self.press()
        elif side is not None:
            if side < 2 or m.get("loop", rules.KEY_LOOP) <= rules.KEY_LOOP:    # as in the exported file
                i = next(i for i, b in enumerate(m["buttons"]) if b["id"] == self.sel)
                self.sel = m["buttons"][rules.neighbours(m["buttons"], i)[side]]["id"]
                self.draw()
        else:
            return False
        return True
