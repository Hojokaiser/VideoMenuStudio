"""Newer versions of single parts: look for them online, check them, put them in place, go back."""
import hashlib
import io
import json
import os
import re
import shutil
import tempfile
import urllib.parse
import urllib.request
import zipfile

import menustudio

from . import host

SOURCE = os.path.join(menustudio.ROOT, "menustudio", "source.json")     # {"index": address of the list of parts}
LIMIT = 400 << 20
EXT = ".vmspart"


class PartError(Exception):
    pass


def allowed():
    """Flatpak and the Microsoft Store update the whole program themselves and forbid anything else."""
    return host.PACKAGE != "flatpak" and "WindowsApps" not in menustudio.ROOT


def index_address():
    try:
        with open(SOURCE, encoding="utf-8") as f:
            url = json.load(f).get("index") or ""
    except (OSError, ValueError, AttributeError):
        url = ""
    return url if url.startswith("https://") else ""


def get(url, limit, progress=None):
    if not url.startswith("https://"):
        raise PartError("The address of a part must start with https.")
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "part-update"}), timeout=20) as r:
            if not r.geturl().startswith("https://"):
                raise PartError("The server sent the download to an unsafe address.")
            out = b""
            while True:
                b = r.read(1 << 18)
                if not b:
                    return out
                out += b
                if len(out) > limit:
                    raise PartError("The download is larger than expected.")
                if progress:
                    progress(len(out))
    except OSError as e:
        raise PartError("Could not reach the update server. Check your connection.") from e


def look():
    """Parts for which something newer is online."""
    url = index_address()
    if not url:
        raise PartError("No update address is set for this version yet.")
    try:
        items = json.loads(get(url, 4 << 20))["parts"]
        out = []
        for x in items:
            have = menustudio.PARTS.get(x["id"])
            if x.get("platform", menustudio.PLATFORM) != menustudio.PLATFORM or not re.fullmatch(r"[0-9a-f]{64}", x["sha256"]):
                continue
            if (have or x.get("kind") == "tools") and \
                    (not have or menustudio.number(x["version"]) > menustudio.number(have["version"])):
                out.append(dict(x, url=urllib.parse.urljoin(url, x["file"])))
        return out
    except (ValueError, KeyError, TypeError) as e:
        raise PartError("The list of parts could not be read.") from e


def download(items, progress=lambda done, total: None):
    """Fetch parts and check each against the list. Returns their data."""
    total, before, out = sum(x["size"] for x in items) or 1, 0, []
    for x in items:
        data = get(x["url"], min(LIMIT, x["size"]), lambda n: progress(before + n, total))
        if hashlib.sha256(data).hexdigest() != x["sha256"]:
            raise PartError(f"The download of “{x['name']}” is damaged or was changed. Nothing was installed.")
        before += len(data)
        out.append(data)
    return out


def unpack(data, folder):
    """Unpack one part into an empty folder and check that it is one."""
    try:
        z = zipfile.ZipFile(io.BytesIO(data))
        size = 0
        for i in z.infolist():
            size += i.file_size
            if i.filename.startswith("/") or "\\" in i.filename or ":" in i.filename or ".." in i.filename.split("/") \
                    or i.external_attr >> 16 & 0o170000 == 0o120000 or size > 3 * LIMIT:
                raise PartError("This file is not a safe part.")
        z.extractall(folder)
    except (zipfile.BadZipFile, OSError, RuntimeError) as e:
        raise PartError("This file is not a part of Video Menu Studio.") from e
    p = menustudio.read_part(folder)
    base = menustudio.built_in()
    if not p or (p["id"] not in base and not (p.get("kind") == "tools" and p["id"] == "ffmpeg")):
        raise PartError("This file is not a part of Video Menu Studio.")
    if p.get("platform", menustudio.PLATFORM) != menustudio.PLATFORM:
        raise PartError(f"“{p['name']}” was made for another system.")
    if p.get("kind") == "tools":
        for d, _, fs in os.walk(os.path.join(folder, "bin")):
            for f in fs:
                os.chmod(os.path.join(d, f), 0o755)
    else:
        for d, _, fs in os.walk(folder):
            for f in fs:
                if f.endswith(".py"):
                    with open(os.path.join(d, f), encoding="utf-8") as s:
                        try:
                            compile(s.read(), f, "exec")
                        except (SyntaxError, ValueError) as e:
                            raise PartError(f"“{p['name']}” is damaged. Nothing was installed.") from e
    return p


def install(datas):
    """Put parts in place together. They are used from the next start. Returns them."""
    if not allowed():
        raise PartError("This edition of the program is updated as a whole.")
    os.makedirs(menustudio.ADDED, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix=".new-", dir=menustudio.ADDED)
    try:
        new = [unpack(d, os.path.join(tmp, str(i))) for i, d in enumerate(datas)]
        mix = {**menustudio.choose(menustudio.built_in(), menustudio.added()), **{p["id"]: p for p in new}}
        for p in mix.values():
            miss = menustudio.unmet(p, mix)
            if miss:
                other = mix.get(miss[0], {}).get("name", miss[0])
                raise PartError(f"“{p['name']}” {p['version']} needs “{other}” {'.'.join(map(str, miss[1]))}, "
                                "which is not here. Nothing was installed. Update both together, or get the newest full version.")
        for p in new:
            have = menustudio.built_in().get(p["id"])
            if have and menustudio.number(p["version"]) <= menustudio.number(have["version"]):
                raise PartError(f"This program already has “{p['name']}” {have['version']}, which is as new or newer.")
        for p in new:
            remove(p["id"])
            to = os.path.join(menustudio.ADDED, f"{p['id']}-{p['version']}")
            shutil.rmtree(to, ignore_errors=True)
            os.replace(p["folder"], to)
            names = menustudio.off() - {f"{p['id']}-{p['version']}"}
            with open(menustudio.OFF, "w", encoding="utf-8") as f:
                json.dump(sorted(names), f)
        return new
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def install_file(path):
    if os.path.getsize(path) > LIMIT:
        raise PartError("This file is too large to be a part.")
    with open(path, "rb") as f:
        return install([f.read()])


def remove(i):
    """Go back to the built-in copy of a part (from the next start)."""
    if not os.path.isdir(menustudio.ADDED):
        return
    for d in os.listdir(menustudio.ADDED):
        p = menustudio.read_part(os.path.join(menustudio.ADDED, d))
        if p and p["id"] == i and not d.startswith("."):
            shutil.rmtree(p["folder"], ignore_errors=True)
