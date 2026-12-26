"""Puts the program together from its parts.

Every folder in parts/ is one part with its own version (part.json). Newer copies that the
user added live in the user's data folder. The newest copy of each part that fits together with
all others is used. If anything is wrong with added copies, the built-in ones are used instead.
"""
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILT_IN = os.path.join(ROOT, "parts")
WINDOWS = os.name == "nt"
ADDED = os.path.join(os.environ.get("APPDATA") if WINDOWS and os.environ.get("APPDATA") else
                     os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "video-menu-studio", "parts")
PLATFORM = ("windows" if WINDOWS else "linux") + "-x86_64"
STARTING, OFF = os.path.join(ADDED, "starting"), os.path.join(ADDED, "off.json")
PARTS, FAILED = {}, []            # parts in use by id; names of added parts that were switched off at this start


def number(v):
    return tuple(int(x) for x in v.split("."))


def read_part(folder):
    """The part in a folder, or None if it is not a proper one."""
    try:
        with open(os.path.join(folder, "part.json"), encoding="utf-8") as f:
            p = json.load(f)
        if not re.fullmatch(r"[a-z][a-z-]{1,30}", p["id"]) or not re.fullmatch(r"\d+(\.\d+){1,3}", p["version"]):
            return None
        needs = {k: number(v) for k, v in p.get("needs", {}).items()}
        return dict(p, needs=needs, folder=folder)
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return None


def unmet(part, among):
    """The first need of a part that is not covered: (id, version), or None.

    1.4 fits a need for 1.2, because it only added things. 2.0 does not.
    """
    for k, v in part["needs"].items():
        have = among.get(k)
        if not have or number(have["version"])[0] != v[0] or number(have["version"]) < v:
            return k, v
    return None


def built_in():
    found = (read_part(os.path.join(BUILT_IN, d)) for d in sorted(os.listdir(BUILT_IN)))
    return {p["id"]: p for p in found if p}


def off():
    try:
        with open(OFF, encoding="utf-8") as f:
            return set(json.load(f))
    except (OSError, ValueError, TypeError):
        return set()


def switch_off(parts):
    os.makedirs(ADDED, exist_ok=True)
    names = off() | {f"{p['id']}-{p['version']}" for p in parts}
    with open(OFF, "w", encoding="utf-8") as f:
        json.dump(sorted(names), f)


def added():
    """All usable added copies."""
    skip = off()
    try:
        folders = sorted(os.listdir(ADDED))
    except OSError:
        return []
    out = [read_part(os.path.join(ADDED, d)) for d in folders if not d.startswith(".")]
    return [p for p in out if p and f"{p['id']}-{p['version']}" not in skip
            and p.get("platform", PLATFORM) == PLATFORM]


def choose(base, extra):
    """The newest copy of every part that fits with the others."""
    now = dict(base)
    for p in extra:
        if (p["id"] in base or p.get("kind") == "tools") and \
                (p["id"] not in now or number(p["version"]) > number(now[p["id"]]["version"])):
            now[p["id"]] = p
    while True:
        for p in list(now.values()):
            miss = unmet(p, now)
            if miss:
                # step back: this part if it was added, else the one it does not fit with
                i = p["id"] if p is not base.get(p["id"]) else miss[0]
                if now.get(i) is base.get(i):
                    return dict(base)
                if i in base:
                    now[i] = base[i]
                else:
                    del now[i]
                break
        else:
            return now


def is_added(p):
    return os.path.dirname(p["folder"]) == ADDED


def use(parts):
    """Make Python and the helper programs come from these parts."""
    PARTS.clear()
    PARTS.update(parts)
    __path__[:] = [p["folder"] for p in parts.values() if p.get("kind") != "tools"]
    for p in parts.values():
        if p.get("kind") == "tools":
            os.environ["PATH"] = os.path.join(p["folder"], "bin") + os.pathsep + os.environ.get("PATH", "")


def started():
    """The program runs: the added parts are fine."""
    if os.path.exists(STARTING):
        os.remove(STARTING)


def fall_back():
    """Switch off the added parts and use the built-in ones."""
    bad = [p for p in PARTS.values() if is_added(p)]
    switch_off(bad)
    started()
    for p in bad:
        if p.get("kind") == "tools":
            os.environ["PATH"] = os.environ["PATH"].replace(os.path.join(p["folder"], "bin") + os.pathsep, "")
    FAILED.extend(p["name"] for p in bad)
    use(built_in())


def launch():
    """Start the program; called by the start scripts."""
    new = [p for p in PARTS.values() if is_added(p)]
    if new:
        with open(STARTING, "w") as f:
            f.write(str(os.getpid()))
    try:
        from .app import main
    except Exception:
        if not new:
            raise
        fall_back()
        os.environ["MENU_STUDIO_FAILED"] = "\n".join(FAILED)
        if WINDOWS:                   # begin again: classes that were already made cannot be replaced
            subprocess.Popen(sys.orig_argv)
            return 0
        os.execv(sys.executable, [sys.executable, *sys.orig_argv[1:]])
    code = main()
    started()
    return code


use(choose(built_in(), added()))
if os.path.exists(STARTING):          # the last start with added parts never got as far as showing the window
    fall_back()
FAILED.extend(x for x in os.environ.pop("MENU_STUDIO_FAILED", "").split("\n") if x)
