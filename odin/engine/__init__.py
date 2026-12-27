"""The export code, taken from several files: what all formats need, MKV, DVD, and the menu player."""
import json
import os

ROOT, *_parts = json.loads(os.environ["VMS_ENGINE"])
__path__ += _parts
