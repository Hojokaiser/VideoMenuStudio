"""Puts Python, GTK and FFmpeg together for a package and leaves out what the app never loads.

  tree.py linux|windows <parts folder> <new folder> [--no-gtk | --ffmpeg]

  --no-gtk: only Python, Pillow and FFmpeg, for the Odin edition; --ffmpeg: FFmpeg alone, for its own update
"""
import concurrent.futures as cf
import glob, io, json, os, pathlib, re, shutil, subprocess, sys, tempfile, zipfile

KIND, PARTS, OUT = sys.argv[1], sys.argv[2], pathlib.Path(sys.argv[3])
WIN = KIND == "windows"
PY = "python3.14"
ALONE = "--ffmpeg" in sys.argv
LEAN = ALONE or "--no-gtk" in sys.argv
# what the program uses through GObject introspection, with everything those need
TYPELIBS = """Adw-1 Gtk-4.0 Gdk-4.0 GdkPixbuf-2.0 Gsk-4.0 Graphene-1.0 Pango-1.0 PangoCairo-1.0 HarfBuzz-0.0 freetype2-2.0
cairo-1.0 GLib-2.0 GLibUnix-2.0 GLibWin32-2.0 GObject-2.0 Gio-2.0 GioUnix-2.0 GioWin32-2.0 GModule-2.0 GIRepository-3.0 GIRepository-2.0
GdkWayland-4.0 GdkX11-4.0 GdkWin32-4.0 xlib-2.0 AppStream-1.0""".split()
if LEAN:
    TYPELIBS = []
# graphics drivers must come from the PC itself
SYSTEM = re.compile(r"^lib(GL|EGL|GLX|GLdispatch|OpenGL|GLESv\d|drm|gbm|c|m|dl|pthread|rt|util|resolv|anl)\.so|^ld-linux")
JUNK = ("test", "tests", "idlelib", "turtledemo", "tkinter", "ensurepip", "venv", "pydoc_data", "lib2to3", "config-*", "__pycache__",
        "_pyrepl", "unittest")


def unpack(to):
    skip = [f"--exclude={x}" for x in ("*/include/*", "include/*", "*.a", "*/share/doc/*", "share/doc/*", "*/share/man/*", "share/man/*", "*.gir",
                                       "*/share/locale/*", "share/locale/*", "*/examples/*", ".*")]

    def one(f):
        if f.endswith(".conda"):
            z = zipfile.ZipFile(f)
            name = os.path.basename(f)[:-6]
            for part, where in ((f"pkg-{name}.tar.zst", to), (f"info-{name}.tar.zst", to / "conda-info" / name)):
                where.mkdir(parents=True, exist_ok=True)
                subprocess.run(["tar", "--zstd", "-xf", "-", "-C", where, *skip], input=z.read(part), check=True)
        else:
            subprocess.run(["tar", "--zstd", "-xf", f, "-C", to, *skip], check=True)
    with cf.ThreadPoolExecutor(4) as ex:
        list(ex.map(one, sorted(glob.glob(f"{PARTS}/{'msys/*.zst' if WIN else 'conda/*.conda'}"))))
    if not WIN and not LEAN:   # conda-forge's GTK comes without icons; these are the same files
        subprocess.run(["tar", "--zstd", "-xf", glob.glob(f"{PARTS}/msys/*-adwaita-icon-theme-[0-9]*.zst")[0], "-C", to, "--strip-components=1",
                        "ucrt64/share/icons"], check=True)
        subprocess.run(["tar", "--zstd", "-xf", glob.glob(f"{PARTS}/msys/*-hicolor-icon-theme-*.zst")[0], "-C", to, "--strip-components=1",
                        "ucrt64/share/icons"], check=True)
    return to / "ucrt64" if WIN else to


def needed(f):
    if WIN:
        out = subprocess.run(["objdump", "-p", f], capture_output=True, text=True, errors="replace").stdout
        return re.findall(r"DLL Name: (\S+)", out)
    out = subprocess.run(["readelf", "-d", f], capture_output=True, text=True, errors="replace").stdout
    return re.findall(r"\(NEEDED\).*\[(.+)\]", out)


def copy(a, b):
    b.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(a, b)


def tree(src, rel, ignore=None):
    if (src / rel).is_dir():
        shutil.copytree(src / rel, OUT / rel, ignore=ignore, dirs_exist_ok=True)


with tempfile.TemporaryDirectory() as tmp:
    src = unpack(pathlib.Path(tmp))
    libdir = "bin" if WIN else "lib"
    find = {p.name.lower() if WIN else p.name: p for p in (src / libdir).iterdir() if ".dll" in p.name.lower() or ".so" in p.name}
    if not WIN:
        find |= {p.name: p for p in (src / "lib/pulseaudio").glob("*.so*")}
    OUT.mkdir(parents=True)
    if not ALONE:
        tree(src, f"lib/{PY}", shutil.ignore_patterns(*JUNK))
        for x in (OUT / "lib" / PY / "site-packages").iterdir():
            if x.name not in (("PIL",) if LEAN else ("gi", "PIL", "cairo")) and not x.name.lower().startswith("pillow" if LEAN else ("pygobject", "pillow")):
                shutil.rmtree(x) if x.is_dir() else x.unlink()
        for x in ["_tkinter", "_test", "_ctypes_test", "_curses", "readline", "xx"]:
            for f in glob.glob(str(OUT / "lib" / PY / "lib-dynload" / (x + "*"))):
                os.remove(f)
        for f in glob.glob(str(OUT / "lib" / PY / "site-packages/PIL/_imagingtk*")) + glob.glob(str(OUT / "lib" / PY / "site-packages/PIL/_avif*")):
            os.remove(f)
    exes = ["python.exe", "pythonw.exe", "ffmpeg.exe", "ffprobe.exe"] if WIN else [PY, "ffmpeg", "ffprobe"]
    if ALONE:
        exes = [x for x in exes if x.startswith("ff")]
    if WIN and not LEAN:       # opens web pages and files for GLib
        exes += [p.name for p in (src / "bin").glob("gspawn-win64-helper*.exe")]
    for x in exes:
        copy(src / "bin" / x, OUT / "bin" / x)
    start = []
    for t in TYPELIBS:
        f = src / "lib/girepository-1.0" / (t + ".typelib")
        if f.exists():
            copy(f, OUT / "lib/girepository-1.0" / f.name)
            # the names of the libraries a typelib opens are stored in it as plain text
            for n in re.findall(rb"[\w.+-]+\.dll|lib[\w.+-]+\.so[.\d]*", f.read_bytes()):
                start.append(n.decode())
    if not LEAN:
        tree(src, "lib/gdk-pixbuf-2.0/2.10.0/loaders", shutil.ignore_patterns("*.a"))

    # every library that something here needs, and what those need
    todo = [p for p in OUT.rglob("*") if p.is_file() and (p.suffix.lower() in (".dll", ".pyd", ".exe") or ".so" in p.name or p.parent.name == "bin")]
    have, missing = set(), {}
    want = [(n, "typelib") for n in start]
    while todo or want:
        with cf.ThreadPoolExecutor(8) as ex:
            for f, names in zip(todo, ex.map(needed, todo)):
                want += [(n, f.name) for n in names]
        todo = []
        for n, by in want:
            key = n.lower() if WIN else n
            if key in have or not WIN and SYSTEM.match(n):
                continue
            have.add(key)
            if key in find:
                to = OUT / find[key].parent.relative_to(src) / n
                if not to.exists():
                    copy(find[key].resolve(), to)
                    todo.append(to)
            else:
                missing[n] = by
        want = []
    if WIN:       # the rest is part of Windows
        missing = {n: b for n, b in missing.items() if not re.match(r"(?i)api-ms-|ext-ms-", n)}
    print("from the system:", ", ".join(f"{n} ({b})" for n, b in sorted(missing.items())) or "nothing")

    if not LEAN:
        tree(src, "share/glib-2.0/schemas")
        subprocess.run(["glib-compile-schemas", OUT / "share/glib-2.0/schemas"], check=True)
        for x in ("share/icons/Adwaita/symbolic", "share/icons/Adwaita/scalable", "share/gtk-4.0/emoji", "share/fontconfig", "share/libadwaita-1", "share/mime",
                  "etc/fonts", "share/xml/iso-codes") + (() if WIN else ("share/X11/xkb", "share/X11/locale")):
            if x != "share/xml/iso-codes":
                tree(src, x)
        copy(src / "share/icons/Adwaita/index.theme", OUT / "share/icons/Adwaita/index.theme")
        copy(src / "share/icons/hicolor/index.theme", OUT / "share/icons/hicolor/index.theme")
        # web certificates; the Windows part only makes its list while installing, so both use this one
        ca = glob.glob(f"{PARTS}/conda/ca-certificates-*.conda")[0]
        raw = subprocess.run(["tar", "--zstd", "-xOf", "-", "--wildcards", "*ssl/cacert.pem"], capture_output=True, check=True,
                             input=zipfile.ZipFile(ca).read(f"pkg-{os.path.basename(ca)[:-6]}.tar.zst")).stdout
        if raw.count(b"BEGIN CERTIFICATE") < 50:
            sys.exit("error: no web certificates")
        (OUT / "etc/ssl").mkdir(parents=True, exist_ok=True)
        (OUT / "etc/ssl/cert.pem").write_bytes(raw)
    # licences of everything that was unpacked
    if WIN:
        tree(src, "share/licenses")
    else:
        for d in (src / "conda-info").iterdir():
            if (d / "info/licenses").is_dir():
                shutil.copytree(d / "info/licenses", OUT / "share/licenses" / d.name, dirs_exist_ok=True)
        for f in [*OUT.glob("lib/*.so*"), *OUT.glob("bin/*")]:
            os.chmod(f, 0o755)
            subprocess.run(["strip", "--strip-unneeded", f], stderr=subprocess.DEVNULL)
    if not ALONE:
        subprocess.run([PY, "-m", "compileall", "-q", "-j4", "--invalidation-mode", "unchecked-hash", "-s", OUT, "-p", "/", OUT / "lib" / PY], check=True)
    size = sum(p.stat().st_size for p in OUT.rglob("*") if p.is_file())
    big = sorted(((p.stat().st_size >> 20, p.name) for p in OUT.rglob("*") if p.is_file()), reverse=True)[:12]
    print(f"{KIND}: {size >> 20} MB,", big)
