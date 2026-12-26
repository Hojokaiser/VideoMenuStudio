"""Pictures for DVD: text subtitles with their colours, and button highlights. 4 colours a picture, 16 a film."""
import collections
import re
import struct

from . import host, render
from .render import Image, ImageDraw, ImageFont

NO_FONT = {"ara", "heb", "jpn", "kor", "chi"}          # not in the packaged fonts
NAMES = {"white": "ffffff", "black": "000000", "red": "ff0000", "green": "00c000", "lime": "00ff00", "blue": "4080ff",
         "yellow": "ffff00", "cyan": "00ffff", "aqua": "00ffff", "magenta": "ff00ff", "fuchsia": "ff00ff",
         "orange": "ffa500", "gray": "a0a0a0", "grey": "a0a0a0", "silver": "c0c0c0", "pink": "ffc0cb"}
WHITE = (255, 255, 255)


def readable(c):
    """Dark letters with a dark outline cannot be read on a TV: make them lighter."""
    lum = 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2]
    k = max(0, (95 - lum) / 160) if lum < 95 else 0
    return tuple(round(v + (255 - v) * k) for v in c)


def colour(s):
    s = s.strip("\"' #").lower()
    s = NAMES.get(s, s)
    return tuple(bytes.fromhex(s[-6:])) if re.fullmatch(r"[0-9a-f]{6}([0-9a-f]{2})?", s) else WHITE


def parse(text):
    """SRT text -> [(start s, end s, [line: [(text, colour)]])], in order and never overlapping."""
    secs = lambda s: sum(float(x) * k for x, k in zip(reversed(s.replace(",", ".").split(":")), (1, 60, 3600)))
    out = []
    for m in re.finditer(r"^\s*([\d:]+[,.]\d+)\s*-->\s*([\d:]+[,.]\d+)[^\n]*\n(.*?)(?=\n\s*\n|\Z)", text, re.M | re.S):
        lines, now = [], [WHITE]
        for raw in m[3].split("\n"):
            runs = []
            for bit in re.split(r"(<[^>]*>|\{\\[^}]*\})", raw):
                tag = re.match(r"<\s*font[^>]*color\s*=\s*(\"[^\"]*\"|'[^']*'|[^\s>]+)", bit, re.I)
                if tag:
                    now.append(colour(tag[1]))
                elif re.match(r"<\s*/\s*font", bit, re.I):
                    now = now[:-1] or [WHITE]
                elif bit and not re.match(r"<[^>]*>|\{\\", bit):
                    runs.append((bit.replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">"), now[-1]))
            if "".join(t for t, _ in runs).strip():
                lines.append(runs)
        if lines:
            out.append([secs(m[1]), secs(m[2]), lines])
    out.sort(key=lambda c: c[0])
    merged = []
    for c in out:
        if merged and c[0] - merged[-1][0] < 0.2:       # shown together: one picture
            merged[-1][2] += c[2]
            merged[-1][1] = max(merged[-1][1], c[1])
            continue
        if merged:
            merged[-1][1] = min(merged[-1][1], c[0] - 0.05)
        merged.append(c)
    return [c for c in merged if c[1] - c[0] > 0.1]


def code(c):
    return "#%02x%02x%02x" % tuple(c)


def shown(c, picks):
    """The colour used for a colour of the file: the user's choice, or itself if it can be read on a TV."""
    p = (picks or {}).get(code(c))
    return tuple(bytes.fromhex(p[1:])) if p else readable(c)


def recolour(cues, picks):
    return [[a, z, [[(t, shown(c, picks)) for t, c in l] for l in lines]] for a, z, lines in cues]


def report(tracks, picks):
    """What happens to each colour: (list of rows, palette, captions with more than two colours)."""
    pal = palette([recolour(c, picks) for c in tracks])
    rows, crowded = {}, 0
    for cues in tracks:
        for _, _, lines in cues:
            here = {}
            for t, c in (r for l in lines for r in l):
                if t.strip():
                    here[c] = (here.get(c, "") + " " + t.strip()).strip()
            crowded += len({near(shown(c, picks), pal[2:]) for c in here}) > 2
            for c, t in here.items():
                r = rows.setdefault(c, {"from": c, "count": 0, "text": t})
                r["count"] += 1
                if len(r["text"]) < 12 < len(t):
                    r["text"] = t
    for c, r in rows.items():
        want = shown(c, picks)
        r["to"] = near(want, pal[2:])
        r["picked"] = code(c) in (picks or {})
        r["why"] = ("Shares a similar colour, because the disc has no room for more" if r["to"] != want else "Your choice" if r["picked"] else
                    "Made lighter, because it is too dark to read on a TV" if want != c else "Same colour")
    return sorted(rows.values(), key=lambda r: -r["count"]), pal, crowded


def sample(text, c, w=720, h=576):
    """A line of text as the disc will show it, on a transparent ground (picture as wide as on the TV)."""
    pal = [(0, 0, 0), (16, 16, 16), c] + [(0, 0, 0)] * 13
    px, hh, _, cols = caption([[(text, c)]], pal, pick_font([[0, 1, [[(text, c)]]]]), w, h)
    im = Image.frombytes("L", (w, hh), px)
    out = Image.new("RGBA", (w, hh))
    for v in (1, 2):
        out.paste(pal[cols[v]] + (255,), mask=im.point(lambda p, v=v: 255 if p == v else 0))
    return out.resize((1024, hh), Image.BILINEAR)


def near(c, among):
    return min(among, key=lambda o: 2 * (c[0] - o[0]) ** 2 + 4 * (c[1] - o[1]) ** 2 + 3 * (c[2] - o[2]) ** 2)


def palette(tracks):
    """The film's 16 colours: black, outline and the 14 used most."""
    n = collections.Counter({WHITE: 1})
    for cues in tracks:
        for _, _, lines in cues:
            for t, c in (r for l in lines for r in l):
                n[c] += len(t)
    pal = [(0, 0, 0), (16, 16, 16)]
    for c, _ in n.most_common():
        # nearly the same shade shares an entry
        if len(pal) < 16 and (len(pal) == 2 or sum(abs(a - b) for a, b in zip(c, near(c, pal[2:]))) > 24):
            pal.append(c)
    return pal + [(0, 0, 0)] * (16 - len(pal))


def ycc(c):
    r, g, b = c
    y = 16 + 0.257 * r + 0.504 * g + 0.098 * b
    return bytes([0, round(y), round(128 + 0.439 * r - 0.368 * g - 0.071 * b),
                  round(128 - 0.148 * r - 0.291 * g + 0.439 * b)])


RUN = re.compile(rb"(?s)(.)\1{0,254}")


def rle(row):
    n = []
    for m in RUN.finditer(row):
        r, c = m.end() - m.start(), row[m.start()]
        if r < 4:
            n.append(r << 2 | c)
        elif r < 16:
            n += [r >> 2, (r & 3) << 2 | c]
        elif r < 64:
            n += [0, r >> 2, (r & 3) << 2 | c]
        else:
            n += [0, r >> 6, r >> 2 & 15, (r & 3) << 2 | c]
    if len(n) & 1:
        n.append(0)
    return bytes(a << 4 | b for a, b in zip(n[::2], n[1::2]))


def picture(px, w, h, y0, colours, seconds=None, alpha=0xFFF0):
    """One DVD subpicture. px: a byte 0-3 per pixel. seconds None: stays, and only shows as a highlight."""
    rows = [rle(px[i * w:i * w + w]) for i in range(h)]
    top, bot = b"".join(rows[::2]), b"".join(rows[1::2])
    d = 4 + len(top) + len(bot)
    d += d & 1
    x1, y1 = w - 1, y0 + h - 1
    c = (colours[3] << 12 | colours[2] << 8 | colours[1] << 4 | colours[0]).to_bytes(2, "big")
    cmd = (b"\x03" + c + b"\x04" + alpha.to_bytes(2, "big")
           + bytes([5, 0, x1 >> 8, x1 & 255, y0 >> 4, (y0 & 15) << 4 | y1 >> 8, y1 & 255, 6])
           + struct.pack(">HH", 4, 4 + len(top)) + (b"\x01\xff" if seconds else b"\x00\xff"))
    if seconds:
        second = d + 4 + len(cmd) + (len(cmd) & 1)
        cmd += b"\xff" * (len(cmd) & 1)
        body = struct.pack(">HH", 0, second) + cmd + struct.pack(">HH", min(65535, int(seconds * 90000 / 1024)), second) + b"\x02\xff"
    else:
        body = struct.pack(">HH", 0, d) + cmd
    out = (top + bot).ljust(d - 4, b"\0") + body
    out += b"\xff" * (len(out) & 1)
    if len(out) + 4 > 53220:
        raise ValueError("subtitle picture is too large")
    return struct.pack(">HH", len(out) + 4, d) + out


def covers(font, text):
    gone = font.getmask("\uffff").getbbox(), bytes(font.getmask("\uffff"))
    return not any((font.getmask(c).getbbox(), bytes(font.getmask(c))) == gone for c in set(text) if not c.isspace() and c.isprintable())


def pick_font(cues):
    text = "".join(t for _, _, ls in cues for l in ls for t, _ in l)
    for fam in ("Lato", "DejaVu Sans"):
        if covers(ImageFont.truetype(host.font_file(fam, True), 30), text):
            return fam
    return "DejaVu Sans"


def caption(lines, pal, fam, w, h):
    """Draw one caption: (pixels, height, top line, its 4 palette numbers)."""
    size = round(h * 0.06)
    wide = 1024                                     # the TV stretches the 720 dots to this
    f = ImageFont.truetype(host.font_file(fam, True), size)
    rows = []
    for runs in lines:                              # break lines that are too long
        words = [(x, c) for t, c in runs for x in re.findall(r"\s+|[^\s]+", t)]
        row, used = [], 0
        for x, c in words:
            n = f.getlength(x)
            if row and used + n > wide - 130 and not x.isspace():
                rows.append(row)
                row, used = [], 0
            if row or not x.isspace():
                row.append((x, c))
                used += n
        if row:
            rows.append(row)
    rows = rows[:6]
    count = collections.Counter()
    for r in rows:
        for t, c in r:
            count[near(c, pal[2:])] += len(t.strip())
    two = [c for c, _ in count.most_common(2)]
    step = round(size * 1.25)
    hh = step * len(rows) + 12
    hh += hh & 1
    y0 = (h - round(h * 0.07) - hh) & ~1
    fill = [Image.new("L", (wide, hh)) for _ in two]
    edge = Image.new("L", (wide, hh))
    for i, r in enumerate(rows):
        x = (wide - sum(f.getlength(t) for t, _ in r)) / 2
        y = 6 + step * i + step / 2
        for t, c in r:
            ImageDraw.Draw(edge).text((x, y), t, font=f, fill=255, stroke_width=3, anchor="lm")
            ImageDraw.Draw(fill[two.index(near(near(c, pal[2:]), two))]).text((x, y), t, font=f, fill=255, anchor="lm")
            x += f.getlength(t)
    im = Image.new("L", (w, hh))
    for v, m in [(1, edge)] + [(2 + i, m) for i, m in enumerate(fill)]:
        im.paste(v, mask=m.resize((w, hh), Image.BOX).point(lambda p: 255 if p > 105 else 0))
    n = [pal.index(c, 2) for c in two]
    return im.tobytes(), hh, y0, [0, 1, n[0], n[-1]]


def save(path, pics, w, h, pal):
    """Write [(seconds, picture)] as path.idx and path.sub, which FFmpeg can read."""
    pos = 0
    idx = [f"# VobSub index file, v7 (do not modify this line!)\nsize: {w}x{h}\npalette: "
           + ", ".join("%02x%02x%02x" % c for c in pal) + "\nid: en, index: 0\n"]
    with open(path + ".sub", "wb") as out:
        for at, data in pics:
            ms, p = round(at * 1000), round(at * 90000)
            idx.append("timestamp: %02d:%02d:%02d:%03d, filepos: %09x\n" % (ms // 3600000, ms // 60000 % 60, ms // 1000 % 60, ms % 1000, pos))
            pts = bytes([0x21 | p >> 29 & 14, p >> 22 & 255, p >> 14 & 254 | 1, p >> 7 & 255, p << 1 & 254 | 1])
            while data:
                room = 2048 - 14 - 10 - len(pts)
                pes = bytes([0x81, 0x80 if pts else 0, len(pts)]) + pts + b"\x20" + data[:room]
                data, pts = data[room:], b""
                b = bytes.fromhex("000001ba44000400040101 89c3f8") + b"\0\0\1\xbd" + struct.pack(">H", len(pes)) + pes
                gap = 2048 - len(b)
                b += b"\0\0\1\xbe" + struct.pack(">H", gap - 6) + b"\xff" * (gap - 6) if gap >= 6 else b"\0" * gap
                out.write(b)
                pos += 2048
    with open(path + ".idx", "w", encoding="ascii", newline="\n") as f:
        f.write("".join(idx))
    return path + ".idx"


def track(cues, pal, w, h, speed=1.0):
    fam = pick_font(cues)
    out = []
    for a, z, lines in cues:
        px, hh, y0, cols = caption(lines, pal, fam, w, h)
        out.append((a / speed, picture(px, w, hh, y0, cols, (z - a) / speed)))
    return out


def highlight(menu, w, h):
    """The chosen look of every button in one picture, and the page's palette.

    Pixel 1 is the highlight colour, 2 the text on it, 3 a mix of both for smooth letters.
    """
    accent = render.rgba(menu.get("accent", "#ffb347"))[:3]
    text = (20, 20, 20) if sum(k * v for k, v in zip((.3, .59, .11), accent)) > 120 else WHITE
    mix = tuple((a + b) // 2 for a, b in zip(accent, text))
    out = bytearray(w * h)
    for b in menu["buttons"]:
        on, off = (render.overlay(menu, s, b["id"]).resize((w, h), Image.LANCZOS) for s in (b["id"], None))
        x0, y0, x1, y1 = box = area(b, w, h)
        a, z = on.crop(box).tobytes(), off.crop(box).tobytes()
        bw = x1 - x0
        span = sum((q - p) ** 2 for p, q in zip(accent, text))
        for i in range(0, len(a), 4):
            if a[i + 3] < 128:
                continue
            p = a[i:i + 3]
            if b.get("thumb"):
                same = max(abs(u - v) for u, v in zip(a[i:i + 4], z[i:i + 4])) < 24
                v = 0 if same or max(abs(u - v) for u, v in zip(p, accent)) > 70 else 1
            else:
                k = sum((u - q) * (t - q) for u, q, t in zip(p, accent, text)) / span
                v = 1 if k < 0.3 else 2 if k > 0.7 else 3
            if v:
                j = i // 4
                out[(y0 + j // bw) * w + x0 + j % bw] = v
    pal = [(0, 0, 0), accent, text, mix, WHITE] + [(0, 0, 0)] * 11
    return picture(bytes(out), w, h, 0, [0, 1, 2, 3], None, 0), pal


def area(b, w, h):
    """A button's place in DVD dots: even first line, so that both fields match."""
    x0, x1 = b["x"] * w // render.W, -(-(b["x"] + b["w"]) * w // render.W)
    y0, y1 = b["y"] * h // render.H & ~1, -(-(b["y"] + b["h"]) * h // render.H)
    return max(0, x0), max(0, y0), min(w, x1), min(h, y1 + (y1 & 1))
