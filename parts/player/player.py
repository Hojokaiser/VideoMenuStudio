"""Plays an MKV with its menu in the web browser, with a hand pointer, hovering and the arrow keys.

A small web server that only this computer can reach. The browser gets the page, the menu video and the
films from it; FFmpeg repacks a film while it plays and only converts what the browser cannot show.
"""
import concurrent.futures as cf
import hashlib
import http.server
import json
import os
import secrets
import shutil
import subprocess
import tempfile
import threading
import time
import urllib.parse

from . import build, host, motion, webmenu
from .ebml import ID, MatroskaError, children, el, enc_id, enc_size, find, open_segments

SAFE = ("default-src 'none'; media-src 'self' blob:; connect-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
        "base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
WORDS = ("subrip", "ass", "ssa", "webvtt", "mov_text", "text")     # subtitles made of text; the others are pictures
QUIET = {"creationflags": subprocess.CREATE_NO_WINDOW} if host.WINDOWS else {}
OWN = dict(os.environ, no_proxy="127.0.0.1", NO_PROXY="127.0.0.1")
IDLE, GONE = 200, 12      # seconds without a sign of life from the page; and after it said goodbye


class Film:
    """A menu made by this app: its films and, last, the menu video. Older versions wrote all into one file."""

    def __init__(self, path):
        self.path = os.path.abspath(path)
        try:
            self.head, self.segs = open_segments(self.path)
        except MatroskaError:
            self.segs = []
        p = build.project_in(self.segs, self.path)
        self.files = [self.path] * len(self.segs)
        if p and len(self.segs) == 1:
            self.linked(p.get("films") or [])
        if not p or len(self.segs) != len(p["titles"]) + 1:
            raise build.BuildError("This file has no menu made with Video Menu Studio.")
        self.data = webmenu.describe(p, motion.entering)
        stored = self.attached(webmenu.PAGE_FILE)
        self.page = webmenu.page(self.data)
        if stored and webmenu.version(stored) > webmenu.version(self.page):
            self.page = stored             # made by a newer version of the app
        self.streams = [None] * len(p["titles"])

    def linked(self, names):
        """The films are files of their own in the same folder."""
        here, segs, files = os.path.dirname(self.path), [], []
        for name in names:
            path = os.path.join(here, os.path.basename(str(name).replace("\\", "/")))
            try:
                segs.append(open_segments(path)[1][0])
            except (OSError, MatroskaError, IndexError):
                raise build.BuildError(f"{os.path.basename(path)} is missing. Keep the menu file and its films in one folder.")
            files.append(path)
        self.segs, self.files = segs + self.segs, files + self.files

    def attached(self, name):
        for i, f, _ in children(self.segs[-1].get("Attachments") or b""):
            if i == ID["AttachedFile"] and find(f, "FileName") == name.encode():
                return find(f, "FileData").decode("utf-8", "replace")

    def pieces(self, n):
        """Segment n as an MKV of its own: its file, the bytes before it, and where the rest is in the file."""
        s = self.segs[n]
        return self.files[n], el("EBML", self.head) + enc_id(ID["Segment"]) + enc_size(s.size, 8), s.data_start, s.size


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, film):
        super().__init__(("127.0.0.1", 0), Handler)
        self.film, self.key, self.tmp = film, secrets.token_urlsafe(18), tempfile.mkdtemp(prefix="video-menu-")
        self.made, self.lock, self.seen, self.busy, self.bye = {}, threading.Lock(), time.monotonic(), 0, 0
        self.told, self.asking = "", threading.Lock()
        self.url = f"http://127.0.0.1:{self.server_address[1]}/{self.key}/"

    def handle_error(self, request, address):
        pass                               # the browser hung up, for example after a jump

    def piece(self, n):
        return f"{self.url}piece-{n}.mkv"

    def run(self, cmd):
        with self.lock:
            self.busy += 1                 # preparing a long menu may take minutes on a slow PC
        try:
            r = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, env=OWN, **QUIET)
        finally:
            with self.lock:
                self.busy -= 1
        if r.returncode:
            raise build.BuildError(r.stderr.decode("utf-8", "replace").strip()[-300:] or "ffmpeg failed")
        return r.stdout

    def once(self, name, make):
        """Make a file the first time somebody asks for it."""
        with self.lock:
            lock = self.made.setdefault(name, threading.Lock())
        path = os.path.join(self.tmp, name)
        with lock:
            if not os.path.exists(path):
                make(path + ".new")
                os.replace(path + ".new", path)
        return path

    def probe(self, n):
        return json.loads(self.run(["ffprobe", "-v", "error", "-show_streams", "-show_format", "-of", "json", self.piece(n)]))

    def menu(self, soft):
        """The menu video as it is, or converted for browsers that do not show 10-bit H.264."""
        n = len(self.film.segs) - 1
        if not soft:
            return self.once("menu.mp4", lambda path: self.run(
                ["ffmpeg", "-y", "-v", "error", "-i", self.piece(n), "-map", "0:v:0", "-map", "0:a:0", "-c", "copy", "-movflags", "+faststart", "-f", "mp4", path]))

        def make(path):                     # kept for the next time
            st, keep = os.stat(self.film.path), os.path.join(host.CACHE, "menus")
            os.makedirs(keep, exist_ok=True)
            mine = os.path.join(keep, hashlib.sha256(f"{self.film.path}|{st.st_size}|{st.st_mtime_ns}".encode()).hexdigest()[:24] + ".mp4")
            if not os.path.exists(mine):
                self.run(["ffmpeg", "-y", "-v", "error", "-i", self.piece(n), "-map", "0:v:0", "-map", "0:a:0", "-c:v", "libx264", "-preset", "superfast",
                          "-crf", "18", "-pix_fmt", "yuv420p", "-bf", "0", "-g", "25", "-c:a", "copy", "-movflags", "+faststart", "-f", "mp4", path])
                shutil.copyfile(path, mine + ".new")
                os.replace(mine + ".new", mine)
                for old in sorted((e for e in os.scandir(keep) if e.name.endswith(".mp4")), key=lambda e: -e.stat().st_mtime)[10:]:
                    os.remove(old.path)
            else:
                shutil.copyfile(mine, path)
        return self.once("menu-8.mp4", make)

    def info(self):
        """What is in the films, as text for the page. Asked first, because the rest needs it."""
        with self.asking:
            return self.told or self.look()

    def look(self):
        films = []
        with cf.ThreadPoolExecutor(4) as ex:
            found = list(ex.map(self.probe, range(len(self.film.streams))))
        for n, j in enumerate(found):
            kind = lambda k: [s for s in j["streams"] if s["codec_type"] == k]
            v = next((s for s in kind("video") if not s.get("disposition", {}).get("attached_pic")), {})
            self.film.streams[n] = {"start": float(j["format"].get("start_time") or 0), "video": v, "audio": kind("audio"), "subtitle": kind("subtitle")}

            def named(k, s):
                t = {a.lower(): b for a, b in s.get("tags", {}).items()}
                lang = t.get("language", "")
                name = t.get("title") or (lang if lang != "und" else "") or f"Track {k + 1}"
                return {"name": name if not t.get("title") or lang in ("", "und") else f"{name} ({lang})", "first": bool(s.get("disposition", {}).get("default"))}
            films.append({"length": float(j["format"]["duration"]), "video": {"codec": v.get("codec_name"), "pix": v.get("pix_fmt")},
                          "sounds": [named(k, s) for k, s in enumerate(kind("audio"))],
                          "texts": [named(k, s) for k, s in enumerate(s for s in kind("subtitle") if s.get("codec_name") in WORDS)]})
        m = next(s for s in self.probe(len(self.film.segs) - 1)["streams"] if s["codec_type"] == "video")
        self.told = json.dumps({"name": os.path.splitext(os.path.basename(self.film.path))[0], "films": films,
                                "menu": {"codec": "h264", "pix": m.get("pix_fmt")}})
        return self.told

    def near(self, n, at):
        """The last full picture at or before a moment."""
        start = self.film.streams[n]["start"]
        out = self.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time", "-read_intervals", f"{at + start:.3f}%+#1",
                        "-of", "csv=p=0", self.piece(n)]).decode().split()
        t = float(out[0].strip(",")) - start if out else 0
        return max(0, t) if t <= at + 0.05 else 0

    def words(self, n, k):
        s = [i for i, s in enumerate(self.film.streams[n]["subtitle"]) if s.get("codec_name") in WORDS][k]
        return self.once(f"words-{n}-{s}.srt", lambda path: self.run(
            ["ffmpeg", "-y", "-v", "error", "-i", self.piece(n), "-map", f"0:s:{s}", "-c:s", "srt", "-f", "srt", path]))

    def stream(self, n, at, sound, convert):
        f = self.film.streams[n]
        cmd = ["ffmpeg", "-v", "error", "-nostdin"]
        if at > 0:
            cmd += ["-ss", f"{at + (0 if convert else 0.001):.3f}"]
        cmd += ["-i", self.piece(n), "-map", f"0:{f['video']['index']}"]
        if convert:
            cmd += ["-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-pix_fmt", "yuv420p", "-g", "50", "-vf", "scale='min(1920,iw)':-2"]
        else:
            cmd += ["-c:v", "copy", *(["-tag:v", "hvc1"] if f["video"]["codec_name"] == "hevc" else [])]
        if f["audio"]:
            a = f["audio"][min(sound, len(f["audio"]) - 1)]
            cmd += ["-map", f"0:{a['index']}"]
            cmd += ["-c:a", "copy"] if a["codec_name"] in ("aac", "mp3") else ["-c:a", "aac", "-ac", "2", "-b:a", "224k"]
        return cmd + ["-sn", "-dn", "-map_chapters", "-1", "-movflags", "+frag_keyframe+delay_moov+default_base_moof", "-frag_duration", "1000000", "-f", "mp4", "pipe:1"]

    def wait(self):
        """Until the page is closed."""
        while True:
            time.sleep(1)
            t = time.monotonic()
            if self.busy:
                self.seen = min(t, self.bye) if self.bye and self.seen <= self.bye else t
            if t - self.seen > IDLE or self.bye and self.seen <= self.bye and t - self.bye > GONE:
                return


class Handler(http.server.BaseHTTPRequestHandler):
    server_version, sys_version = "VideoMenu", ""

    def log_message(self, *_):
        pass

    def start(self, code, kind, size=None, **more):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        if size is not None:
            self.send_header("Content-Length", str(size))
        for k, v in more.items():
            self.send_header(k.replace("_", "-"), v)
        self.end_headers()

    def send(self, body, kind="application/json", code=200, **more):
        body = body if isinstance(body, bytes) else body.encode()
        self.start(code, kind, len(body), **more)
        self.wfile.write(body)

    def ranged(self, path, kind, head=b"", at=0, size=None):
        """A file, or a part of one with something before it; the browser and FFmpeg ask for pieces."""
        with open(path, "rb") as f:
            size = len(head) + (os.path.getsize(path) if size is None else size)
            a, b = 0, size - 1
            want = self.headers.get("Range", "")
            if want.startswith("bytes=") and "," not in want:
                x, _, y = want[6:].partition("-")
                a, b = (int(x), min(b, int(y)) if y else b) if x else (max(0, size - int(y)), b)
                if a > b:
                    return self.start(416, kind, 0, Content_Range=f"bytes */{size}")
                self.start(206, kind, b - a + 1, Accept_Ranges="bytes", Content_Range=f"bytes {a}-{b}/{size}")
            else:
                self.start(200, kind, size, Accept_Ranges="bytes")
            if a < len(head):
                self.wfile.write(head[a:b + 1])
                a = len(head)
            f.seek(at + a - len(head))
            left = b - a + 1
            while left > 0:
                data = f.read(min(left, 1 << 18))
                if not data:
                    return
                self.wfile.write(data)
                left -= len(data)

    def do_POST(self):
        if self.path == f"/{self.server.key}/bye":
            self.server.bye = self.server.seen = time.monotonic()
        self.start(204, "text/plain", 0)

    def do_GET(self):
        s = self.server
        u = urllib.parse.urlsplit(self.path)
        # the secret in the address keeps other programs and web pages out
        if self.headers.get("Host") != f"127.0.0.1:{s.server_address[1]}" or not u.path.startswith(f"/{s.key}/"):
            return self.start(404, "text/plain", 0)
        s.seen = time.monotonic()
        q = {k: v[0] for k, v in urllib.parse.parse_qs(u.query).items()}
        what = u.path[len(s.key) + 2:]
        try:
            self.answer(s, what, q)
        except (ValueError, KeyError, IndexError):
            self.start(400, "text/plain", 0)
        except build.BuildError:
            self.start(500, "text/plain", 0)

    def answer(self, s, what, q):
        n = int(q.get("film", 0))
        if not 0 <= n < len(s.film.streams):
            raise ValueError
        if what in ("near", "words", "film"):
            s.info()
        if what == "":
            self.send(s.film.page, "text/html; charset=utf-8", Content_Security_Policy=SAFE)
        elif what == "alive":
            self.send("{}")
        elif what == "info":
            self.send(s.info())
        elif what == "menu.mp4":
            self.ranged(s.menu(False), "video/mp4")
        elif what == "menu-8.mp4":
            self.ranged(s.menu(True), "video/mp4")
        elif what.startswith("piece-"):
            path, head, at, size = s.film.pieces(int(what[6:-4]))
            self.ranged(path, "video/x-matroska", head, at, size)
        elif what == "near":
            self.send(json.dumps({"at": s.near(n, float(q["at"]))}))
        elif what == "words":
            with open(s.words(n, int(q["sub"])), "rb") as f:
                self.send(f.read(), "text/plain; charset=utf-8")
        elif what == "film":
            self.film(s, s.stream(n, float(q["at"]), int(q["sound"]), q.get("convert") == "1"))
        else:
            self.start(404, "text/plain", 0)

    def film(self, s, cmd):
        p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=OWN, **QUIET)
        with s.lock:
            s.busy += 1
        try:
            first = p.stdout.read1(1 << 18)
            if not first:
                return self.start(500, "text/plain", 0)
            self.start(200, "video/mp4")
            while first:
                self.wfile.write(first)
                first = p.stdout.read1(1 << 18)
        finally:
            with s.lock:
                s.busy -= 1
            p.kill()
            p.stdout.close()
            p.wait()


def play(path, ready):
    """Serve a film until its page is closed. ready gets the address to open."""
    server = Server(Film(path))
    try:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        ready(server.url)
        server.wait()
    finally:
        server.shutdown()
        shutil.rmtree(server.tmp, ignore_errors=True)
