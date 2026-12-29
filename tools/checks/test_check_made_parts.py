#!/usr/bin/env python3
"""Unit tests for tools/checks/check-made-parts.py."""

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
SCRIPT = TOOLS_DIR / 'check-made-parts.py'


def _load_module():
    spec = importlib.util.spec_from_file_location('check_made_parts', SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


MOD = _load_module()


class MadePartsGuardrailTests(unittest.TestCase):
    def _write_repo(self, root: Path, files: dict[str, str], baseline: dict[str, str] | None = None) -> Path:
        for rel, text in files.items():
            target = root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding='utf-8')
        baseline_file = root / 'tools' / 'checks' / 'made-parts-baseline.json'
        baseline_file.parent.mkdir(parents=True, exist_ok=True)
        baseline_file.write_text(json.dumps({} if baseline is None else baseline, indent=1) + '\n', encoding='utf-8')
        return baseline_file

    def test_real_repo_passes_and_cli_exits_zero(self) -> None:
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            self.assertEqual(MOD.main([]), 0)
            self.assertEqual(MOD.main(['--list']), 0)
        proc = subprocess.run(
            [sys.executable, '-B', str(SCRIPT)],
            cwd=TOOLS_DIR.parent.parent,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def test_recorded_and_bought_and_excluded_parts_pass(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            baseline = self._write_repo(
                root,
                {
                    'machines/demo/Recorded.hx': (
                        'class RecordedPart extends MachineComponent {\n'
                        '  override public function geometry():Part {\n'
                        '    return record("part", () -> Part.box(1, 2, 3));\n'
                        '  }\n'
                        '}\n'
                        'class RecordedHxon extends MachineComponent {\n'
                        '  override function geometry():Part {\n'
                        '    return DocumentHxon.fromHxonDocument(doc);\n'
                        '  }\n'
                        '}\n'
                    ),
                    'machines/demo/Bought.hx': (
                        'class BoughtBolt extends MachineComponent {\n'
                        '  var p = Buy("fastener");\n'
                        '  override public function geometry():Part return Part.box(1, 1, 1);\n'
                        '}\n'
                        'class NotSuppliedFixture extends MachineComponent {\n'
                        '  var p = NotSupplied;\n'
                        '  override function geometry():Part return Part.box(1, 1, 1);\n'
                        '}\n'
                    ),
                    'cad/Ignored.hx': (
                        'class CadPrimitive {\n'
                        '  override public function geometry():Part return Part.box(1, 1, 1);\n'
                        '}\n'
                    ),
                    'machines/demo/tests/Fixture.hx': (
                        'class TestFixture {\n'
                        '  override public function geometry():Part return Part.box(1, 1, 1);\n'
                        '}\n'
                    ),
                    'machines/demo/DemoChecks.hx': (
                        'class CheckHelper {\n'
                        '  override public function geometry():Part return Part.box(1, 1, 1);\n'
                        '}\n'
                    ),
                },
            )
            kinds = MOD.classify(root)
            self.assertEqual(
                kinds,
                {
                    'machines/demo/Bought.hx:BoughtBolt': 'bought',
                    'machines/demo/Bought.hx:NotSuppliedFixture': 'bought',
                },
            )
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main([], root=root, baseline_path=baseline), 0)

    def test_inherits_procurement_and_prefers_same_file_parent(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            baseline = self._write_repo(
                root,
                {
                    'machines/a/Base.hx': (
                        'class BasePart {\n'
                        '  var p = Make("machined");\n'
                        '}\n'
                    ),
                    'machines/b/BoughtFamily.hx': (
                        'class BasePart {\n'
                        '  var p = Buy("vendor");\n'
                        '}\n'
                        'class ChildBought extends BasePart {\n'
                        '  override public function geometry():Part return Part.box(1, 1, 1);\n'
                        '}\n'
                    ),
                    'machines/c/CrossFileChild.hx': (
                        'class CrossChild extends machines.a.BasePart {\n'
                        '  override public function geometry():Part return Part.box(1, 1, 1);\n'
                        '}\n'
                    ),
                },
            )
            kinds = MOD.classify(root)
            self.assertEqual(kinds['machines/b/BoughtFamily.hx:ChildBought'], 'bought')
            self.assertEqual(kinds['machines/c/CrossFileChild.hx:CrossChild'], 'made')
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main([], root=root, baseline_path=baseline), 1)
            self.assertIn('machines/c/CrossFileChild.hx:CrossChild: made', buf.getvalue())

    def test_recipe_procurement_and_make_beats_buy(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            baseline = self._write_repo(
                root,
                {
                    'machines/demo/Parts.hx': (
                        'class RecipeBought {\n'
                        '  override public function geometry():Part return Part.box(1, 1, 1);\n'
                        '}\n'
                        'class RecipeDual {\n'
                        '  override public function geometry():Part return Part.box(1, 1, 1);\n'
                        '}\n'
                        'class InlineDual {\n'
                        '  var a = Buy("catalog");\n'
                        '  var b = Make("cnc");\n'
                        '  override public function geometry():Part return Part.box(1, 1, 1);\n'
                        '}\n'
                    ),
                    'machines/demo/Recipes.hx': (
                        'final r1 = new ComponentType("b", () -> new RecipeBought()).procured(Buy("s"));\n'
                        'final r2 = new ComponentType("d1", () -> new RecipeDual()).procured(Make("m"));\n'
                        'final r3 = new ComponentType("d2", () -> new RecipeDual()).procured(Buy("s"));\n'
                    ),
                },
            )
            kinds = MOD.classify(root)
            self.assertEqual(kinds['machines/demo/Parts.hx:RecipeBought'], 'bought')
            self.assertEqual(kinds['machines/demo/Parts.hx:RecipeDual'], 'made')
            self.assertEqual(kinds['machines/demo/Parts.hx:InlineDual'], 'made')
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main([], root=root, baseline_path=baseline), 1)

    def test_rejects_unmarked_part_and_handles_inheritance_cycle(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            baseline = self._write_repo(
                root,
                {
                    'machines/demo/Unmarked.hx': (
                        'class LoopA extends LoopB {\n'
                        '  override public function geometry():Part return Part.box(1, 1, 1);\n'
                        '}\n'
                        'class LoopB extends LoopA {}\n'
                    ),
                },
            )
            self.assertEqual(MOD.classify(root), {'machines/demo/Unmarked.hx:LoopA': 'unmarked'})
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main([], root=root, baseline_path=baseline), 1)
            self.assertIn('machines/demo/Unmarked.hx:LoopA: unmarked', buf.getvalue())

    def test_baseline_ratchet_list_and_write(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            files = {
                'machines/demo/PartA.hx': (
                    'class PartA {\n'
                    '  var p = Make("mill");\n'
                    '  override public function geometry():Part return Part.box(1, 1, 1);\n'
                    '}\n'
                ),
            }
            baseline = self._write_repo(
                root,
                files,
                {
                    'machines/demo/PartA.hx:PartA': 'made',
                    'machines/demo/Gone.hx:Gone': 'unmarked',
                },
            )
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(['--list'], root=root, baseline_path=baseline), 0)
            out = buf.getvalue()
            self.assertIn('made      machines/demo/PartA.hx:PartA', out)
            self.assertIn('1 classes left the list', out)

            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                self.assertEqual(MOD.main(['--write'], root=root, baseline_path=baseline), 0)
            self.assertEqual(json.loads(baseline.read_text(encoding='utf-8')), {'machines/demo/PartA.hx:PartA': 'made'})


if __name__ == '__main__':
    unittest.main()
