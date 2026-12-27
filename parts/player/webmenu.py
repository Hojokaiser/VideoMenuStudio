"""The menu of a project as plain data for a web page, and that page as one HTML file.

The MKV export stores the page inside the film, as an ordinary Matroska attachment. Its pictures are the
menu pages that are in the film anyway, so the page itself is small.
"""
import json
import re

from .rules import loop_ms, neighbours
from .page import PAGE

PAGE_FILE = "menu.html"
SPACE = "/*DATA*/null"
BLACK = 2000              # the menu video starts with this much black, see build.export


def in_order(p):
    menus = [m for m in p["menus"] if m["buttons"]]
    if p["first"]["type"] == "menu":
        menus.sort(key=lambda m: m["id"] != p["first"]["id"])
    return menus


def describe(p, entering):
    """Where every page and button is in the menu video, and where each one leads."""
    at, pages = BLACK, []
    for m in in_order(p):
        ms, enter, states = loop_ms(m), None, []
        if entering(m):
            enter, at = at, at + ms
        for _ in m["buttons"]:
            states.append(at)
            at += ms
        pages.append({"id": m["id"], "name": m["name"], "ms": ms, "enter": enter, "states": states, "after": m.get("timeout") or None,
                      "buttons": [{"label": b["label"], "x": b["x"], "y": b["y"], "w": b["w"], "h": b["h"],
                                   "go": b["target"], "keys": neighbours(m["buttons"], k)} for k, b in enumerate(m["buttons"])]})
    films = [{"id": t["id"], "name": t["name"], "end": t["end"],
              "chapters": [{"name": c["name"], "at": c["start"] / 1000} for c in t["chapters"]]} for t in p["titles"]]
    return {"first": p["first"], "pages": pages, "films": films, "length": at}


def page(data):
    # "<" is written as a code, so no name in the project can end the script
    return PAGE.replace(SPACE, json.dumps(data, ensure_ascii=False).replace("<", "\\u003c").replace("\u2028", " ").replace("\u2029", " "), 1)


def version(html):
    m = re.search(r'name="video-menu" content="(\d{1,6})"', html[:2000])
    return int(m[1]) if m else 0
