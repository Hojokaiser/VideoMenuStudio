"""What all parts agree on: reading a video, checking a project, how the keys move between buttons."""
import json
import os

from . import host

FPS, GOP = 25, 50
MAX_BUTTONS = 18          # VLC has 36 slots; each button needs one for mouse, one for keys
KEY_LOOP = 8              # seconds; MKV pages up to this length support Left and Right
VIDEO = ["mkv", "mp4", "m4v", "mov", "avi", "webm", "ts", "m2ts", "mpg", "mpeg", "vob", "wmv", "flv"]
IMAGE = ["png", "jpg", "jpeg", "webp", "bmp", "tif", "tiff"]
AUDIO = ["mp3", "flac", "ogg", "opus", "wav", "m4a", "aac", "mka"]


class BuildError(Exception):
    pass


def run(cmd):
    r = host.run(cmd)
    if r.returncode:
        raise BuildError((r.stderr.strip().splitlines() or ["ffmpeg failed"])[-1])
    return r.stdout


def probe(path):
    """Duration (ms), chapters and video size of any media file."""
    j = json.loads(run(["ffprobe", "-v", "error", "-show_format", "-show_chapters",
                        "-show_streams", "-of", "json", path]))
    v = next((s for s in j["streams"] if s["codec_type"] == "video"
              and not s.get("disposition", {}).get("attached_pic")), None)
    if not v:
        raise BuildError(f"{os.path.basename(path)} has no video")
    ch = [{"name": c.get("tags", {}).get("title") or f"Chapter {i}",
           "start": int(float(c["start_time"]) * 1000)}
          for i, c in enumerate(j.get("chapters", []), 1)]
    return {"duration": int(float(j["format"].get("duration", 0)) * 1000),
            "chapters": ch, "width": v.get("width"), "height": v.get("height")}


def target_exists(p, t):
    if not t:
        return False
    if t["type"] == "stop":
        return True
    if t["type"] == "menu":
        return any(m["id"] == t["id"] and m["buttons"] for m in p["menus"])
    ti = next((x for x in p["titles"] if x["id"] == t["id"]), None)
    return bool(ti) and t.get("chapter", 0) < max(1, len(ti["chapters"]))


def check(p):
    """List of problems that would stop an export."""
    out = []
    if not p["titles"]:
        out.append("Add a video first.")
    if not any(m["buttons"] for m in p["menus"]):
        out.append("Add a menu with at least one button.")
    for t in p["titles"]:
        if not os.path.exists(t["path"]):
            out.append(f"Video file is missing: {t['path']}")
        for s in t.get("subs") or ():
            if not os.path.exists(s["path"]):
                out.append(f"“{t['name']}”: the {s['name']} subtitle file is missing.")
        if not target_exists(p, t.get("end")):
            out.append(f"“{t['name']}”: choose what happens when it ends.")
    for m in p["menus"]:
        if not m["buttons"]:
            out.append(f"Menu “{m['name']}” has no buttons.")
        if len(m["buttons"]) > MAX_BUTTONS:
            out.append(f"Menu “{m['name']}” has more than {MAX_BUTTONS} buttons.")
        for b in m["buttons"]:
            if not target_exists(p, b.get("target")):
                out.append(f"Menu “{m['name']}”: button “{b['label']}” leads nowhere.")
        if m.get("timeout") and not target_exists(p, m["timeout"]):
            out.append(f"Menu “{m['name']}”: its “after one loop” target is gone.")
        for k in ("bg_image", "bg_video", "music"):
            if m.get(k) and not os.path.exists(m[k]):
                out.append(f"Menu “{m['name']}”: file is missing: {m[k]}")
        for i in m.get("items") or ():
            if i["type"] in ("image", "clip"):
                if not i.get("path"):
                    out.append(f"Menu “{m['name']}”: choose a file for the empty {i['type']}, or delete it.")
                elif not os.path.exists(i["path"]):
                    out.append(f"Menu “{m['name']}”: file is missing: {i['path']}")
    if not target_exists(p, p.get("first")):
        out.append("Choose what plays first.")
    return out


def neighbours(btns, i):
    """Index of the button up, down, left, right of i.

    Up and Down walk through all buttons in reading order, so every button can
    be reached with just those two keys. Left and Right stay on the same row.
    """
    cx = lambda b: b["x"] + b["w"] / 2
    cy = lambda b: b["y"] + b["h"] / 2
    rows = []
    for j in sorted(range(len(btns)), key=lambda j: cy(btns[j])):
        if rows and cy(btns[j]) - cy(btns[rows[-1][0]]) < min(btns[j]["h"], btns[rows[-1][0]]["h"]) / 2:
            rows[-1].append(j)
        else:
            rows.append([j])
    for r in rows:
        r.sort(key=lambda j: cx(btns[j]))
    order = [j for r in rows for j in r]
    k, row = order.index(i), next(r for r in rows if i in r)
    c = row.index(i)
    return order[k - 1], order[(k + 1) % len(order)], row[c - 1], row[(c + 1) % len(row)]


def loop_ms(m):
    s = min(120, max(4, m.get("loop", KEY_LOOP)))
    return int(round(s * FPS / GOP)) * GOP * 1000 // FPS
