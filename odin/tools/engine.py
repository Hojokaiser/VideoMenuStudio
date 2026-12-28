"""Packs the export code of the Python edition into the parts export, player, open-dvd and the makers. The same input gives the same files."""
import pathlib, zipfile

here = pathlib.Path(__file__).resolve().parent.parent
py = here.parent / "parts"
SETS = {
    "export": {"__main__.py": here / "engine/__main__.py", "menustudio/__init__.py": here / "engine/__init__.py", "menustudio/host.py": py / "system/host.py",
               "menustudio/rules.py": py / "project/rules.py", "menustudio/credit.py": py / "drawing/credit.py", "menustudio/icon.png": py / "drawing/icon.png",
               "menustudio/credit/credit.txt": here.parent / "credit/credit.txt", "menustudio/credit/credit.key": here.parent / "credit/credit.key"},
    "menu-video": {n: py / "drawing" / n for n in ("render.py", "motion.py")},
    "iso": {"udf.py": py / "export-dvd/udf.py"},
    "dvd-subtitles": {"dvdsubs.py": py / "export-dvd/dvdsubs.py"},
    "export-mkv": {"make_mkv.py": here / "engine/make_mkv.py", "build.py": py / "export-mkv/build.py", "ebml.py": py / "mkv-file/ebml.py"},
    "export-dvd": {"make_dvd.py": here / "engine/make_dvd.py", "dvd.py": py / "export-dvd/dvd.py"},
    "export-dvd/old": {n: py / "export-dvd" / n for n in ("dvd.py", "dvdsubs.py", "udf.py")},      # for an Export page before 1.4
    "player": {n: py / "player" / n for n in ("page.py", "player.py", "webmenu.py")},
    "open-dvd": {"__main__.py": here / "engine/open-dvd/__main__.py", "menustudio/__init__.py": here / "engine/open-dvd/__init__.py",
                 "menustudio/host.py": py / "system/host.py", **{f"menustudio/{n}": py / "open-dvd" / n for n in ("dvdvm.py", "opendvd.py")}},
}
for part, files in SETS.items():
    part, _, old = part.partition("/")
    out = here / "parts" / part / "engine" / ("old.zip" if old else "engine.zip")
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
