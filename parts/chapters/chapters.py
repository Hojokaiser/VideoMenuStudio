"""Chapter names from the ChapterDB archive or from a chapter file.

The archive's title index is downloaded once and searched here, so what is typed
into the search box never leaves the computer. Only the chosen entry is fetched.
"""
import html
import json
import os
import re
import time
import urllib.request
import xml.etree.ElementTree as ET

from .host import CACHE

SITE = "https://chapterdb.plex.tv"
INDEX = os.path.join(CACHE, "chapterdb.json")
KEEP = 30 * 86400            # the archive is frozen, so a month-old copy is fine
HAS_NAMES = 2
NOISE = re.compile(r"\b(\d{3,4}[pi]|[xh]\.?26[45]|hevc|avc|blu-?ray|b[dr]rip|dvd(rip)?|web(-?dl|rip)?|remux|"
                   r"uhd|4k|hdr\d*|dts|ac3|aac|extended|unrated|remastered|title|t\d\d)\b.*", re.I)


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "chapter-names"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return r.read(20 << 20)


def index():
    """The archive's rows: [id, title, type, duration ms, user, votes, flags, created]."""
    fresh = os.path.exists(INDEX) and time.time() - os.path.getmtime(INDEX) < KEEP
    if not fresh:
        try:
            raw = get(SITE + "/data/browse.json")
            json.loads(raw)["rows"]
            os.makedirs(CACHE, exist_ok=True)
            with open(INDEX + ".tmp", "wb") as f:
                f.write(raw)
            os.replace(INDEX + ".tmp", INDEX)
        except (OSError, ValueError, KeyError):
            if not os.path.exists(INDEX):
                raise
    with open(INDEX, encoding="utf-8") as f:
        return json.load(f)


def guess(name):
    """A movie title from a file name: 'The.Film.1999.1080p' gives 'The Film'."""
    s = re.sub(r"[._]+", " ", name)
    s = re.sub(r"[\[(].*", "", s) if re.match(r"\s*[^\[(\s]", s) else s
    s = NOISE.sub("", s)
    s = re.sub(r"(?<=\S)\s+(19|20)\d\d\b.*", "", s)
    return s.strip(" -") or name


def words(s):
    return re.findall(r"\w+", s.lower().replace("'", "").replace("’", ""))


def search(query, duration, limit=40):
    """Entries whose title has every word, closest running time first."""
    want = words(query)
    if not want:
        return []
    data, out = index(), []
    for r in data["rows"]:
        if not r[6] & HAS_NAMES:
            continue
        have = words(r[1])
        if all(any(h.startswith(w) for h in have) for w in want):
            diff = abs(r[3] - duration) if r[3] and duration else 1 << 40
            exact = have[:len(want)] == want and len(have) <= len(want) + 2
            out.append(((not exact, min(diff // 5000, 60), -r[5]),
                        {"id": r[0], "title": r[1], "kind": data["types"][r[2]], "duration": r[3],
                         "votes": r[5]}))
    out.sort(key=lambda x: x[0])
    return [x for _, x in out[:limit]]


def fetch(i):
    return parse(get(f"{SITE}/browse/{int(i)}.xml").decode("utf-8", "replace"))


def ms(text):
    h, m, s = text.strip().replace(",", ".").split(":")
    return round((int(h) * 3600 + int(m) * 60 + float(s)) * 1000)


def parse(text):
    """Chapters from Matroska XML, OGM text or FFmpeg metadata: [{name, start}]."""
    text = text.lstrip("\ufeff").strip()
    out = []
    if text.startswith("<"):
        if "<!ENTITY" in text:
            raise ValueError("unsupported chapter file")
        for a in ET.fromstring(text.encode()).iter("ChapterAtom"):
            start, name = a.findtext("ChapterTimeStart"), a.findtext("ChapterDisplay/ChapterString")
            if start:
                out.append((ms(start), name))
        if not out:                 # ChapterGrabber, the archive's own format
            out = [(ms(c.get("time")), c.get("name")) for c in ET.fromstring(text.encode()).iter()
                   if c.tag.endswith("}chapter") and c.get("time")]
    elif text.startswith(";FFMETADATA"):
        for block in text.split("[CHAPTER]")[1:]:
            f = dict(re.findall(r"^(\w+)=(.*)$", block.split("\n[")[0], re.M))
            a, b = (f.get("TIMEBASE") or "1/1000000000").split("/")
            out.append((round(int(f["START"]) * int(a) * 1000 / int(b)), re.sub(r"\\(.)", r"\1", f.get("title", ""))))
    else:
        times = dict(re.findall(r"^CHAPTER(\d+)=(\S+)", text, re.M))
        names = dict(re.findall(r"^CHAPTER(\d+)NAME=(.*)$", text, re.M))
        out = [(ms(v), names.get(k)) for k, v in times.items()]
    if not out:
        raise ValueError("no chapters")
    out.sort(key=lambda c: c[0])
    return [{"name": html.unescape((n or "").strip()) or f"Chapter {i}", "start": s}
            for i, (s, n) in enumerate(out, 1)]


def rename(have, found, duration=0, other=0):
    """New names for the chapters a video already has, or None where nothing fits.

    Same number of chapters: match in order. Otherwise match by time, allowing for a
    version that runs faster or slower.
    """
    if len(have) == len(found):
        return [c["name"] for c in found]
    k = duration / other if duration and other and 0.94 < duration / other < 1.06 else 1
    out, used = [], set()
    for c in have:
        i = min(range(len(found)), key=lambda i: abs(found[i]["start"] * k - c["start"]))
        ok = abs(found[i]["start"] * k - c["start"]) < 15000 and i not in used
        used.add(i)
        out.append(found[i]["name"] if ok else None)
    return out


def apply_names(p, t, names):
    """Rename chapters, and buttons that still carry the old chapter name."""
    for k, new in enumerate(names):
        if not new:
            continue
        old, t["chapters"][k]["name"] = t["chapters"][k]["name"], new
        for m in p["menus"]:
            for b in m["buttons"]:
                g = b["target"]
                if b["label"] == old and g and g["type"] == "title" and g["id"] == t["id"] and g.get("chapter", 0) == k:
                    b["label"] = new


def replace(p, t, new):
    """Use a new chapter list. Links move to the chapter nearest in time."""
    old = t["chapters"]
    t["chapters"] = new
    for m in p["menus"]:
        for b in m["buttons"]:
            g = b["target"]
            if not (g and g["type"] == "title" and g["id"] == t["id"] and old):
                continue
            was = old[g.get("chapter", 0)]
            k = min(range(len(new)), key=lambda i: abs(new[i]["start"] - was["start"])) if g.get("chapter") else 0
            if b["label"] == was["name"]:
                b["label"] = new[k]["name"]
                if b.get("thumb") and b["thumb"] == was.get("thumb"):
                    b["thumb"] = new[k].get("thumb")
            b["target"] = dict(g, chapter=k)
