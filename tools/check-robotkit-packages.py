#!/usr/bin/env python3
"""Verify RobotKit's declared dependency boundaries without building optional stacks."""
import json
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PACKAGES = ('core', 'sim', 'remote', 'serial', 'recording', 'autonomy', 'inference', 'policy')
EXPECTED_CORE_DIRECT_DEPS = {
    'collisionkit',
    'haxeon-platform',
    'projectkit',
    'spatialkit',
    'trajectorykit',
}
EXPECTED_CORE_TRANSITIVE_DEPS = {
    'collisionkit',
    'haxeon-document',
    'haxeon-expression',
    'haxeon-nativekit',
    'haxeon-platform',
    'haxeon-platform-core',
    'haxeon-schema',
    'kinematicskit',
    'materialkit',
    'projectkit',
    'robotkit-core',
    'spatialkit',
    'trajectorykit',
}
FORBIDDEN_CORE_IMPORTS = (
    'import visionkit.',
    'import kinematicskit.',
    'import nativekit.sim.',
    'import robotkit.inference.',
    'import robotkit.policy.',
)


def resolve_manifest(target: Path) -> Path:
    if target.is_dir():
        toml = target / 'haxeon.toml'
        return toml if toml.is_file() else target / 'haxeon.json'
    return target


def load_manifest(path: Path) -> dict:
    if path.suffix == '.toml':
        return tomllib.loads(path.read_text(encoding='utf-8'))
    return json.loads(path.read_text(encoding='utf-8'))


def load_workspace_deps(root: Path = ROOT) -> dict[str, Path]:
    ws_path = root / 'materia.workspace.toml'
    if not ws_path.is_file():
        return {}
    ws = tomllib.loads(ws_path.read_text(encoding='utf-8'))
    deps = {}
    for name, entry in ws.get('dependencies', {}).items():
        if isinstance(entry, dict) and 'path' in entry:
            deps[name] = (root / entry['path']).resolve()
    return deps


def transitive_closure(start: Path, workspace_deps: dict[str, Path]) -> set[Path]:
    seen: set[Path] = set()

    def visit(manifest: Path) -> None:
        resolved = resolve_manifest(manifest).resolve()
        if resolved in seen:
            return
        seen.add(resolved)
        config = load_manifest(resolved)
        for dep_name, dep in config.get('dependencies', {}).items():
            if isinstance(dep, dict) and dep.get('workspace') is True:
                visit(workspace_deps[dep_name])
            else:
                visit(resolved.parent / dep['path'])

    visit(start)
    return seen


def check_all(root: Path = ROOT) -> None:
    configs = {name: load_manifest(resolve_manifest(root / 'robotics/robotkit' / name)) for name in PACKAGES}
    assert set(configs['core']['dependencies']) == EXPECTED_CORE_DIRECT_DEPS, 'Core dependency boundary changed'
    assert all('simkit' not in config['dependencies'] for name, config in configs.items() if name != 'sim'), \
        'SimKit must enter through robotkit-sim'
    assert all('visionkit' not in config['dependencies'] for name, config in configs.items() if name not in ('autonomy', 'inference')), \
        'VisionKit must enter through robotkit-autonomy or robotkit-inference'
    umbrella = load_manifest(resolve_manifest(root / 'robotics/robotkit'))
    assert not {'robotkit-inference', 'robotkit-policy'} & set(umbrella['dependencies']), \
        'ONNX packages must be explicit opt-ins'

    workspace_deps = load_workspace_deps(root)
    seen = transitive_closure(resolve_manifest(root / 'robotics/robotkit/core'), workspace_deps)
    assert {load_manifest(path)['package']['name'] for path in seen} == EXPECTED_CORE_TRANSITIVE_DEPS, \
        'Core has an unexpected transitive dependency'
    for path in sorted((root / 'robotics/robotkit/core/src').rglob('*.hx')):
        source = path.read_text(encoding='utf-8')
        for forbidden in FORBIDDEN_CORE_IMPORTS:
            assert forbidden not in source, f'{path}: forbidden core import {forbidden}'


def main(root: Path = ROOT) -> int:
    try:
        check_all(root)
    except (AssertionError, KeyError, OSError, tomllib.TOMLDecodeError, json.JSONDecodeError) as exc:
        print(exc, file=sys.stderr)
        return 1
    print('RobotKit package boundaries passed: core -> Haxeon platform + TrajectoryKit; simulation, vision and ONNX are separate')
    return 0


if __name__ == '__main__':
    sys.exit(main())
