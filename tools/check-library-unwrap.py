#!/usr/bin/env python3
"""Keep `.unwrap()` out of production code: handle the `Result` or return it instead of panicking on an Err.

Counts the `.unwrap()` calls in the kits', app's, machines' and tools' Haxe sources, leaving out tests and examples,
where a panic is a fine answer. ALLOWED lists the only files that may have any, each with its ceiling: a file may lose
calls but never gain them. When one has fewer than its ceiling, lower the ceiling here.

Usage: tools/check-library-unwrap.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KITS = ('core', 'aec', 'manufacturing', 'robotics', 'sim', 'app/src', 'machines', 'tools')
EXCLUDED_PARTS = {'tests', 'examples', 'build', 'out', 'vendor', 'third_party', 'node_modules', '.git'}
UNWRAP = re.compile(r'\.\s*unwrap\s*\(\s*\)')
ALLOWED = {
    # Validation evidence records the hashes of these two.
    'core/projectkit/src/materia/project/SceneArtifactProgram.hx': 1,
    'manufacturing/manufacturingkit/haxe/src/materia/sheet/SheetInventory.hx': 1,
}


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
            found = len(UNWRAP.findall(path.read_text(encoding='utf-8')))
            if found:
                result[relative.as_posix()] = found
    return result


def main(root: Path = ROOT, allowed: dict[str, int] | None = None) -> int:
    ceilings = ALLOWED if allowed is None else allowed
    current = counts(root)
    grown = [f'{path}: {count} (ceiling {ceilings.get(path, 0)})' for path, count in current.items()
             if count > ceilings.get(path, 0)]
    if grown:
        print('Library code must not panic with .unwrap(); return the Result, or handle its Err:')
        for line in grown:
            print('  ' + line)
        return 1
    for path, ceiling in ceilings.items():
        if current.get(path, 0) < ceiling:
            print(f'{path} has {current.get(path, 0)} left: lower its ceiling of {ceiling}.')
    print(f'Library .unwrap() calls: {sum(current.values())} in {len(current)} files (ceiling {sum(ceilings.values())})')
    return 0


if __name__ == '__main__':
    sys.exit(main())
