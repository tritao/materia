#!/usr/bin/env python3
"""Unit tests for tools/check-private-access.py."""

import contextlib
import importlib.util
import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
SCRIPT = TOOLS_DIR / 'check-private-access.py'


def _load_module():
    spec = importlib.util.spec_from_file_location('check_private_access', SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


class PrivateAccessGuardrailTests(unittest.TestCase):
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
                        '// Never use @:privateAccess here.\n'
                        '/** Or in block comment @:privateAccess x.y */\n'
                        'class Clean {\n'
                        '  function f() return "@:privateAccess" + \'@:privateAccess\';\n'
                        '}\n'
                    ),
                    'core/kit/tests/OkTest.hx': 'class OkTest { function f(x:Foo) return @:privateAccess x.secret; }\n',
                    'manufacturing/kit/examples/Demo.hx': 'class Demo { function f(x:Foo) return @:privateAccess x.secret; }\n',
                    'robotics/kit/vendor/Third.hx': 'class Third { function f(x:Foo) return @:privateAccess x.secret; }\n',
                    'app/tools/NotGuarded.hx': 'class NotGuarded { function f(x:Foo) return @:privateAccess x.secret; }\n',
                },
            )
            self.assertEqual(MOD.counts(root), {})
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={}), 0)

    def test_rejects_unlisted_private_access(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._write_files(
                root,
                {
                    'app/src/Bad.hx': 'class Bad { function f(x:Foo) return @:privateAccess x.a + @:privateAccess x.b; }\n',
                },
            )
            self.assertEqual(MOD.counts(root), {'app/src/Bad.hx': 2})
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={}), 1)
            self.assertIn('app/src/Bad.hx: 2 (ceiling 0)', buf.getvalue())

    def test_enforces_exact_ceiling_for_growth_and_tightening(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rel = 'app/src/Sample.hx'
            self._write_files(root, {rel: 'class Sample { function f(x:Foo) return @:privateAccess x.a; }\n'})

            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 1}), 0)

            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 2}), 1)
            self.assertIn(f'{rel}: 1 (ceiling 2)', buf.getvalue())

            self._write_files(
                root,
                {rel: 'class Sample { function f(x:Foo) return @:privateAccess x.a + @:privateAccess x.b; }\n'},
            )
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 1}), 1)
            self.assertIn(f'{rel}: 2 (ceiling 1)', buf.getvalue())


if __name__ == '__main__':
    unittest.main()
