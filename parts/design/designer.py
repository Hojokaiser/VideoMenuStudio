"""Menu page editor: click, drag, resize and line up buttons on the real picture."""
import time

import gi
gi.require_version("Gtk", "4.0")
from gi.repository import Gdk, GLib, GObject, Graphene, Gsk, Gtk

from . import host, motion, render, rules
from .screen import Pace, color, moment, rect, texture

W, H = render.W, render.H
GRIDS = (8, 16, 32, 64)          # all of them divide the page evenly
EDGE = (64, 32, W - 64, H - 32)  # TVs may cut off what lies outside
NEAR = 7


def clamp(b):
    b["x"] = int(max(0, min(W - b["w"], round(b["x"]))))
    b["y"] = int(max(0, min(H - b["h"], round(b["y"]))))


def line_up(btns, how):
    """Align or space buttons. One button lines up with the page, several with each other."""
    if not btns:
        return
    x0, y0 = min(b["x"] for b in btns), min(b["y"] for b in btns)
    x1, y1 = max(b["x"] + b["w"] for b in btns), max(b["y"] + b["h"] for b in btns)
    if len(btns) == 1:
        x0, y0, x1, y1 = EDGE
    if how in ("across", "down"):
        k, s = ("x", "w") if how == "across" else ("y", "h")
        lo, hi = (x0, x1) if k == "x" else (y0, y1)
        btns = sorted(btns, key=lambda b: b[k] + b[s] / 2)
        gap = (hi - lo - sum(b[s] for b in btns)) / max(1, len(btns) - 1)
        at = lo
        for b in btns:
            b[k] = at
            at += b[s] + gap
    for b in btns:
        if how == "left":
            b["x"] = x0
        elif how == "center":
            b["x"] = (x0 + x1 - b["w"]) / 2
        elif how == "right":
            b["x"] = x1 - b["w"]
        elif how == "top":
            b["y"] = y0
        elif how == "middle":
            b["y"] = (y0 + y1 - b["h"]) / 2
        elif how == "bottom":
            b["y"] = y1 - b["h"]
        elif how == "page":
            b["x"] += (W - x0 - x1) / 2
        elif how == "size":
            b["w"], b["h"] = btns[0]["w"], btns[0]["h"]
    for b in btns:
        clamp(b)


def columns(btns, n, top=130):
    """Place buttons in n even columns, in their present order, below the heading."""
    rows = -(-len(btns) // n)
    gap = 16
    w = min(320, (EDGE[2] - EDGE[0] - (n - 1) * gap) // n)
    room = (EDGE[3] - top - (rows - 1) * gap) // rows
    h = max(24, min(room, w * 9 // 16 + 32 if any(b.get("thumb") for b in btns) else 56))
    x0 = (W - n * w - (n - 1) * gap) // 2
    y0 = top + (EDGE[3] - top - rows * h - (rows - 1) * gap) // 2
    for i, b in enumerate(btns):
        b.update(w=w, h=h, x=x0 + i % n * (w + gap), y=y0 + i // n * (h + gap))
        clamp(b)


class Designer(Gtk.Widget):
    __gtype_name__ = "MenuStudioDesigner"
    __gsignals__ = {
        "picked": (GObject.SignalFlags.RUN_FIRST, None, (str,)),
        "before-move": (GObject.SignalFlags.RUN_FIRST, None, ()),
        "moved": (GObject.SignalFlags.RUN_FIRST, None, ()),
        "retitled": (GObject.SignalFlags.RUN_FIRST, None, (str, str)),  # button id ("" = heading), text
        "playing": (GObject.SignalFlags.RUN_FIRST, None, (bool,)),
    }

    def __init__(self):
        super().__init__(hexpand=True, vexpand=True, focusable=True, overflow=Gtk.Overflow.HIDDEN)
        self.menu, self.sel, self.tex, self.bg, self.drag = None, "", None, None, None
        self.more = set()          # ids of all chosen buttons, self.sel is the main one
        self.lines, self.band = [], None
        self.bits, self.parts, self.bgkey = {}, [], None     # drawn buttons, kept so that dragging is smooth
        self.film, self.timer, self.since, self.once = None, 0, 0, False
        self.pace = Pace()
        self.grid = host.setting("grid_shown") is not False
        self.snap = host.setting("grid_snap") is not False
        self.step = host.setting("grid_size") if host.setting("grid_size") in GRIDS else 32
        g = Gtk.GestureDrag()
        g.connect("drag-begin", self.on_begin)
        g.connect("drag-update", self.on_update)
        g.connect("drag-end", self.on_end)
        self.add_controller(g)
        c = Gtk.GestureClick()
        c.connect("released", self.on_click)
        self.add_controller(c)
        self.pop = None
        k = Gtk.EventControllerKey()
        k.connect("key-pressed", self.on_key)
        self.add_controller(k)
        self.connect("unmap", lambda *_: self.stop())

    def show_menu(self, menu, sel, bg=None):
        if menu is not self.menu:
            self.stop()
        ids = {b["id"] for b in menu["buttons"]} if menu else set()
        self.more = (self.more & ids) if sel in self.more else set()
        self.menu, self.sel, self.bg = menu, sel, bg
        if sel:
            self.more.add(sel)
        self.refresh()

    def refresh(self):
        m = self.menu
        if self.timer:
            self.film = self.make_film()
        else:
            self.lay_out()
        self.queue_draw()

    def lay_out(self):
        """Only draws what looks different from before; a button that just moved is reused."""
        m = self.menu
        self.parts = []
        if not m:
            self.tex = self.bgkey = None
            return
        key = (self.bg, m.get("bg_image"), m.get("bg_color"))
        if self.tex is None or key != self.bgkey:
            self.tex, self.bgkey = texture(self.bg or render.background(m)), key
        look = tuple(m.get(k) for k in ("font", "accent", "fg"))
        used = {}
        for b in [None] * bool(m.get("heading")) + m["buttons"]:
            if b:
                x, y = int(b["x"]) - 24, int(b["y"]) - 24
                key = (*look, b["id"] == self.sel, *(b.get(k) for k in ("w", "h", "label", "size", "thumb")))
            else:
                key = (*look, m["heading"], m.get("heading_size"))
                x, y = 0, int(m.get("heading_y", 70)) - m.get("heading_size", 54)
            used[key] = self.bits.get(key) or texture(render.part(m, self.sel or None, b["id"] if b else "")[0])
            self.parts.append((used[key], x, y))
        self.bits = used

    # ------------------------------------------------------------ animation preview
    def make_film(self):
        m = self.menu
        shown = self.sel or (m["buttons"][0]["id"] if m["buttons"] else None)
        return motion.Page(m, shown, rules.loop_ms(m), self.bg)

    def play(self, once=False):
        """Show the page the way it appears in the player. once: stop when nothing moves any more."""
        if not self.menu:
            return
        self.film, self.since, self.once = self.make_film(), time.monotonic(), once
        if not self.timer:
            self.timer = self.add_tick_callback(self.tick)
            self.emit("playing", True)

    def stop(self):
        if self.timer:
            self.remove_tick_callback(self.timer)
            self.ended()

    def ended(self):
        self.timer, self.film, self.bgkey = 0, None, None
        self.emit("playing", False)
        self.refresh()

    def tick(self, _, clock):
        t = max(0, clock.get_frame_time() / 1e6 - self.since)
        if self.pace.due():
            with self.pace:
                self.tex = moment(self.film, t, t < self.film.T)
            self.queue_draw()
        if self.once and t > (5 if motion.looping(self.menu) else 3):
            self.timer = 0
            self.ended()
            return False
        return True

    # ------------------------------------------------------------ geometry
    def frame(self):
        w, h = self.get_width() - 40, self.get_height() - 40
        k = max(0.05, min(w / W, h / H))
        return (self.get_width() - W * k) / 2, (self.get_height() - H * k) / 2, k

    def at(self, x, y):
        ox, oy, k = self.frame()
        return (x - ox) / k, (y - oy) / k

    def button(self):
        return next((b for b in self.menu["buttons"] if b["id"] == self.sel), None) if self.menu else None

    def chosen(self):
        return [b for b in self.menu["buttons"] if b["id"] in self.more] if self.menu else []

    def heading_box(self):
        m = self.menu
        if not m.get("heading"):
            return None
        half, size = min(W / 2 - 40, len(m["heading"]) * m.get("heading_size", 54) * 0.3), m.get("heading_size", 54)
        y = m.get("heading_y", 70)
        return W / 2 - half, y - size / 2, W / 2 + half, y + size / 2

    def pull(self, vals, marks):
        """Smallest shift that brings one of vals onto a guide or grid line, and the guide used."""
        best = min(((abs(m - v), m - v, m) for v in vals for m in marks), default=(99, 0, None))
        if best[0] <= NEAR:
            return best[1], best[2]
        v = vals[0]
        return round(v / self.step) * self.step - v, None

    def guides(self, skip):
        """Edges and middles of the other buttons and of the page."""
        xs, ys = [W / 2, EDGE[0], EDGE[2]], [H / 2, EDGE[1], EDGE[3]]
        for b in self.menu["buttons"]:
            if b["id"] not in skip:
                xs += [b["x"], b["x"] + b["w"] / 2, b["x"] + b["w"]]
                ys += [b["y"], b["y"] + b["h"] / 2, b["y"] + b["h"]]
        return xs, ys

    # ------------------------------------------------------------ mouse
    def on_begin(self, g, x, y):
        if not self.menu:
            return
        self.stop()
        self.grab_focus()
        x, y = self.at(x, y)
        keys = g.get_current_event_state() if g else 0
        add = bool(keys & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK))
        b = self.button()
        if b and not add and abs(x - b["x"] - b["w"]) < 14 and abs(y - b["y"] - b["h"]) < 14:
            self.drag = ["size", x, y, [(c, c["w"], c["h"]) for c in self.chosen()], False]
            return
        hit = [b for b in self.menu["buttons"] if b["x"] <= x <= b["x"] + b["w"] and b["y"] <= y <= b["y"] + b["h"]]
        head = self.heading_box()
        self.drag = None
        if hit:
            i = hit[-1]["id"]
            if add and i in self.more:
                self.more.discard(i)
                self.sel = next(iter(self.more), "")
            else:
                if not add and i not in self.more:
                    self.more = set()
                self.more.add(i)
                self.sel = i
                self.drag = ["move", x, y, [(c, c["x"], c["y"]) for c in self.chosen()], False]
        else:
            if not add:
                self.sel, self.more = "", set()
            if head and head[0] <= x <= head[2] and head[1] <= y <= head[3]:
                self.drag = ["head", x, y, self.menu.get("heading_y", 70), False]
            else:
                self.drag = ["band", x, y, set(self.more), False]
        self.refresh()
        self.emit("picked", self.sel)

    def on_update(self, g, dx, dy):
        if not self.drag or (abs(dx) + abs(dy) < 4 and not self.drag[4]):
            return
        kind, x, y, was, moved = self.drag
        if not moved and kind != "band":
            self.emit("before-move")
        self.drag[4] = True
        k = self.frame()[2]
        dx, dy = dx / k, dy / k
        self.lines = []
        if kind == "band":
            l, r, t, b = min(x, x + dx), max(x, x + dx), min(y, y + dy), max(y, y + dy)
            self.band = (l, t, r - l, b - t)
            self.more = was | {c["id"] for c in self.menu["buttons"]
                               if c["x"] < r and c["x"] + c["w"] > l and c["y"] < b and c["y"] + c["h"] > t}
            self.sel = self.sel if self.sel in self.more else next((c["id"] for c in self.chosen()), "")
        elif kind == "head":
            v = was + dy
            if self.snap:
                v += self.pull([v], self.guides(())[1])[0]
            self.menu["heading_y"] = int(max(20, min(H - 20, round(v))))
        elif kind == "move":
            # the group moves as one; its outer edges and middle are what snaps
            l, t = min(a for _, a, _ in was), min(a for _, _, a in was)
            r, b = max(a + c["w"] for c, a, _ in was), max(a + c["h"] for c, _, a in was)
            dx, dy = max(-l, min(W - r, dx)), max(-t, min(H - b, dy))
            if self.snap:
                xs, ys = self.guides(self.more)
                sx, gx = self.pull([l + dx, (l + r) / 2 + dx, r + dx], xs)
                sy, gy = self.pull([t + dy, (t + b) / 2 + dy, b + dy], ys)
                dx, dy = dx + sx, dy + sy
                self.lines = [("x", gx)] * (gx is not None) + [("y", gy)] * (gy is not None)
            for c, a, e in was:
                c["x"], c["y"] = a + dx, e + dy
                clamp(c)
        else:
            c = self.button()
            _, w, h = next(z for z in was if z[0] is c)
            if self.snap:
                xs, ys = self.guides(self.more)
                sx, gx = self.pull([c["x"] + w + dx], xs)
                sy, gy = self.pull([c["y"] + h + dy], ys)
                dx, dy = dx + sx, dy + sy
                self.lines = [("x", gx)] * (gx is not None) + [("y", gy)] * (gy is not None)
            for c, w, h in was:
                c["w"] = int(max(48, min(W - c["x"], round(w + dx))))
                c["h"] = int(max(24, min(H - c["y"], round(h + dy))))
        self.refresh()

    def on_end(self, g, dx, dy):
        done, self.drag, self.lines, self.band = self.drag, None, [], None
        self.queue_draw()
        if done and done[4]:
            self.emit("picked", self.sel) if done[0] == "band" else self.emit("moved")

    # ------------------------------------------------------------ typing on the page
    def on_click(self, g, n, x, y):
        if n != 2 or not self.menu or g.get_current_event_state() & (
                Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK):
            return
        x, y = self.at(x, y)
        b = self.button()
        if b and b["x"] <= x <= b["x"] + b["w"] and b["y"] <= y <= b["y"] + b["h"]:
            self.write(b)
            return
        head = self.heading_box()
        if head and head[0] <= x <= head[2] and head[1] <= y <= head[3]:
            self.write(None)

    def write(self, b):
        """Type a new text for a button, or for the heading if b is None."""
        if self.pop:
            return
        old = (b["label"] if b else self.menu["heading"]) or ""
        box = (b["x"], b["y"], b["x"] + b["w"], b["y"] + b["h"]) if b else self.heading_box()
        ox, oy, k = self.frame()
        at = Gdk.Rectangle()
        at.x, at.y = int(ox + box[0] * k), int(oy + box[1] * k)
        at.width, at.height = int((box[2] - box[0]) * k), int((box[3] - box[1]) * k)
        e = Gtk.Entry(text=old, width_chars=28, placeholder_text="Button text" if b else "Heading")
        pop = self.pop = Gtk.Popover(child=e, position=Gtk.PositionType.BOTTOM)
        pop.set_parent(self)
        pop.set_pointing_to(at)
        keep = [True]

        def key(_, val, *__):
            if val == Gdk.KEY_Escape:
                keep[0] = False
                pop.popdown()
                return True
            return False

        def closed(*_):
            self.pop = None
            text = e.get_text()
            GLib.idle_add(pop.unparent)
            self.grab_focus()
            if keep[0] and text != old:
                self.emit("retitled", b["id"] if b else "", text)
        esc = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
        esc.connect("key-pressed", key)
        e.add_controller(esc)
        e.connect("activate", lambda *_: pop.popdown())
        pop.connect("closed", closed)
        pop.popup()
        e.grab_focus()
        e.select_region(0, -1)

    def do_size_allocate(self, w, h, base):
        if self.pop:
            self.pop.present()

    def on_key(self, c, val, code, state):
        if val == Gdk.KEY_a and state & Gdk.ModifierType.CONTROL_MASK and self.menu and self.menu["buttons"]:
            self.more = {b["id"] for b in self.menu["buttons"]}
            self.sel = self.sel or self.menu["buttons"][0]["id"]
            self.refresh()
            self.emit("picked", self.sel)
            return True
        to = {Gdk.KEY_Left: (-1, 0), Gdk.KEY_Right: (1, 0), Gdk.KEY_Up: (0, -1), Gdk.KEY_Down: (0, 1)}.get(val)
        b = self.button()
        if not b or not to:
            return False
        self.emit("before-move")
        # one grid line further, or a single pixel with Shift or without snapping
        n = 1 if state & Gdk.ModifierType.SHIFT_MASK or not self.snap else self.step
        dx = ((b["x"] // n + 1) * n if to[0] > 0 else -(-b["x"] // n - 1) * n) - b["x"] if to[0] else 0
        dy = ((b["y"] // n + 1) * n if to[1] > 0 else -(-b["y"] // n - 1) * n) - b["y"] if to[1] else 0
        for c in self.chosen():
            c["x"] += dx
            c["y"] += dy
            clamp(c)
        self.refresh()
        self.emit("moved")
        return True

    # ------------------------------------------------------------ drawing
    def do_snapshot(self, s):
        if not self.tex:
            return
        ox, oy, k = self.frame()
        r = Gsk.RoundedRect()
        r.init_from_rect(rect(ox, oy, W * k, H * k), 6)
        s.append_outset_shadow(r, color("#000000", 0.35), 0, 3, 0, 14)
        s.save()
        s.translate(Graphene.Point().init(ox, oy))
        self.tex.snapshot(s, W * k, H * k)
        s.restore()
        if self.timer:
            return
        s.push_clip(rect(ox, oy, W * k, H * k))
        for tex, x, y in self.parts:
            s.append_texture(tex, rect(ox + x * k, oy + y * k, tex.get_width() * k, tex.get_height() * k))
        s.pop()
        if self.grid:
            # a dark line beside every light one shows on any picture
            for size, across in ((W, True), (H, False)):
                for i in range(self.step, size, self.step):
                    a = 0.75 if i == size // 2 else 0.42 if i % (4 * self.step) == 0 else 0.24
                    for shade, off in (("#000000", 0.5), ("#ffffff", -0.5)):
                        box = rect(ox + i * k + off, oy, 1, H * k) if across else rect(ox, oy + i * k + off, W * k, 1)
                        s.append_color(color(shade, a * (0.7 if off > 0 else 1)), box)
        for way, v in self.lines:
            box = rect(ox + v * k - 1, oy, 2, H * k) if way == "x" else rect(ox, oy + v * k - 1, W * k, 2)
            s.append_color(color("#ff3ea5"), box)
        c = color("#ffffff", 0.95)
        for b in self.chosen():
            r.init_from_rect(rect(ox + b["x"] * k - 4, oy + b["y"] * k - 4, b["w"] * k + 8, b["h"] * k + 8), 6)
            s.append_border(r, [2.5 if b["id"] == self.sel else 1.5] * 4, [c] * 4)
        b = self.button()
        if b:
            s.append_color(c, rect(ox + (b["x"] + b["w"]) * k - 2, oy + (b["y"] + b["h"]) * k - 2, 10, 10))
        if self.band:
            x, y, w, h = self.band
            box = rect(ox + x * k, oy + y * k, w * k, h * k)
            s.append_color(color("#3584e4", 0.25), box)
            r.init_from_rect(box, 0)
            s.append_border(r, [1] * 4, [color("#3584e4")] * 4)
