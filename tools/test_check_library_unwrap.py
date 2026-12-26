#!/usr/bin/env python3
"""Unit tests for tools/check-library-unwrap.py."""

import contextlib
import importlib.util
import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
SCRIPT = TOOLS_DIR / 'check-library-unwrap.py'


def _load_module():
    spec = importlib.util.spec_from_file_location('check_library_unwrap', SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


class LibraryUnwrapGuardrailTests(unittest.TestCase):
    def _write_files(self, root: Path, files: dict[str, str]) -> None:
        for rel, text in files.items():
            target = root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding='utf-8')

    def test_real_repo_passes_and_cli_exits_zero(self) -> None:
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            self.assertEqual(MOD.main(), 0)
        proc = subprocess.run(
            [sys.executable, '-B', str(SCRIPT)],
            cwd=TOOLS_DIR.parent,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def test_ignores_excluded_directories_and_non_guarded_paths(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._write_files(
                root,
                {
                    'core/kit/src/Clean.hx': 'class Clean { function f() return Ok(1); }\n',
                    'core/kit/tests/OkTest.hx': 'class OkTest { function f() return r.unwrap(); }\n',
                    'manufacturing/kit/examples/Demo.hx': 'class Demo { function f() return r.unwrap(); }\n',
                    'robotics/kit/vendor/Third.hx': 'class Third { function f() return r.unwrap(); }\n',
                    'app/tools/NotGuarded.hx': 'class NotGuarded { function f() return r.unwrap(); }\n',
                },
            )
            self.assertEqual(MOD.counts(root), {})
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={}), 0)

    def test_rejects_unlisted_unwrap_including_whitespace_variants(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._write_files(
                root,
                {
                    'app/src/Bad.hx': 'class Bad { function f() return a.unwrap() + b . unwrap ( ); }\n',
                },
            )
            self.assertEqual(MOD.counts(root), {'app/src/Bad.hx': 2})
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={}), 1)
            self.assertIn('app/src/Bad.hx: 2 (ceiling 0)', buf.getvalue())

    def test_enforces_allowed_ceiling_and_reports_tightening_opportunity(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rel = 'core/projectkit/src/Allowed.hx'
            self._write_files(root, {rel: 'class Allowed { function f() return r.unwrap(); }\n'})

            # At ceiling: passes cleanly.
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 1}), 0)
            self.assertNotIn('lower its ceiling', buf.getvalue())

            # Below ceiling: passes and prompts to lower ceiling.
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 2}), 0)
            self.assertIn(f'{rel} has 1 left: lower its ceiling of 2.', buf.getvalue())

            # Exceeding ceiling: fails with exit 1.
            self._write_files(root, {rel: 'class Allowed { function f() return a.unwrap() + b.unwrap(); }\n'})
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 1}), 1)
            self.assertIn(f'{rel}: 2 (ceiling 1)', buf.getvalue())


if __name__ == '__main__':
    unittest.main()
