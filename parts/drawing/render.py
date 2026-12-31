"""Draws menu pages. The editor preview and the exported video share this."""
import atexit
import functools
import io
import math
import os
import tempfile
from PIL import Image, ImageChops, ImageDraw, ImageFont, ImageOps

from . import credit, host
from .host import font_file

W, H = 1024, 576      # VLC's button coordinates are 10 bit, so 1023 is the limit
SS = 2                # supersampling for smooth corners


@functools.lru_cache(256)
def font(family, bold, size):
    return ImageFont.truetype(font_file(family, bold), size)


def rgba(c, a=255):
    c = c.lstrip("#")
    return tuple(int(c[i:i + 2], 16) for i in (0, 2, 4)) + (a,)


@functools.lru_cache(64)
def picture(path, w, h, fit):
    im = Image.open(path)
    if im.mode.startswith("I"):           # 16 bits of grey
        im = im.convert("I").point(lambda v: v / 257).convert("L")
    im = ImageOps.exif_transpose(im).convert("RGB")
    return (ImageOps.fit if fit else ImageOps.contain)(im, (w, h), Image.LANCZOS)


# ---------------------------------------------------------------- text, images, clips and shapes
FPS = 25              # of the exported menu


@functools.lru_cache(4096)
def letter(f, c):
    return f.getlength(c)


def text_lines(s, f, w):
    """Breaks text into lines, exactly like the designer does."""
    out = []
    for para in s.split("\n"):
        line = None
        for word in para.split(" "):
            longer = word if line is None else line + " " + word
            if line is not None and line and sum(letter(f, c) for c in longer) > w:
                out.append(line)
                line = word
            else:
                line = longer
        out.append(line)
    return out


def rounded(im, radius):
    """Cuts the corners off."""
    if radius <= 0:
        return im
    m = Image.new("L", (im.width * SS, im.height * SS), 0)
    r = min(radius * SS, m.width / 2, m.height / 2)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, m.width - 1, m.height - 1), r, fill=255)
    im.putalpha(ImageChops.multiply(im.getchannel("A"), m.resize(im.size, Image.LANCZOS)))
    return im


TMP = None      # where an export puts its own files


@functools.lru_cache(None)
def film(path, start, length, w, h, count):
    """The first pictures of a clip, in a file: up to 8 seconds of them are too much for memory."""
    fd, f = tempfile.mkstemp(prefix="menu-clip-", dir=TMP)
    os.close(fd)
    atexit.register(lambda: os.path.exists(f) and os.remove(f))
    r = host.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-ss", f"{start:.2f}", "-t", f"{length:.2f}", "-i", path, "-an", "-vf",
              f"fps={FPS},scale={w}:{h}:force_original_aspect_ratio=increase,crop={w}:{h},format=rgba",
              "-frames:v", str(count), "-f", "rawvideo", f])
    if r.returncode:
        raise OSError(f"The clip {os.path.basename(path)} could not be read: " + (r.stderr.strip().splitlines() or ["ffmpeg failed"])[-1])
    return f, os.path.getsize(f) // (w * h * 4)


def items(menu):
    return menu.get("items") or []


def moving(menu):
    """Is there an element that keeps moving?"""
    return any(i["type"] == "clip" or i.get("move") for i in items(menu))


def item(i, t=0, only_first=False):
    """One element at a moment of the loop, as (picture, x, y), or None."""
    x, y, w, h = (round(i[k]) for k in "xywh")
    w, h = max(1, w), max(1, h)
    kind, radius = i["type"], i.get("radius", 0)
    if kind == "shape":
        return rounded(Image.new("RGBA", (w, h), rgba(i["color"], round(255 * i.get("opacity", 1)))), radius), x, y
    if kind == "text":
        size = i["size"]
        f = font("Lato", bool(i.get("bold")), size * SS)
        lines = text_lines(i["text"], f, w * SS)
        high = size * 1.25
        pad = 12 + max(0, math.ceil(max(map(f.getlength, lines)) / SS) - w)      # a long word sticks out of its box
        im = Image.new("RGBA", ((w + 2 * pad) * SS, round(high * len(lines) + 2 * pad) * SS))
        d = ImageDraw.Draw(im)
        for n, s in enumerate(lines):
            lx = (w * SS - f.getlength(s)) * {"center": 0.5, "right": 1}.get(i.get("align"), 0) + pad * SS
            ly = ((n + 0.5) * high + size * 0.355 + pad) * SS
            d.text((lx + size * 0.028 * SS, ly + size * 0.037 * SS), s, font=f, fill=(0, 0, 0, 168), anchor="ls")
            d.text((lx, ly), s, font=f, fill=rgba(i.get("color", "#ffffff")), anchor="ls")
        return im.resize((im.width // SS, im.height // SS), Image.LANCZOS), x - pad, y - pad
    if kind == "image" and i.get("path"):
        try:
            im = ImageOps.exif_transpose(Image.open(i["path"])).convert("RGBA")
        except OSError:
            return None
        return rounded(ImageOps.fit(im, (w, h), Image.LANCZOS), radius), x, y
    if kind == "clip" and i.get("path"):
        f, n = film(i["path"], i.get("start", 0), i.get("length", 8), w, h, 1 if only_first else round(i.get("length", 8) * FPS))
        if not n:
            return None
        with open(f, "rb") as r:                 # several pages may read it at the same time
            r.seek(int(t * FPS + 1e-6) % n * w * h * 4)
            return rounded(Image.frombytes("RGBA", (w, h), r.read(w * h * 4)), radius), x, y
    return None


def lay(im, got):
    """Puts an element onto the page; it may stick out."""
    if got:
        pic, x, y = got
        l, t = max(0, -x), max(0, -y)
        r, b = min(pic.width, im.width - x), min(pic.height, im.height - y)
        if r > l and b > t:
            im.alpha_composite(pic, (x + l, y + t), (l, t, r, b))


def layers(menu):
    """The elements, lowest first: neighbours that stand still as one picture, the others as (element, its picture)."""
    out, flat = [], None
    for i in items(menu):
        if i["type"] == "clip" or i.get("move") or i.get("appear"):
            if flat:
                out.append(flat)
            out.append((i, None if i["type"] == "clip" else item(i)))
            flat = None
        else:
            flat = flat or Image.new("RGBA", (W, H), (0, 0, 0, 0))
            lay(flat, item(i))
    return out + [flat] if flat else out


def background(menu):
    """The page without its heading and buttons, at the first moment."""
    im = plain(menu)
    for i in items(menu):
        lay(im, item(i, only_first=True))
    return im


def plain(menu):
    bg = menu.get("bg_image")
    if bg:
        try:
            return picture(bg, W, H, True).convert("RGBA")
        except OSError:
            pass
    # soft vertical gradient from the chosen colour
    r, g, b, _ = rgba(menu.get("bg_color", "#1b2540"))
    col = Image.new("RGB", (1, H))
    for y in range(H):
        k = 1.15 - 0.75 * y / H
        col.putpixel((0, y), tuple(min(255, int(v * k)) for v in (r, g, b)))
    return col.resize((W, H)).convert("RGBA")


def one_line(s):
    return " ".join(s.split())


def fit_text(d, text, fam, bold, size, maxw):
    text = one_line(text)
    while size > 10 and d.textlength(text, font(fam, bold, size)) > maxw:
        size -= 2
    return font(fam, bold, size)


def made_with(menu):
    """The small "Made with" line on the first page of an exported menu, in a corner that is free, or None."""
    if not menu.get("credit"):
        return None
    by = credit.read()
    if not by:
        raise host.Changed("This copy was changed. The real Video Menu Studio is free: " + credit.REAL)
    code, dot, gap = by["small"], menu["credit"], 10
    side = dot * (len(code) + 8)                 # with a white edge of four dots, which phones need
    small, big = font("Lato", False, 13 * SS), font("Lato", True, 16 * SS)
    wide = round(max(small.getlength(by["words"][0]), big.getlength(by["words"][1]) + 26 * SS) / SS) + gap + side
    spots = [(x, y, wide, side) for y in (H - 24 - side, 24) for x in (W - 36 - wide, 36)]
    size = menu.get("heading_size", 54)
    taken = [(b["x"], b["y"], b["w"], b["h"]) for b in menu["buttons"]] + [(i["x"], i["y"], i["w"], i["h"]) for i in items(menu)]
    taken += [(80, menu.get("heading_y", 70) - size / 2, W - 160, size)] if menu.get("heading") else []
    clear = lambda s: not any(s[0] < x + w and x < s[0] + s[2] and s[1] < y + h and y < s[1] + s[3] for x, y, w, h in taken)
    x, y = next((s for s in spots if clear(s)), spots[0])[:2]
    words = Image.new("RGBA", ((wide - side - gap) * SS, side * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(words)
    fg, right = menu.get("fg", "#ffffff"), words.width
    for text, f, at in ((by["words"][0], small, side * SS * 0.33), (by["words"][1], big, side * SS * 0.64)):
        d.text((right + 1, at + 2), text, font=f, fill=(0, 0, 0, 150), anchor="rm")
        d.text((right, at), text, font=f, fill=rgba(fg, 205), anchor="rm")
    icon = Image.open(io.BytesIO(credit.part_of_me("icon.png"))).convert("RGBA").resize((20 * SS, 20 * SS), Image.LANCZOS)
    words.alpha_composite(icon, (int(right - big.getlength(by["words"][1]) - 26 * SS), round(side * SS * 0.64) - 10 * SS))
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    im.alpha_composite(words.resize((words.width // SS, side), Image.LANCZOS), (x, y))
    tile = rounded(Image.new("RGBA", (side, side), (226, 228, 232, 255)), 6)
    d = ImageDraw.Draw(tile)
    for r, row in enumerate(code):
        for k, v in enumerate(row):
            if v == "1":
                d.rectangle((dot * (k + 4), dot * (r + 4), dot * (k + 5) - 1, dot * (r + 5) - 1), fill=(18, 18, 24, 255))
    im.alpha_composite(tile, (x + wide - side, y))
    return im


def signed(menus, first, dot=2):
    """The pages for an export: the first one says what made it. The project itself is not changed.

    dot: the size of the QR code's dots; a DVD has fewer pixels, so there phones need larger ones.
    """
    at = next((i for i, m in enumerate(menus) if m["id"] == first.get("id")), 0)
    return [dict(m, credit=dot) if i == at else m for i, m in enumerate(menus)]


def overlay(menu, selected=None, only=None, area=None):
    """Transparent W x H layer: heading and buttons, one of them highlighted.

    only: draw just one part, a button's id or "" for the heading.
    area: (x, y, w, h) to draw instead of the whole page.
    """
    ax, ay, aw, ah = area or (0, 0, W, H)
    im = Image.new("RGBA", (aw * SS, ah * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    fam = menu.get("font", "Lato")
    accent = menu.get("accent", "#ffb347")
    fg = menu.get("fg", "#ffffff")
    if menu.get("heading") and not only:
        f = fit_text(d, menu["heading"], fam, True, menu.get("heading_size", 54) * SS, (W - 80) * SS)
        x, y = (W // 2 - ax) * SS, (menu.get("heading_y", 70) - ay) * SS
        d.text((x + 3, y + 4), one_line(menu["heading"]), font=f, fill=(0, 0, 0, 170), anchor="mm")
        d.text((x, y), one_line(menu["heading"]), font=f, fill=rgba(fg), anchor="mm")
    for b in menu["buttons"]:
        if only is not None and b["id"] != only:
            continue
        on = b["id"] == selected
        x0, y0 = (b["x"] - ax) * SS, (b["y"] - ay) * SS
        x1, y1 = x0 + b["w"] * SS, y0 + b["h"] * SS
        thumb = b.get("thumb")
        rad = 10 * SS
        size = b.get("size", 28) * SS
        if b.get("clear"):                       # the page's picture shows it; only the choice is drawn
            if on:
                d.rounded_rectangle((x0, y0, x1, y1), 6 * SS, fill=rgba(accent, 46), outline=rgba(accent), width=4 * SS)
        elif thumb:
            cap = min(34 * SS, (y1 - y0) // 3)
            box = (int(x1 - x0), int(y1 - y0 - cap))
            try:
                t = picture(thumb, box[0], box[1], True)
                m = Image.new("L", box, 0)
                ImageDraw.Draw(m).rounded_rectangle((0, 0, box[0] - 1, box[1] - 1), rad, fill=255)
                im.paste(t, (int(x0), int(y0)), m)
            except OSError:
                d.rounded_rectangle((x0, y0, x1, y1 - cap), rad, fill=(0, 0, 0, 120))
            d.rounded_rectangle((x0, y0, x1, y1 - cap), rad,
                                outline=rgba(accent) if on else rgba(fg, 90),
                                width=(5 if on else 1) * SS)
            f = fit_text(d, b["label"], fam, on, min(size, 20 * SS), x1 - x0)
            d.text(((x0 + x1) / 2, y1 - cap / 2 + 2), one_line(b["label"]), font=f,
                   fill=rgba(accent if on else fg), anchor="mm")
        else:
            d.rounded_rectangle((x0, y0, x1, y1), rad,
                                fill=rgba(accent) if on else (0, 0, 0, 115),
                                outline=rgba(accent) if on else rgba(fg, 70), width=2 * SS)
            f = fit_text(d, b["label"], fam, True, size, x1 - x0 - 24 * SS)
            lum = sum(k * v for k, v in zip((.3, .59, .11), rgba(accent)))
            d.text(((x0 + x1) / 2, (y0 + y1) / 2), one_line(b["label"]), font=f,
                   fill=((20, 20, 20, 255) if lum > 120 else (255, 255, 255, 255)) if on else rgba(fg),
                   anchor="mm")
    im = im.resize((aw, ah), Image.LANCZOS)
    by = made_with(menu) if only is None and not area else None
    return Image.alpha_composite(by, im) if by else im


def part(menu, selected, i):
    """One button, or the heading if i is "", as (picture, x, y). Much quicker than a whole layer."""
    pad = 24
    if i:
        b = next(b for b in menu["buttons"] if b["id"] == i)
        area = (int(b["x"]) - pad, int(b["y"]) - pad, int(b["w"]) + 2 * pad, int(b["h"]) + 2 * pad)
    else:
        size = menu.get("heading_size", 54)
        area = (0, int(menu.get("heading_y", 70)) - size, W, 2 * size)
    return overlay(menu, selected, i, area), area[0], area[1]


def page(menu, selected=None, bg=None):
    if bg and items(menu):
        bg = bg.copy()
        for i in items(menu):
            lay(bg, item(i, only_first=True))
    return Image.alpha_composite(bg or background(menu), overlay(menu, selected)).convert("RGB")
