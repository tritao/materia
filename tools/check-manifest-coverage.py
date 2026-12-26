#!/usr/bin/env python3
"""Ensure every tracked Haxeon manifest is type-checked by CI.

Every `haxeon*.toml` manifest outside submodules/vendor must be listed in:
  * `materia.workspace.toml` (as a library package or `[[projects]]` entry), or
  * `.github/workflows/checks.yml` (under `Type-check secondary manifests`), or
  * `EXEMPT` below (only for test fixtures loaded dynamically by tests or archival design probes).

Usage: tools/check-manifest-coverage.py
"""
import re
import subprocess
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IGNORED_PREFIXES = ('haxeon/', 'exosuit/', 'third_party/', 'vendor/')
MANIFEST_NAME = re.compile(r'(?:^|/)haxeon(?:\.[^/]+)?\.toml$')

EXEMPT = {
    'app/plans/assembly-audit/aec/prototype/tests/haxeon.toml': 'historical assembly-audit design probe',
    'app/plans/assembly-audit/boundaries/probe/haxeon.toml': 'historical assembly-audit design probe',
    'app/plans/assembly-audit/timeline/prototype/haxeon.toml': 'historical assembly-audit design probe',
    'app/tests/fixtures/pin-plate/haxeon.toml': 'fixture compiled dynamically by app/tests',
    'app/tests/fixtures/project-variants/haxeon.toml': 'fixture compiled dynamically by app/tests',
    'app/tests/provider-fixture/haxeon.toml': 'fixture compiled dynamically by app/tests',
}


def tracked_manifests(root: Path = ROOT):
    out = subprocess.run(['git', 'ls-files'], cwd=root, capture_output=True, text=True, check=True).stdout
    found = []
    for path in out.splitlines():
        if not path or path.startswith(IGNORED_PREFIXES) or not MANIFEST_NAME.search(path):
            continue
        try:
            data = tomllib.loads((root / path).read_text(encoding='utf-8'))
        except (OSError, tomllib.TOMLDecodeError):
            continue
        if isinstance(data, dict) and 'version' in data and ('entry' in data or 'package' in data):
            found.append(path)
    return sorted(found)


def workspace_covered(root: Path = ROOT):
    data = tomllib.loads((root / 'materia.workspace.toml').read_text(encoding='utf-8'))
    covered = set()
    for dep in data.get('dependencies', {}).values():
        if isinstance(dep, dict) and 'path' in dep:
            base = dep['path'].rstrip('/')
            covered.add(f'{base}/haxeon.toml' if base != '.' else 'haxeon.toml')
    for project in data.get('projects', []):
        if isinstance(project, dict) and 'path' in project:
            covered.add(project['path'])
    return covered


def secondary_manifests(root: Path = ROOT):
    text = (root / '.github/workflows/checks.yml').read_text(encoding='utf-8')
    match = re.search(r'manifests=\((.*?)\)', text, re.S)
    if not match:
        raise RuntimeError('Could not locate manifests=(...) array in .github/workflows/checks.yml')
    return {line.strip() for line in match.group(1).splitlines() if line.strip() and not line.strip().startswith('#')}


def main(root: Path = ROOT, exempt: dict[str, str] | None = None) -> int:
    exempt_map = EXEMPT if exempt is None else exempt
    tracked = set(tracked_manifests(root))
    ws = workspace_covered(root)
    secondary = secondary_manifests(root)
    covered = ws | secondary

    uncovered = sorted(m for m in tracked if m not in covered and m not in exempt_map)
    stale_exempt = sorted(m for m in exempt_map if m not in tracked or m in covered)
    stale_secondary = sorted(m for m in secondary if m not in tracked)

    failed = False
    if uncovered:
        failed = True
        print('Uncovered Haxeon manifests (add to materia.workspace.toml, checks.yml secondary manifests, or EXEMPT):')
        for m in uncovered:
            print('  ' + m)
    if stale_secondary:
        failed = True
        print('Missing manifests listed in .github/workflows/checks.yml secondary manifests:')
        for m in stale_secondary:
            print('  ' + m)
    if stale_exempt:
        failed = True
        print('Stale EXEMPT entries in tools/check-manifest-coverage.py (deleted or now covered by CI):')
        for m in stale_exempt:
            print('  ' + m)
    if failed:
        return 1

    print(f'Manifest coverage OK: {len(tracked)} tracked manifests '
          f'({len(tracked & ws)} workspace, {len(tracked & secondary)} secondary, {len(exempt_map)} exempt)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
