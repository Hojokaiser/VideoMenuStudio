"""Packs the export code of the Python edition into the parts export, export-mkv, export-dvd, player and open-dvd. The same input gives the same files."""
import pathlib, zipfile

here = pathlib.Path(__file__).resolve().parent.parent
py = here.parent / "parts"
SETS = {
    "export": {"__main__.py": here / "engine/__main__.py", "menustudio/__init__.py": here / "engine/__init__.py", "menustudio/host.py": py / "system/host.py",
               "menustudio/rules.py": py / "project/rules.py", "menustudio/render.py": py / "drawing/render.py", "menustudio/motion.py": py / "drawing/motion.py", "menustudio/credit.py": py / "drawing/credit.py", "menustudio/icon.png": py / "drawing/icon.png",
               "menustudio/credit/credit.txt": here.parent / "credit/credit.txt", "menustudio/credit/credit.key": here.parent / "credit/credit.key"},
    "export-mkv": {"build.py": py / "export-mkv/build.py", "ebml.py": py / "mkv-file/ebml.py"},
    "export-dvd": {n: py / "export-dvd" / n for n in ("dvd.py", "dvdsubs.py", "udf.py")},
    "player": {n: py / "player" / n for n in ("page.py", "player.py", "webmenu.py")},
    "open-dvd": {"__main__.py": here / "engine/open-dvd/__main__.py", "menustudio/__init__.py": here / "engine/open-dvd/__init__.py",
                 "menustudio/host.py": py / "system/host.py", **{f"menustudio/{n}": py / "open-dvd" / n for n in ("dvdvm.py", "opendvd.py")}},
}
for part, files in SETS.items():
    out = here / "parts" / part / "engine/engine.zip"
    out.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(out.with_suffix(".tmp"), "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for name, f in files.items():
            i = zipfile.ZipInfo(name, (2020, 1, 1, 0, 0, 0))
            i.compress_type, i.create_system = zipfile.ZIP_DEFLATED, 3
            z.writestr(i, f.read_bytes())
    new = out.with_suffix(".tmp")
    if out.exists() and out.read_bytes() == new.read_bytes():
        new.unlink()
    else:
        new.replace(out)
