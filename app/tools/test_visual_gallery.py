#!/usr/bin/env python3
"""Materia integration tests for the app/tools/visual-gallery.py shim and visual-gallery.json config.

Generic engine unit tests live in haxeon/tools/test_visual_gallery.py.
"""

import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[2]
TOOL = Path(__file__).with_name("visual-gallery.py")
_spec = importlib.util.spec_from_file_location("materia_visual_gallery", TOOL)
vg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(vg)


def _write_minimal_capture(root: Path, journey_name: str = "basicSceneEditing", theme: str = "light"):
    jdir = root / journey_name
    jdir.mkdir(parents=True, exist_ok=True)
    Image.new("RGB", (160, 100), (240, 240, 240)).save(jdir / "00-launch.png")
    meta = {
        "journey": journey_name,
        "step": "launch",
        "index": 0,
        "logicalWidth": 160,
        "logicalHeight": 100,
        "pixelScale": 1.0,
        "theme": theme,
        "findings": [],
        "widgets": [],
    }
    (jdir / "00-launch.json").write_text(json.dumps(meta), encoding="utf-8")
    manifest = {
        "version": 1,
        "theme": theme,
        "pixelScale": 1.0,
        "recordVideo": False,
        "fps": 30,
        "journeys": [{
            "name": journey_name,
            "passed": True,
            "durationMs": 10,
            "steps": [{
                "index": 0,
                "name": "launch",
                "slug": "launch",
                "image": f"{journey_name}/00-launch.png",
                "meta": f"{journey_name}/00-launch.json",
                "width": 160,
                "height": 100,
                "findings": 0,
                "videoTimeSeconds": 0.0,
            }],
        }],
    }
    (root / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")


class MateriaVisualGalleryConfigTests(unittest.TestCase):
    def test_paths_and_r2_defaults(self):
        self.assertEqual(vg.ROOT, REPO_ROOT)
        self.assertEqual(vg.USABILITY_PROJECT, REPO_ROOT / "app/tests/usability/haxeon.toml")
        self.assertEqual(vg.DEFAULT_OUT, REPO_ROOT / "app/build/usability-visual")
        self.assertEqual(vg.DEFAULT_TTS_CACHE, REPO_ROOT / "app/build/tts-cache")
        self.assertEqual(vg.DEFAULT_DOCS_MANIFEST, REPO_ROOT / "docs/shots.json")
        self.assertEqual(vg.DEFAULT_R2_BUCKET, "materia-media")
        self.assertEqual(vg.DEFAULT_R2_PUBLIC_URL, "https://materia-docs.joao-9f7.workers.dev")

    def test_taxonomy_classification(self):
        self.assertEqual(
            vg.classify_journey("hobberAndSketchJourney"),
            ("CAD & Mechanical", "Sketching", "Hobber & Sketch"),
        )
        self.assertEqual(
            vg.classify_journey("bimTerrainJourney"),
            ("Architecture & BIM", "Structure, Terrain & Interiors", "Site & Terrain"),
        )
        self.assertEqual(
            vg.classify_journey("bimCustomRoofTest"),
            ("Architecture & BIM", "General", "BIM Custom Roof Test"),
        )

    def test_flagship_and_qa_sets(self):
        self.assertIn("basicSceneEditing", vg.FLAGSHIP_JOURNEYS)
        self.assertIn("cadFirstPartFromScratch", vg.FLAGSHIP_JOURNEYS)
        self.assertIn("roboticsTendingVisionJourney", vg.FLAGSHIP_JOURNEYS)
        self.assertEqual(len(vg.FLAGSHIP_JOURNEYS), 12)
        self.assertIn("responsiveShellWidths", vg.QA_JOURNEYS)
        self.assertEqual(len(vg.QA_JOURNEYS), 11)
        self.assertEqual(vg.resolve_flagship_journeys({"journeys": [{"name": "basicSceneEditing"}]}),
                         set(vg.FLAGSHIP_JOURNEYS))

    def test_gallery_branding_and_ordering(self):
        with tempfile.TemporaryDirectory() as tmp:
            cap = Path(tmp) / "cap"
            _write_minimal_capture(cap, "basicSceneEditing")
            out_html = vg.write_gallery(cap)
            text = out_html.read_text(encoding="utf-8")
            self.assertIn("<title>Materia Visual Usability Gallery</title>", text)
            self.assertIn("<h1>Materia Usability Gallery</h1>", text)
            self.assertIn("Workspace & Shell", text)
            self.assertIn("Onboarding & Editing", text)

            manifest_path = cap / "manifest.json"
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            base_j = manifest["journeys"][0]
            manifest["journeys"] = [
                {**base_j, "name": "sketchPreservation"},
                {**base_j, "name": "cadFirstPartFromScratch"},
                {**base_j, "name": "errorStatusBar"},
                {**base_j, "name": "startPageDiscovery"},
            ]
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
            data = vg.build_gallery_data(cap)
            self.assertEqual(
                [j["name"] for j in data["journeys"]],
                ["startPageDiscovery", "errorStatusBar", "cadFirstPartFromScratch", "sketchPreservation"],
            )

    def test_lab_gallery_branding(self):
        with tempfile.TemporaryDirectory() as tmp:
            cap = Path(tmp) / "lab"
            cap.mkdir(parents=True, exist_ok=True)
            manifest = {
                "version": 1,
                "kind": "component-lab",
                "logicalWidth": 160,
                "logicalHeight": 100,
                "stories": [],
            }
            (cap / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
            out_html = vg.write_lab_gallery(cap)
            self.assertIn("Materia Component Lab Golden Gallery", out_html.read_text(encoding="utf-8"))

    def test_docs_manifest_check(self):
        result = vg.check_docs_manifest(REPO_ROOT / "docs/shots.json", output_root=REPO_ROOT, only_kind="shot")
        self.assertEqual(result["errors"], [])
        self.assertGreater(result["checkedItems"], 0)


if __name__ == "__main__":
    unittest.main()
