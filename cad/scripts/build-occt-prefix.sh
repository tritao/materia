#!/usr/bin/env bash
# Builds and installs the pinned OCCT once into the shared cache. The work is in build-occt-prefix.py, which also runs
# on Windows and macOS.
#
#   cad/scripts/build-occt-prefix.sh [--jobs N] [--print-prefix]
exec python3 "$(dirname -- "${BASH_SOURCE[0]}")/build-occt-prefix.py" "$@"
