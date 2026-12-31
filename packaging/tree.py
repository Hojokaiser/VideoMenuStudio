"""Puts Python, Pillow and FFmpeg together for a package, with only what the program loads of them.

  tree.py linux|windows <parts folder> <FFmpeg folder, made by ffmpeg/build.sh> <new folder>
  tree.py pillow <parts folder> <new folder>      Pillow alone, for the Flatpak: Python and FFmpeg are in its runtime
"""
import concurrent.futures as cf
import glob, io, os, pathlib, re, shutil, subprocess, sys, tempfile, zipfile

PY = "python3.14"
# the packages of conda-forge and MSYS2 that something here is taken from
LINUX = """python pillow libffi libzlib libmpdec libuuid libtiff libjpeg-turbo openjpeg libwebp-base libfreetype libfreetype6 libpng libxcb
xorg-libxau xorg-libxdmcp libdeflate lerc liblzma zstd zlib-ng libbrotlicommon libbrotlidec libstdcxx libgcc""".split()
WINDOWS = """python python-pillow libffi zlib mpdecimal libtiff libjpeg-turbo openjpeg2 libwebp freetype libpng libdeflate lerc xz zstd jbigkit brotli bzip2
libraqm harfbuzz graphite2 fribidi glib2 pcre2 gettext-runtime libiconv libimagequant libgcc libstdc++ libwinpthread""".split()
# Python's own library: what the engine imports, and what that imports. A module that is not here cannot be used in the engine.
MODULES = """__future__ _collections_abc _colorize _opcode_metadata _py_warnings _sitebuiltins _strptime _weakrefset abc annotationlib ast base64 bisect calendar
codecs codeop contextlib copy copyreg dataclasses datetime decimal dis enum fnmatch fractions functools genericpath glob hashlib heapq hmac inspect io ipaddress
keyword linecache locale mimetypes ntpath numbers opcode operator os platform posixpath queue quopri random reprlib runpy secrets selectors shutil signal site
socket socketserver stat stringprep struct subprocess tempfile textwrap threading token tokenize traceback types typing uuid warnings weakref zipimport
collections/ concurrent/__init__ concurrent/futures/__init__ concurrent/futures/_base concurrent/futures/thread ctypes/__init__ ctypes/_endian ctypes/wintypes
email/ html/ http/__init__ http/client http/server importlib/ json/ logging/__init__ pathlib/ re/ string/ sysconfig/__init__ urllib/__init__ urllib/parse zipfile/
encodings/__init__ encodings/aliases encodings/ascii encodings/charmap encodings/cp1252 encodings/cp437 encodings/idna encodings/latin_1 encodings/mbcs encodings/oem
encodings/punycode encodings/raw_unicode_escape encodings/unicode_escape encodings/utf_8 encodings/utf_8_sig encodings/utf_16 encodings/utf_16_be encodings/utf_16_le encodings/_win_cp_codecs""".split()
NO_MODULES = re.compile(r"importlib/(resources|metadata)/|zipfile/__main__|json/tool|email/(mime/|contentmanager|policy|generator|headerregistry|_header_value_parser)")
NATIVE = """_bisect _blake2 _ctypes _datetime _decimal _hmac _heapq _json _md5 _opcode _posixsubprocess _queue _random _sha1 _sha2 _sha3 _socket _struct _uuid
array binascii fcntl grp math select unicodedata zlib _winapi msvcrt""".split()
PILLOW = """__init__ _binary _deprecate _typing _util _version features BmpImagePlugin ExifTags GifImagePlugin GimpGradientFile GimpPaletteFile Image ImageChops ImageColor
ImageDraw ImageFile ImageFilter ImageFont ImageMode ImageOps ImagePalette ImageSequence ImageText JpegImagePlugin JpegPresets MpoImagePlugin PaletteFile
PngImagePlugin PpmImagePlugin TiffImagePlugin TiffTags WebPImagePlugin _imaging _imagingft _webp""".split()
# these must come from the PC itself
WINDOWS_OWN = re.compile(r"(?i)(advapi32|bcrypt|bcryptprimitives|comdlg32|crypt32|dwrite|gdi32|imm32|iphlpapi|kernel32|msvcrt|ntdll|ole32|oleaut32|rpcrt4|setupapi|shell32|shlwapi|"
                         r"user32|userenv|usp10|version|winmm|ws2_32|dnsapi|secur32|mfplat|dbghelp|pathcch|propsys|windowscodecs)\.dll$")
SYSTEM = re.compile(r"^lib(c|m|dl|pthread|rt|util|resolv|anl)\.so|^ld-linux")


def unpack(kind, parts, tmp):
    """Each package in a folder of its own, so that its licence can be found again."""
    skip = [f"--exclude={x}" for x in ("*/include/*", "include/*", "*.a", "*/share/doc/*", "share/doc/*", "*/share/man/*", "share/man/*", "*/test/*", ".*")]

    def one(name):
        to = tmp / name
        to.mkdir()
        if kind == "windows":
            f = [x for x in glob.glob(f"{parts}/msys/mingw-w64-ucrt-x86_64-{name}-*.zst") if re.match(r"\d", x.split(f"-{name}-", 1)[1])]
        else:
            f = [x for x in glob.glob(f"{parts}/conda/{name}-*.conda") if os.path.basename(x).rsplit("-", 2)[0] == name]
        if len(f) != 1:
            sys.exit(f"error: {len(f)} packages named {name} in {parts}")
        if kind == "windows":
            subprocess.run(["tar", "--zstd", "-xf", f[0], "-C", to, "--strip-components=1", *skip], check=True)
        else:
            z, base = zipfile.ZipFile(f[0]), os.path.basename(f[0])[:-6]
            for part in (f"pkg-{base}.tar.zst", f"info-{base}.tar.zst"):
                subprocess.run(["tar", "--zstd", "-xf", "-", "-C", to, *skip], input=z.read(part), check=True)
        return to
    with cf.ThreadPoolExecutor(4) as ex:
        return list(ex.map(one, WINDOWS if kind == "windows" else LINUX))


def needed(f, windows):
    if windows:
        return re.findall(r"DLL Name: (\S+)", subprocess.run(["objdump", "-p", f], capture_output=True, text=True, errors="replace").stdout)
    return re.findall(r"\(NEEDED\).*\[(.+)\]", subprocess.run(["readelf", "-d", f], capture_output=True, text=True, errors="replace").stdout)


def copy(a, b):
    b.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(a, b)


def native(name, words):
    return name.split(".")[0] in words and name.endswith((".so", ".pyd"))


def python_files(lib, out):
    """Compiled modules only: Python starts faster and the source is not needed."""
    left = set(MODULES)
    for f in sorted(lib.rglob("*.py")):
        rel = f.relative_to(lib).as_posix()[:-3]
        hit = next((m for m in (rel, *(rel[:i + 1] for i, c in enumerate(rel) if c == "/")) if m in MODULES), None)
        if hit and not NO_MODULES.match(rel):
            left.discard(hit)
            copy(f, out / (rel + ".py"))
    if left:
        sys.exit(f"error: Python has no {', '.join(sorted(left))}")


def compiled(folder, shown):
    """foo.py becomes foo.pyc beside it. The paths inside name no folder of this PC."""
    subprocess.run([PY, "-m", "compileall", "-q", "-b", "-j4", "--invalidation-mode", "unchecked-hash", "-s", folder, "-p", shown, folder], check=True)
    for f in folder.rglob("*.py"):
        f.unlink()


def tree(kind, parts, ffmpeg, out):
    win = kind == "windows"
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        src = unpack(kind, parts, pathlib.Path(tmp))
        libdir = "bin" if win else "lib"
        key = str.lower if win else str
        find = {key(p.name): p for d in src for p in (d / libdir).glob("*") if ".dll" in p.name.lower() or ".so" in p.name}
        shutil.copytree(ffmpeg, out)
        lib, py = out / "lib" / PY, src[0] / "lib" / PY
        python_files(py, lib)
        for f in (py / "lib-dynload").iterdir():
            if native(f.name, NATIVE):
                copy(f, lib / "lib-dynload" / f.name)
        for f in (src[1] / "lib" / PY / "site-packages/PIL").iterdir():
            if f.suffix == ".py" and f.stem in PILLOW or native(f.name, PILLOW):
                copy(f, lib / "site-packages/PIL" / f.name)
        copy(src[0] / "bin" / ("python.exe" if win else PY), out / "bin" / ("python.exe" if win else PY))
        # every library that something here needs, and what those need
        todo = [p for p in out.rglob("*") if p.is_file() and (p.suffix.lower() in (".dll", ".pyd", ".exe") or ".so" in p.name or p.parent.name == "bin")]
        have, missing, used = {key(p.name) for p in todo}, {}, {src[0], src[1]}
        while todo:
            f = todo.pop()
            for n in needed(f, win):
                k = key(n)
                if k in have or not win and SYSTEM.match(n):
                    continue
                have.add(k)
                if k in find:
                    to = out / libdir / n
                    copy(find[k].resolve(), to)
                    used.add(next(d for d in src if d in find[k].parents))
                    todo.append(to)
                elif not re.match(r"(?i)api-ms-|ext-ms-", n):
                    missing[n] = f.name
        print("from the system:", ", ".join(f"{n} ({b})" for n, b in sorted(missing.items())) or "nothing")
        lost = [n for n in missing if not win or not WINDOWS_OWN.match(n)]
        if lost:
            sys.exit(f"error: missing: {', '.join(lost)}; add the package to {'WINDOWS' if win else 'LINUX'}")
        for d in used:
            for x in ("share/licenses", "info/licenses"):
                if (d / x).is_dir():
                    shutil.copytree(d / x, out / "share/licenses" / ("" if win else d.name), dirs_exist_ok=True)
        unused = [d.name for d in src if d not in used]
        if unused:
            print("nothing was taken from:", *unused)
        if not win:
            for f in out.rglob("*"):
                if f.is_file() and (".so" in f.name or f.parent.name == "bin"):
                    os.chmod(f, 0o755)
                    subprocess.run(["strip", "--strip-unneeded", f], stderr=subprocess.DEVNULL)
        compiled(lib, f"/{PY}")
    size = sum(p.stat().st_size for p in out.rglob("*") if p.is_file())
    big = sorted(((round(p.stat().st_size / 1048576, 1), p.name) for p in out.rglob("*") if p.is_file()), reverse=True)[:12]
    print(f"{kind}: {size / 1048576:.1f} MB,", big)


def pillow(parts, out):
    """The files of Pillow's own package, without what the program never uses, such as AVIF pictures."""
    z = zipfile.ZipFile(glob.glob(f"{parts}/pypi/pillow-*.whl")[0])
    z.extractall(out)
    pil = out / "PIL"
    for f in list(pil.iterdir()):
        if f.is_file() and not (f.suffix == ".py" and f.stem in PILLOW or native(f.name, PILLOW)):
            f.unlink()
    libs = out / "pillow.libs"
    keep, todo = set(), list(pil.glob("*.so"))
    while todo:
        for n in needed(todo.pop(), False):
            if (libs / n).exists() and n not in keep:
                keep.add(n)
                todo.append(libs / n)
    for f in list(libs.iterdir()):
        if f.name not in keep:
            f.unlink()
    print(f"pillow: {sum(p.stat().st_size for p in out.rglob('*') if p.is_file()) / 1048576:.1f} MB")


if __name__ == "__main__":
    if sys.argv[1] == "pillow":
        pillow(sys.argv[2], pathlib.Path(sys.argv[3]))
    else:
        tree(sys.argv[1], sys.argv[2], sys.argv[3], pathlib.Path(sys.argv[4]).resolve())
