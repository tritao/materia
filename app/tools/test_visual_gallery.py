#!/usr/bin/env python3
"""Unit tests for app/tools/visual-gallery.py (gallery HTML generation, pixel diffing, and doc export)."""

import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

from PIL import Image

TOOL = Path(__file__).with_name("visual-gallery.py")
_spec = importlib.util.spec_from_file_location("visual_gallery", TOOL)
vg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(vg)


def write_capture(root: Path, color: tuple, theme: str = "light", finding: bool = False):
    jdir = root / "basicSceneEditing"
    jdir.mkdir(parents=True, exist_ok=True)
    img_path = jdir / "00-launch.png"
    Image.new("RGB", (160, 100), color).save(img_path)
    meta = {
        "journey": "basicSceneEditing",
        "step": "launch",
        "index": 0,
        "logicalWidth": 160,
        "logicalHeight": 100,
        "framebufferWidth": 160,
        "framebufferHeight": 100,
        "pixelScale": 1.0,
        "theme": theme,
        "videoTimeSeconds": 0.0,
        "findings": [{
            "rule": "text-overflow",
            "subject": 'text "Too long"',
            "place": "toolbar",
            "detail": "overflows by 12px",
            "bounds": {"x": 10, "y": 10, "width": 40, "height": 20},
        }] if finding else [],
        "widgets": [{
            "label": "Scene perspective GPU view",
            "role": "image",
            "interactive": False,
            "bounds": {"x": 20, "y": 10, "width": 120, "height": 80},
        }],
    }
    (jdir / "00-launch.json").write_text(json.dumps(meta), encoding="utf-8")
    manifest = {
        "version": 1,
        "theme": theme,
        "pixelScale": 1.0,
        "recordVideo": False,
        "fps": 30,
        "journeys": [{
            "name": "basicSceneEditing",
            "passed": True,
            "error": None,
            "durationMs": 42,
            "video": None,
            "steps": [{
                "index": 0,
                "name": "launch",
                "slug": "launch",
                "image": "basicSceneEditing/00-launch.png",
                "meta": "basicSceneEditing/00-launch.json",
                "width": 160,
                "height": 100,
                "findings": 1 if finding else 0,
                "videoTimeSeconds": 0.0,
            }],
        }],
    }
    (root / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")


class VisualGalleryTests(unittest.TestCase):
    def test_gallery_with_dark_and_baseline_diff(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            light = base / "light"
            dark = base / "dark"
            prev = base / "prev"
            write_capture(light, (240, 240, 240), theme="light", finding=True)
            write_capture(dark, (24, 26, 31), theme="dark")
            write_capture(prev, (200, 240, 240), theme="light")

            out_html = vg.write_gallery(light, dark_dir=dark, baseline_dir=prev)
            self.assertTrue(out_html.is_file())
            text = out_html.read_text(encoding="utf-8")
            self.assertIn("basicSceneEditing", text)
            self.assertIn("Workspace & Shell", text)
            self.assertIn("Onboarding & Editing", text)
            self.assertIn("text-overflow", text)
            self.assertIn("Pause at steps", text)
            self.assertIn("Playback speed", text)
            self.assertIn("playbackRate", text)
            self.assertTrue((light / "_diffs/basicSceneEditing/00-launch.png").is_file())

    def test_classify_journey_hierarchy(self):
        self.assertEqual(
            vg.classify_journey("hobberAndSketchJourney"),
            ("CAD & Mechanical", "Sketching", "Hobber & Sketch"),
        )
        self.assertEqual(
            vg.classify_journey("bimTerrainJourney"),
            ("Architecture & BIM", "Structure, Terrain & Interiors", "Site & Terrain"),
        )
        dom, sub, title = vg.classify_journey("bimCustomRoofTest")
        self.assertEqual((dom, sub, title), ("Architecture & BIM", "General", "BIM Custom Roof Test"))

    def test_manifest_taxonomy_overrides_fallback(self):
        with tempfile.TemporaryDirectory() as tmp:
            cap = Path(tmp) / "cap"
            write_capture(cap, (240, 240, 240), theme="light")
            manifest_path = cap / "manifest.json"
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            manifest["journeys"][0]["domain"] = "Custom Domain"
            manifest["journeys"][0]["subcategory"] = "Custom Group"
            manifest["journeys"][0]["title"] = "Custom Title"
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")

            data = vg.build_gallery_data(cap)
            j = data["journeys"][0]
            self.assertEqual((j["domain"], j["subcategory"], j["title"]),
                             ("Custom Domain", "Custom Group", "Custom Title"))

    def test_export_viewport_crop_shot(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            cap = base / "cap"
            write_capture(cap, (100, 150, 200))
            out_webp = base / "exported/viewport.webp"
            vg.export_one_shot(
                {"journey": "basicSceneEditing", "step": "launch", "crop": "viewport", "quality": 85},
                cap,
                out_webp,
            )
            self.assertTrue(out_webp.is_file())
            with Image.open(out_webp) as im:
                self.assertEqual(im.size, (120, 80))

    def test_export_rect_crop_shot(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            cap = base / "cap"
            write_capture(cap, (100, 150, 200))
            out_webp = base / "exported/rect.webp"
            vg.export_one_shot(
                {"journey": "basicSceneEditing", "step": "launch", "crop": {"rect": [10, 20, 80, 50]}, "quality": 85},
                cap,
                out_webp,
            )
            self.assertTrue(out_webp.is_file())
            with Image.open(out_webp) as im:
                self.assertEqual(im.size, (80, 50))


if __name__ == "__main__":
    unittest.main()
