#!/usr/bin/env python3
"""Unit tests for tools/check-manifest-coverage.py."""

import contextlib
import importlib.util
import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
SCRIPT = TOOLS_DIR / 'check-manifest-coverage.py'


def _load_module():
    spec = importlib.util.spec_from_file_location('check_manifest_coverage', SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


class ManifestCoverageGuardrailTests(unittest.TestCase):
    def _init_git_repo(self, root: Path, files: dict[str, str]) -> None:
        for rel, text in files.items():
            target = root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding='utf-8')
        subprocess.run(['git', 'init', '-q'], cwd=root, check=True)
        subprocess.run(['git', 'add', '.'], cwd=root, check=True)

    def _base_files(self) -> dict[str, str]:
        return {
            'materia.workspace.toml': (
                '[dependencies]\n'
                'rootpkg = { path = "." }\n'
                'corekit = { path = "core/corekit" }\n\n'
                '[[projects]]\n'
                'path = "app/haxeon.toml"\n'
            ),
            '.github/workflows/checks.yml': (
                'jobs:\n'
                '  haxe:\n'
                '    steps:\n'
                '      - run: |\n'
                '          manifests=(\n'
                '            # secondary manifest\n'
                '            app/haxeon.live.toml\n'
                '          )\n'
            ),
            'haxeon.toml': 'version = 1\n[package]\nname = "rootpkg"\n',
            'core/corekit/haxeon.toml': 'version = 1\n[package]\nname = "corekit"\n',
            'app/haxeon.toml': 'version = 1\nentry = "app.Main"\n',
            'app/haxeon.live.toml': 'version = 1\nentry = "app.DevEntry"\n',
            'app/tests/fixture/haxeon.toml': 'version = 1\nentry = "Fixture"\n',
            # Ignored prefixes and non-manifest / invalid TOML should be skipped.
            'haxeon/packages/demo/haxeon.toml': 'version = 1\n[package]\nname = "sub"\n',
            'vendor/ext/haxeon.toml': 'version = 1\n[package]\nname = "ext"\n',
            'docs/snippet/haxeon.toml': 'version = 1\n# no entry or package\n',
            'docs/broken/haxeon.toml': 'not = [valid toml\n',
        }

    def test_real_repo_passes_and_cli_exits_zero(self) -> None:
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            self.assertEqual(MOD.main(), 0)
        self.assertIn('Manifest coverage OK:', buf.getvalue())
        proc = subprocess.run(
            [sys.executable, '-B', str(SCRIPT)],
            cwd=TOOLS_DIR.parent,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def test_valid_repo_with_workspace_secondary_and_exempt_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._init_git_repo(root, self._base_files())
            exempt = {'app/tests/fixture/haxeon.toml': 'dynamic fixture'}
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, exempt=exempt), 0)
            self.assertIn('5 tracked manifests (3 workspace, 1 secondary, 1 exempt)', buf.getvalue())

    def test_rejects_uncovered_tracked_manifest(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            files = self._base_files()
            files['tools/untracked_in_ci/haxeon.toml'] = 'version = 1\nentry = "tools.Main"\n'
            self._init_git_repo(root, files)
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, exempt={'app/tests/fixture/haxeon.toml': 'fixture'}), 1)
            self.assertIn('tools/untracked_in_ci/haxeon.toml', buf.getvalue())

    def test_rejects_stale_secondary_manifest(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            files = self._base_files()
            files['.github/workflows/checks.yml'] = (
                'manifests=(\n'
                '  app/haxeon.live.toml\n'
                '  app/missing.haxeon.toml\n'
                ')\n'
            )
            self._init_git_repo(root, files)
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, exempt={'app/tests/fixture/haxeon.toml': 'fixture'}), 1)
            self.assertIn('app/missing.haxeon.toml', buf.getvalue())

    def test_rejects_stale_exempt_entries(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._init_git_repo(root, self._base_files())
            # Both a deleted manifest and an already-covered manifest must be flagged as stale exempt.
            exempt = {
                'app/tests/fixture/haxeon.toml': 'valid',
                'app/deleted/haxeon.toml': 'deleted',
                'app/haxeon.toml': 'already in workspace',
            }
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, exempt=exempt), 1)
            out = buf.getvalue()
            self.assertIn('app/deleted/haxeon.toml', out)
            self.assertIn('app/haxeon.toml', out)

    def test_raises_when_checks_yml_missing_manifests_array(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            files = self._base_files()
            files['.github/workflows/checks.yml'] = 'jobs: {}\n'
            self._init_git_repo(root, files)
            with self.assertRaisesRegex(RuntimeError, 'Could not locate manifests=\\(\\.\\.\\.\\)'):
                MOD.secondary_manifests(root)


if __name__ == '__main__':
    unittest.main()
