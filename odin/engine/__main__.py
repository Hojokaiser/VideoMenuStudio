"""Runs the makers for the Odin edition, which starts this as a second program.

  python export.zip <program folder> <number of makers> <maker.zip>... <command> ...
    plan <start> <project> <choice=value>...                        what to expect
    make <start> <project> <new file> <stop file> <choice=value>... the export ends when the stop file exists
    play <file>                                                     in VLC
    watch <file>                                                    with its menu in the web browser; ends when the page is closed
<start> is a module of a maker, named in the format's JSON: its make(project, file, choices, progress) returns (text, notes),
and its plan(project, choices) returns (ok, text).
Every line it prints is one JSON object: {at, doing} while it works, and at the end {ok, text, notes}.
"""
import importlib
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.append(os.path.join(sys.argv[1], "tools", "site"))      # Pillow, in the Flatpak
_n = 3 + int(sys.argv[2])
os.environ["VMS_ENGINE"] = json.dumps([sys.argv[1], *sys.argv[3:_n]])
command, rest = sys.argv[_n], sys.argv[_n + 1:]


class Stopped(Exception):
    pass


def tell(**what):
    try:
        sys.stdout.buffer.write(json.dumps(what).encode() + b"\n")
        sys.stdout.buffer.flush()
    except OSError:                       # the program was closed
        ended()


over = False


def ended(*_):                            # once: tidying up must not be interrupted
    global over
    if not over:
        over = True
        raise Stopped


def project():
    with open(rest[0], encoding="utf-8") as f:
        return json.load(f)


def choices(given):
    return dict(x.split("=", 1) for x in given)


def follow(stop):
    last = [0.0]

    def progress(part, doing):
        now = time.monotonic()
        if now - last[0] > 0.08:
            last[0] = now
            if os.path.exists(stop):
                ended()
            tell(at=max(0, min(1, part)), doing=doing)
    return progress


def main():
    from menustudio import host
    if command == "play":
        return tell(ok=host.play(rest[0]), text="", notes=[])      # VLC is a program of its own and stays open
    host.end_with_parent(rest[3] if command == "make" else "", ended)
    if command == "make":
        host.step_aside()
    if command == "watch":
        from menustudio import player
        return player.play(rest[0], lambda url: tell(ok=True, text=url, notes=[]))
    maker = importlib.import_module("menustudio." + rest.pop(0))
    if command == "plan":
        ok, text = maker.plan(project(), choices(rest[1:]))
        return tell(ok=ok, text=text, notes=[])
    text, notes = maker.make(project(), rest[1], choices(rest[3:]), follow(rest[2]))
    tell(ok=True, text=text, notes=notes)


if __name__ == "__main__":
    try:
        main()
    except Stopped:
        tell(ok=False, text="", notes=[])
    except ModuleNotFoundError as e:
        tell(ok=False, text="Pillow, Python's picture library, is missing: install python3-pil, or use a packaged version."
             if e.name == "PIL" else f"A part of the export is missing: {e.name}", notes=[])
    except Exception as e:                # also from FFmpeg being ended while stopping; else shown to the user instead of an export that never ends
        tell(ok=False, text="" if over else str(e) or type(e).__name__, notes=[])
