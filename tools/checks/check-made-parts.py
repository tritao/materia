#!/usr/bin/env python3
"""Made parts record their geometry as CadKit documents (`MachineComponent.record` or `DocumentHxon`); bought parts need not.

Every Haxe class outside CadKit that overrides `geometry` and does not record is either bought, which it states through
its procurement (`Buy(` or `NotSupplied`) or inherits from a class that does; or it is made, stating `Make(` (even
beside a `Buy(`: a part that can be made must record), or unmarked, and then it is listed here. A class states its
procurement in its body (a `ProcurementIntent`; the body is its file's text from its declaration to the next class's)
or through the recipe that builds it: a `new ComponentType(` whose text constructs the class and ends in `.procured(`. The list is compared with the checked-in baseline (tools/checks/made-parts-baseline.json):
classes may leave it, never join it. When classes have left, rerun with --write to tighten the baseline. Done means
the list is empty.

Usage: tools/checks/check-made-parts.py [--write] [--list]
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BASELINE = ROOT / 'tools' / 'checks' / 'made-parts-baseline.json'
GEOMETRY = re.compile(r'override\s+(?:public\s+)?function\s+geometry\s*\(')
RECORDS = re.compile(r'\b(?:record|DocumentHxon\.fromHxonDocument)\(')
BOUGHT = re.compile(r'\b(?:Buy\(|NotSupplied\b)')
MADE = re.compile(r'\bMake\(')
RECIPE = re.compile(r'new\s+ComponentType\s*\(')
PROCURED = re.compile(r'\.procured\s*\(')
CONSTRUCTS = re.compile(r'\bnew\s+([A-Z]\w*)\s*\(')
CLASS = re.compile(r'^\s*(?:@:\w+(?:\([^)]*\))?\s+)*(?:(?:final|abstract|private)\s+)*class\s+(\w+)(?:<[^>]*>)?(?:\s+extends\s+([\w.]+))?',
  re.MULTILINE)
EXCLUDED_TOP = {'haxeon', 'build', 'docs'}
EXCLUDED_PREFIXES = ('cad/',)
# Test fixtures stand in for parts; they move to recordings when touched. Checks beside an example are tests too.
EXCLUDED_PARTS = {'build', 'out', 'vendor', 'node_modules', '.git', 'tests'}
CHECKS = re.compile(r'(?:Checks|Tests)\.hx$')


def sources(root: Path = ROOT):
    for path in sorted(root.rglob('*.hx')):
        relative = path.relative_to(root)
        if relative.parts[0] in EXCLUDED_TOP or relative.as_posix().startswith(EXCLUDED_PREFIXES) or EXCLUDED_PARTS & set(relative.parts) or CHECKS.search(relative.name):
            continue
        yield relative.as_posix(), path.read_text(errors='ignore')


def classify(root: Path = ROOT):
    """Each class overriding `geometry` without recording (`<file>:<class>`), as 'made', 'unmarked' or 'bought'."""
    blocks, named, recipes = {}, {}, {}
    for path, text in sources(root):
        for procured in PROCURED.finditer(text):
            starts = [m.start() for m in RECIPE.finditer(text, 0, procured.start())]
            if not starts:
                continue
            line = text[procured.start():text.find('\n', procured.start())]
            stated = 'made' if MADE.search(line) else 'bought' if BOUGHT.search(line) else None
            if stated is None:
                continue
            for name in CONSTRUCTS.findall(text[starts[-1]:procured.start()]):
                if name != 'ComponentType' and recipes.get(name) != 'made':
                    recipes[name] = stated
        found = list(CLASS.finditer(text))
        for k, match in enumerate(found):
            key = f'{path}:{match.group(1)}'
            body = text[match.start():found[k + 1].start() if k + 1 < len(found) else len(text)]
            blocks[key] = (body, (match.group(2) or '').split('.')[-1])
            named.setdefault(match.group(1), []).append(key)

    def parent_of(key):
        """The class `key` extends, preferring one in its own file when the name is not unique."""
        candidates = named.get(blocks[key][1], [])
        same_file = [other for other in candidates if other.split(':')[0] == key.split(':')[0]]
        return (same_file or candidates or [None])[0]

    def kind(key, seen):
        """'made' when the class (or the nearest ancestor that says) can be made, 'bought' when it only states buying."""
        body = blocks[key][0]
        if MADE.search(body):
            return 'made'
        if BOUGHT.search(body):
            return 'bought'
        if key.split(':')[1] in recipes:
            return recipes[key.split(':')[1]]
        parent = parent_of(key)
        return kind(parent, seen | {parent}) if parent is not None and parent not in seen else 'unmarked'

    result = {}
    for key, (body, _) in blocks.items():
        if not GEOMETRY.search(body) or RECORDS.search(body):
            continue
        result[key] = kind(key, {key})
    return result


def main(argv: list[str] | None = None, root: Path = ROOT, baseline_path: Path | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    baseline_file = baseline_path if baseline_path is not None else (root / 'tools' / 'checks' / 'made-parts-baseline.json')
    kinds = classify(root)
    left = {path: kind for path, kind in kinds.items() if kind != 'bought'}
    if '--list' in args:
        for path, kind in sorted(kinds.items()):
            print(f'{kind:9} {path}')
    if '--write' in args:
        baseline_file.parent.mkdir(parents=True, exist_ok=True)
        baseline_file.write_text(json.dumps(left, indent=1, sort_keys=True) + '\n')
        rel = baseline_file.relative_to(root) if baseline_file.is_relative_to(root) else baseline_file
        print(f'Wrote {rel}: {len(left)} classes')
        return 0
    baseline = json.loads(baseline_file.read_text())
    joined = sorted(path for path in left if path not in baseline)
    if joined:
        print('Parts that override geometry without recording must record (made) or state that they are bought:')
        for path in joined:
            print(f'  {path}: {left[path]}')
        return 1
    gone = [path for path in baseline if path not in left]
    if gone:
        print(f'{len(gone)} classes left the list: run with --write to tighten the baseline.')
    made = sum(1 for kind in left.values() if kind == 'made')
    print(f'Made parts not recording: {made} made, {len(left) - made} unmarked; '
          f'{len(kinds) - len(left)} bought (baseline {len(baseline)})')
    return 0


if __name__ == '__main__':
    sys.exit(main())
