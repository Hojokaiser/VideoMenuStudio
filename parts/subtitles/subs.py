"""Subtitles: search OpenSubtitles, read files, keep clean UTF-8 copies."""
import json
import os
import re
import struct
import urllib.error
import urllib.parse
import urllib.request
import uuid

from . import host

API = "https://api.opensubtitles.com/api/v1"
AGENT = "VideoMenuStudio v1.0"            # the service requires the program's name here
STORE = os.path.join(host.DATA, "subtitles")
EXTS = ["srt", "vtt", "ass", "ssa"]
# search code, code stored in the MKV, name, old Windows code page of its subtitle files
LANGS = [("en", "eng", "English", "cp1252"), ("de", "ger", "German", "cp1252"), ("af", "afr", "Afrikaans", "cp1252"),
         ("fr", "fre", "French", "cp1252"), ("es", "spa", "Spanish", "cp1252"), ("it", "ita", "Italian", "cp1252"),
         ("nl", "dut", "Dutch", "cp1252"), ("pt-pt", "por", "Portuguese", "cp1252"),
         ("pt-br", "por", "Portuguese (Brazil)", "cp1252"), ("da", "dan", "Danish", "cp1252"),
         ("sv", "swe", "Swedish", "cp1252"), ("no", "nor", "Norwegian", "cp1252"), ("fi", "fin", "Finnish", "cp1252"),
         ("pl", "pol", "Polish", "cp1250"), ("cs", "cze", "Czech", "cp1250"), ("hu", "hun", "Hungarian", "cp1250"),
         ("ro", "rum", "Romanian", "cp1250"), ("ru", "rus", "Russian", "cp1251"), ("uk", "ukr", "Ukrainian", "cp1251"),
         ("el", "gre", "Greek", "cp1253"), ("tr", "tur", "Turkish", "cp1254"), ("he", "heb", "Hebrew", "cp1255"),
         ("ar", "ara", "Arabic", "cp1256"), ("ja", "jpn", "Japanese", "cp932"), ("ko", "kor", "Korean", "cp949"),
         ("zh-cn", "chi", "Chinese (simplified)", "gb18030"), ("zh-tw", "chi", "Chinese (traditional)", "big5")]


class SubsError(Exception):
    pass


def lang(code):
    return next((l for l in LANGS if l[0] == code), LANGS[0])


def movie_hash(path):
    """OpenSubtitles' file fingerprint: size plus the first and last 64 KiB."""
    size = os.path.getsize(path)
    if size < 131072:
        return None
    total = size
    with open(path, "rb") as f:
        for at in (0, size - 65536):
            f.seek(at)
            total += sum(struct.unpack("<8192Q", f.read(65536)))
    return f"{total & 0xFFFFFFFFFFFFFFFF:016x}"


def call(path, key, body=None):
    req = urllib.request.Request(API + path, data=json.dumps(body).encode() if body else None,
                                 headers={"Api-Key": key, "User-Agent": AGENT, "Accept": "application/json",
                                          **({"Content-Type": "application/json"} if body else {})})
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return json.loads(r.read(10 << 20))
    except urllib.error.HTTPError as e:
        try:
            why = json.loads(e.read(10000)).get("message") or ""
        except (ValueError, AttributeError):
            why = ""
        if e.code in (401, 403):
            raise SubsError("OpenSubtitles did not accept your key. Check it on their website.") from e
        if e.code in (406, 429):
            raise SubsError(why or "The download limit is reached. Try again later.") from e
        raise SubsError(why or f"OpenSubtitles answered with error {e.code}.") from e
    except (OSError, ValueError) as e:
        raise SubsError("Could not reach OpenSubtitles. Check your connection.") from e


def search(query, code, key, path=None):
    """Matches for this exact file first, then by title."""
    ask = {"languages": code, "query": query.strip().lower()}
    h = movie_hash(path) if path else None
    if h:
        ask["moviehash"] = h
    data = call("/subtitles?" + urllib.parse.urlencode(sorted(ask.items())), key).get("data", [])
    out = []
    for d in data:
        a = d.get("attributes", {})
        files = a.get("files") or []
        if len(files) != 1:              # split over several discs: does not fit one video
            continue
        f = a.get("feature_details") or {}
        out.append({"file": files[0]["file_id"], "release": a.get("release") or files[0].get("file_name") or "Subtitle",
                    "movie": " ".join(str(x) for x in (f.get("title"), f.get("year")) if x),
                    "exact": bool(a.get("moviehash_match")), "count": a.get("download_count") or 0,
                    "deaf": bool(a.get("hearing_impaired")),
                    "machine": bool(a.get("machine_translated") or a.get("ai_translated"))})
    out.sort(key=lambda x: (not x["exact"], x["machine"], -x["count"]))
    return out


def download(hit, code, key):
    r = call("/download", key, {"file_id": hit["file"]})
    link = r.get("link") or ""
    if not link.startswith("https://"):
        raise SubsError(r.get("message") or "OpenSubtitles gave no download link.")
    try:
        req = urllib.request.Request(link, headers={"User-Agent": AGENT})      # no key: another server
        with urllib.request.urlopen(req, timeout=30) as f:
            raw = f.read(20 << 20)
    except OSError as e:
        raise SubsError("The download failed. Try again.") from e
    return store(raw, code, "srt")


def website(query):
    return "https://www.opensubtitles.org/en/search2/sublanguageid-all/moviename-" + urllib.parse.quote(query.strip())


def decode(raw, page):
    for enc in ("utf-8-sig", "utf-16" if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else page, "cp1252"):
        try:
            return raw.decode(enc)
        except UnicodeDecodeError:
            pass
    return raw.decode(page, "replace")


def store(raw, code, ext):
    """Save a subtitle as UTF-8 in the app's own folder and describe it."""
    l = lang(code)
    text = decode(raw, l[3]).replace("\r\n", "\n").replace("\r", "\n")
    n = len(re.findall(r"^\s*(?:\d+:)?\d+:\d+[,.]\d+\s*-->", text, re.M)) if ext in ("srt", "vtt") else text.count("\nDialogue:")
    if not n:
        raise SubsError("This file has no subtitles that can be read.")
    os.makedirs(STORE, exist_ok=True)
    out = os.path.join(STORE, f"{uuid.uuid4().hex[:12]}.{ext}")
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    return {"path": out, "lang": l[1], "name": l[2], "delay": 0, "lines": n}


def from_file(path, code):
    ext = os.path.splitext(path)[1].lower().lstrip(".")
    if ext not in EXTS:
        raise SubsError("Use an SRT, VTT, ASS or SSA file.")
    with open(path, "rb") as f:
        return store(f.read(20 << 20), code, ext)
