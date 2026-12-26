"""Makes the small update files, one per part: parts.py <output folder>

Upload the whole folder to one place on the web and put the address of its index.json into
menustudio/source.json. The program then offers users only the parts that changed.
Raise "version" in a part's part.json whenever its files change:
  1.0 -> 1.1  other parts keep working with it
  1.x -> 2.0  something others use was changed or removed; raise it in their "needs" too
"""
import hashlib
import io
import json
import pathlib
import re
import sys
import zipfile

root = pathlib.Path(__file__).resolve().parent.parent
out = pathlib.Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
memory = root / "packaging" / "released.json"          # what each version contained
known = json.loads(memory.read_text()) if memory.exists() else {}
folders = sorted(p.parent for p in (root / "parts").glob("*/part.json"))
info = {f.name: json.loads((f / "part.json").read_text()) for f in folders}
owner = {m.stem: f.name for f in folders for m in f.glob("*.py")}
number = lambda v: tuple(map(int, v.split(".")))
wrong, index = [], []
for f in folders:
    p = info[f.name]
    files = sorted(x for x in f.rglob("*") if x.is_file() and "__pycache__" not in x.parts)
    used = set()
    for m in f.glob("*.py"):
        s = m.read_text()
        for names in re.findall(r"^\s*from \. import (.+)$", s, re.M):
            used |= {owner[n.strip()] for n in names.split("#")[0].split(",") if n.strip() in owner}
        used |= {owner[n] for n in re.findall(r"^\s*from \.(\w+) import", s, re.M)}
    if missing := used - {f.name} - set(p["needs"]):
        wrong.append(f"{f.name}: add {', '.join(sorted(missing))} to its needs")
    for k, v in p["needs"].items():
        have = number(info[k]["version"])
        if have[0] != number(v)[0] or have < number(v):
            wrong.append(f"{f.name}: needs {k} {v}, but {k} is {info[k]['version']}")
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w", zipfile.ZIP_DEFLATED) as z:
        for x in files:
            i = zipfile.ZipInfo(str(x.relative_to(f)).replace("\\", "/"), (2020, 1, 1, 0, 0, 0))
            i.external_attr = 0o644 << 16
            i.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(i, x.read_bytes())
    content = hashlib.sha256(b"".join(str(x.relative_to(f)).encode() + b"\0" + x.read_bytes() for x in files)).hexdigest()
    was = known.get(f.name, {})
    if was.get("version") == p["version"] and was["content"] != content:
        wrong.append(f"{f.name}: its files changed, so raise its version (now {p['version']})")
    known[f.name] = {"version": p["version"], "content": content}
    name = f"{f.name}-{p['version']}.vmspart"
    index.append(({"id": f.name, "name": p["name"], "version": p["version"], "needs": p["needs"], "file": name, "size": len(b.getvalue()),
                   "sha256": hashlib.sha256(b.getvalue()).hexdigest(), "notes": p.get("notes", "")}, b.getvalue()))
if wrong:
    sys.exit("Not made:\n  " + "\n  ".join(wrong))
for i, data in index:
    (out / i["file"]).write_bytes(data)
(out / "index.json").write_text(json.dumps({"parts": [i for i, _ in index]}, indent=1))
if "--release" in sys.argv:
    memory.write_text(json.dumps(known, indent=1))
print(f"{len(index)} parts, {sum(i['size'] for i, _ in index) // 1024} KB in all, the largest {max(i['size'] for i, _ in index) // 1024} KB")
