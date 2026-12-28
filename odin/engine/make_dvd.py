"""Starts the DVD makers for the format-dvd component. Choices: system (pal, ntsc) and disc (dvd5, dvd9, tv)."""
from . import dvd, rules


def make(project, dest, choices, progress):
    return "", sorted(dvd.export(project, dest, choices["system"], choices["disc"], progress) or [])


def plan(project, choices):
    system, disc = choices["system"], choices["disc"]
    try:
        infos, rate, secs = dvd.plan(project, system, disc)
    except (rules.BuildError, OSError, ValueError, KeyError, StopIteration) as e:
        return False, f"Could not read the videos: {e}"
    h, m = divmod(round(secs / 60), 60)
    if disc == "tv" and rate >= dvd.LOWEST:
        size = dvd.size_of(infos, rate, dvd.System(system)) / 1e9
        big = " Use an exFAT or NTFS drive: FAT32 cannot hold files over 4 GB." if size > 4 else ""
        return True, (f"{h} h {m:02} min of video, about {size:.1f} GB. Picture quality: {dvd.verdict(rate)} for a DVD, which is less sharp than HD. "
                      f"Put the file on a USB drive in the TV: VLC shows no menus for files it plays over the network.{big}")
    if rate < dvd.LOWEST:
        return False, f"{h} h {m:02} min of video is too much for this disc. Choose the larger disc or use fewer videos."
    return True, (f"{h} h {m:02} min of video. Expected picture quality: {dvd.verdict(rate)}. "
                  "The image works in VLC, and any disc burning program can write it to a DVD.")
