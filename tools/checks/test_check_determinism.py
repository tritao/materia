#!/usr/bin/env python3
"""Unit tests for tools/checks/check-determinism.py."""

import contextlib
import importlib.util
import io
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TOOLS_DIR = Path(__file__).resolve().parent
SCRIPT = TOOLS_DIR / 'check-determinism.py'


def _load_module():
    spec = importlib.util.spec_from_file_location('check_determinism', SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


class CheckDeterminismTests(unittest.TestCase):
    def test_shift_edit_inserts_comment_after_first_line_preserving_rest(self) -> None:
        source = 'package demo;\n\nclass Main {\n  static function main() {}\n}\n'
        edited = MOD.shift_edit(source)
        lines = edited.splitlines(keepends=True)
        self.assertEqual(lines[0], 'package demo;\n')
        self.assertIn('determinism check', lines[1])
        self.assertEqual(''.join(lines[2:]), '\nclass Main {\n  static function main() {}\n}\n')

        single_line = 'package demo;'
        edited_single = MOD.shift_edit(single_line)
        self.assertTrue(edited_single.startswith('package demo;\n// determinism check:'))

    def test_literal_edit_lengthens_first_qualifying_literal_only(self) -> None:
        source = (
            'class Sample {\n'
            '  var shortStr = "too short";\n'
            '  var firstLong = "Build context requires a state store";\n'
            '  var secondLong = "Another long message that should stay unchanged";\n'
            '}\n'
        )
        edited = MOD.literal_edit(source)
        self.assertIn('"too short"', edited)
        self.assertIn(
            '"Build context requires a state store (lengthened by the determinism check)"',
            edited,
        )
        self.assertIn('"Another long message that should stay unchanged"', edited)
        self.assertEqual(edited.count('(lengthened by the determinism check)'), 1)

    def test_literal_edit_exits_cleanly_when_no_qualifying_literal_exists(self) -> None:
        for text in (
            'class Empty {}\n',
            'class Short { var s = "only nineteen chars"; }\n',
            'class Digits { var s = "1234567890123456789012345"; }\n',
        ):
            with self.assertRaises(SystemExit) as ctx:
                MOD.literal_edit(text)
            self.assertIn('no string literal to lengthen', str(ctx.exception))

    def test_find_hldump_explicit_env_candidate_and_missing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            explicit_path = root / 'custom/hldump'
            env_path = root / 'env/hldump'

            with mock.patch.dict(os.environ, {'HLDUMP': str(env_path)}, clear=False):
                self.assertEqual(MOD.find_hldump(explicit_path), explicit_path)
                self.assertEqual(MOD.find_hldump(None), env_path)

            env_without_hldump = {k: v for k, v in os.environ.items() if k != 'HLDUMP'}
            with (
                mock.patch.dict(os.environ, env_without_hldump, clear=True),
                mock.patch.object(MOD, 'ROOT', root),
            ):
                self.assertIsNone(MOD.find_hldump(None))

                candidate = root / 'haxeon/out/cmake/release/hashlink/bin/hldump'
                candidate.parent.mkdir(parents=True, exist_ok=True)
                candidate.write_text('#!/bin/sh\n', encoding='utf-8')
                self.assertEqual(MOD.find_hldump(None), candidate)

    def test_explain_when_hldump_is_none(self) -> None:
        lines = MOD.explain(None, Path('inc.hl'), Path('cold.hl'))
        self.assertEqual(len(lines), 1)
        self.assertIn('hldump is not built', lines[0])

    def test_explain_reports_body_identities_spans_and_undecoded_diffs(self) -> None:
        hldump = Path('/fake/hldump')
        inc, cold = Path('inc.hl'), Path('cold.hl')

        # 1. Body, identities, and spans all differ (section header lines ignored).
        def fake_dump_all_differ(_hldump, binary, *options):
            tag = 'inc' if binary == inc else 'cold'
            if options == ():
                return f'section header {tag}\nfn Main.run -> {tag}_op\n'
            if options == ('--raw', '--identities'):
                return f'meta {tag}\nidentity 1 = {tag}_id\n'
            if options == ('--spans',):
                return f'section spans {tag}\nspan 0 = {tag}.hx:1\n'
            raise AssertionError(f'unexpected options: {options}')

        with mock.patch.object(MOD, 'dump', side_effect=fake_dump_all_differ):
            lines = MOD.explain(hldump, inc, cold)
            self.assertEqual(len(lines), 3)
            self.assertIn('code, types, globals or strings differ', lines[0])
            self.assertIn('incremental: fn Main.run -> inc_op', lines[0])
            self.assertIn('cold:        fn Main.run -> cold_op', lines[0])
            self.assertIn('function identities differ', lines[1])
            self.assertIn('opcode source spans differ', lines[2])

        # 2. Only ignored section headers / non-identity lines differ -> undecoded section message.
        def fake_dump_same_decoded(_hldump, binary, *options):
            tag = 'inc' if binary == inc else 'cold'
            if options == ():
                return f'section header {tag}\nfn Main.run -> same_op\n'
            if options == ('--raw', '--identities'):
                return f'header {tag}\nidentity 1 = same_id\n'
            if options == ('--spans',):
                return f'section spans {tag}\nspan 0 = same.hx:1\n'
            raise AssertionError(f'unexpected options: {options}')

        with mock.patch.object(MOD, 'dump', side_effect=fake_dump_same_decoded):
            lines = MOD.explain(hldump, inc, cold)
            self.assertEqual(len(lines), 1)
            self.assertIn('the decoded code, identities and spans are equal', lines[0])

    def test_check_passes_on_byte_identical_and_restores_target(self) -> None:
        original = (
            'package demo;\n'
            'class Sample {\n'
            '  var msg = "Build context requires a state store";\n'
            '}\n'
        )
        for edit_kind in ('shift', 'literal'):
            with tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                project = root / 'haxeon.toml'
                target = root / 'Sample.hx'
                scratch = root / 'scratch'
                scratch.mkdir()
                project.write_text('version = 1\nentry = "demo.Sample"\n', encoding='utf-8')
                target.write_text(original, encoding='utf-8')

                seen_calls: list[tuple[str, int, str]] = []

                def fake_build(_project, output, port):
                    seen_calls.append((output.name, port, target.read_text(encoding='utf-8')))
                    output.write_bytes(b'identical-hl-bytecode')
                    return 0.1

                buf = io.StringIO()
                with (
                    mock.patch.object(MOD, 'build', side_effect=fake_build),
                    contextlib.redirect_stdout(buf),
                ):
                    ok = MOD.check(project, target, edit_kind, None, scratch)

                self.assertTrue(ok)
                self.assertEqual(target.read_text(encoding='utf-8'), original)
                self.assertEqual(len(seen_calls), 3)
                # Worker 1 runs start + incremental; worker 2 is distinct and runs cold.
                self.assertEqual(seen_calls[0][1], seen_calls[1][1])
                self.assertNotEqual(seen_calls[0][1], seen_calls[2][1])
                # Start saw original source; incremental & cold saw edited source.
                self.assertEqual(seen_calls[0][2], original)
                self.assertNotEqual(seen_calls[1][2], original)
                self.assertEqual(seen_calls[1][2], seen_calls[2][2])
                self.assertIn('PASS: incremental and cold builds are byte-identical', buf.getvalue())

    def test_check_fails_on_differing_output_and_restores_target(self) -> None:
        original = 'package demo;\nclass Sample {}\n'
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            project = root / 'haxeon.toml'
            target = root / 'Sample.hx'
            scratch = root / 'scratch'
            scratch.mkdir()
            project.write_text('version = 1\nentry = "demo.Sample"\n', encoding='utf-8')
            target.write_text(original, encoding='utf-8')

            def fake_build(_project, output, _port):
                if 'incremental' in output.name:
                    output.write_bytes(b'incremental-bytes')
                else:
                    output.write_bytes(b'cold-bytes-diff')
                return 0.1

            buf = io.StringIO()
            with (
                mock.patch.object(MOD, 'build', side_effect=fake_build),
                contextlib.redirect_stdout(buf),
            ):
                ok = MOD.check(project, target, 'shift', None, scratch)

            self.assertFalse(ok)
            self.assertEqual(target.read_text(encoding='utf-8'), original)
            out = buf.getvalue()
            self.assertIn('DIFFERENT:', out)
            self.assertIn('hldump is not built', out)

    def test_check_always_restores_target_even_when_build_raises_or_exits(self) -> None:
        original = 'package demo;\nclass Sample { var msg = "Build context requires a state store"; }\n'
        for fail_step, exc in (
            ('incremental', SystemExit('build failed')),
            ('cold', RuntimeError('compiler crash')),
        ):
            with tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                project = root / 'haxeon.toml'
                target = root / 'Sample.hx'
                scratch = root / 'scratch'
                scratch.mkdir()
                project.write_text('version = 1\nentry = "demo.Sample"\n', encoding='utf-8')
                target.write_text(original, encoding='utf-8')

                def fake_build(_project, output, _port):
                    if fail_step in output.name:
                        # Confirm the file was edited before the failure occurs.
                        self.assertNotEqual(target.read_text(encoding='utf-8'), original)
                        raise exc
                    output.write_bytes(b'ok')
                    return 0.1

                buf = io.StringIO()
                with (
                    mock.patch.object(MOD, 'build', side_effect=fake_build),
                    contextlib.redirect_stdout(buf),
                    self.assertRaises(type(exc)),
                ):
                    MOD.check(project, target, 'shift', None, scratch)

                self.assertEqual(
                    target.read_text(encoding='utf-8'),
                    original,
                    f'target file was not restored after {fail_step} failure',
                )

    def test_main_cli_selection_and_default_paths(self) -> None:
        self.assertTrue((MOD.ROOT / 'app/tests/performance/haxeon.toml').is_file())
        default_file = MOD.ROOT / 'haxeon/packages/ui/src/core/BuildContext.hx'
        if (MOD.ROOT / 'haxeon/packages/ui').is_dir():
            self.assertTrue(default_file.is_file(), f'missing default determinism target: {default_file}')
            # Confirm literal_edit finds a qualifying literal in the real default file.
            self.assertNotEqual(MOD.literal_edit(default_file.read_text(encoding='utf-8')), '')

        with tempfile.TemporaryDirectory() as tmp:
            scratch = Path(tmp) / 'scratch'
            seen_edits: list[str] = []

            def fake_check(project, target, edit, hldump, scratch_dir):
                seen_edits.append(edit)
                return True

            buf = io.StringIO()
            with (
                mock.patch.object(MOD, 'find_hldump', return_value=None),
                mock.patch.object(MOD, 'check', side_effect=fake_check),
                contextlib.redirect_stdout(buf),
            ):
                rc = MOD.main(['--scratch', str(scratch)])
            self.assertEqual(rc, 0)
            self.assertEqual(seen_edits, ['shift', 'literal'])

            seen_edits.clear()
            err = io.StringIO()
            with (
                mock.patch.object(MOD, 'find_hldump', return_value=None),
                mock.patch.object(MOD, 'check', return_value=False),
                contextlib.redirect_stderr(err),
            ):
                rc = MOD.main(['--edit', 'shift', '--scratch', str(scratch)])
            self.assertEqual(rc, 1)
            self.assertIn('FAIL: an incremental build differs', err.getvalue())


if __name__ == '__main__':
    unittest.main()
