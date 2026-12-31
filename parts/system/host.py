"""Everything that differs between Linux, Flatpak, AppImage and Windows."""
import functools
import json
import os
import shutil
import subprocess
import tempfile
import signal
import threading
import time
import weakref

from . import ROOT


class Changed(Exception):
    """The sealed credit is not as its maker made it."""


WINDOWS = os.name == "nt"
CLEAN_ENV = None         # the settings other programs should start with
# "flatpak", "appimage", "windows" or "" when run from the source folder
PACKAGE = ("flatpak" if os.path.exists("/.flatpak-info") else
           os.environ.get("MENU_STUDIO_PACKAGE", "windows" if WINDOWS else ""))
FONTS = {"Lato": "Lato", "DejaVu Sans": "DejaVuSans", "DejaVu Serif": "DejaVuSerif",
         "Liberation Sans": "LiberationSans", "Liberation Serif": "LiberationSerif"}
CACHE = os.path.join(os.environ.get("LOCALAPPDATA") if WINDOWS and os.environ.get("LOCALAPPDATA") else
                     os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "video-menu-studio")

DATA = os.path.join(os.environ.get("APPDATA") if WINDOWS and os.environ.get("APPDATA") else
                    os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "video-menu-studio")
if os.environ.get("VIDEO_MENU_STUDIO_DATA"):      # the portable app keeps everything beside itself
    DATA = os.environ["VIDEO_MENU_STUDIO_DATA"]
    CACHE = os.path.join(DATA, "cache")


def setting(name, value=None):
    """Read a setting, or save it when a value is given. Only this user can read the file."""
    path = os.path.join(DATA, "settings.json")
    try:
        with open(path, encoding="utf-8") as f:
            all_ = json.load(f)
    except (OSError, ValueError):
        all_ = {}
    if value is not None:
        all_[name] = value
        os.makedirs(DATA, exist_ok=True)
        with open(os.open(path + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
            json.dump(all_, f)
        os.replace(path + ".tmp", path)
    return all_.get(name)


def run(cmd, **kw):
    """Run a helper program quietly and return its result, with UTF-8 text."""
    if WINDOWS:
        kw["creationflags"] = subprocess.CREATE_NO_WINDOW
    return subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, encoding="utf-8",
                          errors="replace", **kw)


def feed(cmd, frames):
    """Run a helper program that reads raw pictures. Returns its error text, empty when it worked."""
    with tempfile.TemporaryFile() as err:
        kw = {"creationflags": subprocess.CREATE_NO_WINDOW} if WINDOWS else {}
        p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=err, **kw)
        try:
            for f in frames:
                p.stdin.write(f)
            p.stdin.close()
        except OSError:
            pass                    # it stopped early; its exit code tells why
        except BaseException:
            p.kill()
            p.wait()
            raise
        if p.wait():
            err.seek(0)
            return err.read().decode("utf-8", "replace").strip() or "ffmpeg failed"
    return ""


@functools.lru_cache(None)
def font_file(family, bold):
    """Path of a font: the packaged copy if there is one, else the system's."""
    name = FONTS.get(family, "Lato")
    for style in (("Bold",) if bold else ("Regular", "")):
        f = os.path.join(ROOT, "fonts", name + ("-" + style if style else "") + ".ttf")
        if os.path.exists(f):
            return f
    if shutil.which("fc-match"):
        out = run(["fc-match", "-f", "%{file}", f"{family}:{'bold' if bold else 'regular'}"]).stdout
        if out:
            return out
    return ("arialbd.ttf" if bold else "arial.ttf") if WINDOWS else "DejaVuSans.ttf"


def step_aside():
    """Long work gets what the PC has left, so that everything else stays quick. Helpers started later follow."""
    if WINDOWS:
        import ctypes
        k = ctypes.WinDLL("kernel32")
        k.GetCurrentProcess.restype = ctypes.c_void_p
        k.SetPriorityClass(ctypes.c_void_p(k.GetCurrentProcess()), 0x4000)      # below normal
    else:
        os.nice(10)


def end_with_parent(stop, end):
    """Ends this program when the one that started it is gone, however that happened, or when the file `stop` exists.
    What this one started ends first. `end` is a signal handler that raises, so that everything is tidied up."""
    real, live, over = subprocess.Popen, weakref.WeakSet(), threading.Event()

    class Popen(real):
        def __init__(self, *a, **kw):
            if over.is_set():
                raise OSError("The program was closed.")
            super().__init__(*a, **kw)
            live.add(self)
            if over.is_set():
                self.kill()
    subprocess.Popen = Popen
    signal.signal(signal.SIGTERM, end)
    parent = os.getppid()
    if WINDOWS:
        import ctypes
        k = ctypes.WinDLL("kernel32", use_last_error=True)
        k.OpenProcess.restype = ctypes.c_void_p
        k.WaitForSingleObject.argtypes = ctypes.c_void_p, ctypes.c_uint32
        handle = k.OpenProcess(0x100000, False, parent)                       # SYNCHRONIZE
        gone = lambda: not handle or k.WaitForSingleObject(handle, 0) == 0
    else:
        gone = lambda: os.getppid() != parent
    main = threading.main_thread().ident

    def watch():
        while not gone() and not (stop and os.path.exists(stop)):
            time.sleep(0.25)
        over.set()
        last = time.monotonic() + 8
        if WINDOWS:
            signal.raise_signal(signal.SIGTERM)
        else:
            signal.pthread_kill(main, signal.SIGTERM)
        while time.monotonic() < last or not gone():
            for p in list(live):
                if p.poll() is None:
                    p.kill()
            time.sleep(0.1)
        os._exit(1)                    # it did not end by itself
    threading.Thread(target=watch, daemon=True).start()


def vlc():
    """Command that starts VLC, or None if it cannot be found from here."""
    found = shutil.which("vlc")
    if found:
        return [found]
    if WINDOWS:
        for var in ("ProgramFiles", "ProgramFiles(x86)"):
            exe = os.path.join(os.environ.get(var, ""), "VideoLAN", "VLC", "vlc.exe")
            if os.path.exists(exe):
                return [exe]
    elif PACKAGE != "flatpak" and shutil.which("flatpak"):
        if run(["flatpak", "info", "org.videolan.VLC"]).returncode == 0:
            return ["flatpak", "run", "--file-forwarding", "org.videolan.VLC", "@@", None, "@@"]
    return None


def play(path):
    """Open a file in VLC. False if VLC was not found."""
    cmd = vlc()
    if not cmd:
        return False
    cmd = [path if c is None else c for c in cmd] if None in cmd else cmd + [path]
    subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                     env=CLEAN_ENV, **({} if WINDOWS else {"start_new_session": True}))
    return True
