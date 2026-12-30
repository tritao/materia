#!/usr/bin/env python3
"""Unit tests for app/tools/capture-example-previews.py (catalog parsing, headless batching, and shipped PNGs)."""

import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

from PIL import Image

TOOL = Path(__file__).with_name("capture-example-previews.py")
_spec = importlib.util.spec_from_file_location("capture_example_previews", TOOL)
cep = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cep)

LEGACY_STALE_FILENAMES = (
    "bench-mills.png",
    "cnc-router.png",
    "cobots.png",
    "foam-cutter.png",
    "gantry-picker.png",
    "gantry-welder.png",
    "machine-tending.png",
    "mill.png",
    "mobile-base.png",
    "mobile-welding.png",
    "overhead-arm.png",
    "picking-station.png",
    "press-brake.png",
    "printer.png",
    "robot-arm.png",
    "robot-screwdriving.png",
    "robot-welding.png",
    "sheet-router.png",
    "tending-controllers.png",
    "track-welder.png",
)


class CaptureExamplePreviewsTests(unittest.TestCase):
    def test_read_catalog_classifies_headless_and_gui_entries(self):
        examples = cep.read_catalog()
        self.assertGreater(len(examples), 0)
        headless = [ex for ex in examples if ex.headless]
        gui = [ex for ex in examples if not ex.headless]
        self.assertEqual(len(headless), 24, f"expected 24 DocumentProject/DesignFile entries, got {len(headless)}")
        self.assertEqual(len(gui), 9, f"expected 9 Project/Script/Worker* entries, got {len(gui)}")
        for ex in headless:
            self.assertIsNotNone(ex.source, f"headless example {ex.id} must record its source file")
            self.assertEqual(ex.arguments[0], "materia-mcp")
            self.assertEqual(ex.arguments[1], "previews")
        for ex in gui:
            self.assertNotEqual(ex.arguments[0], "materia-mcp")

    def test_shipped_headless_previews_exist_with_exact_size_and_no_legacy_aliases(self):
        headless = [ex for ex in cep.read_catalog() if ex.headless]
        for ex in headless:
            path = cep.PREVIEWS / f"{ex.id}.png"
            self.assertTrue(path.is_file(), f"missing shipped preview PNG: {path}")
            with Image.open(path) as img:
                self.assertEqual(img.format, "PNG", f"{path} must be a valid PNG")
                self.assertEqual(img.size, cep.SIZE, f"{path} expected size {cep.SIZE}, got {img.size}")

        for legacy in ("bench-mills.png", "cobots.png", "robot-welding.png",
                       "robot-screwdriving.png", "track-welder.png"):
            self.assertFalse((cep.PREVIEWS / legacy).exists(), f"stale legacy alias should be removed: {legacy}")

        for stale in LEGACY_STALE_FILENAMES:
            self.assertFalse((cep.PREVIEWS / stale).exists(), f"stale legacy preview should be removed: {stale}")

    def test_list_cli_succeeds_and_labels_modes(self):
        result = subprocess.run(
            [sys.executable, str(TOOL), "--list"],
            cwd=cep.ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("[headless]", result.stdout)
        self.assertIn("[gui", result.stdout)
        self.assertIn("machine-xyz-stage", result.stdout)
        self.assertIn("housing-two-storey-hip", result.stdout)
        self.assertIn("extrusion-frame", result.stdout)

    def test_build_headless_command_arguments(self):
        items = [
            ("machine-xyz-stage", cep.Example("machine-xyz-stage", "machine-xyz-stage", (), "a.hxon", True)),
            ("housing-t2", cep.Example("housing-t2", "housing-t2", (), "b.hxon", True)),
        ]
        cmd = cep.build_headless_command(
            items,
            backend="gpu",
            command=["/bin/materia-mcp"],
            root=Path("/repo"),
            out_dir=Path("/repo/out"),
            size=(500, 220),
        )
        self.assertEqual(
            cmd,
            [
                "/bin/materia-mcp",
                "previews",
                "--out-dir", "/repo/out",
                "--only", "machine-xyz-stage,housing-t2",
                "--width", "500",
                "--height", "220",
                "--backend", "gpu",
                "--root", "/repo",
            ],
        )

    def test_parse_previews_json_skips_build_output_prefix(self):
        raw = "\n".join([
            "Building tools/mcp...",
            "Compiled 12 units in 0.4s",
            json.dumps({"outDir": "/tmp/out", "count": 1, "rendered": [{"id": "machine-xyz-stage"}]}),
        ])
        payload = cep.parse_previews_json(raw)
        self.assertEqual(payload["count"], 1)
        self.assertEqual(payload["rendered"][0]["id"], "machine-xyz-stage")

    def test_capture_headless_batch_strips_display_and_handles_aliasing(self):
        with tempfile.TemporaryDirectory() as tmp:
            previews_dir = Path(tmp) / "previews"
            previews_dir.mkdir()
            rendered_png = previews_dir / "machine-xyz-stage.png"
            Image.new("RGB", (500, 220), (20, 40, 60)).save(rendered_png)
            captured_call = {}

            def fake_run(cmd, cwd, env, stdin, stdout, stderr, text, timeout):
                captured_call["cmd"] = cmd
                captured_call["env"] = env
                payload = {
                    "outDir": str(previews_dir),
                    "count": 1,
                    "rendered": [{
                        "id": "machine-xyz-stage",
                        "source": "machines/xyz-stage/materia.project.hxon",
                        "outputPath": str(rendered_png),
                        "width": 500,
                        "height": 220,
                        "byteSize": rendered_png.stat().st_size,
                    }],
                }
                return subprocess.CompletedProcess(cmd, 0, stdout=json.dumps(payload), stderr="")

            items = [("custom-alias", cep.Example("machine-xyz-stage", "custom-alias", (), "x.hxon", True))]
            with mock.patch.object(cep, "PREVIEWS", previews_dir), \
                    mock.patch.dict(cep.os.environ, {"DISPLAY": ":0", "WAYLAND_DISPLAY": "wayland-0"}), \
                    mock.patch.object(cep.subprocess, "run", side_effect=fake_run):
                outcomes = cep.capture_headless_batch(items, backend="gpu", timeout=30, command=["materia-mcp"])

            self.assertNotIn("DISPLAY", captured_call["env"])
            self.assertNotIn("WAYLAND_DISPLAY", captured_call["env"])
            self.assertIn("--backend", captured_call["cmd"])
            self.assertIn("gpu", captured_call["cmd"])
            self.assertEqual(len(outcomes), 1)
            self.assertEqual(outcomes[0].status, "captured")
            self.assertEqual(outcomes[0].name, "custom-alias")
            self.assertTrue((previews_dir / "custom-alias.png").is_file())

    def test_headless_only_does_not_require_xvfb_or_built_app(self):
        with tempfile.TemporaryDirectory() as tmp:
            previews_dir = Path(tmp) / "previews"
            previews_dir.mkdir()
            work_dir = Path(tmp) / "work"
            fake_examples = [
                cep.Example("extrusion-frame", "extrusion-frame", ("--project=foo",), "foo.hxon", False),
                cep.Example("machine-xyz-stage", "machine-xyz-stage",
                            ("materia-mcp", "previews", "--only", "machine-xyz-stage"), "xyz.hxon", True),
            ]
            with mock.patch.object(cep, "PREVIEWS", previews_dir), \
                    mock.patch.object(cep, "WORK", work_dir), \
                    mock.patch.object(cep, "BUILT_APP", Path(tmp) / "missing-app"), \
                    mock.patch.object(cep, "read_catalog", return_value=fake_examples), \
                    mock.patch.object(cep.shutil, "which", return_value=None), \
                    mock.patch.object(cep, "capture_headless_batch",
                                      return_value=[cep.Outcome("machine-xyz-stage", "captured", "ok", 1.0)]) as batch, \
                    mock.patch.object(sys, "argv", ["capture-example-previews.py", "--headless-only", "--backend", "gpu"]):
                code = cep.main()

            self.assertEqual(code, 0)
            batch.assert_called_once()
            passed_items, passed_backend, _ = batch.call_args.args
            self.assertEqual([name for name, _ in passed_items], ["machine-xyz-stage"])
            self.assertEqual(passed_backend, "gpu")


if __name__ == "__main__":
    unittest.main()
