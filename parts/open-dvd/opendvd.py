"""Clones the menus of a DVD into a project: pages, buttons where the disc has them, links, music, and the videos without loss."""
import array
import json
import os
import re
import shutil
import subprocess
import tempfile
import uuid

from . import host
from .dvdvm import MAIN, SETMENU, STOP, TITLE, Dvd, DvdError, Machine, State, SEC, u16, u32

CLK = 90000
MAX_BUTTONS, MAX_PAGES = 18, 200
W, H = 1024, 576
THREE = {"en": "eng", "de": "deu", "af": "afr", "fr": "fra", "es": "spa", "it": "ita", "nl": "nld", "pt": "por", "da": "dan", "sv": "swe",
         "no": "nor", "fi": "fin", "pl": "pol", "cs": "ces", "hu": "hun", "ro": "ron", "ru": "rus", "uk": "ukr", "el": "ell", "tr": "tur",
         "he": "heb", "iw": "heb", "ar": "ara", "ja": "jpn", "ko": "kor", "zh": "zho", "hi": "hin", "th": "tha", "is": "isl", "hr": "hrv",
         "sk": "slk", "sl": "slv", "bg": "bul", "et": "est", "lv": "lav", "lt": "lit", "sr": "srp"}
PROTECTED = "This disc is copy-protected. The app does not remove copy protection, so it can only open unprotected DVDs, such as your own."


def new_id():
    return uuid.uuid4().hex[:8]


def locked(s):
    return s[17] in (0xBD, 0xC0, 0xC1, 0xE0) and s[20] >> 6 == 2 and s[20] & 0x30


def is_nav(s):
    return s[17] == 0xBB and s[38:42] == b"\0\0\1\xbf"


class Page:
    """A menu page: its buttons, and the sectors that show it."""

    def __init__(self, key, buttons, pgc, cell, area, look, first, hues):
        self.key, self.buttons, self.pgc, self.cell, self.area, self.look, self.first, self.hues = key, buttons, pgc, cell, area, look, first, hues
        self.id, self.targets, self.timeout, self.kind = new_id(), [], None, pgc.entry & 15 if pgc.entry & 0x80 else 0


class Reader:
    def __init__(self, path):
        self.dvd = Dvd(path)
        self.found = {}                                   # cells that were searched for buttons
        self.machine = Machine(self.dvd, lambda *k: self.buttons(k) is not None)
        self.pages, self.titles, self.notes = {}, {}, set()

    def place(self, where, n):
        s = self.dvd.sets.get(n)
        return (self.dvd.area, self.dvd.look, self.dvd.menus) if where == MAIN else (s.menu_area, s.menu_look, s.menus) if where == SETMENU \
            else (s.area, s.look, s.titles)

    def buttons(self, key):
        """The Page of a cell, or None if it has no buttons."""
        if key not in self.found:
            self.found[key] = None
            where, n, pgc, cell = key
            area, look, table = self.place(where, n)
            p = table[pgc - 1]
            c = p.cells[cell - 1]
            for at, s in area.chunks(c.first, c.last):
                if not is_nav(s):
                    if locked(s):
                        raise DvdError(PROTECTED)
                    continue
                if s[45 + 96 + 1] & 3 and s[45 + 96 + 17] & 63:
                    b = s[45 + 96:45 + 96 + 694]
                    groups = max(1, b[14] >> 4 & 3)
                    count = min(b[17] & 63, 36 // groups)
                    got = []
                    for i in range(count):
                        x = b[46 + 18 * i:64 + 18 * i]
                        a, z = int.from_bytes(x[:3], "big"), int.from_bytes(x[3:6], "big")
                        got.append((a >> 12 & 1023, z >> 12 & 1023, (a & 1023) + 1, (z & 1023) + 1, int.from_bytes(x[10:18], "big"), a >> 22 & 3))
                    hues = [u32(b, 22 + 8 * i) for i in range(3)]
                    self.found[key] = Page(key, got, p, c, area, look, at, hues)
                    break
        return self.found[key]

    # ---- the whole flow, found by pressing every button
    def explore(self):
        d = self.dvd
        st = State()
        first = self.machine.go(("first",), st) if d.start else STOP
        if first == STOP and d.titles:
            st = State()
            first = self.machine.go(("title", 1), st)
        self.first = self.visit(first, st)
        # menus that are only reachable with the remote control's menu keys
        for k in [t[1] for t in list(self.titles)]:
            if d.sets[k].menus:
                st = State()
                st.set, st.where, st.back = k, TITLE, (k, 1, 1)
                self.visit(self.machine.go(("set menu", k, 3), st), st)
        if d.menus:
            st = State()
            self.visit(self.machine.go(("main", 2), st), st)
        # videos no menu leads to
        for i in range(len(d.titles)):
            st = State()
            self.visit(self.machine.go(("title", i + 1), st), st)
        return self

    def visit(self, to, st):
        todo = [(to, st)]
        while todo:
            r, s = todo.pop(0)
            if r[0] == "page" and r[1] not in self.pages:
                if len(self.pages) >= MAX_PAGES:
                    self.notes.add(f"Only the first {MAX_PAGES} menu pages were taken over.")
                    continue
                g = self.pages[r[1]] = self.buttons(r[1])
                cell = r[1][3]
                for b in g.buttons:
                    q = s.copy()
                    before = q.s[1:3]
                    t = self.machine.press(b[4], q, cell)
                    if q.s[1:3] != before and t[0] != "title":
                        self.notes.add("Buttons that choose a sound or subtitle language lead to a page or movie, but no longer switch the language.")
                    g.targets.append(t)
                    todo.append((t, q))
                if g.pgc.still != 255 and g.cell.still != 255:
                    q = s.copy()
                    t = self.machine.after(q, cell)
                    if t != r and t != STOP:
                        g.timeout = t
                        todo.append((t, q))
            elif r[0] == "title" and r[1] not in self.titles:
                q = s.copy()
                t = self.machine.finish(q)
                self.titles[r[1]] = {"id": new_id(), "end": t}
                todo.append((t, q))
        return to

    def order(self):
        """The same video can be on the disc several times, for instance in a “play all” list."""
        same = {}
        for k, t in self.titles.items():
            p = self.pgc(k)
            t["cells"] = [c for c in p.cells if not c.flags >> 6 or c.flags >> 6 == 1]          # of several camera angles the first
            t["seconds"] = sum(c.time for c in t["cells"])
            t["sectors"] = sum(c.last - c.first + 1 for c in t["cells"])
            t["same"] = same.setdefault((k[1], tuple((c.first, c.last) for c in t["cells"])), k)
        kept = [k for k, t in self.titles.items() if t["same"] == k and t["sectors"]]
        longest = max((self.titles[k]["seconds"] for k in kept), default=0)
        name = re.sub(r"[_\s]+", " ", self.dvd.disc.label).strip().title() or "DVD"
        name = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "", name).strip(". ")[:60] or "DVD"
        self.name, movies, extras = name, 0, 0
        for k in kept:
            t = self.titles[k]
            if t["seconds"] >= max(60, longest * 0.6) or t["seconds"] == longest:
                movies += 1
                t["name"] = f"{name} {movies}"
            else:
                extras += 1
                t["name"] = f"Extra {extras}"
        if movies == 1:
            next(t for t in (self.titles[k] for k in kept) if t["name"].startswith(name))["name"] = name
        return kept

    def pgc(self, k):
        return self.dvd.sets[k[1]].titles[k[2] - 1]

    def check(self):
        """Look at a few places of every video for copy protection."""
        for k, t in self.titles.items():
            area = self.dvd.sets[k[1]].area
            for c in t["cells"][:: max(1, len(t["cells"]) // 6)]:
                if any(locked(s) for _, s in area.chunks(c.first, min(c.last, c.first + 60))):
                    raise DvdError(PROTECTED)


# ---------------------------------------------------------------- pictures of a page
def ffmpeg(args, data=None, stop=lambda: None):
    """Run FFmpeg; data: pieces to send to it. Returns what it printed."""
    kw = {"creationflags": subprocess.CREATE_NO_WINDOW} if host.WINDOWS else {}
    with tempfile.TemporaryFile() as err, tempfile.TemporaryFile() as out:
        p = subprocess.Popen(["ffmpeg", "-nostdin" if data is None else "-hide_banner", "-v", "error", "-y", *args], stderr=err, stdout=out,
                             stdin=subprocess.DEVNULL if data is None else subprocess.PIPE, **kw)
        try:
            if data is not None:
                try:
                    for piece in data:
                        p.stdin.write(piece)
                    p.stdin.close()
                except BrokenPipeError:
                    pass                                  # it stopped; its error text says why
            while True:
                try:
                    p.wait(0.2)
                    break
                except subprocess.TimeoutExpired:
                    stop()
        except BaseException:
            p.kill()
            p.wait()
            raise
        err.seek(0)
        out.seek(0)
        if p.returncode:
            raise DvdError((err.read().decode("utf-8", "replace").strip().splitlines() or ["FFmpeg could not read this part of the disc."])[-1])
        return out.read()


def screen(look, end=""):
    """Filter from the DVD's picture to the app's page; old 4:3 menus get a blurred copy at the sides."""
    if look.wide:
        return f"[0:v:0]scale={W}:{H}:flags=lanczos,setsar=1{end}[v]"
    return (f"[0:v:0]split[a][b];[a]scale={W}:768,crop={W}:{H},gblur=24,lutyuv=y=val*0.55[c];"
            f"[b]scale=768:{H}:flags=lanczos[d];[c][d]overlay=128:0,setsar=1{end}[v]")


def lettering(page, sectors):
    """Some discs draw their menu text as a subtitle picture. Returns (x, y, w, h, RGBA bytes) or None."""
    ctl = page.pgc.subs[0]
    want = 0x20 | (ctl[1] if page.look.wide else ctl[0]) & 31
    data = b""
    for s in sectors:
        if s[17] == 0xBD:
            o = 23 + s[22]
            if s[o] == want:
                data += s[o + 1:20 + u16(s, 18)]
                if len(data) >= 4 and len(data) >= u16(data, 0):
                    break
    if len(data) < 8 or len(data) < u16(data, 0):
        return None
    o, hue, alpha, box, at = u16(data, 2) + 4, 0x3210, 0, None, None
    while o < len(data) and data[o] != 0xFF:
        c = data[o]
        if c == 3:
            hue, o = u16(data, o + 1), o + 3
        elif c == 4:
            alpha, o = u16(data, o + 1), o + 3
        elif c == 5:
            a, z = int.from_bytes(data[o + 1:o + 4], "big"), int.from_bytes(data[o + 4:o + 7], "big")
            box, o = (a >> 12, z >> 12, (a & 4095) + 1, (z & 4095) + 1), o + 7
        elif c == 6:
            at, o = (u16(data, o + 1), u16(data, o + 3)), o + 5
        elif c < 3:
            o += 1
        else:
            break
    if not alpha or not box or not at:
        return None
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    if w <= 0 or h <= 0 or w > 720 or h > 576:
        return None
    dots = [bytes((*page.pgc.palette[hue >> 4 * i & 15], (alpha >> 4 * i & 15) * 17)) for i in range(4)]
    rows = [None] * h
    for field in (0, 1):
        n = at[field] * 2
        nib = lambda: data[n >> 1] >> (0 if n & 1 else 4) & 15 if n >> 1 < len(data) else 0
        for y in range(field, h, 2):
            x, row = 0, []
            while x < w:
                v = nib()
                n += 1
                for least in (4, 16, 64):
                    if v >= least:
                        break
                    v = v << 4 | nib()
                    n += 1
                run = min(v >> 2 or w - x, w - x)
                row.append(dots[v & 3] * run)
                x += run
            n += n & 1
            rows[y] = b"".join(row)
    return x0, y0, w, h, b"".join(rows)


def accent(page):
    """The colour the disc uses for its chosen button."""
    word = page.hues[max(0, page.buttons[0][5] - 1)]
    best = max((1, 2, 3, 0), key=lambda i: word >> 4 * i & 15)
    c = page.pgc.palette[word >> 16 + 4 * best & 15]
    return "#%02x%02x%02x" % c if word & 0xFFFF and max(c) > 70 else "#ffb347"


def render(page, folder, name, stop, full=True):
    """Save the page as a picture, and as a clip and music if it moves or plays something. Returns those fields of the menu."""
    vob, png = os.path.join(folder, name + ".vob"), os.path.join(folder, name + ".png")
    out, extra = {}, []
    try:
        with open(vob, "wb") as f:
            for i, (_, s) in enumerate(page.area.chunks(page.first, page.cell.last if full else min(page.cell.last, page.first + 700))):
                f.write(s)
                if i < 4000:
                    extra.append(s)
                elif i % 4096 == 0:
                    stop()
        ink = lettering(page, extra)
        add, tail = [], ""
        if ink:
            x, y, w, h, px = ink
            raw = vob + ".rgba"
            with open(raw, "wb") as f:
                f.write(px)
            left, k = (0, W / 720) if page.look.wide else (128, 768 / 720)
            add = ["-f", "rawvideo", "-pix_fmt", "rgba", "-s", f"{w}x{h}", "-i", raw]
            tail = f"[p];[1:v]scale={max(1, round(w * k))}:{max(1, round(h * H / page.look.h))}[t];[p][t]overlay={round(left + x * k)}:{round(y * H / page.look.h)}"
        fast = ["-probesize", "20M", "-analyzeduration", "20M", "-fflags", "+genpts"]
        ffmpeg([*fast, "-i", vob, *add, "-filter_complex", screen(page.look, tail), "-map", "[v]", "-frames:v", "1", "-update", "1", png], stop=stop)
        out["bg_image"] = png
        if not full:
            return out
        # does the picture move? small grey pictures, two a second, tell
        n = 256 * 144
        small = ffmpeg([*fast, "-i", vob, "-an", "-vf", "fps=2,scale=256:144,format=gray", "-frames:v", "24", "-f", "rawvideo", "pipe:1"], stop=stop)
        shots = [small[i:i + n] for i in range(0, len(small) - n + 1, n)]
        moves = any(sum(abs(a - b) > 14 for a, b in zip(shots[0], s)) > 4 for s in shots[1:])
        long = page.cell.time
        if moves and long >= 1:
            clip = os.path.join(folder, name + ".mkv")
            ffmpeg([*fast, "-i", vob, *add, "-filter_complex", screen(page.look, tail), "-map", "[v]", "-t", "120",
                    "-c:v", "mpeg2video", "-q:v", "2", "-g", "12", clip], stop=stop)
            out["bg_video"] = clip
        level = 0
        try:
            pcm = array.array("h", ffmpeg([*fast, "-i", vob, "-map", "0:a:0", "-ac", "1", "-ar", "8000", "-t", "120", "-f", "s16le", "pipe:1"], stop=stop))
            level = max((abs(v) for v in pcm), default=0)
        except DvdError:
            pass                                          # a page without sound
        if level > 60:
            out["music"] = os.path.join(folder, name + ".flac")
            ffmpeg([*fast, "-i", vob, "-map", "0:a:0", "-ac", "2", "-c:a", "flac", out["music"]], stop=stop)
        if moves or level > 60:
            out["loop"] = max(4, min(120, round(long)))
        return out
    finally:
        for f in (vob, vob + ".rgba"):
            if os.path.exists(f):
                os.remove(f)


# ---------------------------------------------------------------- videos
def stamp(b, o):
    return (b[o] >> 1 & 7) << 30 | b[o + 1] << 22 | b[o + 2] >> 1 << 15 | b[o + 3] << 7 | b[o + 4] >> 1


def put_stamp(b, o, v):
    v = max(0, v)
    b[o:o + 5] = bytes([b[o] & 0xF0 | v >> 29 & 14 | 1, v >> 22 & 255, v >> 14 & 254 | 1, v >> 7 & 255, v << 1 & 254 | 1])


class Film:
    """The sectors of a video in playing order, with one clock that runs through from 0."""

    def __init__(self, reader, key):
        self.t, self.pgc, self.set = reader.titles[key], reader.pgc(key), reader.dvd.sets[key[1]]

    def scan(self, folder, name, tick):
        """First pass: where the clock jumps, which sound there is, and the picture subtitles as .idx and .sub files."""
        self.shift, self.starts, total, shift, last = {}, [], CLK // 2, 0, None
        self.sound, subs, seen = {}, {}, 0
        chans = {}
        for i, c in enumerate(self.t["cells"]):
            first, mine = True, True
            for at, s in self.set.area.chunks(c.first, c.last):
                if seen % 2048 == 0:
                    tick(seen)
                seen += 1
                kind = s[17]
                if is_nav(s):
                    mine = not c.vob or (u16(s, 1031 + 24), s[1031 + 27]) == (c.vob, c.id)
                    if mine:
                        a, z = u32(s, 45 + 12), u32(s, 45 + 16)
                        if last is None or abs(a - last) > 45:
                            shift = total - a
                        self.shift[at] = shift
                        if first:
                            self.starts.append((i, a + shift - CLK // 2))
                            first = False
                        last, total = z, z + shift
                    else:
                        self.shift[at] = None
                elif mine:
                    if locked(s):
                        raise DvdError(PROTECTED)
                    if kind == 0xBD:
                        o = 23 + s[22]
                        ch = s[o]
                        if ch & 0xE0 == 0x20:
                            f = subs.get(ch)
                            if not f:
                                f = subs[ch] = [open(os.path.join(folder, f"{name}-{ch:02x}.sub"), "wb"), []]
                            if s[21] & 0x80:
                                f[1].append((stamp(s, 23) + shift - CLK // 2, f[0].tell()))
                            f[0].write(s)
                        elif ch >= 0x80:
                            self.sound.setdefault(ch, seen)
                    elif 0xC0 <= kind < 0xC8:
                        self.sound.setdefault(kind, seen)
        self.length = (total - CLK // 2) / CLK
        self.subs = []
        size = f"720x{self.set.look.h}"
        for i, ctl in enumerate(self.pgc.subs):                       # in the disc's order, with their languages
            if ctl[0] & 0x80:
                ch = 0x20 | (ctl[1] if self.set.look.wide else ctl[0]) & 31
                if ch in subs and not any(ch == x[0] for x in self.subs):
                    self.subs.append((ch, self.set.subs[i] if i < len(self.set.subs) else ""))
        for ch, (f, marks) in subs.items():
            f.close()
            with open(f.name[:-4] + ".idx", "w", encoding="ascii", newline="\n") as x:
                x.write(f"# VobSub index file, v7 (do not modify this line!)\nsize: {size}\npalette: "
                        + ", ".join("%02x%02x%02x" % c for c in self.pgc.palette) + "\nid: en, index: 0\n")
                for p, at in marks:
                    ms = max(0, p * 1000 // CLK)
                    x.write("timestamp: %02d:%02d:%02d:%03d, filepos: %09x\n" % (ms // 3600000, ms // 60000 % 60, ms // 1000 % 60, ms % 1000, at))
        self.files = {ch: f.name[:-4] + ".idx" for ch, (f, marks) in subs.items()}
        # sound tracks in the disc's order: (number in the stream, language, has to be converted)
        self.tracks = []
        base = {0: 0x80, 2: 0xC0, 3: 0xC0, 4: 0xA0, 6: 0x88}
        for i, ctl in enumerate(self.pgc.audio):
            if ctl & 0x80 and i < len(self.set.audio):
                form, lang = self.set.audio[i]
                ch = base.get(form, 0x80) + (ctl & 7)
                if ch in self.sound and not any(ch == x[0] for x in self.tracks):
                    self.tracks.append((ch, lang, form == 4))

    def pieces(self, tick):
        shift, seen = 0, 0
        for c in self.t["cells"]:
            out = bytearray()
            for at, s in self.set.area.chunks(c.first, c.last):
                if is_nav(s):
                    shift = self.shift.get(at)
                elif shift is not None and not (s[17] == 0xBD and s[23 + s[22]] & 0xE0 == 0x20):
                    if shift and s[17] in (0xBD, 0xC0, 0xC1, 0xC2, 0xC3, 0xC4, 0xC5, 0xC6, 0xC7, 0xE0) and s[21] & 0xC0:
                        s = bytearray(s)
                        put_stamp(s, 23, stamp(s, 23) + shift)
                        if s[21] & 0x40:
                            put_stamp(s, 28, stamp(s, 28) + shift)
                    out += s
                seen += 1
                if len(out) >= 1 << 20:
                    tick(seen)
                    yield out
                    out = bytearray()
            yield out

    def chapters(self):
        """Milliseconds where the programs start."""
        cells = [c for c in self.pgc.cells]
        when = {cells.index(self.t["cells"][i]) + 1: a * 1000 // CLK for i, a in self.starts}
        return [max(0, next((when[k] for k in range(p, len(cells) + 1) if k in when), 0)) for p in self.pgc.programs]

    def save(self, path, title, tick):
        """Second pass: into an MKV, without converting picture or sound."""
        marks = self.chapters()
        meta = path + ".txt"
        with open(meta, "w", encoding="utf-8", newline="\n") as f:
            f.write(";FFMETADATA1\ntitle=" + re.sub(r"([=;#\\])", r"\\\1", title) + "\n")
            if len(marks) > 1:
                for i, (a, z) in enumerate(zip(marks, marks[1:] + [int(self.length * 1000)]), 1):
                    f.write(f"[CHAPTER]\nTIMEBASE=1/1000\nSTART={a}\nEND={max(a + 1, z)}\ntitle=Chapter {i}\n")
        cmd = ["-fflags", "+genpts", "-probesize", "80M", "-analyzeduration", "80M", "-f", "mpeg", "-i", "pipe:0", "-i", meta]
        for ch, _ in self.subs:
            cmd += ["-i", self.files[ch]]
        cmd += ["-map_metadata", "1", "-map_chapters", "1", "-map", "0:v:0"]
        tags = []
        for i, (ch, lang, pcm) in enumerate(self.tracks):
            cmd += ["-map", f"0:i:{ch if ch < 0xC0 else 0x100 | ch}"]
            tags += [f"-c:a:{i}", "flac" if pcm else "copy", f"-metadata:s:a:{i}", f"language={THREE.get(lang, 'und')}"]
        for i, (ch, lang) in enumerate(self.subs):
            cmd += ["-map", f"{i + 2}:0"]
            tags += [f"-metadata:s:s:{i}", f"language={THREE.get(lang, 'und')}", f"-disposition:s:{i}", "0"]
        try:
            ffmpeg([*cmd, "-c", "copy", *tags, "-max_interleave_delta", "0", "-f", "matroska", path + ".part"], self.pieces(tick), lambda: tick(None))
            os.replace(path + ".part", path)
        finally:
            for f in [meta, path + ".part"] + [x[:-4] + e for x in self.files.values() for e in (".idx", ".sub")]:
                if os.path.exists(f):
                    os.remove(f)
        return marks if len(marks) > 1 else []


# ---------------------------------------------------------------- the project
def clock(s):
    return f"{int(s // 3600)}:{int(s // 60 % 60):02}:{int(s % 60):02}"


def names(reader, target):
    """Names for the pages: what the disc says, else what is on them."""
    out, used = {}, {}
    for n, (k, g) in enumerate(reader.pages.items()):
        parts = [t for t in g.targets if t[0] == "title"]
        by_kind = {4: "Subtitles", 5: "Languages", 7: "Scenes"}.get(g.kind)
        base = "Main menu" if ("page", k) == reader.first or not n else by_kind or ("Scenes" if len(parts) >= 2 and sum(t[2] > 1 for t in parts) >= len(parts) / 2 else "Menu")
        used[base] = used.get(base, 0) + 1
        out[k] = base if used[base] == 1 else f"{base} {used[base]}"
    return out


def look(path, folder):
    """What is on the disc, with small pictures of its pages."""
    r = Reader(path).explore()
    kept = r.order()
    r.check()
    os.makedirs(folder, exist_ok=True)
    for f in os.listdir(folder):
        if f.startswith("page-"):
            os.remove(os.path.join(folder, f))
    title = names(r, None)
    pages, tag = [], new_id()
    for i, (k, g) in enumerate(list(r.pages.items())[:12]):
        try:
            pages.append({"name": title[k], "picture": render(g, folder, f"page-{tag}-{i}", lambda: None, False)["bg_image"], "buttons": len(g.buttons)})
        except DvdError:
            pages.append({"name": title[k], "picture": "", "buttons": len(g.buttons)})
    return {"name": r.name, "count": len(r.pages), "pages": pages,
            "titles": [{"id": "%d-%d" % k[1:], "name": r.titles[k]["name"], "time": clock(r.titles[k]["seconds"]),
                        "mb": r.titles[k]["sectors"] * SEC // 1000000, "chapters": len(r.pgc(k).programs)} for k in kept]}


def make(path, folder, skip, fresh, progress):
    """Write the videos, pictures and project into a new folder. progress(0 to 1, text) may raise to stop. Returns (project file, notes)."""
    progress(0, "Reading the disc")
    r = Reader(path).explore()
    kept = [k for k in r.order() if "%d-%d" % k[1:] not in skip]
    if not kept:
        raise DvdError("Choose at least one video.")
    need = sum(r.titles[k]["sectors"] for k in kept) * SEC * 1.03 + (200 << 20)
    if shutil.disk_usage(folder).free < need:
        raise DvdError(f"Not enough free disk space. This needs about {need / 1e9:.1f} GB.")
    dest, n = os.path.join(folder, r.name), 1
    while os.path.exists(dest):
        n += 1
        dest = os.path.join(folder, f"{r.name} {n}")
    os.makedirs(os.path.join(dest, "Menu files"))
    art = os.path.join(dest, "Menu files")
    ok = False
    try:
        titles, menus, name = {}, {}, names(r, None)
        # ---- pages
        for i, (k, g) in enumerate(r.pages.items()):
            at = 0.12 * i / len(r.pages)
            progress(at, f"Copying “{name[k]}”")
            files = {}
            try:
                files = render(g, art, f"Page {i + 1}", lambda: progress(at, f"Copying “{name[k]}”"))
            except DvdError:
                r.notes.add(f"The picture of “{name[k]}” could not be read.")
            menus[k] = {"id": g.id, "name": name[k], "heading": "", "bg_color": "#1b2540", "accent": accent(g), "loop": 8, "buttons": [], **files}
        # ---- videos
        whole, done = sum(r.titles[k]["sectors"] for k in kept), 0
        for i, k in enumerate(kept):
            t, film = r.titles[k], Film(r, k)
            says = f"Copying “{t['name']}”"
            tick = lambda part: lambda n, last=[0]: (last.__setitem__(0, last[0] if n is None else n),
                                                     progress(0.12 + 0.86 * (done + (0.35 * last[0] if not part else 0.35 * t["sectors"] + 0.65 * last[0])) / whole, says))
            film.scan(art, f"subtitle {i}", tick(0))
            f = os.path.join(dest, t["name"] + ".mkv")
            marks = film.save(f, t["name"], tick(1))
            done += t["sectors"]
            dur = int(film.length * 1000)

            def still(ms, n):
                p = os.path.join(art, f"Video {i + 1} {n}.jpg")
                try:
                    ffmpeg(["-ss", f"{max(0, min(ms, dur - 1000)) / 1000:.3f}", "-i", f, "-frames:v", "1", "-vf", "scale=iw*sar:ih,scale=640:-2,setsar=1", "-update", "1", p])
                except DvdError:
                    pass
                return p if os.path.exists(p) else None
            titles[k] = {"id": t["id"], "name": t["name"], "path": f, "duration": dur, "size": f"720×{film.set.look.h}",
                         "chapters": [{"name": f"Chapter {n}", "start": a, "thumb": still(a + 2000, f"chapter {n}")} for n, a in enumerate(marks, 1)],
                         "thumb": still(dur // 5, "still"), "end": None}
            if film.subs:
                r.notes.add("The disc's subtitles are pictures. They are in the videos and in an exported MKV, but a new DVD needs them as text files.")
        # ---- links
        progress(0.98, "Linking the buttons")

        def target(to):
            for _ in range(20):
                if to[0] != "title":
                    break
                k = r.titles[to[1]]["same"] if to[1] in r.titles else to[1]
                if k in titles:
                    n = len(titles[k]["chapters"])
                    return {"type": "title", "id": titles[k]["id"], "chapter": max(0, min(to[2] - 1, n - 1))}
                if to[1] not in r.titles:
                    return {"type": "stop"}
                to = r.titles[to[1]]["end"]                    # a video that was left out: go on with what follows it
            return {"type": "menu", "id": menus[to[1]]["id"]} if to[0] == "page" and to[1] in menus else {"type": "stop"}

        def label(to, here):
            if to["type"] == "stop":
                return "Exit"
            if to["type"] == "menu":
                m = next(m for m in menus.values() if m["id"] == to["id"])
                return "Here" if m is here else m["name"]
            t = next(t for t in titles.values() if t["id"] == to["id"])
            return t["chapters"][to["chapter"]]["name"] if to["chapter"] else f"Play {t['name']}" if len(t["name"]) < 20 else "Play"

        for k, g in r.pages.items():
            m = menus[k]
            left, wide = (0, W / 720) if g.look.wide else (128, 768 / 720)
            if len(g.buttons) > MAX_BUTTONS:
                r.notes.add(f"“{m['name']}” has {len(g.buttons)} buttons. Only the first {MAX_BUTTONS} were taken over.")
            for b, to in list(zip(g.buttons, g.targets))[:MAX_BUTTONS]:
                to = target(to)
                x, y = round(left + b[0] * wide), round(b[1] * H / g.look.h)
                w, h = max(12, round((b[2] - b[0]) * wide)), max(12, round((b[3] - b[1]) * H / g.look.h))
                x, y = min(x, W - w), min(y, H - h)
                new = {"id": new_id(), "label": label(to, m), "target": to, "x": x, "y": y, "w": w, "h": h, "size": max(12, min(28, round(h * 0.55)))}
                if fresh:
                    if to["type"] == "title" and w >= 90 and h >= 70:
                        t = next(t for t in titles.values() if t["id"] == to["id"])
                        new["thumb"] = t["chapters"][to["chapter"]]["thumb"] if t["chapters"] else t["thumb"]
                        if not new["thumb"]:
                            del new["thumb"]
                    elif h < 34:                                   # room for its new text
                        new["y"], new["h"] = max(0, y - (34 - h) // 2), 34
                        new["size"] = 18
                    if w < 110 and "thumb" not in new:
                        new["w"] = 110
                        new["x"] = max(0, min(W - 110, x - (110 - w) // 2))
                else:
                    new["clear"] = True
                m["buttons"].append(new)
            if g.timeout:
                m["timeout"] = target(g.timeout)
            if fresh:
                for x in ("bg_image", "bg_video"):
                    m.pop(x, None)
                m["heading"] = m["name"]
                m["heading_size"], m["heading_y"] = 40, 40
        for k, t in titles.items():
            t["end"] = target(r.titles[k]["end"])
        if not menus:
            r.notes.add("This disc has no menu pages. Its videos were copied; add a page in Menu design.")
        project = {"version": 1, "first": target(r.first), "titles": list(titles.values()), "menus": list(menus.values()), "pos": {}}
        if project["first"]["type"] == "stop":
            project["first"] = {"type": "menu", "id": next(iter(menus.values()))["id"]} if menus else {"type": "title", "id": next(iter(titles.values()))["id"], "chapter": 0}
        out = os.path.join(dest, r.name + ".menustudio")
        with open(out, "w", encoding="utf-8") as f:
            json.dump(project, f, ensure_ascii=False, indent=1)
        ok = True
        return out, sorted(r.notes)
    finally:
        if not ok:
            shutil.rmtree(dest, ignore_errors=True)            # a new folder of our own
