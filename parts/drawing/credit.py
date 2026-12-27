"""Who made this app. The words and addresses come only from credit/credit.txt, sealed (RSA-4096 with SHA-512) by its maker."""
import hashlib
import json
import os
import re

from . import ROOT

REAL = "https://hojokaiser.github.io/VideoMenuStudio/"          # for a changed copy, whose file cannot be trusted
SHA512 = bytes.fromhex("3051300d060960864801650304020305000440")



def part_of_me(name):
    """A file that came with this module; the export engine is a zip."""
    return __loader__.get_data(os.path.join(os.path.dirname(__file__), name))


def data(name):
    try:
        return part_of_me(os.path.join("credit", name))
    except OSError:
        with open(os.path.join(ROOT, "credit", name), "rb") as f:
            return f.read()


def read():
    """What the file says, or None if it is missing or was changed."""
    try:
        seal, body = data("credit.txt").split(b"\n", 1)
        n = int(data("credit.key").strip(), 16)
        m = re.fullmatch(rb"// ([0-9a-f]{1024})", seal)
        want = b"\0\1" + b"\xff" * (512 - 3 - 19 - 64) + b"\0" + SHA512 + hashlib.sha512(body).digest()
        if m and n.bit_length() == 4096 and pow(int(m[1], 16), 65537, n).to_bytes(512, "big") == want:
            return json.loads(body)
    except (OSError, ValueError):
        pass
    return None
