"""Project data: plain dictionaries, saved as JSON."""
import concurrent.futures as cf
import copy
import hashlib
import os
import uuid

from . import rules
from .host import CACHE, run


def new_id():
    return uuid.uuid4().hex[:8]


def to_title(i, chapter=0):
    return {"type": "title", "id": i, "chapter": chapter}


def to_menu(i):
    return {"type": "menu", "id": i}


STOP = {"type": "stop"}


def empty():
    return {"version": 1, "first": None, "titles": [], "menus": [], "pos": {}}


def by_id(items, i):
    return next((x for x in items if x["id"] == i), None)


def frame(path, ms):
    """A cached still from a video, or None."""
    os.makedirs(CACHE, exist_ok=True)
    try:
        key = f"{os.path.abspath(path)}|{os.path.getmtime(path)}|{ms}"
    except OSError:
        return None
    out = os.path.join(CACHE, hashlib.sha1(key.encode()).hexdigest() + ".jpg")
    if not os.path.exists(out):
        run(["ffmpeg", "-y", "-v", "error", "-ss", f"{ms / 1000:.3f}", "-i", path,
             "-frames:v", "1", "-vf", "scale=640:-2", out])
    return out if os.path.exists(out) else None


def stills(path, dur, chapters):
    """Give every chapter its picture, a few at a time."""
    with cf.ThreadPoolExecutor(4) as ex:
        for c, f in zip(chapters, ex.map(lambda c: frame(path, min(c["start"] + 2000, max(0, dur - 500))), chapters)):
            c["thumb"] = f


def load_title(path):
    """Read a video file (slow: runs ffprobe and ffmpeg)."""
    info = rules.probe(path)
    dur = info["duration"]
    chapters = info["chapters"]
    stills(path, dur, chapters)
    return {"id": new_id(), "name": os.path.splitext(os.path.basename(path))[0], "path": path,
            "duration": dur, "size": f"{info['width']}×{info['height']}", "chapters": chapters,
            "thumb": frame(path, dur // 5), "end": None}


def button(label, target, x, y, w=300, h=54, **kw):
    return dict(id=new_id(), label=label, target=target, x=x, y=y, w=w, h=h, **kw)


def new_menu(name, heading=None, **kw):
    return dict(id=new_id(), name=name, heading=heading or name, bg_color="#1b2540",
                accent="#ffb347", loop=rules.KEY_LOOP, buttons=[], **kw)


def stack(labels_targets):
    """Vertical list of buttons, centred under the heading."""
    n = len(labels_targets)
    step = min(72, 400 // max(1, n))
    y = 130 + (400 - n * step) // 2
    return [button(l, t, 362, y + i * step, h=min(54, step - 8)) for i, (l, t) in enumerate(labels_targets)]


def add_title(p, t):
    """Add a video. Movies with chapters get their own menus; short extras get a button."""
    p["titles"].append(t)
    if not p["menus"]:
        own_flow(p, t)
        p["menus"][0]["name"] = "Main menu"
        for m in p["menus"][1:]:
            m["name"] = m["name"].removeprefix(f"{t['name']} – ")
    elif len(t["chapters"]) > 1:
        own_flow(p, t)
    else:
        main = by_id(p["menus"], (p["first"] or {}).get("id")) or p["menus"][0]
        t["end"] = to_menu(main["id"])
        add_row(main, t["name"], to_title(t["id"]))


def add_row(m, label, target):
    """Add a button to a page, above Quit, keeping a hand-made layout as it is."""
    if len(m["buttons"]) >= rules.MAX_BUTTONS:
        return
    old = m["buttons"]
    quit_ = [b for b in old if b["target"] == STOP]
    keep = [b for b in old if b not in quit_]
    new = button(label, target, 40, 500, 220, 44)
    m["buttons"] = keep + [new] + quit_
    if all(b["x"] == 362 and not b.get("thumb") for b in old):
        for b, s in zip(m["buttons"], stack([(0, 0)] * len(m["buttons"]))):
            b.update(x=s["x"], y=s["y"], w=s["w"], h=s["h"])


def own_flow(p, t):
    """Give a video its own menu and scene pages, reached from a shared first page."""
    hub = next((m for m in p["menus"] if m.get("hub")), None)
    if p["menus"] and not hub:
        old = by_id(p["menus"], (p["first"] or {}).get("id"))
        hub = new_menu("All movies", hub=True)
        rows = []
        if old:
            # the first movie's page no longer needs a button for this one
            old["buttons"] = [b for b in old["buttons"]
                              if not (b["target"] == to_title(t["id"]) and owner(p, old) != t["id"])]
            v = by_id(p["titles"], owner(p, old))
            if v and old["name"] == "Main menu":
                old["name"] = v["name"]
            if v:
                for m in p["menus"]:
                    if m["name"].startswith("Scenes") and owner(p, m) == v["id"]:
                        m["name"] = f"{v['name']} – {m['name']}"
            rows.append((old["name"], to_menu(old["id"])))
            add_row(old, "All movies", to_menu(hub["id"]))
        hub["buttons"] = stack(rows + [("Quit", dict(STOP))])
        p["menus"].insert(0, hub)
        p["first"] = to_menu(hub["id"])
    menu = new_menu(t["name"])
    rows, pages = [("Play", to_title(t["id"]))], []
    if len(t["chapters"]) > 1:
        pages = scene_menus(t, menu["id"])
        for m in pages:
            m["name"] = f"{t['name']} – {m['name']}"
        rows.append(("Scenes", to_menu(pages[0]["id"])))
    rows.append(("All movies", to_menu(hub["id"])) if hub else ("Quit", dict(STOP)))
    menu["buttons"] = stack(rows)
    p["menus"] += [menu] + pages
    t["end"] = to_menu(menu["id"])
    if hub:
        add_row(hub, t["name"], to_menu(menu["id"]))
    else:
        p["first"] = to_menu(menu["id"])


def owner(p, m):
    """The one video a page is about, or None for pages that serve several."""
    ids = {b["target"]["id"] for b in m["buttons"] if b["target"] and b["target"]["type"] == "title"}
    return ids.pop() if len(ids) == 1 else None


def scene_menus(t, back):
    """Scene selection pages with six pictures each."""
    chs = t["chapters"]
    count = (len(chs) + 5) // 6
    pages = [new_menu("Scenes" if count == 1 else f"Scenes {i + 1}", "Scenes", heading_size=40, heading_y=44)
             for i in range(count)]
    for pi, m in enumerate(pages):
        for k, c in enumerate(chs[pi * 6:pi * 6 + 6]):
            m["buttons"].append(button(c["name"], to_title(t["id"], pi * 6 + k), 112 + (k % 3) * 280,
                                       84 + (k // 3) * 200, 240, 176, thumb=c.get("thumb")))
        nav = [("◀ Previous", to_menu(pages[pi - 1]["id"]), 152)] if pi else []
        nav.append(("Main menu", to_menu(back), 412))
        if pi + 1 < count:
            nav.append(("Next ▶", to_menu(pages[pi + 1]["id"]), 672))
        m["buttons"] += [button(l, g, x, 508, 200, 42, size=22) for l, g, x in nav]
    return pages


def forget(p, i):
    """Remove a menu or video and every link to it."""
    p["titles"] = [t for t in p["titles"] if t["id"] != i]
    p["menus"] = [m for m in p["menus"] if m["id"] != i]
    p["pos"].pop(i, None)
    gone = lambda t: bool(t) and t.get("id") == i
    if gone(p["first"]):
        p["first"] = None
    for t in p["titles"]:
        if gone(t["end"]):
            t["end"] = None
    for m in p["menus"]:
        if gone(m.get("timeout")):
            m["timeout"] = None
        for b in m["buttons"]:
            if gone(b["target"]):
                b["target"] = None


def describe(p, t):
    """Readable name of a jump target."""
    if not t:
        return "Not connected"
    if t["type"] == "stop":
        return "Quit"
    if t["type"] == "menu":
        m = by_id(p["menus"], t["id"])
        return m["name"] if m else "Missing"
    v = by_id(p["titles"], t["id"])
    if not v:
        return "Missing"
    c = t.get("chapter", 0)
    return f"{v['name']} › {v['chapters'][c]['name']}" if c and c < len(v["chapters"]) else v["name"]


def targets(p):
    """Every possible jump target as (name, target)."""
    out = [("Not connected", None)]
    out += [(m["name"], to_menu(m["id"])) for m in p["menus"]]
    for t in p["titles"]:
        out.append((t["name"], to_title(t["id"])))
        out += [(f"{t['name']} › {c['name']}", to_title(t["id"], k))
                for k, c in enumerate(t["chapters"]) if k]
    return out + [("Quit", dict(STOP))]


def sources(p):
    """Who jumps where: {(video id, chapter) or menu id: [names]}."""
    out = {}

    def note(t, name):
        if t and t["type"] != "stop":
            out.setdefault((t["id"], t.get("chapter", 0)) if t["type"] == "title" else t["id"], []).append(name)
    note(p["first"], "Start")
    for m in p["menus"]:
        for b in m["buttons"]:
            note(b["target"], f"{m['name']} › {b['label']}")
        note(m.get("timeout"), m["name"])
    for t in p["titles"]:
        note(t["end"], t["name"])
    return out


def lanes(p):
    """[(video, its own pages)], and the pages that serve several videos."""
    own = {m["id"]: owner(p, m) for m in p["menus"]}
    return ([(t, [m for m in p["menus"] if own[m["id"]] == t["id"]]) for t in p["titles"]],
            [m for m in p["menus"] if by_id(p["titles"], own[m["id"]]) is None])


def arrange(p):
    """Shared pages first, then one lane per video: menu, scene pages, video."""
    rows, shared = lanes(p)
    pos = {"start": [40, TOP + 40]}
    x0, step, y = 240, NODE_W + 110, TOP
    for m in shared:
        pos[m["id"]] = [x0, y]
        y += node_height(m) + 40
    if shared:
        x0 += step
    cells, wide = [], 0
    for t, menus in rows:
        ends = [m for m in menus if to_title(t["id"]) in [b["target"] for b in m["buttons"]] and
                not any(b.get("thumb") for b in m["buttons"])]
        pages = [m for m in menus if m not in ends]
        cols = [c for c in [ends] + [pages[i:i + 3] for i in range(0, len(pages), 3)] if c]
        cells.append(cols)
        wide = max(wide, len(cols))
    y = TOP
    for (t, _), cols in zip(rows, cells):
        low = y
        for ci, col in enumerate(cols):
            cy = y
            for m in col:
                pos[m["id"]] = [x0 + ci * step, cy]
                cy += node_height(m) + 40
            low = max(low, cy)
        pos[t["id"]] = [x0 + wide * step, y]
        y = max(low, y + node_height(t) + 40) + 60
    pos["stop"] = [x0 if shared else x0 + step, 40]
    p["pos"] = pos


def crowded(p):
    """True if cards overlap, for example in a project from an older version."""
    b = [(*p["pos"].get(n["id"], [40, 40]), node_height(n)) for n in p["menus"] + p["titles"]]
    return any(abs(a[0] - c[0]) < NODE_W and a[1] < c[1] + c[2] and c[1] < a[1] + a[2]
               for i, a in enumerate(b) for c in b[i + 1:])


NODE_W, HEAD, THUMB, ROW, TOP = 290, 34, 160, 28, 140


def node_height(n):
    rows = len(n["buttons"]) + bool(n.get("timeout")) if "buttons" in n else max(1, len(n["chapters"])) + 1
    return HEAD + THUMB + ROW * rows + 8


def clock(ms):
    s = ms // 1000
    return f"{s // 3600}:{s // 60 % 60:02}:{s % 60:02}" if s >= 3600 else f"{s // 60}:{s % 60:02}"


copy_of = copy.deepcopy
