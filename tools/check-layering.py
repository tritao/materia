#!/usr/bin/env python3
"""Check that kits import only the kits their layer allows.

Reads every tracked haxeon*.toml and haxeon*.json manifest outside the Haxeon submodule, assigns each .hx file to the unit whose
source root holds it (library manifests, those without an `entry`, before programs), and resolves `import`, `using`,
`@:allow(...)` and fully qualified references to the unit that defines the module. It then checks:

1. Kit edges, from library units only (test and example programs are covered by 2). A file's kit is the first directory of
   its path (or the layer `groups` gives its directory), a unit's kit that of its manifest. Every kit-to-kit reference must be listed
   under `allowed` in tools/layering.json (kits under `top` may reference any kit), or appear in
   `known_violations`. The allowed kit graph must be acyclic.
2. Unit references. A library unit may reference only itself and units in its declared dependency closure. This catches a
   lower unit naming a higher one, for example in `@:allow`.
3. Split packages. Each Haxe package is defined by one unit.
4. Umbrellas. No library unit depends on a manifest listed under `umbrellas` (it declares the units it uses).

Every entry in `known_violations` must still occur, so fixing a violation means deleting its entry.
No build is needed; the check reads sources only.

Usage: tools/check-layering.py [--list]   (--list prints every kit edge with an example reference)
"""
import collections
import json
import re
import subprocess
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / 'tools' / 'layering.json'


def tracked(pattern):
    out = subprocess.run(['git', 'ls-files', '-z', '--', pattern], cwd=ROOT, capture_output=True, check=True).stdout
    return [p for p in out.decode().split('\0') if p]


def kit_of(rel, groups):
    for prefix in sorted(groups, key=len, reverse=True):
        if rel == prefix or rel.startswith(prefix + '/'):
            return groups[prefix]
    return rel.split('/')[0]


def load_manifest(path):
    if path.suffix == '.toml':
        return tomllib.loads(path.read_text(encoding='utf-8'))
    return json.loads(path.read_text(encoding='utf-8'))


def resolve_manifest(target):
    if target.is_dir():
        toml = target / 'haxeon.toml'
        return toml if toml.is_file() else target / 'haxeon.json'
    return target


def load_units(groups):
    units = {}
    for rel in sorted(set(tracked('*haxeon*.toml') + tracked('*haxeon*.json'))):
        if not (rel.endswith('.toml') or rel.endswith('.json')) or rel.startswith('haxeon/'):
            continue
        path = ROOT / rel
        try:
            doc = load_manifest(path)
        except (OSError, ValueError, tomllib.TOMLDecodeError):
            continue
        if not isinstance(doc, dict) or 'sourceRoots' not in doc and 'dependencies' not in doc:
            continue
        name = (doc.get('package') or {}).get('name') or rel
        key = rel  # manifests may share a package name; the path is unique
        deps = []
        for dep in (doc.get('dependencies') or {}).values():
            if isinstance(dep, dict) and 'path' in dep:
                target = (path.parent / dep['path']).resolve()
                manifest = resolve_manifest(target)
                try:
                    deps.append(str(manifest.relative_to(ROOT)))
                except ValueError:
                    pass
        roots = [(path.parent / r).resolve() for r in doc.get('sourceRoots', [])]
        units[key] = dict(name=name, kit=kit_of(rel, groups), roots=roots, deps=deps, library='entry' not in doc,
                          dep_names=sorted((doc.get('dependencies') or {}).keys()))
    return units


def closure(units, key, memo):
    if key in memo:
        return memo[key]
    memo[key] = set()
    result = {key}
    for dep in units.get(key, {}).get('deps', []):
        result |= closure(units, dep, memo)
    memo[key] = result
    return result


STRINGS = re.compile(r"'[^'\n]*'|\"[^\"\n]*\"")
COMMENTS = re.compile(r"/\*.*?\*/|//[^\n]*", re.S)
DIRECTIVES = re.compile(r"^\s*(?:package|import|using)[^\n]*", re.M)
IMPORTS = re.compile(r"^\s*(?:import|using)\s+([\w.*]+)", re.M)
ALLOWS = re.compile(r"@:(?:allow|access)\(([\w.,\s]+)\)")
QUALIFIED = re.compile(r"(?<![\w.\"])((?:[a-z]\w*\.)*[a-z]\w*)\.([A-Z]\w*)")
PACKAGE = re.compile(r"^\s*package\s+([\w.]*)\s*;", re.M)


def main():
    config = json.loads(CONFIG.read_text())
    groups = config.get('groups', {})
    units = load_units(groups)
    tracked_hx = sorted({str((ROOT / p).resolve()) for p in tracked('*.hx') if not p.startswith('haxeon/')})

    # file -> unit: library manifests first, then the rest; the longest source root wins within each pass.
    owner = {}
    for library in (True, False):
        best = {}
        for key, unit in units.items():
            if unit['library'] != library:
                continue
            for root in unit['roots']:
                prefix = str(root) + '/'
                for f in tracked_hx:
                    if f.startswith(prefix) and f not in owner:
                        if f not in best or len(prefix) > best[f][1]:
                            best[f] = (key, len(prefix))
        for f, (key, _) in best.items():
            owner[f] = key

    modules = collections.defaultdict(set)
    packages = collections.defaultdict(collections.Counter)
    references = {}
    for f, key in owner.items():
        src = Path(f).read_text(errors='ignore')
        m = PACKAGE.search(src)
        pkg = m.group(1) if m else ''
        modules[(pkg + '.' if pkg else '') + Path(f).stem].add(key)
        if units[key]['library'] and pkg:
            packages[pkg][key] += 1
        body = COMMENTS.sub('', src)
        refs = IMPORTS.findall(body)
        for grant in ALLOWS.findall(body):  # a bare name in @:allow/@:access is in the file's own package
            refs += [n if '.' in n or not pkg else pkg + '.' + n for n in (x.strip() for x in grant.split(',')) if n]
        refs += ['.'.join(x) for x in QUALIFIED.findall(DIRECTIVES.sub('', STRINGS.sub('', body)))]
        references[f] = refs

    memo = {}

    def resolve(ref, key):
        parts = ref.replace('.*', '').split('.')
        for i in range(len(parts), 0, -1):
            name = '.'.join(parts[:i])
            if name in modules:
                candidates = modules[name]
                if key in candidates:
                    return key
                reach = closure(units, key, memo)
                inside = sorted(candidates & reach)
                return inside[0] if inside else sorted(candidates)[0]
            if name in packages:
                return max(packages[name].items(), key=lambda kv: (kv[1], kv[0]))[0]
        return None

    kit_edges = collections.defaultdict(list)
    unit_edges = collections.defaultdict(list)
    for f, key in sorted(owner.items()):
        rel = str(Path(f).relative_to(ROOT))
        for ref in references[f]:
            target = resolve(ref, key)
            if target is None or target == key:
                continue
            a, b = kit_of(rel, groups), units[target]['kit']
            if a != b and units[key]['library']:
                kit_edges[(a, b)].append(f'{rel} :: {ref}')
            if units[key]['library'] and target not in closure(units, key, memo):
                unit_edges[(units[key]['name'], units[target]['name'])].append(f'{rel} :: {ref}')

    if '--list' in sys.argv:
        for (a, b), ex in sorted(kit_edges.items()):
            print(f'{a} -> {b} ({len(ex)}): {ex[0]}')
        for (a, b), ex in sorted(unit_edges.items()):
            print(f'undeclared unit {a} -> {b} ({len(ex)}): {ex[0]}')
        for pkg, owners in sorted(packages.items()):
            if len(owners) > 1:
                print(f'split package {pkg}: ' + ', '.join(units[k]['name'] for k in owners))
        return 0

    allowed = {k: set(v) for k, v in config['allowed'].items()}
    top = set(config['top'])
    known = config['known_violations']
    known_kit = {tuple(e.split(' -> ')) for e in known.get('kits', [])}
    known_unit = {tuple(e.split(' -> ')) for e in known.get('units', [])}
    known_split = set(known.get('split_packages', []))
    errors = []

    # The allowed kit graph must be a DAG.
    state = {}

    def visit(kit, path):
        state[kit] = 1
        for nxt in sorted(allowed.get(kit, ())):
            if state.get(nxt) == 1:
                errors.append('allowed kit graph has a cycle: ' + ' -> '.join(path + [kit, nxt]))
            elif nxt not in state:
                visit(nxt, path + [kit])
        state[kit] = 2

    for kit in sorted(allowed):
        if kit not in state:
            visit(kit, [])

    for (a, b), ex in sorted(kit_edges.items()):
        if a in top or b in allowed.get(a, ()):
            continue
        if (a, b) in known_kit:
            continue
        errors.append(f'kit {a} must not reference kit {b} ({len(ex)} references), e.g. {ex[0]}')
    for edge in sorted(known_kit - set(kit_edges)):
        errors.append(f'known violation "{edge[0]} -> {edge[1]}" no longer occurs: delete it from tools/layering.json')
    for edge in sorted(known_kit & {e for e in kit_edges if e[1] in allowed.get(e[0], ())}):
        errors.append(f'known violation "{edge[0]} -> {edge[1]}" is also allowed: delete one')

    for (a, b), ex in sorted(unit_edges.items()):
        if (a, b) not in known_unit:
            errors.append(f'unit {a} references {b}, which is not in its dependency closure, e.g. {ex[0]}')
    for edge in sorted(known_unit - set(unit_edges)):
        errors.append(f'known unit violation "{edge[0]} -> {edge[1]}" no longer occurs: delete it from tools/layering.json')

    for key, unit in sorted(units.items()):
        for dep in unit['dep_names']:
            if unit['library'] and dep in config.get('umbrellas', []):
                errors.append(f'library {unit["name"]} ({key}) depends on umbrella {dep}: declare the units it uses')

    split = {pkg: owners for pkg, owners in packages.items() if len(owners) > 1}
    for pkg, owners in sorted(split.items()):
        if pkg not in known_split:
            errors.append(f'package {pkg} is defined by more than one unit: ' + ', '.join(units[k]['name'] for k in owners))
    for pkg in sorted(known_split - set(split)):
        errors.append(f'known split package "{pkg}" is no longer split: delete it from tools/layering.json')

    for e in errors:
        print('layering: ' + e)
    if errors:
        return 1
    count = len(known_kit) + len(known_unit) + len(known_split)
    print(f'Layering passed: {len(kit_edges)} kit edges, {count} known violations')
    return 0


if __name__ == '__main__':
    sys.exit(main())
