#!/usr/bin/env python3
"""Verify RobotKit's declared dependency boundaries without building optional stacks."""
import json
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PACKAGES = ('core', 'sim', 'remote', 'serial', 'recording', 'autonomy', 'inference', 'policy')


def resolve_manifest(target: Path) -> Path:
    if target.is_dir():
        toml = target / 'haxeon.toml'
        return toml if toml.is_file() else target / 'haxeon.json'
    return target


def load_manifest(path: Path) -> dict:
    if path.suffix == '.toml':
        return tomllib.loads(path.read_text(encoding='utf-8'))
    return json.loads(path.read_text(encoding='utf-8'))


configs = {name: load_manifest(resolve_manifest(ROOT / 'robotics/robotkit' / name)) for name in PACKAGES}
assert set(configs['core']['dependencies']) == {
    'collisionkit',
    'haxeon-platform',
    'projectkit',
    'spatialkit',
    'trajectorykit',
}, 'Core dependency boundary changed'
assert all('simkit' not in config['dependencies'] for name, config in configs.items() if name != 'sim'), 'SimKit must enter through robotkit-sim'
assert all('visionkit' not in config['dependencies'] for name, config in configs.items() if name not in ('autonomy', 'inference')), 'VisionKit must enter through robotkit-autonomy or robotkit-inference'
umbrella = load_manifest(resolve_manifest(ROOT / 'robotics/robotkit'))
assert not {'robotkit-inference', 'robotkit-policy'} & set(umbrella['dependencies']), 'ONNX packages must be explicit opt-ins'

def load_workspace_deps() -> dict[str, Path]:
    ws_path = ROOT / 'materia.workspace.toml'
    if not ws_path.is_file():
        return {}
    ws = tomllib.loads(ws_path.read_text(encoding='utf-8'))
    deps = {}
    for name, entry in ws.get('dependencies', {}).items():
        if isinstance(entry, dict) and 'path' in entry:
            deps[name] = (ROOT / entry['path']).resolve()
    return deps


WORKSPACE_DEPS = load_workspace_deps()

seen = set()
def closure(manifest):
    manifest = resolve_manifest(manifest).resolve()
    if manifest in seen:
        return
    seen.add(manifest)
    config = load_manifest(manifest)
    for dep_name, dep in config.get('dependencies', {}).items():
        if isinstance(dep, dict) and dep.get('workspace') is True:
            closure(WORKSPACE_DEPS[dep_name])
        else:
            closure(manifest.parent / dep['path'])
closure(resolve_manifest(ROOT / 'robotics/robotkit/core'))
assert {load_manifest(path)['package']['name'] for path in seen} == {
    'collisionkit',
    'haxeon-document',
    'haxeon-expression',
    'haxeon-nativekit',
    'haxeon-platform',
    'haxeon-schema',
    'kinematicskit',
    'materialkit',
    'projectkit',
    'robotkit-core',
    'spatialkit',
    'trajectorykit',
}, 'Core has an unexpected transitive dependency'
for path in (ROOT / 'robotics/robotkit/core/haxe').rglob('*.hx'):
    source = path.read_text()
    for forbidden in ('import visionkit.', 'import kinematicskit.', 'import nativekit.sim.', 'import robotkit.inference.', 'import robotkit.policy.'):
        assert forbidden not in source, f'{path}: forbidden core import {forbidden}'
print('RobotKit package boundaries passed: core -> Haxeon platform + TrajectoryKit; simulation, vision and ONNX are separate')
