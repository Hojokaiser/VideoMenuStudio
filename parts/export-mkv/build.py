"""Turns a project into MKV files with menus that work in VLC and follow the Matroska standard, RFC 9559.

How it works
 * The export is a folder: a small MKV with every menu page, and each film as an MKV of its own. The
   standard allows one segment in a file, and VLC 3.0.24 no longer finds several segments with an EBML
   header each in one file. The films are normal videos for every player; they are copied byte for byte.
 * An ordered edition in the menu file links them together (medium linking, section 17.2 of the
   standard). Every button state of a page is its own chapter, because VLC does not draw highlights
   for the arrow keys.
 * Buttons are DVD button packets (track codec B_VOBBTN) with DVD "LinkPGCN" commands; the same
   commands loop the menus and return to them at the end.
odin/tools/check_mkv.py checks the result against the standard.
"""
import base64
import concurrent.futures as cf
import contextlib
import json
import math
import os
import re
import shutil
import struct
import tempfile
import time
import uuid
import zlib

from . import host, motion, render
from .rules import FPS, GOP, KEY_LOOP, BuildError, check, loop_ms, neighbours, run
from .ebml import (ID, MatroskaError, blocks, children, el, enc_id, enc_size, find,
                   open_segments, uint, uint8)

PROJECT_FILE = "mkv-menu-project.json"
MS = 1000000
GUARD = 12                # seconds; longer than VLC's 10 second skip




# ---------------------------------------------------------------- buttons


def link(pgc):
    return struct.pack(">HIH", 0x2004, 0, pgc)          # LinkPGCN


def set_button(n):
    return bytes([0x56, 0, 0, 0, n, 0, 0, 0])           # SetHL_BTNN


def button_packet(btns, sel, actions, states):
    """DVD PCI packet for one page state.

    Slots 1..n are the clickable areas. Slots n+1..2n are off-screen twins the
    arrow keys move between: selecting one jumps to the state that shows it
    highlighted, and there Enter runs the button's real action.
    """
    n = len(btns)
    pci = bytearray(2047)
    struct.pack_into(">HIII", pci, 96, 1, 0, 0xFFFFFFFF, 0xFFFFFFFF)
    pci[110] = 0x10
    pci[113] = pci[114] = 2 * n
    # Left and Right are not linked: VLC also skips 10 seconds on those keys, and
    # both at once crash it. The guard chapters in export() handle them instead.
    up, down, _, _ = neighbours(btns, sel)
    nav = bytes([n + 1 + up, n + 1 + down, 0, 0])
    for k in range(2 * n):
        if k < n:
            b = btns[k]
            x0, y0 = max(0, b["x"]), max(0, b["y"])
            x1, y1 = min(1023, b["x"] + b["w"]), min(render.H - 1, b["y"] + b["h"])
            auto, cmd = 0, link(actions[k])
        else:
            x0 = y0 = x1 = y1 = 1023
            auto = int(k - n != sel)
            cmd = link(states[k - n] if auto else actions[sel])
        o = 142 + 18 * k
        struct.pack_into(">HHBB", pci, o, 0, 0, 0, 0)
        pci[o:o + 3] = ((x0 << 12) | x1).to_bytes(3, "big")
        pci[o + 3:o + 6] = ((auto << 22) | (y0 << 12) | y1).to_bytes(3, "big")
        pci[o + 6:o + 10] = nav
        pci[o + 10:o + 18] = cmd
    return b"\0" + bytes(pci)


# ---------------------------------------------------------------- menu video


# identical colour tags on every page, whatever the source video says
COLOUR = ("scale=out_color_matrix=bt709:out_range=tv,format=yuv420p,setsar=1,setfield=prog,"
          "setparams=range=tv:color_primaries=bt709:color_trc=bt709:colorspace=bt709:chroma_location=left")


WIDE = "scale=out_color_matrix=bt709:out_range=tv,format=yuv444p,setparams=range=tv:colorspace=bt709"
FIT = (f"fps={FPS},scale={render.W}:{render.H}:force_original_aspect_ratio=increase,"
       f"crop={render.W}:{render.H},setsar=1")
X264 = ["-c:v", "libx264", "-preset", "veryfast", "-crf", "17", "-profile:v", "high", "-level", "4.0",
        "-threads", "2", "-x264-params",
        f"keyint={GOP}:min-keyint={GOP}:scenecut=0:bframes=0:open-gop=0:ref=2:weightp=0"]


def raw(size):
    return ["-f", "rawvideo", "-pix_fmt", "rgba", "-s", f"{size[0]}x{size[1]}", "-framerate", str(FPS)]


# "none": a "%d" in the name of a folder is only a name
ONE = ["-f", "image2", "-pattern_type", "none", "-framerate", str(FPS), "-i"]
STAY = f",loop=-1:1:0,setpts=N/{FPS}/TB"          # one picture, read and converted once, stays


def still(im, path):
    im.save(path)
    return [*ONE, path]


def onto(n, path="", at="0:0"):
    """Filter step: put input n on the picture so far. A still input is converted once and then stays."""
    return (f";[{n}:v]scale=out_color_matrix=bt709:out_range=tv,format=yuva444p[o{n}]"
            f";[b{n - 1}][o{n}]overlay={at}:format=yuv444:eof_action=repeat{path}[b{n}]")


def encode(inputs, graph, codec, out, ms, frames=None):
    cmd = ["ffmpeg", "-y", "-v", "error", *inputs, "-filter_complex", graph, "-map", "[v]", "-an", "-sn",
           "-t", f"{ms / 1000:.3f}", "-r", str(FPS), *codec, "-map_metadata", "-1", "-map_chapters", "-1",
           "-fflags", "+bitexact", "-flags:v", "+bitexact", out]
    if frames is None:
        run(cmd)
    else:
        wrong = host.feed(cmd, (f.tobytes() for f in frames))
        if wrong:
            raise BuildError(wrong.splitlines()[-1])
    return out


def moving_back(m, tmp, name, ms):
    """The animated background of a page, drawn once for all of its buttons."""
    clear = bool(m.get("bg_video"))
    pg = motion.Page(m, None, ms, clear=clear)
    frames = (pg.behind(i / FPS) for i in range(ms * FPS // 1000))
    film = ["-c:v", "libx264", "-preset", "ultrafast", "-qp", "6", "-threads", "2"]
    end = f"{WIDE}[v]"
    src, graph = [*raw((render.W, render.H)), "-i", "pipe:0"], f"[0:v]{end}"
    if clear:
        src = ["-stream_loop", "-1", "-i", m["bg_video"], *src]
        graph = f"[0:v:0]{FIT},{WIDE}[b0]" + onto(1) + ";[b1]null[v]"
    return encode(src, graph, film, os.path.join(tmp, name + ".mkv"), ms, frames)


def soft_menus(paths):
    """Should VLC decode the menus on the processor? It keeps one window for the whole
    file, and going from the graphics card's output to a movie that the card can't
    decode (10-bit or AV1, for example) gives wrong colours or a crash. No card decodes
    10-bit H.264 there, so menus made that way are shown just like such a movie."""
    for path in paths:
        got = json.loads(run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                              "stream=codec_name,pix_fmt", "-of", "json", path])).get("streams") or [{}]
        if got[0].get("codec_name") not in ("h264", "mpeg2video") or got[0].get("pix_fmt") not in ("yuv420p", "yuvj420p"):
            return True
    return False


def menu_format(soft):
    global COLOUR, X264
    COLOUR = COLOUR.replace("format=yuv420p10le", "format=yuv420p")
    X264 = ["high" if x == "high10" else x for x in X264]
    if soft:
        COLOUR = COLOUR.replace("format=yuv420p", "format=yuv420p10le")
        X264 = ["high10" if x == "high" else x for x in X264]


def encode_state(m, sel, tmp, name, ms, enter=False, back=None):
    """One page with one button highlighted. back: a pending moving_back()."""
    path = lambda ext: os.path.join(tmp, name + ext)
    out = path(".mkv")
    if not m:
        return encode(still(render.Image.new("RGB", (render.W, render.H)), path(".png")), f"[0:v]{COLOUR}{STAY}[v]", X264, out, ms)
    if enter and motion.arriving(m):      # its background is different while things appear, so draw every picture
        film = bool(m.get("bg_video"))
        pg = motion.Page(m, sel, ms, clear=film)
        src, graph = [*raw((render.W, render.H)), "-i", "pipe:0"], f"[0:v]{COLOUR}[v]"
        if film:
            src = ["-stream_loop", "-1", "-i", m["bg_video"], *src]
            graph = f"[0:v:0]{FIT},{WIDE}[b0]" + onto(1) + f";[b1]{COLOUR}[v]"
        return encode(src, graph, X264, out, ms, (pg.frame(i / FPS, True) for i in range(ms * FPS // 1000)))
    if back:
        src, graph = ["-i", back.result()], "[0:v]null[b0]"
    elif m.get("bg_video"):
        src, graph = ["-stream_loop", "-1", "-i", m["bg_video"]], f"[0:v:0]{FIT},{WIDE}[b0]"
    elif not enter and not m.get("glow"):
        # a short piece is enough: menu_segment() repeats it
        return encode(still(render.page(m, sel), path(".png")), f"[0:v]{COLOUR}{STAY}[v]", X264, out, min(ms, GOP * 1000 // FPS))
    else:
        src, graph = still(render.background(m), path("b.png")), f"[0:v]{WIDE}{STAY}[b0]"
    pg = motion.Page(m, sel, ms, clear=True)
    frames, n, late, early = None, 0, "", ""
    if enter:
        # full pictures while things arrive, after that the same as every other loop
        count = math.ceil(pg.arrival() * FPS)
        late, early = f":enable='gte(t,{(count - 0.5) / FPS})'", f":enable='lt(t,{(count - 0.5) / FPS})'"
        empty = render.Image.new("RGBA", (render.W, render.H), (0, 0, 0, 0))
        frames = (pg.arriving(empty.copy(), i / FPS) for i in range(count))
        src += [*raw((render.W, render.H)), "-i", "pipe:0"]
        n += 1
        graph += onto(n, early)
    pg.rest.save(path("r.png"))
    src += [*ONE, path("r.png")]
    n += 1
    graph += onto(n, late)
    spot = pg.spot()
    if spot:
        pics, x, y = spot
        with open(path(".raw"), "wb") as f:
            for im in pics:
                f.write(im.tobytes())
        src += ["-stream_loop", "-1", *raw(pics[0].size), "-i", path(".raw")]
        n += 1
        graph += onto(n, late, f"{x}:{y}")
    encode(src, graph + f";[b{n}]{COLOUR}[v]", X264, out, ms, frames)
    if spot:
        os.remove(path(".raw"))
    return out


def encode_audio(m, tmp, name, ms):
    out = os.path.join(tmp, name + ".mka")
    music = m and (m.get("music") or (m.get("bg_video") if m.get("bg_video_sound") else None))
    src = ["-stream_loop", "-1", "-i", music, "-map", "0:a:0"] if music else \
          ["-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo"]
    fade = max(0, ms / 1000 - 0.5)
    flt = ["-af", f"afade=t=in:d=0.3,afade=t=out:st={fade:.3f}:d=0.5"] if music else []
    run(["ffmpeg", "-y", "-v", "error", *src, *flt, "-t", f"{ms / 1000:.3f}", "-c:a", "aac",
         "-b:a", "160k", "-ar", "48000", "-ac", "2", "-map_metadata", "-1", out])
    return out


def track_entry(path, number):
    _, segs = open_segments(path)
    entry = find(segs[0].get("Tracks"), "TrackEntry")
    skip = {ID["TrackNumber"], ID["TrackUID"], ID["CRC"], ID["Void"]}
    body = [raw for i, _, raw in children(entry) if i not in skip]
    private = next((d for i, d, _ in children(entry) if i == 0x63A2), b"")
    return el("TrackEntry", el("TrackNumber", number), el("TrackUID", number), *body), private


def menu_segment(states, uid, project_json, base, page="", total=0, edition=b""):
    """states: [(video file, audio file, packet, start_ms, ms)] -> bytes. The last picture stays until total."""
    video, priv = track_entry(states[0][0], base + 1)
    audio, _ = track_entry(states[0][1], base + 2)
    btn = el("TrackEntry", el("TrackNumber", base + 3), el("TrackUID", base + 3), el("TrackType", 0x12),
             el("FlagLacing", 0), el("CodecID", "B_VOBBTN"))
    clusters, cues, pos = [], [], 0
    cache = {}
    for vf, af, packet, start, ms in states:
        if track_entry(vf, 1)[1] != priv:
            raise BuildError("menu pages were encoded with different settings")
        if af not in cache:
            cache[af] = [(t, fr) for _, t, _, fr in blocks(af)]
        pics = [(t, k, fr) for _, t, k, fr in blocks(vf) if t < ms]
        span = pics[-1][0] + 1000 // FPS           # a page that stands still has only its first moment
        items = [(o + t, 1, k, fr) for o in (range(0, ms, span) if ms - span >= 1000 else (0,)) for t, k, fr in pics if o + t < ms]
        items += [(t, 2, True, fr) for t, fr in cache[af] if t < ms]
        items.sort(key=lambda x: (x[0], x[1]))
        step = GOP * 1000 // FPS
        for c in range(0, ms, step):
            body = [el("Timestamp", start + c)]
            if packet:
                body.append(el("SimpleBlock", bytes([0x80 | base + 3, 0, 0, 0x80]) + packet))
            for t, tr, key, fr in items:
                if c <= t < c + step:
                    body.append(el("SimpleBlock", bytes([0x80 | base + tr]) +
                                   struct.pack(">hB", t - c, 0x80 if key else 0) + fr))
            raw = el("Cluster", *body)
            clusters.append(raw)
            cues.append((start + c, pos))
            pos += len(raw)
    at = states[-1][3] + states[-1][4]
    total = max(total, at + 1000)
    black = next(fr for _, _, k, fr in blocks(states[0][0]) if k)
    raw = el("Cluster", el("Timestamp", at), el("BlockGroup", el("Block", bytes([0x80 | base + 1, 0, 0, 0]) + black),
                                                el("BlockDuration", total - at)))
    clusters.append(raw)
    cues.append((at, pos))
    pos += len(raw)
    info = el("Info", el("SegmentUID", uid), el("TimestampScale", MS),
              el("Duration", struct.pack(">d", float(total))), el("Title", "Menu"),
              el("MuxingApp", "Video Menu Studio"), el("WritingApp", "Video Menu Studio"))
    att = el("Attachments", el("AttachedFile", el("FileName", PROJECT_FILE),
             el("FileMimeType", "application/json"), el("FileUID", 1), el("FileData", project_json)),
             el("AttachedFile", el("FileName", "menu.html"), el("FileMimeType", "text/html"), el("FileUID", 2),
                el("FileData", page)) if page else b"")
    return segment_head([("Info", info), ("Tracks", el("Tracks", video, audio, btn)),
                         *([("Chapters", el("Chapters", edition))] if edition else []), ("Attachments", att)], [(t, base + 1, p, b"") for t, p in cues], pos), clusters


def segment_head(parts, cues, cluster_bytes):
    """Segment header, seek head, metadata and cues. Fixed-width numbers keep
    the size independent of the positions stored inside."""
    def make(base):
        cue = el("Cues", *[
            el("CuePoint", el("CueTime", t), el("CueTrackPositions", el("CueTrack", tr),
               uint8("CueClusterPosition", base + p), extra)) for t, tr, p, extra in cues]) if cues else b""
        allp = parts + ([("Cues", cue)] if cue else [])

        def seekhead(off):
            s = []
            for name, raw in allp:
                s.append(el("Seek", el("SeekID", enc_id(ID[name])), uint8("SeekPosition", off)))
                off += len(raw)
            return el("SeekHead", *s)
        sh = seekhead(0)
        return seekhead(len(sh)) + b"".join(r for _, r in allp)
    n = len(make(0))
    body = make(n)
    assert len(body) == n
    return enc_id(ID["Segment"]) + enc_size(n + cluster_bytes, 8) + body


# ---------------------------------------------------------------- titles
NOTES = []                # what the user should know about an export


def repack(path, fixed):
    """Any video as an MKV. Picture and sound stay as they are, unless Matroska cannot hold them."""
    got = json.loads(run(["ffprobe", "-v", "error", "-show_entries", "stream=codec_type,codec_name:format=format_name", "-of", "json", path]))
    kind = lambda k: [s.get("codec_name") for s in got.get("streams", []) if s.get("codec_type") == k]
    how = ["-c", "copy"]
    for n, c in enumerate(kind("audio")):
        if c in ("pcm_bluray", "pcm_dvd"):
            how += [f"-c:a:{n}", "flac"]           # loses nothing
    if "avi" in got.get("format", {}).get("format_name", "") and kind("video")[:1] == ["h264"]:
        how += ["-bsf:v", "dts2pts"]               # AVI does not say when each picture is shown
    cmd = ["ffmpeg", "-y", "-v", "error", "-fflags", "+genpts", "-i", path, "-map", "0:V", "-map", "0:a?"]
    text = [*how, "-c:s", "srt"]
    ways = [[*cmd, "-map", "0:s?", *w] for w in ((text, how) if "mov_text" in kind("subtitle") else (how, text))] + [[*cmd, *how]]
    for n, way in enumerate(ways):
        try:
            run([*way, fixed])
            if n == len(ways) - 1 and kind("subtitle"):
                NOTES.append(f"“{os.path.basename(path)}”: its subtitles were left out, because an MKV cannot hold this kind.")
            return
        except BuildError:
            if n == len(ways) - 1:
                raise


class Title:
    """One source video, ready to be copied into the output."""

    def __init__(self, path, tmp, idx, used, subs=()):
        self.path = path
        try:
            self.head, segs = open_segments(path)
            self.seg = segs[0]
            if not self.seg.duration_ns or not self.seg.clusters:
                raise MatroskaError("no duration")
        except MatroskaError:
            # MP4, live recordings, odd files: repack without re-encoding
            fixed = os.path.join(tmp, f"title{idx}.mkv")
            repack(path, fixed)
            self.path = fixed
            self.head, segs = open_segments(fixed)
            self.seg = segs[0]
        old = project_in(segs, self.path)
        if old and len(segs) == 1:
            raise BuildError(f"{os.path.basename(path)} is only a menu. Add the films beside it instead.")
        self.chapters = self.seg.get("Chapters")
        if subs:
            self.add_subs(subs, tmp, idx)
        if old and "original_chapters" in old:
            o = old["original_chapters"]
            self.chapters = base64.b64decode(o) if o else None
        self.shift = 0
        self.tracks = max(uint(find(t, "TrackNumber")) for i, t, _ in
                          children(self.seg.get("Tracks")) if i == ID["TrackEntry"])
        self.uid = self.seg.uid
        if not self.uid or len(self.uid) != 16 or self.uid in used:
            self.uid = uuid.uuid4().bytes
        used.add(self.uid)

    def add_subs(self, subs, tmp, idx):
        """Repack with extra subtitle tracks. Picture and sound are copied as they are."""
        have = json.loads(run(["ffprobe", "-v", "error", "-select_streams", "s", "-show_entries", "stream=index",
                               "-of", "json", self.path])).get("streams", [])
        cmd = ["ffmpeg", "-y", "-v", "error", "-i", self.path]
        for s in subs:
            cmd += ["-itsoffset", f"{s.get('delay', 0) / 1000:.3f}", "-i", s["path"]]
        cmd += ["-map", "0:V", "-map", "0:a?", "-map", "0:s?", "-map", "0:t?", "-c", "copy"]
        for k, s in enumerate(subs):
            n = len(have) + k
            cmd += ["-map", f"{k + 1}:s:0", f"-c:s:{n}", "copy" if s["path"].endswith((".ass", ".ssa")) else "srt",
                    f"-metadata:s:s:{n}", f"language={s['lang']}", f"-metadata:s:s:{n}", f"title={s['name']}",
                    f"-disposition:s:{n}", "default" if s.get("default") else "0"]
        fixed = os.path.join(tmp, f"subs{idx}.mkv")
        run(cmd + [fixed])
        self.path = fixed
        self.head, segs = open_segments(fixed)
        self.seg = segs[0]

    def parts(self, chapters):
        s = self.seg
        info = [raw for i, _, raw in children(s.get("Info")) if i not in (ID["SegmentUID"], ID["CRC"])]
        out = [("Info", el("Info", el("SegmentUID", self.uid), *info)),
               ("Tracks", el("Tracks", *map(self.renumber, children(s.get("Tracks")))))]
        if chapters:
            out.append(("Chapters", el("Chapters", chapters)))
        for n in ("Tags", "Attachments"):
            if s.get(n):
                out.append((n, el(n, s.get(n))))
        return out

    def renumber(self, child):
        i, data, raw = child
        if i != ID["TrackEntry"] or not self.shift:
            return raw
        return el("TrackEntry", *[el("TrackNumber", uint(d) + self.shift) if j == ID["TrackNumber"] else r
                                  for j, d, r in children(data) if j != ID["CRC"]])

    def write(self, out, chapters, progress):
        s = self.seg
        new, pos = {}, 0
        for off, ln in s.clusters:
            new[off - s.data_start] = pos
            pos += ln
        cues = []
        drop = {ID["CueTrack"], ID["CueClusterPosition"], ID["CRC"]}
        for i, cp, _ in children(s.get("Cues") or b""):
            if i != ID["CuePoint"]:
                continue
            t = uint(find(cp, "CueTime") or b"\0")
            for j, tp, _ in children(cp):
                if j == ID["CueTrackPositions"]:
                    p = new.get(uint(find(tp, "CueClusterPosition") or b"\0"))
                    if p is not None:
                        extra = b"".join(r for k, _, r in children(tp) if k not in drop)
                        cues.append((t, uint(find(tp, "CueTrack")) + self.shift, p, extra))
        head = segment_head(self.parts(chapters), cues, pos)
        out.write(head)
        base = out.tell() - (len(head) - 12)     # start of segment data
        with open(self.path, "rb") as f:
            for off, ln in s.clusters:
                at = out.tell() - base
                f.seek(off)
                raw = f.read(ln)
                if len(raw) != ln:
                    raise BuildError("source file changed while reading")
                out.write(fix_cluster(raw, at, self.shift))
                progress(ln)


def fix_cluster(raw, at, shift):
    """Update the optional Position and CRC of a cluster; renumber its tracks."""
    raw = bytearray(raw)
    p = 4 + 9 - raw[4].bit_length()
    body, crc, changed = p, None, False
    while p < len(raw):
        il = 9 - raw[p].bit_length()
        i = int.from_bytes(raw[p:p + il], "big")
        sl = 9 - raw[p + il].bit_length()
        n = int.from_bytes(raw[p + il:p + il + sl], "big") & ((1 << (7 * sl)) - 1)
        d = p + il + sl
        if i == ID["CRC"] and p == body:
            crc = d
        elif i == ID["Position"] and at < 1 << (8 * n):
            raw[d:d + n] = at.to_bytes(n, "big")
            changed = True
        elif shift and i == ID["SimpleBlock"]:
            raw[d] += shift
        elif shift and i == ID["BlockGroup"]:
            q = d
            while q < d + n:
                w = 9 - raw[q].bit_length()
                j = int.from_bytes(raw[q:q + w], "big")
                x = 9 - raw[q + w].bit_length()
                m = int.from_bytes(raw[q + w:q + w + x], "big") & ((1 << (7 * x)) - 1)
                if j == ID["Block"]:
                    raw[q + w + x] += shift
                q += w + x + m
        elif not shift and i in (ID["SimpleBlock"], ID["BlockGroup"]):
            break
        p = d + n
    if crc and (changed or shift):
        raw[crc:crc + 4] = zlib.crc32(raw[crc + 4:]).to_bytes(4, "little")
    return raw


HAS_NAME = re.compile(r"/|\\\\|[A-Za-z]:[\\/]|file:", re.I)      # how a full path starts, on every system


def shareable(p, films):
    """The project as it goes into the new file. Anybody can read it there, so it names files but never their folders."""
    def clean(x, key=""):
        if isinstance(x, dict):
            return {k: clean(v, k) for k, v in x.items()}
        if isinstance(x, list):
            return [clean(v, key) for v in x]
        if isinstance(x, str) and key not in ("name", "heading", "label", "text") and HAS_NAME.match(x):
            return None if key == "thumb" else re.split(r"[\\/]", x)[-1]
        return x
    out = clean(p)
    for t, name in zip(out["titles"], films):
        t["path"] = name
        t.pop("subs", None)            # they are inside the film now
    return dict(out, films=films)


def project_in(segs, path):
    for s in reversed(segs):          # older versions wrote the films and the menu into one file
        for i, f, _ in children(s.get("Attachments") or b""):
            if i == ID["AttachedFile"] and find(f, "FileName") == PROJECT_FILE.encode():
                return json.loads(find(f, "FileData"))
    return None


def read_project(path):
    """The project stored in a file made by this app, or None."""
    try:
        _, segs = open_segments(path)
    except (MatroskaError, OSError):
        return None
    p = project_in(segs, path)
    if p and len(segs) == 1:           # the films are beside the menu
        for t in p.get("titles") or ():
            if t.get("path") and not HAS_NAME.match(t["path"]):
                t["path"] = os.path.join(os.path.dirname(os.path.abspath(path)), t["path"])
    return p


# ---------------------------------------------------------------- export
@contextlib.contextmanager
def dropped(ex):
    """When something fails or the export is stopped, work that has not begun is not begun."""
    try:
        yield
    except BaseException:
        ex.shutdown(wait=False, cancel_futures=True)
        raise


def export(p, dest, progress=lambda frac, text: None):
    problems = check(p)
    if problems:
        raise BuildError("\n".join(problems))
    dest = os.path.abspath(dest)
    if any(os.path.exists(dest) and os.path.samefile(dest, t["path"]) for t in p["titles"]):
        raise BuildError("Choose a new file name. The original video is never overwritten.")
    menus = [m for m in p["menus"] if m["buttons"]]
    first = p["first"]
    if first["type"] == "menu":
        menus.sort(key=lambda m: m["id"] != first["id"])
    menus = render.signed(menus, first)
    if not dest.lower().endswith(".mkv"):
        dest += ".mkv"
    folder = dest[:-4]
    if os.path.exists(folder) and (not os.path.isdir(folder) or os.listdir(folder)):
        raise BuildError(f"There already is a folder named {os.path.basename(folder)} here. Choose a new name.")
    part, made = folder + ".part", False
    if os.path.exists(part):
        raise BuildError(f"“{os.path.basename(part)}” is left here from an export that was cut off. Delete it, or choose a new name.")
    tmp = tempfile.mkdtemp(prefix=".mkvmenu-", dir=os.path.dirname(dest))
    render.TMP = tmp
    try:
        used = set()
        progress(0, "Reading videos")
        titles = [Title(t["path"], tmp, i, used, t.get("subs") or ()) for i, t in enumerate(p["titles"])]
        base = 0

        menu_format(soft_menus([t["path"] for t in p["titles"]]))

        # number every jump target
        # A page that appears with an animation has one more: its first loop.
        pgc, menu_pgc, enter_pgc, title_pgc, tail_pgc = 1, {}, {}, {}, {}
        for m in menus:
            menu_pgc[m["id"]] = list(range(pgc, pgc + len(m["buttons"])))
            pgc += len(m["buttons"])
            enter_pgc[m["id"]] = menu_pgc[m["id"]][0]
            if motion.entering(m):
                enter_pgc[m["id"]] = pgc
                pgc += 1
        spans = {}
        for t, src in zip(p["titles"], titles):
            end = src.seg.duration_ns
            starts = [(c["name"], c["start"] * MS) for c in t["chapters"]] or [(t["name"], 0)]
            starts = [s for s in starts if s[1] < end] or [(t["name"], 0)]
            starts[0] = (starts[0][0], 0)
            spans[t["id"]] = [(n, s, e) for (n, s), e in
                              zip(starts, [s for _, s in starts[1:]] + [end])]
            title_pgc[t["id"]] = list(range(pgc, pgc + len(starts)))
            pgc += len(starts)
            tail_pgc[t["id"]] = pgc
            pgc += 1
        stop_pgc = pgc

        def resolve(t):
            if t["type"] == "stop":
                return stop_pgc
            if t["type"] == "menu":
                return enter_pgc[t["id"]]
            l = title_pgc[t["id"]]
            return l[min(t.get("chapter", 0), len(l) - 1)]

        # Chapters are laid out on one virtual timeline. Each jump target is a
        # zero-length "landing" chapter right before the real one: VLC resets its
        # clock when it walks from one chapter to the next, but not when a button
        # jumps, and would otherwise freeze until the clock catches up.
        muid = uuid.uuid4().bytes
        serial = iter(range(1, 1 << 30))

        def landing(num, name):
            return atom(next(serial), name, 0, 0, pgc=num)

        # After running a "leave" command VLC believes it is in the chapter that
        # follows, and will run that one's leave command too. So every chapter
        # with such a command is followed by a blank that has none.
        def spacer():
            return atom(next(serial), "", 0, 40 * MS)

        # Skipping lands in one of these. They point into the long last picture of the menu video,
        # after its data, so VLC finishes them at once and follows their leave command.
        nothing = 2000 + sum(loop_ms(m) * (len(m["buttons"]) + 1) for m in menus) + 60000

        def guard(goto, seconds=GUARD):
            return atom(next(serial), "", nothing * MS, (nothing + seconds * 1000) * MS,
                        leave=link(goto)) + spacer()

        # encode the menu pages; the first two seconds are black filler
        def sides(m, k):
            num = menu_pgc[m["id"]]
            if loop_ms(m) > KEY_LOOP * 1000:
                return num[k], num[k]
            up, down, left, right = neighbours(m["buttons"], k)
            # Nothing beside it: walk through the list, because VLC also changes the volume with Up and Down.
            return num[up if left == k else left], num[down if right == k else right]
        states, plan, pages, at = [], [], {}, 0
        workers = max(1, min(4, (os.cpu_count() or 2) // 2))
        with cf.ThreadPoolExecutor(workers) as ex, dropped(ex):
            plan.append((ex.submit(encode_state, None, None, tmp, "black", 2000),
                         ex.submit(encode_audio, None, tmp, "ablack", 2000), b"", 2000, None))
            for mi, m in enumerate(menus):
                ms, n = loop_ms(m), len(m["buttons"])
                a = ex.submit(encode_audio, m, tmp, f"a{mi}", ms)
                acts = [resolve(b["target"]) for b in m["buttons"]]
                back = ex.submit(moving_back, m, tmp, f"b{mi}", ms) if motion.drifting(m) else None
                looks = [(k, b, menu_pgc[m["id"]][k], False) for k, b in enumerate(m["buttons"])]
                if motion.entering(m):
                    looks.insert(0, (0, m["buttons"][0], enter_pgc[m["id"]], True))
                for k, b, num, enter in looks:
                    v = ex.submit(encode_state, m, b["id"], tmp, f"v{mi}_{k}" + "e" * enter, ms, enter, back)
                    after = resolve(m["timeout"]) if m.get("timeout") else menu_pgc[m["id"]][k]
                    plan.append((v, a, button_packet(m["buttons"], k, acts, menu_pgc[m["id"]]), ms,
                                 (num, m["name"], after, n + 1 + k, *sides(m, k))))
            for n, (v, a, pk, ms, info) in enumerate(plan):
                states.append((v.result(), a.result(), pk, at, ms))
                if info:
                    num, name, after, slot, left, right = info
                    opening = first["type"] == "menu" and num == enter_pgc[menus[0]["id"]]
                    pages[num] = (b"" if opening else guard(left)) + landing(num, name) + atom(
                        next(serial), name, at * MS, (at + ms) * MS, enter=set_button(slot),
                        leave=link(after)) + spacer() + guard(right)
                at += ms
                progress(0.4 * (n + 1) / len(plan), "Drawing menus")

        movie = []
        for t in sorted(p["titles"], key=lambda t: not (first["type"] == "title" and first["id"] == t["id"])):
            src, sp = titles[p["titles"].index(t)], spans[t["id"]]
            if movie or first["type"] == "menu":
                movie.append(guard(title_pgc[t["id"]][0]))      # skipping back at the start
            for k, (n, s, e) in enumerate(sp):
                movie += [landing(title_pgc[t["id"]][k], n),
                          atom(next(serial), n, s, e, src.uid, hidden=False,
                               leave=link(tail_pgc[t["id"]]) if k == len(sp) - 1 else None)]
            # a moment of black, directly after the video, lets its end play out
            movie.append(atom(next(serial), "", 0, 1500 * MS, pgc=tail_pgc[t["id"]],
                              leave=link(resolve(t["end"]))) + spacer()
                         + guard(resolve(t["end"]), 61))        # skipping past the end
        # VLC's menu key goes to the third chapter it can see, so the first three all are the menu.
        # That one has to jump: walking on from there, VLC would keep the button that was chosen last.
        lead = [*(atom(next(serial), menus[0]["name"], 0, 0, hidden=False) for _ in range(2)),
                atom(next(serial), menus[0]["name"], 0, 40 * MS, hidden=False, leave=link(enter_pgc[menus[0]["id"]])), spacer(),
                pages.pop(enter_pgc[menus[0]["id"]])] if first["type"] == "menu" else []
        rest = [pages[k] for k in sorted(pages, reverse=True)]   # reversed: other players skip them
        edition = el("EditionEntry", el("EditionUID", 1), el("EditionFlagHidden", 0),
                     el("EditionFlagDefault", 1), el("EditionFlagOrdered", 1), *lead, *movie, *rest,
                     landing(stop_pgc, ""), atom(next(serial), "", 40 * MS, 120 * MS))

        files = film_names([t["name"] for t in p["titles"]], os.path.basename(dest))
        saved = shareable(p, files)
        from . import webmenu             # the same menu as a web page, for the menu player
        mhead, mclusters = menu_segment(states, muid, json.dumps(saved).encode(), base,
                                        webmenu.page(webmenu.describe(p, motion.entering)), nothing + 62000, edition)

        total = sum(l for t in titles for _, l in t.seg.clusters) or 1
        free = shutil.disk_usage(os.path.dirname(folder)).free
        if free < total + sum(map(len, mclusters)) + (16 << 20):
            raise BuildError("Not enough free disk space for the new files.")
        done = 0

        def step(n):
            nonlocal done
            done += n
            progress(0.4 + 0.6 * done / total, "Copying video")
        # RFC 9559 allows one segment in a file. The chapters of the menu file link to the films (section 17.2),
        # and players look for those in the same folder.
        os.mkdir(part)
        made = True
        for t, name in zip(titles, files):
            with open(os.path.join(part, name), "wb") as out:
                out.write(el("EBML", t.head))
                t.write(out, t.chapters, step)
            if os.path.dirname(t.path) == tmp:
                with contextlib.suppress(OSError):
                    os.remove(t.path)     # its repacked copy has done its work
        with open(os.path.join(part, os.path.basename(dest)), "wb") as out:
            out.write(el("EBML", open_segments(states[0][0])[0]) + mhead)
            for c in mclusters:
                out.write(c)
        if os.path.isdir(folder):
            os.rmdir(folder)              # it was empty when we looked; fails if that changed
        for wait in (0.5, 1, 2, 4, 0):
            try:
                os.rename(part, folder)
                break
            except OSError:               # on Windows a virus scanner may still be reading a new file
                if not wait or not host.WINDOWS:
                    raise
                time.sleep(wait)
        progress(1, "Done")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
        if made:
            shutil.rmtree(part, ignore_errors=True)
    return os.path.join(folder, os.path.basename(dest))


def film_names(names, menu):
    """A file name for each film that every system accepts, all different and none like the menu's."""
    used, out = {menu.lower()}, []
    for n in names:
        n = re.sub(r'[\x00-\x1f<>:"/\\|?*]', " ", n).strip(" .")[:80].strip(" .") or "Film"
        if re.fullmatch(r"(?i)(con|prn|aux|nul|com\d|lpt\d)(\..*)?", n):
            n += " film"
        k, name = 2, n + ".mkv"
        while name.lower() in used:
            name, k = f"{n} {k}.mkv", k + 1
        used.add(name.lower())
        out.append(name)
    return out


def atom(uid, name, start, end, seg_uid=None, pgc=None, enter=None, leave=None, hidden=True):
    """One chapter of the menu video, or of the film with seg_uid; optionally a jump target (pgc) and with DVD commands."""
    proc = []
    if pgc is not None:
        proc.append(el("ChapProcessPrivate", struct.pack(">BHBI", 0x20, pgc, 0, 0)))
    for when, cmd in ((1, enter), (2, leave)):
        if cmd:
            proc.append(el("ChapProcessCommand", el("ChapProcessTime", when),
                           el("ChapProcessData", b"\x01" + cmd)))
    return el("ChapterAtom", el("ChapterUID", uid), el("ChapterTimeStart", start),
              el("ChapterTimeEnd", end), el("ChapterFlagHidden", int(hidden)),
              el("ChapterFlagEnabled", 1), el("ChapterSegmentUID", seg_uid) if seg_uid else b"",
              el("ChapProcess", el("ChapProcessCodecID", 1), *proc) if proc else b"",
              el("ChapterDisplay", el("ChapString", name), el("ChapLanguage", "und")) if name else b"")


def remove_menu(path, dest):
    """Write the first title back out without any menu."""
    if os.path.exists(dest) and os.path.samefile(path, dest):
        raise BuildError("Choose a new file name.")
    if not read_project(path):
        raise BuildError("This file has no menu made by Video Menu Studio.")
    if len(open_segments(path)[1]) == 1:
        raise BuildError("The films beside this menu file are normal videos without a menu.")
    with tempfile.TemporaryDirectory() as tmp:
        t = Title(path, tmp, 0, set())
        with open(dest, "wb") as out:
            out.write(el("EBML", t.head))
            t.write(out, t.chapters, lambda n: None)
