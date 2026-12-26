"""Opens a DVD for the Odin edition, which starts this as a second program.

  python open-dvd.zip <program folder> <command> ...
    look <disc> <folder for small pictures>                      what is on it
    make <disc> <folder> <stop file> <old|new> <videos to skip>   the project
Every line it prints is one JSON object: {at, doing} while it works, and at the end {ok, text, notes, ...}.
"""
import json
import os
import signal
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
command, rest = sys.argv[2], sys.argv[3:]


class Stopped(Exception):
    pass


def tell(**what):
    sys.stdout.buffer.write(json.dumps(what).encode() + b"\n")
    sys.stdout.buffer.flush()


def ended(*_):
    raise Stopped


def main():
    from menustudio import opendvd
    if command == "look":
        return tell(ok=True, text="", notes=[], **opendvd.look(rest[0], rest[1]))
    last = [0.0]

    def progress(part, doing):
        now = time.monotonic()
        if now - last[0] > 0.08:
            last[0] = now
            if os.path.exists(rest[2]):
                raise Stopped
            tell(at=max(0, min(1, part)), doing=doing)
    project, notes = opendvd.make(rest[0], rest[1], set(rest[4].split(",")), rest[3] == "new", progress)
    tell(ok=True, text="", notes=notes, project=project)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, ended)
    try:
        main()
    except Stopped:
        tell(ok=False, text="", notes=[])
    except BrokenPipeError:               # the program was closed
        os._exit(1)
    except IndexError:
        tell(ok=False, text="The disc's tables are damaged or unusual, so it cannot be opened.", notes=[])
    except Exception as e:
        tell(ok=False, text=str(e) or type(e).__name__, notes=[])
