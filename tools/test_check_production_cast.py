#!/usr/bin/env python3
"""Unit tests for tools/check-production-cast.py."""

import contextlib
import importlib.util
import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
SCRIPT = TOOLS_DIR / 'check-production-cast.py'


def _load_module():
    spec = importlib.util.spec_from_file_location('check_production_cast', SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


class ProductionCastGuardrailTests(unittest.TestCase):
    def _write_files(self, root: Path, files: dict[str, str]) -> None:
        for rel, text in files.items():
            target = root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding='utf-8')

    def test_real_repo_passes_and_cli_exits_zero(self) -> None:
        self.assertEqual(MOD.ALLOWED, {})
        self.assertEqual(MOD.counts(), {})
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            self.assertEqual(MOD.main(), 0)
        self.assertIn('0 in 0 files (ceiling 0)', buf.getvalue())
        proc = subprocess.run(
            [sys.executable, '-B', str(SCRIPT)],
            cwd=TOOLS_DIR.parent,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def test_ignores_excluded_directories_comments_strings_and_identifier_suffixes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._write_files(
                root,
                {
                    'core/kit/src/Clean.hx': (
                        '// Never use cast(x, Foo) here.\n'
                        '/** Or block comment cast(y, Bar) here. */\n'
                        'class Clean {\n'
                        '  function f() {\n'
                        '    var a = "cast(x, String)";\n'
                        "    var b = 'cast(y, Int)';\n"
                        '    var c = raycast(1) + recast(2);\n'
                        '    return a + b + c;\n'
                        '  }\n'
                        '}\n'
                    ),
                    'core/kit/tests/OkTest.hx': 'class OkTest { function f(x:Any) return cast(x, String); }\n',
                    'manufacturing/kit/examples/Demo.hx': 'class Demo { function f(x:Any) return cast(x, String); }\n',
                    'robotics/kit/vendor/Third.hx': 'class Third { function f(x:Any) return cast(x, String); }\n',
                    'app/tools/NotGuarded.hx': 'class NotGuarded { function f(x:Any) return cast(x, String); }\n',
                },
            )
            self.assertEqual(MOD.counts(root), {})
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={}), 0)

    def test_rejects_unlisted_cast_including_whitespace_variants(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._write_files(
                root,
                {
                    'app/src/Bad.hx': 'class Bad { function f(a:Any, b:Any) return cast(a, Int) + cast (b, Int); }\n',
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
            rel = 'robotics/processkit/session/haxe/processkit/session/SessionBuild.hx'
            self._write_files(root, {rel: 'class SessionBuild { function get<T>(v:Any):Null<T> return cast(v, Null<T>); }\n'})

            # At ceiling: passes cleanly.
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 1}), 0)

            # Below ceiling: fails so the ceiling must be tightened.
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 2}), 1)
            self.assertIn(f'{rel}: 1 (ceiling 2)', buf.getvalue())

            # Exceeding ceiling: fails with exit 1.
            self._write_files(
                root,
                {rel: 'class SessionBuild { function f(a:Any, b:Any) return cast(a, Int) + cast(b, Int); }\n'},
            )
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(root=root, allowed={rel: 1}), 1)
            self.assertIn(f'{rel}: 2 (ceiling 1)', buf.getvalue())


if __name__ == '__main__':
    unittest.main()
