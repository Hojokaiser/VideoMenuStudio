"""Builds the program out of its parts.

  parts.py prepare <folder>            writes one Odin package per part
  parts.py pack <libraries> <folder>   makes the .vmspart files and index.json for updates
  add --release to pack when the files are given to users: their contents are remembered

Works out by itself which functions the parts call in each other. Their numbers are kept in functions.json;
a change that would break parts people already have is refused.
"""
import hashlib, json, os, pathlib, re, shutil, sys, zlib

root = pathlib.Path(__file__).resolve().parent.parent
memory, known = root / "functions.json", root / "released.json"
agreed = json.loads(memory.read_text())
parts = {p.parent.name: json.loads(p.read_text()) for p in sorted((root / "parts").glob("*/part.json"))}
FIRST = ["window_start", "window_step", "window_end"]        # the starter knows these by number
STATE = {"Gr": "gr", "Ui": "ui", "Flow": "flow", "Design": "design", "Test": "test", "Inbox": "inbox", "App": "app", "Script": "script", "Registry": "registry"}
LIBS = {"runtime": '"base:runtime"', "sdl": 'sdl "vendor:sdl3"', "json": '"core:encoding/json"'}


def split(s):
    out, depth, cur = [], 0, ""
    for ch in s:
        depth += (ch in "([{") - (ch in ")]}")
        if ch == "," and depth == 0:
            out.append(cur.strip()); cur = ""
        else:
            cur += ch
    return out + [cur.strip()] if cur.strip() else out


def bare(p):                                  # a parameter without its default
    m = re.match(r"(\w+): (.+?) = (.+)$", p)
    return f"{m[1]}: {m[2]}" if m else p


def read(part):
    s = "\n".join(f.read_text() for f in sorted((root / "parts" / part).glob("*.odin")))
    found = {}
    for m in re.finditer(r"^((?:@\([^\n]*\)\n)?)(\w+) :: proc\(((?:[^()\n]|\([^()\n]*\))*)\)( -> [^{\n]+?)? \{", s, re.M):
        if "private" not in m[1]:
            args = m[3]
            args = re.sub(r"(\w+) := (true|false)", r"\1: bool = \2", args)
            args = re.sub(r'(\w+) := (".*?")', r"\1: string = \2", args)
            args = re.sub(r"(\w+) := (-?\d+)\b", r"\1: int = \2", args)
            args = re.sub(r"(\w+) := (\w+)(\.\w+|\{[^}]*\})", lambda k: f"{k[1]}: {k[2]} = {k[3] if k[3][0] == '.' else k[2] + k[3]}", args)
            found[m[2]] = (args, (m[4] or "").strip())
    return s, found


source = {p: read(p) for p in parts}
owner, shared, needs = {}, {}, {}
for p, (_, fns) in source.items():
    for f in fns:
        if f in FIRST or any(q != p and f not in source[q][1] and re.search(rf"(?<![\w.]){f}\(", source[q][0])
                             and not re.search(rf"^(\t*){f} :: proc", source[q][0], re.M) for q in parts):
            if f in owner:
                sys.exit(f"{f} is in both {owner[f]} and {p}: rename one, or make it private")
            owner[f], shared[f] = p, fns[f]
types = (root / "common/types.odin").read_text()
structs = {m[1]: [l.split("//")[0].strip() for l in m[2].strip().split("\n")] for m in re.finditer(r"^(\w+) +:: struct \{\n(.*?)\n\}", types, re.M | re.S)}
plain = {n: v for n, v in structs.items() if n not in STATE}
lines = [l for l in re.sub(r"^\w+ +:: struct \{\n.*?\n\}", "", types, flags=re.M | re.S).split("\n") if "::" in l]
wrong = []
released = {f["name"] for f in agreed["functions"] if f.get("released")}
order = [f["name"] for f in agreed["functions"] if f["name"] in released or f["name"] in shared]
for f in agreed["functions"]:
    if f["name"] not in released:
        continue                              # nobody has it yet, so it may still change
    now = shared.get(f["name"]) or next((fns[f["name"]] for _, fns in source.values() if f["name"] in fns), None)
    if now is None:
        wrong.append(f"{f['name']} is gone, but released parts may still call it")
    else:
        if [bare(a) for a in split(now[0])] != [bare(a) for a in split(f["args"])] or now[1] != f["returns"]:
            wrong.append(f"{f['name']}: its parameters or results changed. Add a new function instead")
        owner[f["name"]] = next(p for p, (_, fns) in source.items() if f["name"] in fns)
        shared[f["name"]] = now
for n, was in agreed.get("state", {}).items():
    if structs.get(n, [])[:len(was)] != was:
        wrong.append(f"{n}: only add fields at its end")
old_plain, old_lines = agreed.get("types", (plain, lines))      # new types are fine: older parts do not know them
for n in [n for n, v in old_plain.items() if plain.get(n) != v] + [l for l in old_lines if l not in lines]:
    wrong.append(f"types.odin: a shared type changed: {n}")
for f in FIRST + sorted(shared):
    if f not in order:
        order.append(f)
number = {f: i for i, f in enumerate(order)}
for p, (s, fns) in source.items():
    needs[p] = sorted(number[f] for f in shared if owner[f] != p and f not in fns and re.search(rf"(?<![\w.]){f}\(", s))


def extras(part):                             # what a format or maker consists of, besides code
    d = root / "parts" / part
    return [f for f in (d / "format.json",) if f.exists()]


def register(part, i):                        # formats and makers put themselves into the shared list
    kind = i.get("kind")
    if not kind:
        return ""
    json_, engine = ('#load("format.json", string)', "nil") if kind == "format" else ('""', '#load("engine/engine.zip")')
    return f"""	context = runtime.default_context()
	me := Component{{info.id, info.version, "{kind}", {json_}, {engine}}}
	known := false
	for &c in registry.list do if c.id == me.id do c, known = me, true
	if !known do append(&registry.list, me)
"""


def sealed(part):                             # who made the program: built into one part, see credit/HOW.md
    return [f for f in (root.parent / "credit/credit.txt", root.parent / "credit/credit.key") if part == "thanks" and f.exists()]


def prepare(out):
    if wrong and "--new-contract" not in sys.argv:
        sys.exit("Released parts would not work with this:\n  " + "\n  ".join(wrong) +
                 "\nUndo it, or run with --new-contract: then everybody needs the full download again.")
    if wrong:
        agreed["contract"] += 1
        released.clear()
        agreed["state"], agreed["types"] = {n: structs[n] for n in STATE}, [plain, lines]
        order[:] = FIRST + sorted(set(shared) - set(FIRST))
        number.clear(); number.update({f: i for i, f in enumerate(order)})
        for p, (s, fns) in source.items():
            needs[p] = sorted(number[f] for f in shared if owner[f] != p and f not in fns and re.search(rf"(?<![\w.]){f}\(", s))
    memory.write_text(json.dumps({"contract": agreed["contract"], "functions": [{"name": f, "args": shared[f][0], "returns": shared[f][1], "released": f in released} for f in order],
                                  **{k: agreed[k] for k in ("state", "types") if k in agreed}}, indent=1, ensure_ascii=False) + "\n")
    q = lambda s: json.dumps(s, ensure_ascii=False)
    for p, i in parts.items():
        d = out / p
        shutil.rmtree(d, ignore_errors=True)
        d.mkdir(parents=True)
        for f in [*(root / "common").glob("*.odin"), *(root / "parts" / p).glob("*.odin")]:
            shutil.copy(f, d)
        for f in (root / "parts" / p).iterdir():
            if f.is_dir():                    # files that are built into the part
                shutil.copytree(f, d / f.name)
        for f in extras(p):
            shutil.copy(f, d)
        for f in sealed(p):
            (d / "credit").mkdir(exist_ok=True)
            shutil.copy(f, d / "credit")
        mine = [f for f in order if owner[f] == p]
        calls = []
        for n in needs[p]:
            f = order[n]
            args, ret = shared[f]
            names = [re.match(r"\w+", a)[0] for a in split(args)]
            kind = f"proc({', '.join(bare(a) for a in split(args))})" + (f" {ret}" if ret else "")
            calls.append(f"{f} :: proc({args}){' ' + ret if ret else ''} {{{'return ' if ret else ''}({kind})(host.fns[{n}])({', '.join(names)})}}")
        body = "\n".join(calls)
        use = "".join(f"import {v}\n" for k, v in LIBS.items() if re.search(rf"(?<!\w){k}\.", body + register(p, i)))
        (d / "generated.odin").write_text(f"""package vms
// Written by tools/parts.py
{use}
host: ^Host

@(private = "file")
info := Part_Info{{id = {q(p)}, name = {q(i['name'])}, version = {q(i['version'])}, about = {q(i['about'])}, notes = {q(i['notes'])},
	contract = {agreed['contract']}, needs = {{{', '.join(map(str, needs[p]))}}}, gives = {{{', '.join(str(number[f]) for f in mine)}}}, start = start}}

@(export)
vms_part :: proc "c" () -> ^Part_Info {{return &info}}

@(private = "file")
start :: proc "c" (h: ^Host) {{
	host = h
""" + "".join(f"\t#assert(size_of({t}) <= BLOCK_SIZE)\n\t{v} = (^{t})(h.blocks[{k}])\n" for k, (t, v) in enumerate(STATE.items()))
            + "".join(f"\th.fns[{number[f]}] = rawptr({f})\n" for f in mine) + register(p, i) + "}\n\n" + body + "\n")
    s = out / "starter"
    shutil.rmtree(s, ignore_errors=True)
    s.mkdir()
    for f in (root / "starter").glob("*.odin"):
        shutil.copy(f, s)
    shutil.copy(root / "common/host.odin", s)


def pack(libs, out):
    out.mkdir(parents=True, exist_ok=True)
    before = json.loads(known.read_text()) if known.exists() else {}
    index, bad = [], []
    # what no part can bring: those who have an older program are told about the full download
    starter = hashlib.sha256(b"".join(f.read_bytes() for f in [*sorted((root / "starter").glob("*.odin")), root / "common/host.odin"])).hexdigest()
    if before.get("(starter)", {}).get("content") != starter:
        before["(starter)"] = {"version": os.environ.get("VERSION", "0"), "content": starter}
    for p, i in parts.items():
        files = sorted((root / "parts" / p).glob("*.odin")) + sorted(f for f in (root / "parts" / p).glob("*/*") if f.is_file()) + extras(p) + sealed(p)
        content = hashlib.sha256(b"".join(f.name.encode() + b"\0" + f.read_bytes() for f in files)).hexdigest()
        was = before.get(p, {})
        if was.get("version") == i["version"] and was["content"] != content:
            bad.append(f"{p}: its source changed, so raise its version in part.json (now {i['version']})")
        fresh = [f for f in order if owner[f] == p and f not in released]
        if fresh and was.get("version") == i["version"]:   # those who have this version do not have these yet
            bad.append(f"{p}: other parts now call {', '.join(fresh)} in it, so raise its version too (now {i['version']})")
        before[p] = {"version": i["version"], "content": content}
    if bad:
        sys.exit("Not made:\n  " + "\n  ".join(bad))
    for ext, platform in ((".so", "linux-x64"), (".dll", "windows-x64")):
        for p, i in parts.items():
            f = (libs if ext == ".so" else libs.parent.parent / "bin-windows/parts") / (p + ext)
            if not f.exists():
                continue
            lib = f.read_bytes()
            head = {"id": p, "name": i["name"], "version": i["version"], "platform": platform, "contract": agreed["contract"],
                    "kind": i.get("kind", "core"), "of": i.get("of", ""), "about": i["about"], "size": len(lib), "sha256": hashlib.sha256(lib).hexdigest()}
            data = json.dumps(head).encode() + b"\n" + zlib.compress(lib, 9)
            name = f"{p}-{i['version']}-{platform}-{hashlib.sha256(data).hexdigest()[:8]}.vmspart"      # a list never points to another file of the same name
            (out / name).write_bytes(data)
            index.append({**head, "file": name, "size": len(data), "sha256": hashlib.sha256(data).hexdigest(), "notes": i["notes"]})
    tools = []                                # FFmpeg, made by tools/ffmpeg.sh
    for f in sorted(out.glob("ffmpeg-*.zip")):
        version, platform = re.fullmatch(r"ffmpeg-([\d.]+)-(.+)\.zip", f.name).groups()
        tools.append({"id": "ffmpeg", "name": "FFmpeg", "version": version, "platform": platform, "file": f.name,
                      "size": f.stat().st_size, "sha256": hashlib.sha256(f.read_bytes()).hexdigest()})
    (out / "index.json").write_text(json.dumps({"parts": index, "tools": tools, "app": {"version": before["(starter)"]["version"]}}, indent=1, ensure_ascii=False))
    if "--release" in sys.argv:
        if wrong:
            sys.exit("Not released:\n  " + "\n  ".join(wrong))
        known.write_text(json.dumps(before, indent=1))
        for f in agreed["functions"]:
            f["released"] = True
        agreed["state"], agreed["types"] = {n: structs[n] for n in STATE}, [plain, lines]
        memory.write_text(json.dumps(agreed, indent=1, ensure_ascii=False) + "\n")
    print(len(index), "parts,", sum(x["size"] for x in index) // 1024, "KB in all, the largest", max(x["size"] for x in index) // 1024, "KB")


if sys.argv[1] == "prepare":
    prepare(pathlib.Path(sys.argv[2]))
else:
    pack(pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3]))
