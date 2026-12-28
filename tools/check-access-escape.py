#!/usr/bin/env python3
"""Keep `@:access(...)` out of production code: use `internal` visibility or typed public APIs instead.

Counts `@:access(...)` annotations in the kits', app's, machines' and tools' Haxe sources (ignoring comments and
string literals, and leaving out tests and examples). ALLOWED lists the only files that may have any, each with its
exact ceiling: a file may never exceed its ceiling, and whenever a file sheds annotations its ceiling here must be
tightened to match.

Usage: tools/check-access-escape.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KITS = ('core', 'aec', 'manufacturing', 'robotics', 'sim', 'app/src', 'app/core/src', 'app/headless/src', 'machines', 'tools')
EXCLUDED_PARTS = {'tests', 'examples', 'build', 'out', 'vendor', 'third_party', 'node_modules', '.git'}
COMMENTS_AND_STRINGS = re.compile(
    r'//[^\n]*'
    r'|/\*[\s\S]*?\*/'
    r'|"(?:\\.|[^"\\])*"'
    r"|'(?:\\.|[^'\\])*'"
)
ACCESS_ESCAPE = re.compile(r'@:access\s*\(')
ALLOWED: dict[str, int] = {}


def strip_comments_and_strings(source: str) -> str:
    return COMMENTS_AND_STRINGS.sub(' ', source)


def count_in_source(source: str) -> int:
    return len(ACCESS_ESCAPE.findall(strip_comments_and_strings(source)))


def counts(root: Path = ROOT) -> dict[str, int]:
    result = {}
    for kit in KITS:
        kit_dir = root / kit
        if not kit_dir.exists():
            continue
        for path in sorted(kit_dir.rglob('*.hx')):
            relative = path.relative_to(root)
            if EXCLUDED_PARTS & set(relative.parts):
                continue
            found = count_in_source(path.read_text(encoding='utf-8'))
            if found:
                result[relative.as_posix()] = found
    return result


def main(root: Path = ROOT, allowed: dict[str, int] | None = None) -> int:
    ceilings = ALLOWED if allowed is None else allowed
    current = counts(root)
    grown = [
        f'{path}: {count} (ceiling {ceilings.get(path, 0)})'
        for path, count in sorted(current.items())
        if count > ceilings.get(path, 0)
    ]
    if grown:
        print('Production code must not use @:access(...); use `internal` visibility or typed public APIs:')
        for line in grown:
            print('  ' + line)
        return 1
    tighten = [
        f'{path}: {current.get(path, 0)} (ceiling {ceiling})'
        for path, ceiling in sorted(ceilings.items())
        if current.get(path, 0) < ceiling
    ]
    if tighten:
        print('Lower the ceiling in tools/check-access-escape.py for files that shed @:access(...):')
        for line in tighten:
            print('  ' + line)
        return 1
    print(f'Production @:access(...) annotations: {sum(current.values())} in {len(current)} files (ceiling {sum(ceilings.values())})')
    return 0


if __name__ == '__main__':
    sys.exit(main())
