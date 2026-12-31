"""Starts the MKV maker for the format-mkv component."""
from . import build


def make(project, dest, choices, progress):
    # the menu file, which is in a new folder together with the films
    return build.export(project, dest, progress), list(build.NOTES)
