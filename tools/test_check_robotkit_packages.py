#!/usr/bin/env python3
"""Unit tests for tools/check-robotkit-packages.py."""

import contextlib
import importlib.util
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
SCRIPT = TOOLS_DIR / 'check-robotkit-packages.py'


def _load_module():
    spec = importlib.util.spec_from_file_location('check_robotkit_packages', SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


def _manifest_toml(name: str, deps: dict[str, dict]) -> str:
    lines = ['version = 1', '', '[package]', f'name = "{name}"', '', '[dependencies]']
    for dep_name, spec in sorted(deps.items()):
        if spec.get('workspace'):
            lines.append(f'{dep_name} = {{ workspace = true }}')
        else:
            lines.append(f'{dep_name} = {{ path = "{spec["path"]}" }}')
    return '\n'.join(lines) + '\n'


class RobotKitPackageBoundariesTests(unittest.TestCase):
    def _build_valid_fixture(self, root: Path) -> None:
        workspace_packages = {
            'collisionkit': ('core/collisionkit', {'spatialkit': {'workspace': True}}),
            'spatialkit': ('core/spatialkit', {'haxeon-platform': {'workspace': True}}),
            'projectkit': ('core/projectkit', {'materialkit': {'workspace': True}, 'spatialkit': {'workspace': True}}),
            'materialkit': (
                'core/materialkit',
                {
                    'haxeon-document': {'workspace': True},
                    'haxeon-expression': {'workspace': True},
                    'haxeon-schema': {'workspace': True},
                },
            ),
            'haxeon-document': ('haxeon/packages/document', {}),
            'haxeon-expression': ('haxeon/packages/expression', {}),
            'haxeon-schema': ('haxeon/packages/schema', {}),
            'trajectorykit': ('robotics/trajectorykit', {'kinematicskit': {'workspace': True}}),
            'kinematicskit': ('core/kinematicskit', {'spatialkit': {'workspace': True}}),
            'haxeon-platform': (
                'haxeon/packages/platform',
                {
                    'haxeon-nativekit': {'workspace': True},
                    'haxeon-platform-core': {'workspace': True},
                },
            ),
            'haxeon-platform-core': ('haxeon/packages/platform-core', {'haxeon-nativekit': {'workspace': True}}),
            'haxeon-nativekit': ('haxeon/packages/nativekit', {}),
        }
        ws_lines = ['[dependencies]']
        for pkg_name, (rel_dir, deps) in sorted(workspace_packages.items()):
            ws_lines.append(f'{pkg_name} = {{ path = "{rel_dir}" }}')
            target = root / rel_dir / 'haxeon.toml'
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(_manifest_toml(pkg_name, deps), encoding='utf-8')
        (root / 'materia.workspace.toml').write_text('\n'.join(ws_lines) + '\n', encoding='utf-8')

        rk_packages = {
            'core': {
                'collisionkit': {'workspace': True},
                'haxeon-platform': {'workspace': True},
                'projectkit': {'workspace': True},
                'spatialkit': {'workspace': True},
                'trajectorykit': {'workspace': True},
            },
            'sim': {'robotkit-core': {'path': '../core'}, 'simkit': {'workspace': True}},
            'remote': {'robotkit-core': {'path': '../core'}},
            'serial': {'robotkit-core': {'path': '../core'}},
            'recording': {'robotkit-core': {'path': '../core'}},
            'autonomy': {'robotkit-core': {'path': '../core'}, 'visionkit': {'workspace': True}},
            'inference': {'robotkit-core': {'path': '../core'}, 'visionkit': {'workspace': True}},
            'policy': {'robotkit-core': {'path': '../core'}},
        }
        for sub, deps in rk_packages.items():
            target = root / 'robotics/robotkit' / sub / 'haxeon.toml'
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(_manifest_toml(f'robotkit-{sub}', deps), encoding='utf-8')

        umbrella = root / 'robotics/robotkit/haxeon.toml'
        umbrella.write_text(
            _manifest_toml('robotkit', {'robotkit-core': {'path': 'core'}, 'robotkit-remote': {'path': 'remote'}}),
            encoding='utf-8',
        )
        src = root / 'robotics/robotkit/core/src/robotkit/Core.hx'
        src.parent.mkdir(parents=True, exist_ok=True)
        src.write_text('package robotkit;\nimport spatialkit.Pose;\nclass Core {}\n', encoding='utf-8')

    def test_real_repo_passes_and_cli_exits_zero(self) -> None:
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            self.assertEqual(MOD.main(), 0)
        self.assertIn('RobotKit package boundaries passed', buf.getvalue())
        proc = subprocess.run(
            [sys.executable, '-B', str(SCRIPT)],
            cwd=TOOLS_DIR.parent,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def test_valid_fixture_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._build_valid_fixture(root)
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root), 0)

    def test_rejects_changed_core_direct_dependencies(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._build_valid_fixture(root)
            (root / 'robotics/robotkit/core/haxeon.toml').write_text(
                _manifest_toml('robotkit-core', {'spatialkit': {'workspace': True}}),
                encoding='utf-8',
            )
            with self.assertRaisesRegex(AssertionError, 'Core dependency boundary changed'):
                MOD.check_all(root)
            err = io.StringIO()
            with contextlib.redirect_stderr(err):
                self.assertEqual(MOD.main(root=root), 1)

    def test_rejects_simkit_outside_sim_package(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._build_valid_fixture(root)
            (root / 'robotics/robotkit/remote/haxeon.toml').write_text(
                _manifest_toml('robotkit-remote', {'simkit': {'workspace': True}}),
                encoding='utf-8',
            )
            with self.assertRaisesRegex(AssertionError, 'SimKit must enter through robotkit-sim'):
                MOD.check_all(root)

    def test_rejects_visionkit_outside_autonomy_or_inference(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._build_valid_fixture(root)
            (root / 'robotics/robotkit/recording/haxeon.toml').write_text(
                _manifest_toml('robotkit-recording', {'visionkit': {'workspace': True}}),
                encoding='utf-8',
            )
            with self.assertRaisesRegex(AssertionError, 'VisionKit must enter through robotkit-autonomy or robotkit-inference'):
                MOD.check_all(root)

    def test_rejects_onnx_packages_in_umbrella(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._build_valid_fixture(root)
            (root / 'robotics/robotkit/haxeon.toml').write_text(
                _manifest_toml('robotkit', {'robotkit-core': {'path': 'core'}, 'robotkit-policy': {'path': 'policy'}}),
                encoding='utf-8',
            )
            with self.assertRaisesRegex(AssertionError, 'ONNX packages must be explicit opt-ins'):
                MOD.check_all(root)

    def test_rejects_unexpected_transitive_core_dependency(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._build_valid_fixture(root)
            extra = root / 'core/extrakit/haxeon.toml'
            extra.parent.mkdir(parents=True, exist_ok=True)
            extra.write_text(_manifest_toml('extrakit', {}), encoding='utf-8')
            (root / 'core/materialkit/haxeon.toml').write_text(
                _manifest_toml('materialkit', {'extrakit': {'path': '../extrakit'}}),
                encoding='utf-8',
            )
            with self.assertRaisesRegex(AssertionError, 'Core has an unexpected transitive dependency'):
                MOD.check_all(root)

    def test_rejects_forbidden_core_imports(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._build_valid_fixture(root)
            bad = root / 'robotics/robotkit/core/src/robotkit/Leak.hx'
            bad.write_text('package robotkit;\nimport visionkit.Camera;\nclass Leak {}\n', encoding='utf-8')
            with self.assertRaisesRegex(AssertionError, 'forbidden core import import visionkit\\.'):
                MOD.check_all(root)

    def test_resolve_and_load_json_manifest_fallback(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            pkg_dir = Path(tmp) / 'legacy'
            pkg_dir.mkdir()
            manifest = pkg_dir / 'haxeon.json'
            manifest.write_text(json.dumps({'package': {'name': 'legacy'}, 'dependencies': {}}), encoding='utf-8')
            resolved = MOD.resolve_manifest(pkg_dir)
            self.assertEqual(resolved, manifest)
            self.assertEqual(MOD.load_manifest(resolved)['package']['name'], 'legacy')


if __name__ == '__main__':
    unittest.main()
