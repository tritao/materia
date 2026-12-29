#!/usr/bin/env python3
"""Keep immediate geometry authoring locked to its documented permanent floor: parts are recorded as CadKit documents
(MachineComponent.record).

Counts the immediate-API call sites (`Part.box(`, `Part.cylinder*(`, `Part.prism(`, ... , `Solids.*(`,
`PosedParts.moved(`) in the Haxe files that author machine components (manufacturing/machine/ and machines/), and
compares them against the reason-documented permanent allowlist (tools/checks/immediate-geometry-baseline.json). Other kits
draw geometry that is not a MachineComponent, so they are not counted.

Every allowlisted file must declare both a positive integer `count` ceiling and a non-empty human-readable `reason`.
A file may lose call sites but never gain them, and no unlisted file may start using the API. When a file has fewer
call sites than its ceiling, rerun with --write to tighten the allowlist while preserving reasons.

Usage: tools/checks/check-immediate-geometry.py [--list] [--write]
"""
import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BASELINE = ROOT / 'tools' / 'checks' / 'immediate-geometry-baseline.json'
PATTERN = re.compile(r'\b(?:Part\.(?:box|cylinder\w*|prism|sphere|loft|cone|torus)|Solids\.\w+|PosedParts\.moved)\(')
# Where MachineComponent parts are authored.
GUARDED = ('manufacturing/machine', 'machines')
EXCLUDED_PARTS = {'build', 'out', 'vendor', 'node_modules', '.git'}


def counts(root: Path = ROOT) -> dict[str, int]:
    result = {}
    for top in GUARDED:
        top_dir = root / top
        if not top_dir.exists():
            continue
        for path in sorted(top_dir.rglob('*.hx')):
            relative = path.relative_to(root)
            if EXCLUDED_PARTS & set(relative.parts):
                continue
            found = len(PATTERN.findall(path.read_text(encoding='utf-8', errors='ignore')))
            if found:
                result[relative.as_posix()] = found
    return result


def load_allowlist(path: Path = BASELINE) -> dict[str, dict]:
    raw = json.loads(path.read_text(encoding='utf-8'))
    if not isinstance(raw, dict):
        raise ValueError(f'{path}: allowlist root must be a JSON object')
    errors = []
    allowlist: dict[str, dict] = {}
    for file_path, entry in raw.items():
        if not isinstance(file_path, str) or not file_path.strip():
            errors.append(f'invalid file key: {file_path!r}')
            continue
        if not isinstance(entry, dict):
            errors.append(f'{file_path}: entry must be an object with "count" and "reason"')
            continue
        count = entry.get('count')
        reason = entry.get('reason')
        if isinstance(count, bool) or not isinstance(count, int) or count <= 0:
            errors.append(f'{file_path}: "count" must be a positive integer, got {count!r}')
        if not isinstance(reason, str) or not reason.strip():
            errors.append(f'{file_path}: missing or empty "reason"')
        allowlist[file_path] = {'count': count, 'reason': reason.strip() if isinstance(reason, str) else ''}
    if errors:
        raise ValueError('Invalid immediate-geometry allowlist:\n  ' + '\n  '.join(errors))
    return allowlist


def check_allowlist(current: dict[str, int], allowlist: dict[str, dict]) -> tuple[list[str], list[str]]:
    grown = []
    for path, count in sorted(current.items()):
        allowed = allowlist.get(path)
        ceiling = allowed['count'] if allowed is not None else 0
        if count > ceiling:
            if allowed is None:
                grown.append(f'{path}: {count} (not in allowlist)')
            else:
                grown.append(f'{path}: {count} (ceiling {ceiling})')
    shrunk = [
        f'{path}: {current.get(path, 0)} (ceiling {entry["count"]})'
        for path, entry in sorted(allowlist.items())
        if current.get(path, 0) < entry['count']
    ]
    return grown, shrunk


def format_allowlist(allowlist: dict[str, dict], current: dict[str, int]) -> str:
    lines = []
    for path, entry in sorted(allowlist.items()):
        actual = current.get(path, 0)
        lines.append(f'{path}: {actual}/{entry["count"]} — {entry["reason"]}')
    return '\n'.join(lines)


def write_allowlist(current: dict[str, int], allowlist: dict[str, dict], path: Path = BASELINE) -> dict[str, dict]:
    unlisted = [file_path for file_path in sorted(current) if file_path not in allowlist]
    if unlisted:
        raise ValueError(
            'Refusing --write for unlisted files without a documented reason:\n  ' + '\n  '.join(unlisted)
        )
    updated = {
        file_path: {'count': count, 'reason': allowlist[file_path]['reason']}
        for file_path, count in sorted(current.items())
    }
    path.write_text(json.dumps(updated, indent=2, sort_keys=True) + '\n', encoding='utf-8')
    return updated


def main(argv: list[str] | None = None, root: Path = ROOT, baseline_path: Path = BASELINE) -> int:
    parser = argparse.ArgumentParser(description='Check immediate-geometry call sites against the documented allowlist.')
    parser.add_argument('--list', action='store_true', help='List every allowlisted file, its count, and its reason.')
    parser.add_argument('--write', action='store_true', help='Tighten allowlist counts to match current usage while keeping reasons.')
    args = parser.parse_args(argv)

    try:
        allowlist = load_allowlist(baseline_path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(exc, file=sys.stderr)
        return 1

    current = counts(root)
    if args.write:
        try:
            updated = write_allowlist(current, allowlist, baseline_path)
        except ValueError as exc:
            print(exc, file=sys.stderr)
            return 1
        rel = baseline_path.relative_to(root) if baseline_path.is_relative_to(root) else baseline_path
        print(f'Wrote {rel}: {sum(e["count"] for e in updated.values())} call sites in {len(updated)} files')
        return 0

    if args.list:
        print(format_allowlist(allowlist, current))
        return 0

    grown, shrunk = check_allowlist(current, allowlist)
    if grown:
        print('Immediate geometry authoring grew; record the part through MachineComponent.record instead:')
        for line in grown:
            print('  ' + line)
        return 1
    if shrunk:
        print(f'{len(shrunk)} files use less immediate geometry than the allowlist: run with --write to tighten it.')
        for line in shrunk:
            print('  ' + line)
    ceiling = sum(entry['count'] for entry in allowlist.values())
    print(f'Immediate geometry: {sum(current.values())} call sites in {len(current)} files (ceiling {ceiling})')
    return 0


if __name__ == '__main__':
    sys.exit(main())
