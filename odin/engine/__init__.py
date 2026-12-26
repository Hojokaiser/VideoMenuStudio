"""The export code, taken from three files: what both formats need, MKV, and DVD."""
import json
import os

ROOT, _mkv, _dvd = json.loads(os.environ["VMS_ENGINE"])
__path__ += [_mkv, _dvd]
