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

    def test_gallery_orders_subcategories_and_journeys_by_progression(self):
        with tempfile.TemporaryDirectory() as tmp:
            cap = Path(tmp) / "cap"
            write_capture(cap, (240, 240, 240), theme="light")
            manifest_path = cap / "manifest.json"
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            base_j = manifest["journeys"][0]
            # Put journeys in deliberately scrambled test-execution order
            scrambled = [
                ("sketchPreservation", "CAD & Mechanical", "Sketching", "Sketch Preservation"),
                ("cadPartBrokenReference", "CAD & Mechanical", "Parametric Modeling", "Broken Reference Recovery"),
                ("cadFirstPartFromScratch", "CAD & Mechanical", "Parametric Modeling", "First Part from Scratch"),
                ("errorStatusBar", "Workspace & Shell", "Settings & Input", "Error Status Bar"),
                ("editorSettingsAndShortcuts", "Workspace & Shell", "Settings & Input", "Settings & Shortcuts"),
                ("startPageDiscovery", "Workspace & Shell", "Onboarding & Editing", "Start Page & Templates"),
            ]
            manifest["journeys"] = [
                {**base_j, "name": n, "domain": d, "subcategory": s, "title": t}
                for n, d, s, t in scrambled
            ]
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")

            data = vg.build_gallery_data(cap)
            ordered_names = [j["name"] for j in data["journeys"]]
            self.assertEqual(ordered_names, [
                "startPageDiscovery",
                "editorSettingsAndShortcuts",
                "errorStatusBar",
                "cadFirstPartFromScratch",
                "cadPartBrokenReference",
                "sketchPreservation",
            ])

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

    def test_component_lab_gallery_generation(self):
        with tempfile.TemporaryDirectory() as tmp:
            cap = Path(tmp) / "lab"
            cap.mkdir(parents=True, exist_ok=True)
            for variant, size in [("light-1x", (160, 100)), ("dark-1x", (160, 100)),
                                  ("light-2x", (320, 200)), ("dark-2x", (320, 200))]:
                vdir = cap / variant
                vdir.mkdir(exist_ok=True)
                Image.new("RGB", size, (40, 60, 80)).save(vdir / "buttons.png")
            manifest = {
                "version": 1,
                "kind": "component-lab",
                "logicalWidth": 160,
                "logicalHeight": 100,
                "variants": [
                    {"id": "light-1x", "label": "Light 1x", "theme": "light", "scale": 1.0},
                    {"id": "dark-1x", "label": "Dark 1x", "theme": "dark", "scale": 1.0},
                    {"id": "light-2x", "label": "Light 2x", "theme": "light", "scale": 2.0},
                    {"id": "dark-2x", "label": "Dark 2x", "theme": "dark", "scale": 2.0},
                ],
                "stories": [{
                    "id": "buttons",
                    "title": "Buttons & Actions",
                    "group": "Controls",
                    "description": "Primary, secondary, and disabled <buttons>.",
                    "shots": [
                        {"variant": "light-1x", "image": "light-1x/buttons.png", "width": 160, "height": 100},
                        {"variant": "dark-1x", "image": "dark-1x/buttons.png", "width": 160, "height": 100},
                        {"variant": "light-2x", "image": "light-2x/buttons.png", "width": 320, "height": 200},
                        {"variant": "dark-2x", "image": "dark-2x/buttons.png", "width": 320, "height": 200},
                    ],
                }],
            }
            (cap / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")

            out_html = vg.write_gallery(cap)
            self.assertEqual(out_html, cap / "index.html")
            self.assertTrue(out_html.is_file())
            text = out_html.read_text(encoding="utf-8")
            self.assertIn("Materia Component Lab Golden Gallery", text)
            self.assertIn("Buttons &amp; Actions", text)
            self.assertIn("&lt;buttons&gt;", text)
            self.assertIn('data-1x="light-1x/buttons.png"', text)
            self.assertIn('data-2x="dark-2x/buttons.png"', text)
            self.assertIn("id=\"scale2\"", text)
            self.assertIn("id=\"lightbox\"", text)

            direct_html = vg.write_lab_gallery(cap)
            self.assertEqual(direct_html.read_text(encoding="utf-8"), text)


if __name__ == "__main__":
    unittest.main()
