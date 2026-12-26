"""The flow view: every menu and video as a card, every jump as an arrow."""
import gi
gi.require_version("Gtk", "4.0")
from gi.repository import Gdk, GObject, Graphene, Gsk, Gtk, Pango

from . import model
from .screen import color, rect
from .model import HEAD, NODE_W, ROW, THUMB

KIND = {"menu": "#e8a33d", "title": "#3f9bf0", "stop": "#c061cb", "start": "#33b27b", "bad": "#e5484d"}


class Flow(Gtk.Widget):
    __gtype_name__ = "MenuStudioFlow"
    __gsignals__ = {
        "selected": (GObject.SignalFlags.RUN_FIRST, None, (str,)),
        "opened": (GObject.SignalFlags.RUN_FIRST, None, (str,)),
        "linked": (GObject.SignalFlags.RUN_FIRST, None, (object, object)),
        "tested": (GObject.SignalFlags.RUN_FIRST, None, (str,)),
        "before-move": (GObject.SignalFlags.RUN_FIRST, None, ()),
    }

    def __init__(self, textures):
        super().__init__(hexpand=True, vexpand=True, focusable=True, overflow=Gtk.Overflow.HIDDEN)
        self.p, self.textures = model.empty(), textures
        self.sel, self.hover = "", None
        self.ox = self.oy = 0.0
        self.zoom = 1.0
        self.mouse = (0, 0)
        self.drag = None
        g = Gtk.GestureDrag()
        g.connect("drag-begin", self.on_begin)
        g.connect("drag-update", self.on_update)
        g.connect("drag-end", self.on_end)
        self.add_controller(g)
        c = Gtk.GestureClick()
        c.connect("pressed", self.on_click)
        self.add_controller(c)
        m = Gtk.EventControllerMotion()
        m.connect("motion", self.on_motion)
        self.add_controller(m)
        s = Gtk.EventControllerScroll(flags=Gtk.EventControllerScrollFlags.BOTH_AXES)
        s.connect("scroll", self.on_scroll)
        self.add_controller(s)

    # ------------------------------------------------------------ geometry
    def nodes(self):
        yield "start", {"name": "Start"}
        for m in self.p["menus"]:
            yield m["id"], m
        for t in self.p["titles"]:
            yield t["id"], t
        yield "stop", {"name": "Quit"}

    def box(self, i, n):
        x, y = self.p["pos"].setdefault(i, [40, 40])
        return (x, y, 110, 44) if i in ("start", "stop") else (x, y, NODE_W, model.node_height(n))

    def ports(self, i, n):
        """Outgoing connectors: (key, label, y offset, target, dashed)."""
        if i == "start":
            yield ("start",), "", 22, self.p["first"], False
        elif "buttons" in n:
            y = HEAD + THUMB
            for b in n["buttons"]:
                yield ("button", i, b["id"]), b["label"], y + ROW / 2, b["target"], False
                y += ROW
            if n.get("timeout"):
                yield ("timeout", i), "After one loop", y + ROW / 2, n["timeout"], True
        elif i != "stop":
            yield ("end", i), "When it ends", HEAD + THUMB + ROW * (max(1, len(n["chapters"])) + .5), n["end"], True

    def inputs(self, i, n):
        """Incoming connectors on the left: (chapter or None, y offset)."""
        if i == "stop":
            yield None, 22
        elif i != "start" and "buttons" in n:
            yield None, HEAD / 2
        elif i != "start":
            for k in range(max(1, len(n["chapters"]))):
                yield k, HEAD + THUMB + ROW * (k + .5)

    def hit_chapter(self, x, y):
        """(video id, chapter) of the row under the pointer; the picture means the beginning."""
        i = self.hit_node(x, y)
        t = model.by_id(self.p["titles"], i)
        if not t:
            return None
        k = int((y - self.p["pos"][i][1] - HEAD - THUMB) // ROW)
        return i, k if 0 <= k < len(t["chapters"]) else 0

    def edges(self):
        boxes = {i: self.box(i, n) for i, n in self.nodes()}
        for i, n in self.nodes():
            x, y, w, _ = boxes[i]
            for k, label, dy, t, dash in self.ports(i, n):
                a = (x + w, y + dy)
                j = None if not t else "stop" if t["type"] == "stop" else t["id"]
                if j in boxes:
                    bx, by, _, bh = boxes[j]
                    dy = (22 if j == "stop" else HEAD / 2 if t["type"] == "menu" else
                          HEAD + THUMB + ROW * (t.get("chapter", 0) + .5))
                    yield k, i, j, t, dash, a, (bx, by + dy)
                else:
                    yield k, i, None, None, dash, a, None

    def world(self, x, y):
        return (x - self.ox) / self.zoom, (y - self.oy) / self.zoom

    def hit_node(self, x, y):
        found = None
        for i, n in self.nodes():
            bx, by, w, h = self.box(i, n)
            if bx <= x <= bx + w and by <= y <= by + h:
                found = i
        return found

    def hit_port(self, x, y):
        for k, _, _, _, _, a, _ in self.edges():
            if abs(a[0] - x) < 14 and abs(a[1] - y) < 13:
                return k, a
        return None

    def fit(self):
        w, h = self.get_width(), self.get_height()
        b = [self.box(i, n) for i, n in self.nodes()]
        if not b or w < 50:
            return
        x0, y0 = min(v[0] for v in b) - 40, min(v[1] for v in b) - 40
        x1, y1 = max(v[0] + v[2] for v in b) + 40, max(v[1] + v[3] for v in b) + 40
        self.zoom = max(0.25, min(1.0, w / (x1 - x0), h / (y1 - y0)))
        self.ox = (w - (x0 + x1) * self.zoom) / 2
        self.oy = max((h - (y0 + y1) * self.zoom) / 2, -y0 * self.zoom)
        self.queue_draw()

    # ------------------------------------------------------------ input
    def chips(self, i):
        """The Edit and Test buttons on the picture of the selected menu card."""
        if self.sel != i or not model.by_id(self.p["menus"], i):
            return
        x, y = self.p["pos"][i]
        for k, (name, label) in enumerate((("opened", "✎  Edit"), ("tested", "▶  Test"))):
            yield name, label, (x + 32 + k * 118, y + HEAD + THUMB / 2 - 22, 108, 44)

    def hit_chip(self, x, y):
        return next((name for name, _, (cx, cy, w, h) in self.chips(self.sel)
                     if cx <= x <= cx + w and cy <= y <= cy + h), None)

    def on_begin(self, g, x, y):
        self.grab_focus()
        wx, wy = self.world(x, y)
        chip = self.hit_chip(wx, wy)
        if chip:
            self.drag = ("chip", chip, self.sel)
            return
        port = self.hit_port(wx, wy)
        if port:
            self.drag = ("link", port[0], port[1])
            return
        i = self.hit_node(wx, wy)
        if i:
            self.sel = i
            self.emit("selected", i)
            self.drag = ("node", i, tuple(self.p["pos"][i]), False)
        else:
            self.drag = ("pan", self.ox, self.oy)
        self.queue_draw()

    def on_update(self, g, dx, dy):
        d = self.drag
        if not d:
            return
        if d[0] == "node" and (d[3] or abs(dx) + abs(dy) > 5):
            if not d[3]:
                self.emit("before-move")
                self.drag = d[:3] + (True,)
            self.p["pos"][d[1]] = [d[2][0] + dx / self.zoom, d[2][1] + dy / self.zoom]
        elif d[0] == "pan":
            self.ox, self.oy = d[1] + dx, d[2] + dy
        elif d[0] == "link":
            _, sx, sy = g.get_start_point()
            self.mouse = self.world(sx + dx, sy + dy)
        self.queue_draw()

    def on_end(self, g, dx, dy):
        d, self.drag = self.drag, None
        if not d:
            return
        if d[0] == "link" and abs(dx) + abs(dy) > 5:
            _, sx, sy = g.get_start_point()
            i = self.hit_node(*self.world(sx + dx, sy + dy))
            if i == "stop":
                t = dict(model.STOP)
            elif i and i != "start":
                t = model.to_menu(i) if model.by_id(self.p["menus"], i) else \
                    model.to_title(*self.hit_chapter(*self.world(sx + dx, sy + dy)))
            else:
                t = None
            if i != "start" and not (t is None and d[1][0] == "start"):
                self.emit("linked", d[1], t)
        elif d[0] == "chip" and abs(dx) + abs(dy) < 10:
            self.emit(d[1], d[2])
        elif d[0] == "pan" and abs(dx) + abs(dy) < 5:
            self.sel = ""
            self.emit("selected", "")
        self.queue_draw()

    def on_click(self, g, n, x, y):
        i = self.hit_node(*self.world(x, y))
        if n == 2 and i and not self.hit_chip(*self.world(x, y)):
            self.emit("opened", i)

    def on_motion(self, c, x, y):
        wx, wy = self.world(x, y)
        port = self.hit_port(wx, wy)
        h = port[0] if port else self.hit_node(wx, wy)
        t = None if port else model.by_id(self.p["titles"], h)
        if t and wy > self.p["pos"][h][1] + HEAD + THUMB and wy < self.p["pos"][h][1] + model.node_height(t) - ROW - 8:
            h = ("chapter", *self.hit_chapter(wx, wy))
        self.set_cursor_from_name("pointer" if self.hit_chip(wx, wy) else "crosshair" if port else "grab" if h else None)
        if h != self.hover:
            self.hover = h
            self.queue_draw()

    def on_scroll(self, c, dx, dy):
        if c.get_current_event_state() & Gdk.ModifierType.CONTROL_MASK:
            self.set_zoom(self.zoom * (0.9 if dy > 0 else 1.1))
        else:
            self.ox -= dx * 50
            self.oy -= dy * 50
            self.queue_draw()
        return True

    def set_zoom(self, z):
        z = max(0.25, min(2, z))
        cx, cy = self.get_width() / 2, self.get_height() / 2
        wx, wy = self.world(cx, cy)
        self.zoom, self.ox, self.oy = z, cx - wx * z, cy - wy * z
        self.queue_draw()

    # ------------------------------------------------------------ drawing
    def text(self, s, txt, x, y, w, col, bold=False, size=10):
        lay = self.create_pango_layout(txt)
        fd = Pango.FontDescription.from_string(f"Sans {'Bold ' if bold else ''}{size}")
        lay.set_font_description(fd)
        lay.set_width(int(w * Pango.SCALE))
        lay.set_ellipsize(Pango.EllipsizeMode.END)
        h = lay.get_pixel_size()[1]
        s.save()
        s.translate(Graphene.Point().init(x, y - h / 2))
        s.append_layout(lay, col)
        s.restore()

    def curve(self, s, a, b, col, width, dash, arrow=True):
        pb = Gsk.PathBuilder()
        k = max(50, abs(b[0] - a[0]) * 0.45)
        if b[0] < a[0]:
            k = min(220, 80 + (a[0] - b[0]) * 0.25)
        pb.move_to(*a)
        pb.cubic_to(a[0] + k, a[1], b[0] - k, b[1], b[0] - (8 if arrow else 0), b[1])
        st = Gsk.Stroke.new(width)
        st.set_line_cap(Gsk.LineCap.ROUND)
        if dash:
            st.set_dash([7, 7])
        s.append_stroke(pb.to_path(), st, col)
        if arrow:
            pb = Gsk.PathBuilder()
            pb.move_to(b[0], b[1])
            pb.line_to(b[0] - 11, b[1] - 6)
            pb.line_to(b[0] - 11, b[1] + 6)
            pb.close()
            s.append_fill(pb.to_path(), Gsk.FillRule.WINDING, col)

    def dot(self, s, x, y, r, col):
        pb = Gsk.PathBuilder()
        pb.add_circle(Graphene.Point().init(x, y), r)
        s.append_fill(pb.to_path(), Gsk.FillRule.WINDING, col)

    def do_snapshot(self, s):
        w, h = self.get_width(), self.get_height()
        dark = self.get_color().red > 0.5
        bg, card, fg = ("#1d1e22", "#2b2d33", "#f2f2f2") if dark else ("#eceef2", "#ffffff", "#22252b")
        s.append_color(color(bg), rect(0, 0, w, h))
        s.save()
        s.translate(Graphene.Point().init(self.ox, self.oy))
        s.scale(self.zoom, self.zoom)
        hov = self.hover
        focus = hov if isinstance(hov, str) else self.sel
        edges = list(self.edges())

        def lit(k, i, j, t=None):
            if isinstance(hov, tuple) and hov[0] == "chapter":
                return bool(t) and t["type"] == "title" and (j, t.get("chapter", 0)) == hov[1:]
            return hov == k if isinstance(hov, tuple) else not focus or focus in (i, j)

        rows, _ = model.lanes(self.p)
        if len(rows) > 1:                    # one band per movie
            for t, menus in rows:
                b = [self.box(n["id"], n) for n in menus + [t]]
                x0, y0 = min(v[0] for v in b) - 26, min(v[1] for v in b) - 40
                x1, y1 = max(v[0] + v[2] for v in b) + 26, max(v[1] + v[3] for v in b) + 18
                rr = Gsk.RoundedRect()
                rr.init_from_rect(rect(x0, y0, x1 - x0, y1 - y0), 16)
                s.push_rounded_clip(rr)
                s.append_color(color(fg, 0.05), rect(x0, y0, x1 - x0, y1 - y0))
                s.pop()
                self.text(s, t["name"], x0 + 16, y0 + 19, x1 - x0 - 32, color(fg, 0.8), True, 11)

        for pass_ in (False, True):          # highlighted arrows on top
            for k, i, j, t, dash, a, b in edges:
                if b and lit(k, i, j, t) == pass_:
                    kind = "stop" if j == "stop" else t["type"]
                    # arrows that lead back stay faint until their card is in focus
                    calm = b[0] < a[0] and not hov and not self.sel
                    self.curve(s, a, b, color(KIND[kind], 0.25 if calm or not pass_ else 1),
                               3 if pass_ and not calm else 2, dash)
        self.came, self.drop = model.sources(self.p), None
        if self.drag and self.drag[0] == "link":
            self.drop = self.hit_chapter(*self.mouse)
        for i, n in self.nodes():
            self.card(s, i, n, color(card), color(fg), fg)
            x, y, _, _ = self.box(i, n)
            for c, dy in self.inputs(i, n):
                used = i == "stop" or (i if c is None else (i, c)) in self.came
                kind = "stop" if i == "stop" else "menu" if c is None else "title"
                self.dot(s, x, y + dy, 6, color(fg))
                self.dot(s, x, y + dy, 4.5, color(KIND[kind] if used else card))
        for k, i, j, t, dash, a, b in edges:
            kind = "bad" if not t else "stop" if j == "stop" else t["type"]
            self.dot(s, *a, 8 if hov == k else 6, color(KIND[kind]))
        if self.drag and self.drag[0] == "link":
            self.curve(s, self.drag[2], self.mouse, color(fg), 3, True)
        s.restore()

    def card(self, s, i, n, bg, fg, fghex):
        x, y, w, h = self.box(i, n)
        kind = i if i in ("start", "stop") else "menu" if "buttons" in n else "title"
        rr = Gsk.RoundedRect()
        rr.init_from_rect(rect(x, y, w, h), 22 if kind in ("start", "stop") else 10)
        s.append_outset_shadow(rr, color("#000000", 0.28), 0, 3, 0, 10)
        s.push_rounded_clip(rr)
        s.append_color(bg, rect(x, y, w, h))
        head = h if kind in ("start", "stop") else HEAD
        s.append_color(color(KIND[kind]), rect(x, y, w, head))
        dark = color("#16181c")
        if kind in ("start", "stop"):
            self.text(s, ("▶  " if kind == "start" else "■  ") + n["name"], x + 18, y + 22, w - 20, dark, True, 11)
        else:
            tag = "MENU" if kind == "menu" else "VIDEO"
            self.text(s, n["name"], x + 12, y + HEAD / 2, w - 74, dark, True, 10)
            self.text(s, tag, x + w - 50, y + HEAD / 2, 46, dark, False, 8)
            tex = self.textures(n)
            s.append_color(color("#000000"), rect(x, y + HEAD, w, THUMB))
            if tex:
                k = max(w / tex.get_width(), THUMB / tex.get_height())
                tw, th = tex.get_width() * k, tex.get_height() * k
                s.push_clip(rect(x, y + HEAD, w, THUMB))
                s.append_texture(tex, rect(x + (w - tw) / 2, y + HEAD + (THUMB - th) / 2, tw, th))
                s.pop()
            for _, label, (cx, cy, cw, ch) in self.chips(i):
                pill = Gsk.RoundedRect()
                pill.init_from_rect(rect(cx, cy, cw, ch), 22)
                s.push_rounded_clip(pill)
                s.append_color(color("#f7f7f7", 0.95), rect(cx, cy, cw, ch))
                s.pop()
                self.text(s, label, cx + 24, cy + ch / 2, cw - 28, dark, True, 11)
            if kind == "title":
                for k, dy in self.inputs(i, n):
                    if (i, k) == self.drop or self.hover == ("chapter", i, k):
                        s.append_color(color(KIND["title"], 0.3), rect(x, y + dy - ROW / 2, w, ROW))
                    c = n["chapters"][k] if n["chapters"] else {"name": "Beginning", "start": 0}
                    came = self.came.get((i, k), [])
                    self.text(s, model.clock(c["start"]), x + 14, y + dy, 52, color(fghex, 0.65), False, 9)
                    self.text(s, c["name"], x + 66, y + dy, 112 if came else w - 80, fg, False, 9)
                    if came:
                        self.text(s, "← " + (came[0].split(" › ")[-1] if len(came) == 1 else f"{len(came)} links"),
                                  x + 184, y + dy, w - 196, color(fghex, 0.65), False, 9)
                s.append_color(color(fghex, 0.2), rect(x, y + h - ROW - 8, w, 1))
            for _, label, dy, t, _ in self.ports(i, n):
                to = model.describe(self.p, t).split(" › ")[-1]
                self.text(s, label, x + 14, y + dy, 122, fg, False, 9)
                self.text(s, "→ " + to, x + 142, y + dy, w - 160,
                          color(fghex, 0.65) if t else color(KIND["bad"]), False, 9)
        s.pop()
        if self.sel == i:
            c = color(fghex)
            s.append_border(rr, [3] * 4, [c] * 4)
