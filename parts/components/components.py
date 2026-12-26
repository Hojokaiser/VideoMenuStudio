"""Which helper programs are installed, and is something newer available?"""
import concurrent.futures as cf
import json
import re
import shutil
import subprocess
import urllib.request

from . import host

# name, purpose, needed for, command, apt package, flatpak id, release-monitoring.org project
PARTS = [
    ("FFmpeg", "Reads videos, makes the menus and converts to DVD", "mkv", ["ffmpeg", "-version"], "ffmpeg", None, 5405),
    ("VLC", "Plays the finished menus", "play", ["vlc", "--version"], "vlc", "org.videolan.VLC", None),
]


def sh(*cmd):
    try:
        r = host.run(cmd, timeout=20)
        return r.stdout + r.stderr
    except (OSError, subprocess.TimeoutExpired):
        return ""


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "component-check"})
    with urllib.request.urlopen(req, timeout=12) as r:
        return json.load(r)


def number(s):
    """First dotted version in a string, without packaging extras."""
    m = re.search(r"\d+(?:\.\d+)+", s or "")
    return m.group(0) if m else None


def key(v):
    k = [int(x) for x in v.split(".")]
    while k and not k[-1]:
        k.pop()
    return k


def newer(a, b):
    return bool(a and b) and key(a) > key(b)


def check_one(part):
    if host.PACKAGE:
        return check_packaged(part)
    name, purpose, need, cmd, apt, flat, project = part
    r = {"name": name, "purpose": purpose, "need": need, "apt": apt, "installed": None, "source": "",
         "update": None, "latest": None, "command": None, "online": True}
    if shutil.which(cmd[0]):
        r["installed"] = number(sh(*cmd)) or "unknown version"
        r["source"] = "system"
    elif flat:
        m = re.search(r"^\s*Version:\s*(\S+)", sh("flatpak", "info", flat), re.M)
        if m:
            r["installed"], r["source"] = m.group(1), "Flatpak"
    pol = sh("apt-cache", "policy", apt)
    ins = re.search(r"Installed: (\S+)", pol)
    can = re.search(r"Candidate: (\S+)", pol)
    can = can.group(1) if can and can.group(1) != "(none)" else None
    if not r["installed"]:
        r["command"] = f"sudo apt install {apt}" if can else None
    elif r["source"] == "system" and can and ins and ins.group(1) not in ("(none)", can):
        r["update"] = number(can.split(":")[-1]) or can
        r["command"] = f"sudo apt install --only-upgrade {apt}"
    try:
        if project:
            r["latest"] = fetch(f"https://release-monitoring.org/api/v2/versions/?project_id={project}")["stable_versions"][0]
        elif flat and r["source"] == "Flatpak":
            rel = fetch(f"https://flathub.org/api/v2/appstream/{flat}")["releases"]
            r["latest"] = max((x["version"] for x in rel if number(x["version"]) == x["version"]), key=key)
            if newer(r["latest"], r["installed"]):
                r["update"], r["command"] = r["latest"], f"flatpak update {flat}"
    except Exception:           # offline or the service changed: still show local facts
        r["online"] = False
    r["status"] = status(r)
    return r


def check_packaged(part):
    """In a package FFmpeg comes with the app, so there is nothing to install by hand."""
    name, purpose, need, cmd, _, _, project = part
    r = {"name": name, "purpose": purpose, "need": need, "installed": None, "command": None}
    if name == "VLC":
        found = host.vlc()
        r["status"] = (("ok", "Found") if found else
                       ("unknown", "Cannot be checked from inside a Flatpak") if host.PACKAGE == "flatpak" else
                       ("missing", "Not found. Get it from videolan.org"))
        return r
    if shutil.which(cmd[0]):
        r["installed"] = number(sh(*cmd)) or "unknown version"
    if not r["installed"]:
        r["status"] = ("missing", "Missing from this package")
        return r
    r["status"] = ("ok", "Comes with Video Menu Studio")
    try:
        if project:
            new = fetch(f"https://release-monitoring.org/api/v2/versions/?project_id={project}")["stable_versions"][0]
            if newer(new, number(r["installed"])):
                r["status"] = ("upstream", f"Comes with Video Menu Studio. {new} exists and needs a newer package")
    except Exception:
        r["status"] = ("unknown", "Comes with Video Menu Studio. Could not check for a newer version")
    return r


def status(r):
    if not r["installed"]:
        return "missing", "Not installed"
    if r["update"]:
        return "update", f"Update ready: {r['update']}"
    if newer(r["latest"], number(r["installed"])):
        return "upstream", f"{r['latest']} exists, but your system does not offer it yet"
    if not r["online"]:
        return "unknown", "Could not check for a newer version"
    return "ok", "Up to date" if r["latest"] else "Newest version your system offers"


def check_all():
    with cf.ThreadPoolExecutor(len(PARTS)) as ex:
        return list(ex.map(check_one, PARTS))


if __name__ == "__main__":
    for r in check_all():
        print(f"{r['name']:12} {r['installed'] or '-':10} {r['status'][1]}", f"[{r['command']}]" if r["command"] else "")
