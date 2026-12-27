#!/bin/bash
# Builds Video Menu Studio for Linux, into odin/bin/. No key is needed: the sealed credit comes with the source.
#   ./build.sh [parts]   see odin/build.sh. For Windows run odin/windows.sh afterwards.
set -e
cd "$(dirname "$0")"
credit/seal.py check
exec odin/build.sh "$@"
