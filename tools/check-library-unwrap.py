#!/usr/bin/env python3
"""Keep `.unwrap()` out of library code: a library hands its caller the `Result`, it does not panic on an Err.

Counts the `.unwrap(` calls in the kits' Haxe sources, leaving out tests and examples, where a panic is a fine answer.
ALLOWED lists the only files that may have any, each with its ceiling: a file may lose calls but never gain them. When one
has fewer than its ceiling, lower the ceiling here.

Usage: tools/check-library-unwrap.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KITS = ('core', 'aec', 'manufacturing', 'robotics', 'sim')
EXCLUDED_PARTS = {'tests', 'examples', 'build', 'out', 'vendor', 'third_party', 'node_modules', '.git'}
UNWRAP = re.compile(r'\.\s*unwrap\s*\(')
ALLOWED = {
    # Its `@:test` functions.
    'core/componentkit/compatibility/Fixtures.hx': 11,
    # Validation evidence records the hashes of these two.
    'core/projectkit/src/materia/project/SceneArtifactProgram.hx': 1,
    'manufacturing/manufacturingkit/haxe/src/materia/sheet/SheetInventory.hx': 1,
}


def counts():
    result = {}
    for path in sorted(path for kit in KITS for path in (ROOT / kit).rglob('*.hx')):
        relative = path.relative_to(ROOT)
        if EXCLUDED_PARTS & set(relative.parts):
            continue
        found = len(UNWRAP.findall(path.read_text(encoding='utf-8')))
        if found:
            result[relative.as_posix()] = found
    return result


def main():
    current = counts()
    grown = [f'{path}: {count} (ceiling {ALLOWED.get(path, 0)})' for path, count in current.items()
             if count > ALLOWED.get(path, 0)]
    if grown:
        print('Library code must not panic with .unwrap(); return the Result, or handle its Err:')
        for line in grown:
            print('  ' + line)
        sys.exit(1)
    for path, ceiling in ALLOWED.items():
        if current.get(path, 0) < ceiling:
            print(f'{path} has {current.get(path, 0)} left: lower its ceiling of {ceiling}.')
    print(f'Library .unwrap() calls: {sum(current.values())} in {len(current)} files (ceiling {sum(ALLOWED.values())})')


if __name__ == '__main__':
    main()
