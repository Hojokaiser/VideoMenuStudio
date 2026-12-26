"""Starts Video Menu Studio with the Python, GTK and FFmpeg that came with it (AppImage and Windows)."""
import os
import sys
import traceback

here = os.path.dirname(os.path.abspath(__file__))      # the "app" folder
top = os.path.dirname(here)
win = os.name == "nt"
before = dict(os.environ)
share = os.path.join(top, "share")
others = os.environ.get("XDG_DATA_DIRS") or ("" if win else "/usr/local/share:/usr/share")
os.environ.update({
    "MENU_STUDIO_PACKAGE": "windows" if win else "appimage",
    "PATH": os.path.join(top, "bin") + os.pathsep + os.environ.get("PATH", ""),
    "XDG_DATA_DIRS": share + (os.pathsep + others if others else ""),
    "GI_TYPELIB_PATH": os.path.join(top, "lib", "girepository-1.0"),
    "GSETTINGS_SCHEMA_DIR": os.path.join(share, "glib-2.0", "schemas"),
    "SSL_CERT_FILE": os.path.join(top, "etc", "ssl", "cert.pem"),
})
if not win:
    os.environ.setdefault("XKB_CONFIG_ROOT", "/usr/share/X11/xkb" if os.path.isdir("/usr/share/X11/xkb") else os.path.join(share, "X11", "xkb"))
    os.environ.setdefault("FONTCONFIG_FILE", "/etc/fonts/fonts.conf" if os.path.exists("/etc/fonts/fonts.conf")
                          else os.path.join(top, "etc", "fonts", "fonts.conf"))
    for k in ("GTK_PATH", "GIO_EXTRA_MODULES", "GIO_MODULE_DIR", "GDK_PIXBUF_MODULE_FILE", "LD_LIBRARY_PATH", "LD_PRELOAD"):
        os.environ.pop(k, None)                        # these would bring in parts of the system's GTK
sys.path.insert(0, here)
try:
    from menustudio import host
    host.CLEAN_ENV = before                            # other programs start without our settings
    if os.environ.get("MENU_STUDIO_RUN"):              # used by the package test
        import runpy
        runpy.run_path(os.environ["MENU_STUDIO_RUN"], run_name="__main__")
        sys.exit(0)
    import menustudio
    code = menustudio.launch()
except Exception:
    text = traceback.format_exc()
    if not win:
        raise
    import ctypes
    ctypes.windll.user32.MessageBoxW(None, text, "Video Menu Studio could not start", 0x10)
    code = 1
sys.exit(code)
