"""Makes the MKV or DVD for the Odin edition, which starts this as a second program.

  python export.zip <program folder> <mkv.zip> <dvd.zip> <player.zip> <command> ...
    plan <project> <pal|ntsc> <dvd5|dvd9|tv>         what quality to expect
    mkv <project> <new file> <stop file>             the export ends when the stop file exists; makes a folder with that name
    dvd <project> <new file> <stop file> <pal|ntsc> <dvd5|dvd9|tv>
    play <file>                                      in VLC
    watch <file>                                     with its menu in the web browser; ends when the page is closed
Every line it prints is one JSON object: {at, doing} while it works, and at the end {ok, text, notes}.
"""
import json
import os
import signal
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.append(os.path.join(sys.argv[1], "tools", "site"))      # Pillow, in the Flatpak
os.environ["VMS_ENGINE"] = json.dumps(sys.argv[1:5])
command, rest = sys.argv[5], sys.argv[6:]


class Stopped(Exception):
    pass


def tell(**what):
    sys.stdout.buffer.write(json.dumps(what).encode() + b"\n")
    sys.stdout.buffer.flush()


def project():
    with open(rest[0], encoding="utf-8") as f:
        return json.load(f)


def follow(stop):
    last = [0.0]

    def progress(part, doing):
        now = time.monotonic()
        if now - last[0] > 0.08:
            last[0] = now
            if os.path.exists(stop):
                raise Stopped
            tell(at=max(0, min(1, part)), doing=doing)
    return progress


def main():
    from menustudio import host
    if command == "play":
        return tell(ok=host.play(rest[0]), text="", notes=[])
    if command == "watch":
        from menustudio import player
        return player.play(rest[0], lambda url: tell(ok=True, text=url, notes=[]))
    if command == "mkv":
        from menustudio import build
        # text: the menu file, which is in a new folder together with the films
        return tell(ok=True, text=build.export(project(), rest[1], follow(rest[2])), notes=[])
    from menustudio import dvd, rules
    if command == "dvd":
        notes = dvd.export(project(), rest[1], rest[3], rest[4], follow(rest[2]))
        return tell(ok=True, text="", notes=sorted(notes or []))
    try:
        infos, rate, secs = dvd.plan(project(), rest[1], rest[2])
    except (rules.BuildError, OSError, ValueError, KeyError, StopIteration) as e:
        return tell(ok=False, text=f"Could not read the videos: {e}", notes=[])
    h, m = divmod(round(secs / 60), 60)
    if rest[2] == "tv" and rate >= dvd.LOWEST:
        size = dvd.size_of(infos, rate, dvd.System(rest[1])) / 1e9
        big = " Use an exFAT or NTFS drive: FAT32 cannot hold files over 4 GB." if size > 4 else ""
        tell(ok=True, text=f"{h} h {m:02} min of video, about {size:.1f} GB. Picture quality: {dvd.verdict(rate)} for a DVD, which is less sharp than HD. "
             f"Put the file on a USB drive in the TV: VLC shows no menus for files it plays over the network.{big}", notes=[])
    elif rate < dvd.LOWEST:
        tell(ok=False, text=f"{h} h {m:02} min of video is too much for this disc. Choose the larger disc or use fewer videos.", notes=[])
    else:
        tell(ok=True, text=f"{h} h {m:02} min of video. Expected picture quality: {dvd.verdict(rate)}. "
             "The image works in VLC, and any disc burning program can write it to a DVD.", notes=[])


def ended(*_):
    raise Stopped


if __name__ == "__main__":                # worker processes read this file too
    signal.signal(signal.SIGTERM, ended)  # tidy up also when the computer shuts down
    try:
        main()
    except Stopped:
        tell(ok=False, text="", notes=[])
    except BrokenPipeError:               # the program was closed
        os._exit(1)
    except ModuleNotFoundError as e:
        tell(ok=False, text="Pillow, Python's picture library, is missing: install python3-pil, or use a packaged version."
             if e.name == "PIL" else f"A part of the export is missing: {e.name}", notes=[])
    except Exception as e:                # shown to the user instead of an export that never ends
        tell(ok=False, text=str(e) or type(e).__name__, notes=[])
