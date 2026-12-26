"""Small helpers for everything that draws in the window."""
import time

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gdk, GLib, Graphene, Gtk

from . import render
from .render import H, W


def color(h, a=1.0):
    c = Gdk.RGBA()
    c.parse(h)
    c.alpha = a
    return c


def rect(x, y, w, h):
    return Graphene.Rect().init(x, y, w, h)


def texture(im):
    im = im.convert("RGBA")
    return Gdk.MemoryTexture.new(im.width, im.height, Gdk.MemoryFormat.R8G8B8A8,
                                 GLib.Bytes.new(im.tobytes()), im.width * 4)


class Pace:
    """Draws in step with the screen, but leaves out pictures if they take too long to draw."""

    def __init__(self):
        self.cost, self.skip = 0.008, 0

    def due(self):
        self.skip -= 1
        return self.skip < 0

    def __enter__(self):
        self.t = time.monotonic()

    def __exit__(self, *_):
        self.cost += 0.1 * (time.monotonic() - self.t - self.cost)
        self.skip = int(self.cost / 0.012)


def moment(film, t, enter):
    """A moment of an animated page, ready to show. The graphics card moves a zooming picture."""
    if not film.wide:
        return texture(film.frame(t, enter))
    if not hasattr(film, "wide_tex"):
        film.wide_tex = texture(film.wide)
    x, y, w, h = film.view(t)
    k, r = W / w, H / h
    s = Gtk.Snapshot()
    s.push_clip(rect(0, 0, W, H))
    s.append_texture(film.wide_tex, rect(-x * k, -y * r, film.wide.width * k, film.wide.height * r))
    s.append_texture(texture(film.frame(t, enter, render.Image.new("RGBA", (W, H), (0, 0, 0, 0)))), rect(0, 0, W, H))
    s.pop()
    return s.to_paintable(Graphene.Size().init(W, H))


def tool(icon, tip, fn, label=None, css=None):
    """A button for a tool bar."""
    b = Gtk.Button(tooltip_text=tip)
    b.set_child(Adw.ButtonContent(icon_name=icon, label=label)) if label else b.set_icon_name(icon)
    for c in css or []:
        b.add_css_class(c)
    b.connect("clicked", lambda *_: fn())
    return b


def bar():
    return Gtk.Box(spacing=6, margin_start=12, margin_end=12, margin_top=8, margin_bottom=8)
