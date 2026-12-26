#!/usr/bin/env python3
"""Unit tests for tools/check-immediate-geometry.py."""

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
SCRIPT = TOOLS_DIR / 'check-immediate-geometry.py'


def _load_module():
    spec = importlib.util.spec_from_file_location('check_immediate_geometry', SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


class ImmediateGeometryAllowlistTests(unittest.TestCase):
    def _write_repo(self, root: Path, files: dict[str, str], allowlist: dict) -> Path:
        for rel, text in files.items():
            target = root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding='utf-8')
        baseline = root / 'tools' / 'immediate-geometry-baseline.json'
        baseline.parent.mkdir(parents=True, exist_ok=True)
        baseline.write_text(json.dumps(allowlist, indent=2) + '\n', encoding='utf-8')
        return baseline

    def test_real_repo_passes_and_every_entry_has_reason(self) -> None:
        allowlist = MOD.load_allowlist()
        self.assertGreater(len(allowlist), 0)
        for path, entry in allowlist.items():
            self.assertGreater(entry['count'], 0, path)
            self.assertTrue(entry['reason'].strip(), path)
        self.assertEqual(MOD.main([]), 0)
        self.assertEqual(MOD.main(['--list']), 0)

    def test_rejects_unlisted_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            baseline = self._write_repo(
                root,
                {'machines/demo/BadPart.hx': 'class BadPart { var p = Part.box(1, 2, 3); }\n'},
                {},
            )
            self.assertEqual(MOD.main([], root=root, baseline_path=baseline), 1)

    def test_rejects_count_increase(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rel = 'manufacturing/machinekit/haxe/src/Foo.hx'
            baseline = self._write_repo(
                root,
                {rel: 'var a = PosedParts.moved(x, f); var b = PosedParts.moved(y, f);\n'},
                {rel: {'count': 1, 'reason': 'Poses evaluated Part.'}},
            )
            self.assertEqual(MOD.main([], root=root, baseline_path=baseline), 1)

    def test_rejects_missing_or_empty_reason(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rel = 'manufacturing/machinekit/haxe/src/Foo.hx'
            for bad_entry in (
                {'count': 1},
                {'count': 1, 'reason': '   '},
                1,
                {'count': 0, 'reason': 'Non-positive count'},
                {'count': True, 'reason': 'Bool count'},
            ):
                baseline = self._write_repo(
                    root,
                    {rel: 'var a = PosedParts.moved(x, f);\n'},
                    {rel: bad_entry},
                )
                with self.assertRaises(ValueError):
                    MOD.load_allowlist(baseline)
                self.assertEqual(MOD.main([], root=root, baseline_path=baseline), 1)

    def test_write_tightens_counts_preserves_reasons_and_rejects_new_files(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rel_a = 'manufacturing/machinekit/haxe/src/A.hx'
            rel_b = 'manufacturing/machinekit/haxe/src/B.hx'
            baseline = self._write_repo(
                root,
                {rel_a: 'var a = PosedParts.moved(x, f);\n'},
                {
                    rel_a: {'count': 2, 'reason': 'Reason A.'},
                    rel_b: {'count': 1, 'reason': 'Reason B.'},
                },
            )
            self.assertEqual(MOD.main(['--write'], root=root, baseline_path=baseline), 0)
            updated = MOD.load_allowlist(baseline)
            self.assertEqual(updated, {rel_a: {'count': 1, 'reason': 'Reason A.'}})

            # Adding a new unlisted file must fail --write instead of creating a reasonless entry.
            new_file = root / 'machines/demo/New.hx'
            new_file.parent.mkdir(parents=True, exist_ok=True)
            new_file.write_text('var p = Part.box(1, 2, 3);\n', encoding='utf-8')
            self.assertEqual(MOD.main(['--write'], root=root, baseline_path=baseline), 1)


if __name__ == '__main__':
    unittest.main()
