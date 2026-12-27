#!/usr/bin/env python3
"""Unit tests for tools/check-allow-escape.py."""

import contextlib
import importlib.util
import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
SCRIPT = TOOLS_DIR / 'check-allow-escape.py'


def _load_module():
    spec = importlib.util.spec_from_file_location('check_allow_escape', SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


class AllowEscapeGuardrailTests(unittest.TestCase):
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

    def test_ignores_excluded_directories_comments_and_strings(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._write_files(
                root,
                {
                    'core/kit/src/Clean.hx': (
                        '// Never use @:allow(Foo) here.\n'
                        '/** Or in block comment @:allow(Bar.baz) */\n'
                        'class Clean {\n'
                        '  function f() return "@:allow(Foo)" + \'@:allow(Bar)\';\n'
                        '}\n'
                    ),
                    'core/kit/tests/OkTest.hx': '@:allow(Foo) class OkTest {}\n',
                    'manufacturing/kit/examples/Demo.hx': '@:allow(Foo) class Demo {}\n',
                    'robotics/kit/vendor/Third.hx': '@:allow(Foo) class Third {}\n',
                    'app/tools/NotGuarded.hx': '@:allow(Foo) class NotGuarded {}\n',
                },
            )
            self.assertEqual(MOD.counts(root), {})
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={}), 0)

    def test_rejects_unlisted_allow_escape(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._write_files(
                root,
                {
                    'core/kit/src/Bad.hx': '@:allow(Foo) @:allow (Bar.baz)\nclass Bad {}\n',
                    'app/core/src/BadCore.hx': '@:allow(Foo)\nclass BadCore {}\n',
                },
            )
            self.assertEqual(
                MOD.counts(root),
                {'app/core/src/BadCore.hx': 1, 'core/kit/src/Bad.hx': 2},
            )
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={}), 1)
            self.assertIn('core/kit/src/Bad.hx: 2 (ceiling 0)', buf.getvalue())
            self.assertIn('app/core/src/BadCore.hx: 1 (ceiling 0)', buf.getvalue())

    def test_enforces_exact_ceiling_for_growth_and_tightening(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rel = 'manufacturing/kit/src/Sample.hx'
            self._write_files(root, {rel: '@:allow(Foo)\nclass Sample {}\n'})

            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 1}), 0)

            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 2}), 1)
            self.assertIn(f'{rel}: 1 (ceiling 2)', buf.getvalue())

            self._write_files(
                root,
                {rel: '@:allow(Foo) @:allow(Bar)\nclass Sample {}\n'},
            )
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 1}), 1)
            self.assertIn(f'{rel}: 2 (ceiling 1)', buf.getvalue())


if __name__ == '__main__':
    unittest.main()
