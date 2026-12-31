"""Turns a project into a DVD-Video disc image (ISO) without any other DVD program.

FFmpeg makes the MPEG-2 video and AC-3 sound and packs them into 2 KiB sectors,
with an empty navigation sector before every group of pictures. This module
 * draws the menus and text subtitles as DVD pictures (dvdsubs.py),
 * fills in the navigation sectors: where to skip to, which buttons are where,
 * writes the IFO files: what is on the disc and what plays after what,
 * wraps everything in a disc file system (udf.py).
All menus live in the disc's main menu area (VMGM). Every video is a title set.
"""
import bisect
import json
import math
import os
import shutil
import struct
import subprocess
import tempfile
import threading

from . import dvdsubs, host, motion, render, rules, udf
from .rules import BuildError, check, run

SEC = 2048
CLK = 90000
DISCS = {"dvd5": ("4.7 GB (normal)", 2295104), "dvd9": ("8.5 GB (dual layer)", 4171712)}
SYSTEMS = {"pal": "PAL (Europe, Africa, Australia, most of Asia)", "ntsc": "NTSC (North America, Japan)"}
LANG = {"eng": "en", "ger": "de", "deu": "de", "afr": "af", "fre": "fr", "fra": "fr", "spa": "es", "ita": "it", "dut": "nl",
        "nld": "nl", "por": "pt", "dan": "da", "swe": "sv", "nor": "no", "nob": "no", "fin": "fi", "pol": "pl", "cze": "cs",
        "ces": "cs", "hun": "hu", "rum": "ro", "ron": "ro", "rus": "ru", "ukr": "uk", "gre": "el", "ell": "el", "tur": "tr",
        "heb": "he", "ara": "ar", "jpn": "ja", "kor": "ko", "chi": "zh", "zho": "zh", "hin": "hi", "tha": "th"}
TEXT = {"subrip", "srt", "ass", "ssa", "webvtt", "mov_text", "text"}
TV = 1 << 28                # sectors; the "tv" image is only played from a file, so no disc limits its size
LOWEST = 1300              # kbit/s; below this the picture falls apart
MAX_CHAPTERS, FILE = 99, 524272            # sectors in one VOB file, below 1 GiB


class System:
    def __init__(self, name):
        self.ntsc = name == "ntsc"
        self.h = 480 if self.ntsc else 576
        self.rate = "30000/1001" if self.ntsc else "25"
        self.fps = 30000 / 1001 if self.ntsc else 25
        self.whole = 30 if self.ntsc else 25
        self.frame = 3003 if self.ntsc else 3600             # in 1/90000 s
        self.attr = bytes([0x40 | (0 if self.ntsc else 1) << 4 | 3 << 2 | 2, 0])   # MPEG-2, 16:9, black bars on 4:3 TVs

    def time(self, ticks):
        """Ticks -> the four bytes of a DVD time."""
        n = round(ticks / self.frame)
        s, f = divmod(n, self.whole)
        bcd = lambda v: v // 10 << 4 | v % 10
        return bytes([bcd(min(99, s // 3600)), bcd(s // 60 % 60), bcd(s % 60), bcd(f) | (0xC0 if self.ntsc else 0x40)])


# ---------------------------------------------------------------- DVD machine commands
def jump_title(n):
    return bytes([0x30, 2, 0, 0, 0, n, 0, 0])


def jump_menu(n):
    return struct.pack(">BBHBBH", 0x30, 6, n, 0, 0xC0, 0)


def call_menu(n):
    return struct.pack(">BBHBBH", 0x30, 8, n, 1, 0xC0, 0)


def link_page(n):
    return struct.pack(">HIH", 0x2004, 0, n)


def link_cell(n):
    return struct.pack(">HIH", 0x2007, 0, n)


def remember(v):
    return struct.pack(">BBBBHH", 0x71, 0, 0, 0, v, 0)       # register 0 = v


def remember_and_link(v, n):
    return struct.pack(">BBBBHH", 0x71, 4, 0, 0, v, n)


def if_chapter(k):
    return struct.pack(">BBBBHH", 0x20, 0xA5, 0, 1, k, k)    # if register 1 = k, go to chapter k


COPY_01 = bytes([0x61, 0, 0, 1, 0, 0, 0, 0])                 # register 1 = register 0
EXIT = bytes([0x30, 1, 0, 0, 0, 0, 0, 0])
FIRST_BUTTON = bytes([0x56, 0, 0, 0, 4, 0, 0, 0])


def streams(audio, sub):
    return bytes([0x51, 0, 0, 0x80 | audio, 0x80 | sub, 0, 0, 0])


# ---------------------------------------------------------------- reading FFmpeg's sectors
class Unit:
    """One navigation sector and the pictures that follow it."""
    __slots__ = ("at", "end", "pts", "stop", "refs", "vob", "cell", "scr")


class Vob:
    """Copies FFmpeg's output into the image and notes what the navigation needs."""

    def __init__(self, system):
        self.sys, self.units, self.audio = system, [], {}

    def take(self, src, out, base, tick=None):
        """src: a stream of sectors. base: how many sectors of this area were written before."""
        n, tail, seen, unit, top = base, b"", 0, None, 0
        while True:
            chunk = src.read(SEC * 256)
            while chunk and len(chunk) % SEC:
                more = src.read(SEC - len(chunk) % SEC)
                if not more:
                    raise BuildError("The video ended in the middle of a sector.")
                chunk += more
            if not chunk:
                break
            for o in range(0, len(chunk), SEC):
                kind = chunk[o + 17]
                if kind == 0xBB:
                    if unit:
                        unit.end = n - 1
                    unit = Unit()
                    unit.at, unit.pts, unit.refs, unit.vob, unit.cell = n, None, [], 1, 1
                    s = chunk[o + 4:o + 9]
                    unit.scr = ((s[0] >> 3 & 7) << 30 | (s[0] & 3) << 28 | s[1] << 20 | (s[2] >> 3) << 15
                                | (s[2] & 3) << 13 | s[3] << 5 | s[4] >> 3)
                    self.units.append(unit)
                    tail, seen = b"", 0
                    if tick:
                        tick(top / CLK)
                elif kind == 0xE0 or kind == 0xBD:
                    head = 23 + chunk[o + 22]
                    pts = None
                    if chunk[o + 21] & 0x80:
                        p = chunk[o + 23:o + 28]
                        pts = (p[0] >> 1 & 7) << 30 | p[1] << 22 | (p[2] >> 1) << 15 | p[3] << 7 | p[4] >> 1
                    if kind == 0xBD:
                        if pts is not None and chunk[o + head] & 0xF8 == 0x80:
                            self.audio.setdefault(chunk[o + head] & 7, []).append((pts, n))
                    elif unit:
                        if pts is not None:
                            top = max(top, pts)
                            if unit.pts is None:
                                unit.pts = pts
                        if seen < 4:
                            # the unit's first three reference pictures end where the next picture starts
                            size = chunk[o + 18] << 8 | chunk[o + 19]
                            data = tail + chunk[o + head:o + 20 + size]
                            i = data.find(b"\0\0\1\0")
                            while 0 <= i < len(data) - 5:
                                if len(unit.refs) < seen:
                                    unit.refs.append(n)
                                if data[i + 5] >> 3 & 7 < 3:
                                    seen += 1
                                i = data.find(b"\0\0\1\0", i + 4)
                            tail = data[-5:] if i < 0 else data[i:]
                            if i < 0 and tail.startswith(b"\0\0\1\0"):
                                tail = tail[1:]
                n += 1
            out.write(chunk)
        if not unit:
            raise BuildError("FFmpeg made no video.")
        unit.end = n - 1
        self.close(top + self.sys.frame)
        return n - base

    def close(self, stop):
        us = self.units
        for i, u in enumerate(us):
            if u.pts is None:
                raise BuildError("A part of the video has no pictures.")
            u.stop = us[i + 1].pts if i + 1 < len(us) else stop
            while len(u.refs) < 3:
                u.refs.append(u.refs[-1] if u.refs else u.end)


STEPS = [240, 120, 60, 20, 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1]        # in half seconds


def fill(out, start, units, cells, system, audio=(), buttons=None):
    """Write the navigation sectors. start: the area's first sector in the image. cells: lists of units.

    buttons: {cell index: bytes of its button table}
    """
    for ci, cell in enumerate(cells):
        zero, ats = cell[0].pts, [u.at for u in cell]
        times = [u.pts for u in cell]
        for i, u in enumerate(cell):
            out.seek((start + u.at) * SEC)
            nav = bytearray(out.read(SEC))
            past = system.time(u.pts - zero)
            pci, dsi = 45, 1031
            struct.pack_into(">IHHIIII", nav, pci, u.at, 0, 0, 0, u.pts, u.stop, 0)
            nav[pci + 24:pci + 28] = past
            hl = buttons.get(ci) if buttons else None
            if hl:
                nav[pci + 96:pci + 96 + len(hl)] = hl
                struct.pack_into(">HIII", nav, pci + 96, 2 if i else 1, zero, 0xFFFFFFFF, 0xFFFFFFFF)
            struct.pack_into(">IIIIIIHBB", nav, dsi, u.scr, u.at, u.end - u.at, *(r - u.at for r in u.refs[:3]), u.vob, 0, u.cell)
            nav[dsi + 28:dsi + 32] = past
            struct.pack_into(">II", nav, dsi + 44, zero, cell[-1].stop)
            sri = [0x3FFFFFFF] * 42
            if i + 1 < len(cell):
                sri[0] = 0x80000000 | ats[i + 1] - u.at
                sri[20] = ats[i + 1] - u.at
            if i:
                sri[41] = 0x80000000 | u.at - ats[i - 1]
                sri[21] = u.at - ats[i - 1]
            for k, step in enumerate(STEPS):
                j = bisect.bisect_right(times, u.pts + step * CLK // 2) - 1
                if u.pts + step * CLK // 2 < cell[-1].stop and j > i:
                    sri[1 + k] = 0x80000000 | (0x40000000 if j - i > 1 else 0) | ats[j] - u.at
                j = bisect.bisect_right(times, u.pts - step * CLK // 2) - 1
                if j >= 0 and j < i:
                    sri[40 - k] = 0x80000000 | (0x40000000 if i - j > 1 else 0) | u.at - ats[j]
            struct.pack_into(">42I", nav, dsi + 234, *sri)
            for a, packs in enumerate(audio):
                j = max(0, bisect.bisect_right(packs, (u.pts, 1 << 40)) - 1)
                d = packs[j][1] - u.at if packs else 0
                struct.pack_into(">H", nav, dsi + 402 + 2 * a, min(d, 0x3FFE) if d > 0 else 0x8000 | min(-d, 0x3FFE))
            out.seek((start + u.at) * SEC)
            out.write(nav)


# ---------------------------------------------------------------- IFO tables
def sized(head, body):
    """A table whose third field is the position of its last byte."""
    return struct.pack(">HHI", head, 0, 8 + len(body) - 1) + body


def program(system, cells=(), pre=(), post=(), programs=(), pal=None, audio=0, subs=0):
    """A program chain (PGC). cells: [units]. programs: first cell of each, counted from 1."""
    total = sum(c[-1].stop - c[0].pts for c in cells)
    out = bytearray(236)
    struct.pack_into(">HBB", out, 0, 0, len(programs), len(cells))
    out[4:8] = system.time(total)
    for i in range(audio):
        out[12 + 2 * i] = 0x80 | i
    for i in range(subs):
        out[28 + 4 * i:32 + 4 * i] = bytes([0x80 | i, i, i, i])
    for i, c in enumerate(pal or ()):
        out[164 + 4 * i:168 + 4 * i] = dvdsubs.ycc(c)
    at = [0, 0, 0, 0]
    if pre or post:
        at[0] = len(out)
        n = len(pre) + len(post)
        if n > 128:
            raise BuildError("Too many commands on one page.")
        out += struct.pack(">HHHH", len(pre), len(post), 0, 8 + 8 * n - 1) + b"".join(pre) + b"".join(post)
    if cells:
        at[1] = len(out)
        out += bytes(programs) + bytes(len(programs) % 2)
        at[2] = len(out)
        for i, c in enumerate(cells):
            joined = i and c[0].vob == cells[i - 1][0].vob
            out += bytes([0x08 if joined else 0x02, 0, 0, 0]) + system.time(c[-1].stop - c[0].pts)
            out += struct.pack(">IIII", c[0].at, 0, c[-1].at, c[-1].end)
        at[3] = len(out)
        for c in cells:
            out += struct.pack(">HBB", c[0].vob, 0, c[0].cell)
    struct.pack_into(">HHHH", out, 228, *at)
    return bytes(out)


def chain_table(items):
    """items: [(category byte, PGC)]"""
    at, heads, body = 8 + 8 * len(items), b"", b""
    for cat, pgc in items:
        heads += struct.pack(">BBHI", cat, 0, 0, at + len(body))
        body += pgc
    return sized(len(items), heads + body)


def menu_table(items):
    t = chain_table(items)
    return sized(1, b"en\0\x80" + struct.pack(">I", 16) + t)


def cell_table(cells):
    vobs = len({c[0].vob for c in cells})
    return sized(vobs, b"".join(struct.pack(">HBBII", c[0].vob, c[0].cell, 0, c[0].at, c[-1].end) for c in cells))


def unit_table(units):
    return struct.pack(">I", 4 + 4 * len(units) - 1) + b"".join(struct.pack(">I", u.at) for u in units)


def time_map(cells):
    units = [u for c in cells for u in c]
    zero, times = units[0].pts, [u.pts for u in units]
    length = (units[-1].stop - zero) / CLK
    step = max(1, math.ceil(length / 2000))
    marks = [units[max(0, bisect.bisect_right(times, zero + k * step * CLK) - 1)].at
             for k in range(1, int(length / step) + 1)]
    m = struct.pack(">BBH", step, 0, len(marks)) + b"".join(struct.pack(">I", x) for x in marks)
    return sized(1, struct.pack(">I", 12) + m)


def audio_attr(channels, lang):
    code = LANG.get(lang or "", (lang or "")[:2] if len(lang or "") == 2 else "")
    return bytes([4 if code else 0, channels - 1]) + (code.encode() or b"\0\0") + bytes([0, 1 if code else 0, 0, 0])


def sub_attr(lang):
    code = LANG.get(lang or "", "")
    return bytes([1 if code else 0, 0]) + (code.encode() or b"\0\0") + bytes([0, 1 if code else 0])


class Ifo:
    def __init__(self, kind):
        self.head, self.tables = bytearray(SEC), []
        self.head[:12] = kind
        self.head[0x21] = 0x11                       # DVD-Video 1.1
        self.u32(0x80, SEC - 1)

    def u32(self, at, v):
        struct.pack_into(">I", self.head, at, v)

    def u16(self, at, v):
        struct.pack_into(">H", self.head, at, v)

    def add(self, at, table):
        self.u32(at, 1 + sum(len(t) // SEC for t in self.tables))
        self.tables.append(udf.pad(table))

    def sectors(self):
        return 1 + sum(len(t) // SEC for t in self.tables)

    def data(self, size):
        """size: sectors to fill; the video follows directly."""
        assert self.sectors() <= size, "navigation tables are too long"
        return (bytes(self.head) + b"".join(self.tables)).ljust(size * SEC, b"\0")


# ---------------------------------------------------------------- video and sound
def measure(path, index):
    """Length in seconds of a video that does not say it, such as a live recording."""
    end = 0
    for x in run(["ffprobe", "-v", "error", "-select_streams", str(index), "-show_entries",
                  "packet=pts_time,duration_time", "-of", "csv=p=0", path]).splitlines():
        try:
            at, *more = x.strip(",").split(",")
            end = max(end, float(at) + (float(more[0]) if more and more[0] != "N/A" else 0))
        except ValueError:
            pass
    if not end:
        raise BuildError(f"The length of {os.path.basename(path)} cannot be read.")
    return end


def look(path):
    """What the disc needs to know about a video file."""
    j = json.loads(run(["ffprobe", "-v", "error", "-show_format", "-show_streams", "-of", "json", path]))
    s = j["streams"]
    v = next(x for x in s if x["codec_type"] == "video" and not x.get("disposition", {}).get("attached_pic"))
    ratio = lambda t, d: (lambda a, b: float(a) / float(b) if float(b) else d)(*(str(t).replace(":", "/") + "/1").split("/")[:2]) if t else d
    w, h, sar = v["width"], v["height"], ratio(v.get("sample_aspect_ratio"), 1) or 1
    turn = next((abs(int(x["rotation"])) for x in v.get("side_data_list", ()) if "rotation" in x), 0)
    shape = w * sar / h
    tag = lambda x: x.get("tags", {}).get("language", "")
    return {"index": v["index"], "shape": 1 / shape if turn in (90, 270) else shape,
            "fps": ratio(v.get("avg_frame_rate"), 25) or 25, "hdr": v.get("color_transfer") in ("smpte2084", "arib-std-b67"),
            "duration": float(j["format"].get("duration", 0)) or measure(path, v["index"]),
            "audio": [(x["index"], 6 if x.get("channels", 2) >= 6 else 2, tag(x)) for x in s if x["codec_type"] == "audio"][:8],
            "subs": [(x["index"], tag(x), x["codec_name"] in TEXT) for x in s if x["codec_type"] == "subtitle"]}


def plan(p, system, disc):
    """Bit rate for the videos, and notes about what a DVD cannot show."""
    sy = System(system)
    infos = [look(t["path"]) for t in p["titles"]]
    seconds = sum(i["duration"] / speed(i, sy) for i in infos)
    sound = sum(i["duration"] / speed(i, sy) * sum(448 if c == 6 else 192 for _, c, _ in i["audio"]) for i in infos)
    menus = sum(rules.loop_ms(m) / 1000 * 5500 * (2 if motion.entering(m) else 1) for m in p["menus"] if m["buttons"])
    if disc == "tv":           # a video may still fill at most nine files of 1 GiB
        rate = min([8000] + [int(9 * FILE * SEC * 8 / 1000 * 0.94 / max(1, i["duration"] / speed(i, sy)))
                             - sum(448 if c == 6 else 192 for _, c, _ in i["audio"]) for i in infos])
    else:
        room = DISCS[disc][1] * SEC * 8 / 1000 * 0.955 - 40000 - menus - sound
        rate = int(room / max(1, seconds))
    most = min([9300 - sum(448 if c == 6 else 192 for _, c, _ in i["audio"]) for i in infos] or [8000])
    return infos, min(rate, most, 8000), seconds


def size_of(infos, rate, sy):
    """About how many bytes the videos need."""
    return sum(i["duration"] / speed(i, sy) * (rate + sum(448 if c == 6 else 192 for _, c, _ in i["audio"])) for i in infos) * 1000 / 8 * 1.03


def verdict(rate):
    return ("very good" if rate >= 5500 else "good" if rate >= 3800 else "fair" if rate >= 2500 else
            "soft, with visible blocks" if rate >= 1300 else "too low")


def speed(info, sy):
    """Films have 24 pictures a second. PAL discs play them 4 % faster, as every shop disc does."""
    return 25 / info["fps"] if not sy.ntsc and 23.9 < info["fps"] < 24.1 else 1.0


def common(sy, rate, gop):
    return ["-c:v", "mpeg2video", "-pix_fmt", "yuv420p", "-b:v", f"{rate}k", "-maxrate:v", f"{max(rate, 8000)}k",
            "-bufsize:v", "1835008", "-g", str(gop), "-bf", "2", "-flags:v", "+cgop+bitexact", "-sc_threshold", "1000000000",
            "-aspect", "16:9", "-color_primaries", "bt470bg" if not sy.ntsc else "smpte170m", "-colorspace", "smpte170m",
            "-dc", "9", "-trellis", "1", "-c:a", "ac3", "-ar", "48000", "-c:s", "copy", "-map_metadata", "-1", "-map_chapters", "-1",
            "-f", "dvd", "-muxrate", "10080000", "-packetsize", "2048", "pipe:1"]


def stream(cmd, vob, out, base, tick=None, frames=None):
    """Run FFmpeg and take its sectors. frames: pictures to send to it."""
    kw = {"creationflags": subprocess.CREATE_NO_WINDOW} if host.WINDOWS else {}
    with tempfile.TemporaryFile() as err:
        p = subprocess.Popen(["ffmpeg", "-v", "error", *cmd], stdout=subprocess.PIPE, stderr=err,
                             stdin=subprocess.PIPE if frames else subprocess.DEVNULL, **kw)
        lost = []

        def send():
            try:
                for f in frames:
                    p.stdin.write(f.tobytes())
                p.stdin.close()
            except OSError:
                pass                     # FFmpeg stopped; its error text says why
            except Exception as e:
                lost.append(e)
                p.kill()
        t = threading.Thread(target=send, daemon=True) if frames else None
        try:
            if t:
                t.start()
            n = vob.take(p.stdout, out, base, tick)
        except BaseException as e:
            p.kill()
            p.wait()
            err.seek(0)
            why = err.read().decode("utf-8", "replace").strip()
            if isinstance(e, BuildError) and why:
                raise BuildError(why.splitlines()[-1]) from e
            raise
        finally:
            p.stdout.close()
            if t:
                t.join(10)
        if lost:
            raise lost[0]
        if p.wait():
            err.seek(0)
            raise BuildError((err.read().decode("utf-8", "replace").strip().splitlines() or ["ffmpeg failed"])[-1])
        return n


def fit(info, sy):
    """Filter that puts a picture of any shape on the 16:9 screen, with black bars if needed."""
    w, h = 720, sy.h
    if info["shape"] >= 16 / 9:
        h = max(16, round(sy.h * (16 / 9) / info["shape"] / 2) * 2)
    else:
        w = max(16, round(720 * info["shape"] / (16 / 9) / 2) * 2)
    f = "yadif=deint=interlaced,"
    if info["hdr"]:
        f += "zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p,"
    return f + (f"scale={w}:{h}:flags=lanczos:out_color_matrix=bt601:out_range=tv,"
                f"pad=720:{sy.h}:(ow-iw)/2:(oh-ih)/2,setsar={'32/27' if sy.ntsc else '64/45'}")


def subtitles(t, info, tmp, k, notes):
    """All text subtitles of a video, its own and added ones: (captions of each, languages, number of the default)."""
    tracks, langs, default = [], [], 0
    for index, lang, text in info["subs"]:
        if len(tracks) >= 8:
            break
        if not text:
            notes.add(f"“{t['name']}”: a picture subtitle was left out. Add the subtitle as a text file instead.")
        elif lang in dvdsubs.NO_FONT or lang == "zho":
            notes.add(f"“{t['name']}”: a subtitle was left out because the app has no font for its language.")
        else:
            f = os.path.join(tmp, f"in{k}_{index}.srt")
            run(["ffmpeg", "-y", "-v", "error", "-i", t["path"], "-map", f"0:{index}", "-c:s", "srt", f])
            tracks.append((f, 0))
            langs.append(lang)
    for n, s in enumerate(t.get("subs") or ()):
        if s["lang"] in dvdsubs.NO_FONT:
            notes.add(f"“{t['name']}”: the {s['name']} subtitle was left out because the app has no font for it.")
            continue
        f = os.path.join(tmp, f"own{k}_{n}.srt")
        run(["ffmpeg", "-y", "-v", "error", "-i", s["path"], "-c:s", "srt", f])
        tracks.append((f, s.get("delay", 0) / 1000))
        langs.append(s["lang"])
        if s.get("default"):
            default = len(tracks)
    cues = []
    for f, delay in tracks:
        with open(f, encoding="utf-8", errors="replace") as h:
            cues.append([[a + delay, z + delay, l] for a, z, l in dvdsubs.parse(h.read())
                         if a + delay >= 0 and a + delay < info["duration"]])
    return cues, langs, default


def title_video(t, info, sy, rate, starts, tmp, k, vob, out, tick, notes):
    """Convert one video. Returns (sectors, its palette, its subtitle languages, number of the default one)."""
    fast = speed(info, sy)
    cues, langs, default = subtitles(t, info, tmp, k, notes)
    cues = [dvdsubs.recolour(c, t.get("dvd_colours")) for c in cues]
    pal = dvdsubs.palette(cues)
    cmd = ["-i", t["path"]]
    for n, c in enumerate(cues):
        cmd += ["-i", dvdsubs.save(os.path.join(tmp, f"s{k}_{n}"), dvdsubs.track(c, pal, 720, sy.h, fast), 720, sy.h, pal)]
    vf, more = fit(info, sy), []
    if fast != 1:
        vf += f",setpts=PTS/{fast:.8f},fps=25"
    elif sy.ntsc and 23.9 < info["fps"] < 24.1:
        vf = f"fps=24000/1001,{vf},telecine=first_field=top:pattern=23"      # as film is shown on NTSC
        more = ["-flags:v", "+cgop+ildct+ilme+bitexact", "-top", "1"]
    else:
        vf += f",fps={sy.rate}"
    cmd += ["-map", f"0:{info['index']}", "-vf", vf]
    for n, (index, ch, _) in enumerate(info["audio"]):
        cmd += ["-map", f"0:{index}", f"-ac:a:{n}", str(ch), f"-b:a:{n}", "448k" if ch == 6 else "192k",
                f"-filter:a:{n}", (f"atempo={fast:.8f}," if fast != 1 else "") + "aresample=48000:async=1:first_pts=0"]
    for n in range(len(cues)):
        cmd += ["-map", f"{n + 1}:0"]
    # FFmpeg leaves out a navigation sector that comes within 0.4 s of the last one. An extra key picture
    # shortly before each chapter makes sure that never happens to the chapter's own.
    keys = ",".join(f"{x:.3f}" for s in starts for x in ((s / fast - 0.44, s / fast) if s else (0,)))
    cmd += ["-force_key_frames", keys, "-t", f"{info['duration'] / fast:.3f}"]
    c = common(sy, rate, 18 if sy.ntsc else 15)
    n = stream(cmd + c[:-1] + more + c[-1:], vob, out, 0, tick)
    return n, pal, langs, default


def menu_buttons(m, act, sy):
    """The button table of a menu page: places, neighbours, colours and commands."""
    btns = m["buttons"]
    out = bytearray(694)
    out[14], out[17], out[18] = 0x10, len(btns), len(btns)
    struct.pack_into(">HHHH", out, 22, 0x3210, 0xFFF0, 0x4240, 0xFFF0)       # chosen, pressed
    for i, b in enumerate(btns):
        x0, y0, x1, y1 = dvdsubs.area(b, 720, sy.h)
        o = 46 + 18 * i
        out[o:o + 3] = (1 << 22 | x0 << 12 | x1 - 1).to_bytes(3, "big")
        out[o + 3:o + 6] = (y0 << 12 | y1 - 1).to_bytes(3, "big")
        up, down, left, right = rules.neighbours(btns, i)
        out[o + 6:o + 10] = bytes([up + 1, down + 1, left + 1, right + 1])
        out[o + 10:o + 18] = act(b["target"])
    return bytes(out)


def menu_video(m, sy, tmp, k, out, base, enter):
    """One menu page, arriving (enter) or looping. Returns (its units, sectors)."""
    ms, vob = rules.loop_ms(m), Vob(sy)
    clear = bool(m.get("bg_video"))
    page = motion.Page(m, None, ms, clear=clear)
    arrive = math.ceil(page.arrival() * sy.fps)
    count = max(sy.whole, -(-arrive // 5) * 5) if enter else round(ms * sy.whole / 1000)
    moving = enter or motion.drifting(m)
    size = f"{render.W}x{render.H}"
    cmd, frames = [], None
    if moving:
        def draw():
            for i in range(count):
                yield page.frame(i / sy.fps, enter)
        frames = draw()
        cmd = ["-f", "rawvideo", "-pix_fmt", "rgba", "-s", size, "-framerate", sy.rate, "-i", "pipe:0"]
    else:
        f = os.path.join(tmp, f"m{k}.png")
        page.frame(0).save(f)
        cmd = ["-f", "image2", "-pattern_type", "none", "-framerate", sy.rate, "-i", f]     # "none": a "%d" in a folder's name is only a name
    end = f"scale=720:{sy.h}:flags=lanczos:out_color_matrix=bt601:out_range=tv,format=yuv420p,setsar={'32/27' if sy.ntsc else '64/45'}[v]"
    n = 1
    if clear:
        cmd += ["-stream_loop", "-1", "-i", m["bg_video"]]
        graph = (f"[1:v:0]fps={sy.rate},scale={render.W}:{render.H}:force_original_aspect_ratio=increase,"
                 f"crop={render.W}:{render.H},setsar=1[b];[b][0:v]overlay=format=auto,{end}")
        n = 2
    else:
        graph = f"[0:v]{end}" if moving else f"[0:v]{end[:-3]},loop=-1:1:0,setpts=N/({sy.rate})/TB[v]"      # converted once
    music = m.get("music") or (m.get("bg_video") if m.get("bg_video_sound") else None)
    seconds = count / sy.fps
    if music:
        arrived = (max(sy.whole, -(-arrive // 5) * 5) / sy.fps) if motion.entering(m) else 0
        # the tune starts with the entrance and goes on in the first loop
        cmd += ["-stream_loop", "-1", *(["-ss", f"{arrived:.3f}"] if arrived and not enter else []), "-i", music]
        sound = f"afade=t=out:st={max(0, seconds - .4):.3f}:d=0.4" if not enter else "anull"
    else:
        cmd += ["-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo"]
        sound = "anull"
    maps = ["-map", "[v]", "-map", f"{n}:a:0", "-filter:a", sound, "-ac", "2", "-b:a", "192k"]
    pic, pal = dvdsubs.highlight(m, 720, sy.h)
    if not enter:
        cmd += ["-i", dvdsubs.save(os.path.join(tmp, f"h{k}"), [(0, pic)], 720, sy.h, pal)]
        maps += ["-map", f"{n + 1}:0"]
    cmd += ["-filter_complex", graph, *maps, "-frames:v", str(count), "-t", f"{seconds:.4f}"]
    sectors = stream(cmd + common(sy, 5000, 15 if sy.ntsc else 10), vob, out, base, None, frames)
    return vob, sectors, pal


# ---------------------------------------------------------------- export
def export(p, dest, system="pal", disc="dvd5", progress=lambda frac, text: None):
    """Write the disc image. Returns notes for the user."""
    problems = check(p)
    if len(p["titles"]) > 99:
        problems.append("A DVD can hold at most 99 videos.")
    if problems:
        raise BuildError("\n".join(problems))
    dest = os.path.abspath(dest)
    sy, notes = System(system), set()
    progress(0, "Reading videos")
    infos, rate, seconds = plan(p, system, disc)
    if rate < LOWEST:
        raise BuildError(f"{seconds / 3600:.1f} hours of video do not fit on this disc in watchable quality. "
                         "Choose the 8.5 GB disc or put fewer videos on it.")
    menus = [m for m in p["menus"] if m["buttons"]]
    first = p["first"]
    if first["type"] == "menu":
        menus.sort(key=lambda m: m["id"] != first["id"])
    menus = render.signed(menus, first, 3)
    # pages first, then one helper per video that starts it at the chosen chapter
    page = {m["id"]: i for i, m in enumerate(menus, 1)}
    launch = {t["id"]: len(menus) + i for i, t in enumerate(p["titles"], 1)}
    limit = TV if disc == "tv" else DISCS[disc][1]
    need = int(size_of(infos, rate, sy)) + (100 << 20) if disc == "tv" else min(limit, int(seconds * (rate + 600) * 1000 / 8 / SEC)) * SEC
    if shutil.disk_usage(os.path.dirname(dest)).free < need + (64 << 20):
        raise BuildError(f"Not enough free disk space. The disc image needs about {need / 1e9:.1f} GB.")
    part = dest + ".part"
    tmp = render.TMP = tempfile.mkdtemp(prefix=".dvdmenu-", dir=os.path.dirname(dest))
    chapter = {}                       # (video, project chapter) -> chapter on the disc
    try:
        with open(part, "w+b") as out:
            at = udf.reserve(3 + 12 * len(infos))
            files, sets = [], []

            def put(name, sector, sectors):
                files.append((name, sector, sectors * SEC))

            # ---- the menus' sectors come first; their tables are written at the end
            vmg_at, vmg_ifo = at, 16 + len(infos) + (len(menus) + len(infos)) // 2
            vob_at = at = at + vmg_ifo
            pages, cells, units, spot = [], [], [], 0
            jobs = sum(1 + motion.entering(m) for m in menus)
            done = 0
            for k, m in enumerate(menus):
                mine = []
                for enter in ([True] if motion.entering(m) else []) + [False]:
                    progress(0.15 * done / jobs, f"Drawing menu “{m['name']}”")
                    out.seek((vob_at + spot) * SEC)
                    vob, n, pal = menu_video(m, sy, tmp, k, out, spot, enter)
                    for u in vob.units:
                        u.vob = len(cells) + 1
                    cells.append(vob.units)
                    units += vob.units
                    mine.append((vob, enter))
                    spot += n
                    done += 1
                pages.append((m, mine, pal))
            menu_sectors = spot
            at += spot
            vmg_bup = at
            at += vmg_ifo
            # ---- one title set per video
            spent = 0.0
            for k, (t, info) in enumerate(zip(p["titles"], infos)):
                fast = speed(info, sy)
                starts, where = [0.0], {0: 1}
                for c, ch in enumerate(t["chapters"]):
                    s = ch["start"] / 1000
                    if c and s - starts[-1] >= 1 and s < info["duration"] - 1 and len(starts) < MAX_CHAPTERS:
                        starts.append(s)
                    where[c] = len(starts)
                if len(t["chapters"]) > MAX_CHAPTERS:
                    notes.add(f"“{t['name']}”: a DVD holds {MAX_CHAPTERS} chapters, so later ones were joined.")
                for c, n in where.items():
                    chapter[t["id"], c] = n
                length = info["duration"] / fast
                # room for the tables: units are at least 0.4 s long, chapters may add a few
                size = 12 + int((length / 0.4 + 3 * len(starts)) * 4 / SEC)
                ifo_at = at
                out.seek((at + size) * SEC)
                vob = Vob(sy)

                def tick(s, base=spent, name=t["name"]):
                    progress(0.15 + 0.82 * min(1, (base + s) / max(1, seconds)), f"Converting “{name}”")
                tick(0)
                n, pal, langs, default = title_video(t, info, sy, rate, starts, tmp, k, vob, out, tick, notes)
                spent += length
                zero, times = vob.units[0].pts, [u.pts for u in vob.units]
                cuts = [0]
                for s in starts[1:]:
                    i = bisect.bisect_left(times, zero + round(s / fast * CLK) - sy.frame)
                    cuts.append(min(max(i, cuts[-1] + 1), len(times) - 1))
                cuts = sorted(set(cuts))
                parts = [vob.units[a:b] for a, b in zip(cuts, cuts[1:] + [len(times)])]
                for c, x in enumerate(parts, 1):
                    for u in x:
                        u.cell = c
                for key in [key for key in chapter if key[0] == t["id"]]:
                    chapter[key] = min(chapter[key], len(parts))
                fill(out, ifo_at + size, vob.units, parts, sy, [vob.audio.get(a, []) for a in range(len(info["audio"]))])
                sets.append((t, info, ifo_at, size, n, parts, vob.units, pal, langs, default))
                at = ifo_at + 2 * size + n
                if n > 9 * FILE:
                    raise BuildError(f"“{t['name']}” is too long for one DVD video. Split it in two.")
                if at > limit:
                    raise BuildError("The videos turned out larger than the disc. Choose the 8.5 GB disc or remove a video.")

            # ---- now every address is known
            def from_page(t):                                  # one command, used by buttons
                if t["type"] == "stop":
                    return EXIT
                if t["type"] == "menu":
                    return link_page(page[t["id"]])
                return remember_and_link(chapter.get((t["id"], t.get("chapter", 0)), 1), launch[t["id"]])

            def from_video(t):
                if t["type"] == "stop":
                    return [EXIT]
                if t["type"] == "menu":
                    return [call_menu(page[t["id"]])]
                return [remember(chapter.get((t["id"], t.get("chapter", 0)), 1)), call_menu(launch[t["id"]])]

            progress(0.98, "Writing the disc's menus")
            chains = []
            for k, (m, mine, pal) in enumerate(pages):
                loops = mine[-1][0].units
                table = menu_buttons(m, from_page, sy)
                for vob, enter in mine:
                    fill(out, vob_at, vob.units, [vob.units], sy, [vob.audio.get(0, [])], None if enter else {0: table})
                post = from_page(m["timeout"]) if m.get("timeout") else link_cell(len(mine))
                chains.append((0x82 if not k else 0, program(sy, [v.units for v, _ in mine], [FIRST_BUTTON], [post],
                                                             list(range(1, len(mine) + 1)), pal, 1, 1)))
            for i in range(len(sets)):
                chains.append((0, program(sy, pre=[jump_title(i + 1)])))
            ifo = Ifo(b"DVDVIDEO-VMG")
            total = 2 * vmg_ifo + menu_sectors
            ifo.u32(0x0C, total - 1)
            ifo.u32(0x1C, vmg_ifo - 1)
            for o in (0x26, 0x28):
                ifo.u16(o, 1)
            ifo.head[0x2A] = 1
            ifo.u16(0x3E, len(sets))
            ifo.head[0x40:0x60] = b"VIDEO MENU STUDIO".ljust(32)
            ifo.u32(0x84, 0x400)
            ifo.u32(0xC0, vmg_ifo)
            ifo.head[0x100:0x102] = sy.attr
            ifo.head[0x103] = 1
            ifo.head[0x104:0x10C] = audio_attr(2, "")
            ifo.head[0x155] = 1
            start = [jump_menu(page[first["id"]])] if first["type"] == "menu" else \
                [EXIT] if first["type"] == "stop" else \
                [remember(chapter.get((first["id"], first.get("chapter", 0)), 1)), jump_title(1 + [t["id"] for t in p["titles"]].index(first["id"]))]
            fp = program(sy, pre=start)
            ifo.head[0x400:0x400 + len(fp)] = fp
            ifo.u32(0x80, 0x400 + len(fp) - 1)
            ifo.add(0xC4, sized(len(sets), b"".join(
                struct.pack(">BBHHBBI", 0x3C, 1, len(s[5]), 0, i, 1, s[2] - vmg_at) for i, s in enumerate(sets, 1))))
            ifo.add(0xC8, menu_table(chains))
            attrs = []
            for i, (t, info, ifo_at, size, n, parts, us, pal, langs, default) in enumerate(sets, 1):
                v = Ifo(b"DVDVIDEO-VTS")
                v.u32(0x0C, 2 * size + n - 1)
                v.u32(0x1C, size - 1)
                v.u32(0xC4, size)
                v.head[0x100:0x102] = v.head[0x200:0x202] = sy.attr
                v.head[0x203] = len(info["audio"])
                for a, (_, ch, lang) in enumerate(info["audio"]):
                    v.head[0x204 + 8 * a:0x20C + 8 * a] = audio_attr(ch, lang)
                v.head[0x255] = len(langs)
                for s, lang in enumerate(langs):
                    v.head[0x256 + 6 * s:0x25C + 6 * s] = sub_attr(lang)
                v.add(0xC8, sized(1, struct.pack(">I", 12) + b"".join(struct.pack(">HH", 1, c) for c in range(1, len(parts) + 1))))
                shown = 0x40 | default - 1 if default else 0
                pre = [streams(0, shown), COPY_01, remember(0)] + [if_chapter(c) for c in range(2, len(parts) + 1)]
                v.add(0xCC, chain_table([(0x81, program(sy, parts, pre, from_video(t["end"]), range(1, len(parts) + 1), pal,
                                                        len(info["audio"]), len(langs)))]))
                back = t["end"]["id"] if t["end"]["type"] == "menu" else menus[0]["id"]
                v.add(0xD0, menu_table([(0x83, program(sy, pre=[jump_menu(page[back])]))]))      # the remote's Menu key
                v.add(0xD4, time_map(parts))
                v.add(0xE0, cell_table(parts))
                v.add(0xE4, unit_table(us))
                attrs.append(struct.pack(">II", 0x307, 0) + bytes(v.head[0x100:0x400]))
                data, bup = v.data(size), ifo_at + size + n
                for a in (ifo_at, bup):
                    out.seek(a * SEC)
                    out.write(data)
                put(f"VTS_{i:02}_0.IFO", ifo_at, size)
                for f in range(-(-n // FILE)):
                    put(f"VTS_{i:02}_{f + 1}.VOB", ifo_at + size + f * FILE, min(FILE, n - f * FILE))
                put(f"VTS_{i:02}_0.BUP", bup, size)
            ats = b"".join(struct.pack(">I", 8 + 4 * len(attrs) + 0x308 * i) for i in range(len(attrs)))
            ifo.add(0xD0, sized(len(attrs), ats + b"".join(attrs)))
            ifo.add(0xD8, cell_table(cells))
            ifo.add(0xDC, unit_table(units))
            data = ifo.data(vmg_ifo)
            for a in (vmg_at, vmg_bup):
                out.seek(a * SEC)
                out.write(data)
            files = [("VIDEO_TS.IFO", vmg_at, vmg_ifo * SEC), ("VIDEO_TS.VOB", vob_at, menu_sectors * SEC),
                     ("VIDEO_TS.BUP", vmg_bup, vmg_ifo * SEC)] + files
            size = udf.write(out, p["titles"][0]["name"], files, at)
            if size > limit:
                raise BuildError("The videos turned out larger than the disc. Choose the 8.5 GB disc or remove a video.")
        os.replace(part, dest)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
        if os.path.exists(part):
            os.remove(part)
    if any(m.get("glow") for m in menus):
        notes.add("DVD players show the chosen button in its highlight colour, without pulse, glow or shine.")
    progress(1, "Done")
    return sorted(notes)
