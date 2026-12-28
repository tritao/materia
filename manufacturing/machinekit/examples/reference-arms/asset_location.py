#!/usr/bin/env python3
"""Write build/assets/ReferenceAssetLocation.hx, which tells the Haxe checks where prepare.py keeps its assets.

The location is all the Haxe sources need to compile: prepare.py writes it before fetching anything, and the type-check
in .github/workflows/checks.yml runs this alone, with no network access and nothing beyond the standard library.
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent


def write():
    location = ROOT / "build/assets/ReferenceAssetLocation.hx"
    location.parent.mkdir(parents=True, exist_ok=True)
    content = ('class ReferenceAssetLocation { public static inline var DIRECTORY:String = '
               + json.dumps(str(ROOT / "build")) + '; }\n')
    if not location.exists() or location.read_text() != content:
        location.write_text(content)


if __name__ == "__main__":
    write()
