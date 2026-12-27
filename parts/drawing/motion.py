"""Menu animations. The preview, the test window and the exported video share this.

A page has up to three: how it appears (enter), what the background does
(bg_move) and what the chosen button does (glow). Everything but the entrance
repeats exactly after one loop, so the video has no visible seam.
"""
import functools
import math
import random

from . import render
from .render import H, W, Image

ENTER = {"": "None", "fade": "Fade in", "rise": "Rise up", "slide": "Slide in from the left",
         "pop": "Pop up", "one": "One by one"}
SPEED = {"fast": "Fast", "": "Normal", "slow": "Slow"}
SECONDS = {"fast": 0.8, "": 1.4, "slow": 2.4}
BACK = {"": "None", "zoom": "Slow zoom", "drift": "Slow drift", "snow": "Snow", "lights": "Floating lights",
        "stars": "Twinkling stars"}
GLOW = {"": "None", "pulse": "Pulse", "glow": "Glow", "shine": "Shine"}
STYLES = {"Calm": ("fade", "slow", "zoom", "glow"), "Lively": ("pop", "fast", "lights", "pulse"),
          "Cinema": ("one", "slow", "drift", "shine"), "Winter": ("rise", "", "snow", "glow"),
          "Off": ("", "", "", "")}
KEYS = ("enter", "enter_speed", "bg_move", "glow")
WAIT = 0.2            # players need a moment before the first pictures show


def style(menu, name):
    for k, v in zip(KEYS, STYLES[name]):
        menu[k] = v


def entering(m):
    return m.get("enter") in ENTER and bool(m["enter"]) or arriving(m) or any(b.get("appear") for b in m["buttons"])


def arriving(m):
    """Do texts, images, clips or shapes appear one by one?"""
    return any(i.get("appear") for i in render.items(m))


OWN = 0.8             # seconds an element with its own animation takes to appear


def pose(o, t, seconds, enter):
    """How an element is shown at a moment: (moved by x, y, size, visible 0 to 1). The designer does the same."""
    x, y, size, k = 0, 0, 1, 1
    kind = o.get("appear")
    if enter and kind:
        delay = min(o.get("delay", 0), seconds - WAIT - OWN - 0.2)
        p = max(0, min(1, (t - WAIT - delay) / OWN))
        k = 1 - (1 - p) ** 3
        if kind == "rise":
            y = 60 * (1 - k)
        elif kind == "slide":
            x = -260 * (1 - k)
        elif kind == "right":
            x = 260 * (1 - k)
        elif kind == "pop":
            size = max(0.05, 1 + 2.2 * (p - 1) ** 3 + 1.2 * (p - 1) ** 2)
    move = o.get("move")
    if move:
        turn = 2 * math.pi * t
        slow, quick = seconds / max(1, round(seconds / 4)), seconds / max(1, round(seconds / 2))
        if move == "float":
            y += 10 * math.sin(turn / slow)
        elif move == "sway":
            x += 14 * math.sin(turn / slow)
        elif move == "pulse":
            size *= 1.03 - 0.03 * math.cos(turn / quick)
        elif move == "blink":
            k *= 0.65 + 0.35 * math.cos(turn / quick)
    return x, y, size, k


def drifting(m):
    """Is the background animated? Zoom and drift need a picture."""
    b = m.get("bg_move")
    if render.moving(m) or (render.items(m) and m.get("bg_video")):
        return True
    return bool(b) and not (b in ("zoom", "drift") and (m.get("bg_video") or not m.get("bg_image")))


def looping(m):
    """Does the page keep moving after it has appeared?"""
    return bool(m.get("glow")) or drifting(m)


# ---------------------------------------------------------------- small helpers
def put(im, layer, x, y):
    """Blend layer onto im at any position, also between pixels and partly outside."""
    fx, fy = x - math.floor(x), y - math.floor(y)
    if 0.03 < fx < 0.97 or 0.03 < fy < 0.97:       # slow movement would jerk in whole pixels
        x, y = math.floor(x), math.floor(y)
        layer = nudged(layer, fx, fy)
    x, y = round(x), round(y)
    l, t = max(0, -x), max(0, -y)
    r, b = min(layer.width, im.width - x), min(layer.height, im.height - y)
    if r > l and b > t:
        im.alpha_composite(layer, (x + l, y + t), (l, t, r, b))


def nudged(im, fx, fy):
    """Move by a part of a pixel."""
    return im.convert("RGBa").transform((im.width + 1, im.height + 1), Image.AFFINE,
                                        (1, 0, -fx, 0, 1, -fy), Image.BILINEAR).convert("RGBA")


def faded(im, k):
    if k >= 0.999:
        return im
    im = im.copy()
    im.putalpha(im.getchannel("A").point([int(v * max(0, k)) for v in range(256)]))
    return im


def scaled(im, s):
    """Scale around the middle on the same canvas, in steps finer than a pixel."""
    cx, cy = im.width / 2, im.height / 2
    # premultiplied, or the transparent surroundings would darken the edges
    return im.convert("RGBa").transform(im.size, Image.AFFINE, (1 / s, 0, cx - cx / s, 0, 1 / s, cy - cy / s),
                                        Image.BICUBIC).convert("RGBA")


@functools.lru_cache(256)
def dot(r, soft, alpha, tint=(255, 255, 255)):
    n = 2 * r + 1
    a = Image.new("L", (n, n))
    a.putdata([int(alpha * max(0, min(1, (1 - math.hypot(x - r, y - r) / (r + 0.5)) * soft)))
               for y in range(n) for x in range(n)])
    im = Image.new("RGBA", (n, n), tint + (0,))
    im.putalpha(a)
    return im


@functools.lru_cache(4096)
def dot_at(fx, fy, *look):
    return nudged(dot(*look), fx / 4, fy / 4)


def put_dot(im, x, y, k, *look):
    """A dot around x, y, placed to a quarter of a pixel."""
    x, y = round((x - look[0]) * 4), round((y - look[0]) * 4)
    put(im, faded(dot_at(x % 4, y % 4, *look), k), x // 4, y // 4)


@functools.lru_cache(8)
def specks(kind):
    """Fixed random numbers, so that every page and every loop looks the same."""
    r = random.Random(7)
    n = {"snow": 90, "lights": 22, "stars": 80}[kind]
    return [tuple(r.random() for _ in range(5)) for _ in range(n)]


def particles(im, kind, u, seconds, tint):
    """u is the position in the loop, 0 to 1."""
    turn = 2 * math.pi
    for a, b, c, d, e in specks(kind):
        if kind == "snow":
            r = 1 + int(c * 4)
            laps = max(1, round(seconds / (12 - 5 * c)))
            y = ((b + u * laps) % 1) * (H + 20) - 10
            x = a * W + 14 * math.sin(turn * (u * laps + d))
            put_dot(im, x, y, 1, r, 1.6, 130 + int(110 * e))
        elif kind == "lights":
            r = 14 + int(c * 5) * 9
            laps = max(1, round(seconds / 14))
            v = (b + u * laps) % 1
            y = H + r - v * (H + 2 * r)
            x = a * W + 30 * math.sin(turn * (u * laps + d))
            put_dot(im, x, y, math.sin(math.pi * v), r, 1.3, int(40 + 60 * e), tint)
        else:
            r = 1 + int(c * 2.5)
            laps = max(1, round(seconds / (2 + 4 * d)))
            k = 0.5 + 0.5 * math.sin(turn * (u * laps + e))
            put(im, faded(dot(r, 1.6, 255), (40 + 215 * k) / 255), round(a * W - r), round(b * H * 0.8 - r))


# ---------------------------------------------------------------- one page
class Page:
    """Draws any moment of a page with one button highlighted.

    back: a still picture to use instead of the page's own background.
    clear: leave the background out, for drawing on top of a video.
    """

    def __init__(self, menu, sel, ms, back=None, clear=False):
        self.m, self.sel, self.T = menu, sel, ms / 1000
        self.kind = menu.get("bg_move") or ""
        self.glow = menu.get("glow") or ""
        self.tint = render.rgba(menu.get("accent", "#ffb347"))[:3]
        self.wide = None
        if clear:
            self.back = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        else:
            self.back = back or render.plain(menu)
            if self.kind in ("zoom", "drift") and menu.get("bg_image") and not back:
                try:
                    self.wide = render.picture(menu["bg_image"], W * 5 // 4, H * 5 // 4, True)
                except OSError:
                    pass
        self.layers = None    # the elements, made when they are needed
        self.parts = []       # (button id or "", picture, x, y) for the heading and every button
        for i in ([""] if menu.get("heading") else []) + [b["id"] for b in menu["buttons"]]:
            self.parts.append((i, *render.part(menu, sel, i)))
        self.by = render.made_with(menu)
        self.rest = self.by.copy() if self.by else Image.new("RGBA", (W, H), (0, 0, 0, 0))
        for i, im, x, y in self.parts:
            if i != sel or not i:
                put(self.rest, im, x, y)
        self.main = next((p for p in self.parts if p[0] and p[0] == sel), None)
        self.halo = self.edge = None
        if self.main and self.glow in ("glow", "shine"):
            _, im, _, _ = self.main
            self.edge = im.getchannel("A").point(lambda v: 255 if v > 120 else 0)
            if self.glow == "glow":
                from PIL import ImageFilter
                a = self.edge.filter(ImageFilter.GaussianBlur(9)).point(lambda v: min(255, int(v * 1.5)))
                self.halo = Image.new("RGBA", im.size, self.tint + (0,))
                self.halo.putalpha(a)

    def frame(self, t, enter=False, im=None):
        """The page t seconds into its loop. enter: it is just appearing. im: draw on this background."""
        im = self.elements(im, t, enter) if im else self.behind(t, enter)
        if enter and t < self.arrival():
            return self.arriving(im, t)
        im.alpha_composite(self.rest)
        if self.main:
            self.chosen(im, t, self.main[2], self.main[3])
        return im

    def arrival(self):
        """Seconds until everything has appeared."""
        ends = [WAIT + SECONDS[self.m.get("enter_speed") or ""]] if self.m.get("enter") else [0]
        return max(ends + [min(self.T - 0.2, WAIT + o.get("delay", 0) + OWN) for o in self.m["buttons"] + render.items(self.m) if o.get("appear")])

    def arriving(self, im, t):
        if self.by:
            im.alpha_composite(self.by)
        for n, part in enumerate(self.parts):
            self.arrive(im, part, n, t)
        return im

    def spot(self):
        """The chosen button with its effect: (pictures for one beat, x, y), or None."""
        if not self.main:
            return None
        _, pic, x, y = self.main
        out = []
        for i in range(round(self.beat() * 25) if self.glow else 1):
            im = Image.new("RGBA", pic.size, (0, 0, 0, 0))
            self.chosen(im, i / 25, 0, 0)
            out.append(im)
        return out, x, y

    def beat(self):
        """Seconds after which the chosen button's effect repeats. Fits into every loop length."""
        return 4 if self.glow == "shine" and self.T % 4 == 0 else 2

    def behind(self, t, enter=False):
        """The background with the texts, images, clips and shapes on it."""
        u = (t / self.T) % 1
        if self.wide:
            x, y, w, h = self.view(t)
            im = self.wide.resize((W, H), Image.BILINEAR, (x, y, x + w, y + h)).convert("RGBA")
        else:
            im = self.back.copy()
        self.elements(im, t, enter)
        if self.kind in ("snow", "lights", "stars"):
            particles(im, self.kind, u, self.T, self.tint)
        return im

    def elements(self, im, t, enter):
        if self.layers is None:
            self.layers = render.layers(self.m)
        for x in self.layers:
            if not isinstance(x, tuple):
                im.alpha_composite(x)
                continue
            o, got = x
            dx, dy, size, k = pose(o, t, self.T, enter)
            got = got or (render.item(o, t % self.T) if k else None)
            if not got or not k:
                continue
            pic, x, y = got
            if size != 1:                 # room to grow, then scale around the middle
                room = Image.new("RGBA", (pic.width + pic.width // 8 * 2, pic.height + pic.height // 8 * 2), (0, 0, 0, 0))
                room.paste(pic, (pic.width // 8, pic.height // 8))
                x, y, pic = x - pic.width // 8, y - pic.height // 8, scaled(room, size)
            put(im, faded(pic, k), x + dx, y + dy)
        return im

    def view(self, t):
        """The part (x, y, w, h) of the wide picture that zoom and drift show."""
        u, turn = (t / self.T) % 1, 2 * math.pi
        k = 1.04 if self.kind == "drift" else 1.09 - 0.08 * math.cos(turn * u)
        w, h = self.wide.width / k, self.wide.height / k
        fx = 0.5 + (0.5 * math.sin(turn * u) if self.kind == "drift" else 0)
        fy = 0.5 + (0.4 * math.cos(turn * u) if self.kind == "drift" else 0)
        return (self.wide.width - w) * fx, (self.wide.height - h) * fy, w, h

    def arrive(self, im, part, n, t):
        i, pic, x, y = part
        own = next((b for b in self.m["buttons"] if i and b["id"] == i and b.get("appear")), None)
        if own or not self.m.get("enter"):
            dx, dy, size, q = pose(own or {}, t, self.T, True)
            if q and part is self.main:
                self.chosen(im, t, x + dx, y + dy, q, size)
            elif q:
                put(im, faded(scaled(pic, size) if size != 1 else pic, q), x + dx, y + dy)
            return
        kind, total = self.m["enter"], SECONDS[self.m.get("enter_speed") or ""]
        each = {"fade": 1, "one": 0.3}.get(kind, 0.6) * total
        gap = (total - each) / max(1, len(self.parts) - 1)
        p = max(0, min(1, (t - WAIT - n * gap) / each))
        if not p:
            return
        q = 1 - (1 - p) ** 3
        if kind == "rise":
            y += 46 * (1 - q)
        elif kind == "slide":
            x -= 260 * (1 - q)
        size = max(0.05, 1 + 2.2 * (p - 1) ** 3 + 1.2 * (p - 1) ** 2) if kind == "pop" else 1
        if part is self.main:
            self.chosen(im, t, x, y, q, size)      # its effect grows with it, so nothing jumps afterwards
        else:
            put(im, faded(scaled(pic, size) if size != 1 else pic, q), x, y)

    def chosen(self, im, t, x, y, k=1, size=1):
        """The chosen button. k: how far it has appeared, 0 to 1."""
        pic, every = self.main[1], self.beat()
        wave = 0.5 - 0.5 * math.cos(2 * math.pi * t / every)
        if self.glow == "pulse":
            size *= 1 + 0.05 * wave * k
        elif self.glow == "glow":
            put(im, faded(self.halo, wave * k), x, y)
        put(im, faded(scaled(pic, size) if size != 1 else pic, k), x, y)
        if self.glow == "shine":
            p = (t % every) / 0.9
            if p < 1:
                w, h = pic.size
                band = Image.new("L", (w, 1))
                mid = -40 + p * (w + 80)
                band.putdata([int(150 * k * max(0, 1 - abs(i - mid) / 34)) for i in range(w)])
                a = render.ImageChops.multiply(band.resize((w, h)), self.edge)
                light = Image.new("RGBA", (w, h), (255, 255, 255, 0))
                light.putalpha(a)
                put(im, light, x, y)
