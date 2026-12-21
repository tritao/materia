#!/usr/bin/env python3
"""Fail if any Materia Haxeon manifest lists legacy "haxe" compatibility.

Scans all haxeon*.toml and haxeon*.json files outside excluded vendor/submodule/build directories
and fails if any manifest includes "haxe" in its "compat" list.
"""
import json
import os
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXCLUDED_DIRS = {"exosuit", "haxeon", "third_party", "vendor", "build", "out", ".git"}


def main() -> int:
    checked = 0
    offenders: list[str] = []
    for root, dirs, files in os.walk(ROOT):
        dirs[:] = sorted(d for d in dirs if d not in EXCLUDED_DIRS)
        for name in sorted(files):
            if not (name.startswith("haxeon") and (name.endswith(".toml") or name.endswith(".json"))):
                continue
            path = Path(root) / name
            rel = str(path.relative_to(ROOT))
            checked += 1
            try:
                text = path.read_text(encoding="utf-8")
                doc = tomllib.loads(text) if name.endswith(".toml") else json.loads(text)
            except (OSError, ValueError, tomllib.TOMLDecodeError) as exc:
                offenders.append(f"{rel} (unreadable manifest: {exc})")
                continue
            if not isinstance(doc, dict):
                continue
            compat = doc.get("compat")
            if isinstance(compat, list) and "haxe" in compat:
                offenders.append(rel)

    if offenders:
        print('Legacy "compat": ["haxe"] is forbidden in Materia manifests:', file=sys.stderr)
        for item in offenders:
            print(f"  {item}", file=sys.stderr)
        return 1

    print(f"No-haxe-compat passed: {checked} manifests checked, 0 violations")
    return 0


if __name__ == "__main__":
    sys.exit(main())
