#!/usr/bin/env python3
"""Run headless GPU usability captures (screenshots + videos), build a static HTML review gallery,
and export curated visual documentation shots and clips.

Examples:
  # Run selected journeys with screenshots + smooth MP4 videos and openable HTML gallery:
  python3 app/tools/visual-gallery.py run --video --only startPageDiscovery,basicSceneEditing,bimBeginnerWorkflow

  # Run both light and dark themes and link them side-by-side in one gallery:
  python3 app/tools/visual-gallery.py run --video --both-themes --only startPageDiscovery,bimBeginnerWorkflow

  # Rebuild the HTML gallery from an existing capture directory (with optional baseline pixel diff):
  python3 app/tools/visual-gallery.py gallery app/build/usability-visual --baseline app/build/usability-visual-prev

  # Export curated visual documentation shots and trimmed looping clips from docs/shots.json:
  python3 app/tools/visual-gallery.py export-docs --manifest docs/shots.json --capture-dir app/build/usability-visual
"""

import argparse
import hashlib
import html
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import math
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import wave

ROOT = Path(__file__).resolve().parents[2]
HAXEON = ROOT / "haxeon/scripts/haxeon"
USABILITY_PROJECT = ROOT / "app/tests/usability/haxeon.toml"
DEFAULT_OUT = ROOT / "app/build/usability-visual"
DEFAULT_TTS_CACHE = ROOT / "app/build/tts-cache"
NARRATION_BREATH_SECONDS = 0.45

QA_JOURNEYS = frozenset({
    "tabUnification",
    "reopenClosedPanels",
    "errorStatusBar",
    "keyboardAndEscape",
    "responsiveShellWidths",
    "minimalWidth600",
    "cadSketchAndFeatureKeyboard",
    "cadPartBrokenReference",
    "cadNewPartAndDeleteFeature",
    "bimAndTelemetryBasics",
    "previewAvailabilityAndTelemetry",
})


import re

DOMAIN_ORDER = [
    "Workspace & Shell",
    "CAD & Mechanical",
    "Architecture & BIM",
    "Manufacturing & CNC",
    "Robotics & Vision",
]

SUBCATEGORY_ORDER = {
    "Workspace & Shell": ["Onboarding & Editing", "Layout & Chrome", "Settings & Input"],
    "CAD & Mechanical": ["Parametric Modeling", "Sketching", "Sheet Metal & Assemblies"],
    "Architecture & BIM": ["Core Workflow & Plan", "Structure, Terrain & Interiors", "Phasing & Deliverables"],
    "Manufacturing & CNC": ["Printing, CNC & Control", "Code, Materials & Cutting"],
    "Robotics & Vision": ["Sensors & Automation"],
}

JOURNEY_CATALOG = {
    # Workspace & Shell
    "startPageDiscovery": ("Workspace & Shell", "Onboarding & Editing", "Start Page & Templates"),
    "basicSceneEditing": ("Workspace & Shell", "Onboarding & Editing", "Basic Scene Editing"),
    "hierarchySearchAndVisibility": ("Workspace & Shell", "Onboarding & Editing", "Hierarchy, Search & Visibility"),
    "designSimulateLoop": ("Workspace & Shell", "Onboarding & Editing", "Design & Simulate Loop"),
    "tabUnification": ("Workspace & Shell", "Layout & Chrome", "Tab Unification"),
    "reopenClosedPanels": ("Workspace & Shell", "Layout & Chrome", "Reopen Closed Panels"),
    "responsiveShellWidths": ("Workspace & Shell", "Layout & Chrome", "Responsive Shell Widths"),
    "minimalWidth600": ("Workspace & Shell", "Layout & Chrome", "Minimal Width (600px)"),
    "editorSettingsAndShortcuts": ("Workspace & Shell", "Settings & Input", "Settings & Shortcuts"),
    "extensionsManagerJourney": ("Workspace & Shell", "Settings & Input", "Extensions Manager"),
    "keyboardAndEscape": ("Workspace & Shell", "Settings & Input", "Keyboard & Escape"),
    "errorStatusBar": ("Workspace & Shell", "Settings & Input", "Error Status Bar"),
    # CAD & Mechanical
    "cadFirstPartFromScratch": ("CAD & Mechanical", "Parametric Modeling", "First Part from Scratch"),
    "cadNewPartAndDeleteFeature": ("CAD & Mechanical", "Parametric Modeling", "New Part & Delete Feature"),
    "cadPartInspectAndEdit": ("CAD & Mechanical", "Parametric Modeling", "Part Inspect & Edit"),
    "cadPartHistoryAndRecovery": ("CAD & Mechanical", "Parametric Modeling", "Part History & Recovery"),
    "cadPartBrokenReference": ("CAD & Mechanical", "Parametric Modeling", "Broken Reference Recovery"),
    "sketchPreservation": ("CAD & Mechanical", "Sketching", "Sketch Preservation"),
    "cadSketchAndFeatureKeyboard": ("CAD & Mechanical", "Sketching", "Sketch & Feature Keyboard"),
    "hobberAndSketchJourney": ("CAD & Mechanical", "Sketching", "Hobber & Sketch"),
    "cadMultiPartAssemblyAuthoring": ("CAD & Mechanical", "Sheet Metal & Assemblies", "Multi-Part Assembly Authoring"),
    "sheetMetalAndAssemblyJourney": ("CAD & Mechanical", "Sheet Metal & Assemblies", "Sheet Metal & Assembly"),
    # Architecture & BIM
    "bimBeginnerWorkflow": ("Architecture & BIM", "Core Workflow & Plan", "Beginner Floor Plan"),
    "bimOpeningsJourney": ("Architecture & BIM", "Core Workflow & Plan", "Doors, Windows & Openings"),
    "bimAndTelemetryBasics": ("Architecture & BIM", "Core Workflow & Plan", "BIM & Telemetry Basics"),
    "bimTerrainJourney": ("Architecture & BIM", "Structure, Terrain & Interiors", "Site & Terrain"),
    "bimStructureWorkflow": ("Architecture & BIM", "Structure, Terrain & Interiors", "Structural Framing"),
    "bimLgsJourney": ("Architecture & BIM", "Structure, Terrain & Interiors", "Light-Gauge Steel (LGS)"),
    "bimCabinetryJourney": ("Architecture & BIM", "Structure, Terrain & Interiors", "Cabinetry & Interiors"),
    "bimRenovationJourney": ("Architecture & BIM", "Phasing & Deliverables", "Renovation Phasing"),
    "bimDeliverablesJourney": ("Architecture & BIM", "Phasing & Deliverables", "Sheets & Deliverables"),
    # Manufacturing & CNC
    "printingCncExtrusionJourney": ("Manufacturing & CNC", "Printing, CNC & Control", "Printing, CNC & Extrusion"),
    "machineControlAndCnc": ("Manufacturing & CNC", "Printing, CNC & Control", "Machine Control & CNC"),
    "previewAvailabilityAndTelemetry": ("Manufacturing & CNC", "Printing, CNC & Control", "Preview & Telemetry"),
    "extrusionsAndCuttingPlan": ("Manufacturing & CNC", "Code, Materials & Cutting", "Extrusions & Cutting Plan"),
    "codeTabsAndMaterials": ("Manufacturing & CNC", "Code, Materials & Cutting", "Code Tabs & Materials"),
    # Robotics & Vision
    "sensorsAndInspectionCamera": ("Robotics & Vision", "Sensors & Automation", "Sensors & Inspection Camera"),
    "roboticsTendingVisionJourney": ("Robotics & Vision", "Sensors & Automation", "Robotics Tending & Vision"),
    "roboticsMissionJourney": ("Robotics & Vision", "Sensors & Automation", "Robotics Mission Planning"),
}

JOURNEY_ORDER = {name: idx for idx, name in enumerate(JOURNEY_CATALOG.keys())}


def humanize_journey_name(journey_name: str) -> str:
    spaced = re.sub(r"([a-z0-9])([A-Z])", r"\1 \2", journey_name)
    spaced = re.sub(r"\b(Bim|Cad|Cnc|Lgs)\b", lambda m: m.group(1).upper(), spaced, flags=re.IGNORECASE)
    return spaced[:1].upper() + spaced[1:] if spaced else journey_name


def classify_journey(journey_name: str):
    if journey_name in JOURNEY_CATALOG:
        return JOURNEY_CATALOG[journey_name]
    lower = journey_name.lower()
    if lower.startswith("bim"):
        domain = "Architecture & BIM"
    elif lower.startswith("cad") or "sketch" in lower or "sheetmetal" in lower or "hobber" in lower:
        domain = "CAD & Mechanical"
    elif "robot" in lower or "vision" in lower or "sensor" in lower:
        domain = "Robotics & Vision"
    elif "machine" in lower or "print" in lower or "cnc" in lower or "preview" in lower or "extrusion" in lower or "code" in lower or "cutting" in lower:
        domain = "Manufacturing & CNC"
    else:
        domain = "Workspace & Shell"
    return (domain, "General", humanize_journey_name(journey_name))


def domain_of(journey_name: str) -> str:
    return classify_journey(journey_name)[0]


def load_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def compute_diff(current_png: Path, baseline_png: Path, diff_out: Path):
    """Computes pixel diff percentage and writes a highlighted diff PNG if Pillow is available."""
    try:
        from PIL import Image, ImageChops
    except ImportError:
        return None
    if not current_png.is_file() or not baseline_png.is_file():
        return None
    with Image.open(current_png) as cur_img, Image.open(baseline_png) as base_img:
        cur = cur_img.convert("RGB")
        base = base_img.convert("RGB")
        if cur.size != base.size:
            return {"percent": 100.0, "sizeMismatch": True, "diffImage": None}
        diff = ImageChops.difference(cur, base)
        # Highlight any pixel whose RGB delta exceeds a small anti-aliasing threshold.
        gray = diff.convert("L")
        mask = gray.point(lambda v: 255 if v > 6 else 0)
        hist = mask.histogram()
        changed = hist[255] if len(hist) > 255 else 0
        total = cur.width * cur.height
        pct = round(100.0 * changed / max(1, total), 3)
        if changed > 0:
            overlay = cur.copy()
            red = Image.new("RGB", cur.size, (239, 68, 68))
            overlay.paste(red, mask=mask.point(lambda v: 180 if v else 0))
            diff_out.parent.mkdir(parents=True, exist_ok=True)
            overlay.save(diff_out, optimize=True)
            return {"percent": pct, "sizeMismatch": False, "diffImage": diff_out}
        return {"percent": 0.0, "sizeMismatch": False, "diffImage": None}


def build_gallery_data(capture_dir: Path, dark_dir: Path = None, baseline_dir: Path = None):
    manifest_path = capture_dir / "manifest.json"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"No manifest.json in {capture_dir}")
    manifest = load_json(manifest_path)

    dark_steps = {}
    dark_step_times = {}
    dark_narrated_step_times = {}
    dark_videos = {}
    dark_captions = {}
    dark_narrated_videos = {}
    dark_narrated_captions = {}
    dark_cues = {}
    dark_narrated_cues = {}
    if dark_dir and (dark_dir / "manifest.json").is_file():
        dark_manifest = load_json(dark_dir / "manifest.json")
        rel_dark = os.path.relpath(dark_dir, capture_dir).replace("\\", "/")
        for journey in dark_manifest.get("journeys", []):
            jname = journey["name"]
            if journey.get("video"):
                dark_videos[jname] = f"{rel_dark}/{journey['video']}"
            if journey.get("captions"):
                dark_captions[jname] = f"{rel_dark}/{journey['captions']}"
                dark_cues[jname] = parse_vtt(dark_dir / journey["captions"])
            if journey.get("narratedVideo"):
                dark_narrated_videos[jname] = f"{rel_dark}/{journey['narratedVideo']}"
            if journey.get("narratedCaptions"):
                dark_narrated_captions[jname] = f"{rel_dark}/{journey['narratedCaptions']}"
                dark_narrated_cues[jname] = parse_vtt(dark_dir / journey["narratedCaptions"])
            for step in journey.get("steps", []):
                dark_steps[(jname, step["name"])] = f"{rel_dark}/{step['image']}"
                if "videoTimeSeconds" in step:
                    dark_step_times[(jname, step["name"])] = step["videoTimeSeconds"]
                if "narratedVideoTimeSeconds" in step:
                    dark_narrated_step_times[(jname, step["name"])] = step["narratedVideoTimeSeconds"]

    baseline_steps = {}
    if baseline_dir and (baseline_dir / "manifest.json").is_file():
        base_manifest = load_json(baseline_dir / "manifest.json")
        rel_base = os.path.relpath(baseline_dir, capture_dir).replace("\\", "/")
        for journey in base_manifest.get("journeys", []):
            jname = journey["name"]
            for step in journey.get("steps", []):
                baseline_steps[(jname, step["name"])] = (baseline_dir / step["image"], f"{rel_base}/{step['image']}")

    enriched_journeys = []
    for journey in manifest.get("journeys", []):
        jname = journey["name"]
        fallback_domain, fallback_subcat, fallback_title = classify_journey(jname)
        domain = journey.get("domain") or fallback_domain
        subcategory = journey.get("subcategory") or fallback_subcat
        title = journey.get("title") or fallback_title
        tier = journey.get("tier") or ("qa" if jname in QA_JOURNEYS else "walkthrough")
        enriched_steps = []
        total_findings = 0
        max_diff = 0.0
        for step in journey.get("steps", []):
            meta_file = capture_dir / step["meta"]
            meta = load_json(meta_file) if meta_file.is_file() else {}
            findings = meta.get("findings", [])
            widgets = meta.get("widgets", [])
            total_findings += len(findings)

            diff_info = None
            base_entry = baseline_steps.get((jname, step["name"]))
            if base_entry is not None:
                base_abs, base_rel = base_entry
                diff_rel = f"_diffs/{jname}/{step['index']:02d}-{step['slug']}.png"
                computed = compute_diff(capture_dir / step["image"], base_abs, capture_dir / diff_rel)
                if computed is not None:
                    max_diff = max(max_diff, computed["percent"])
                    diff_info = {
                        "baselineImage": base_rel,
                        "diffImage": diff_rel if computed["diffImage"] else None,
                        "percent": computed["percent"],
                        "sizeMismatch": computed["sizeMismatch"],
                    }

            enriched_steps.append({
                "index": step["index"],
                "name": step["name"],
                "slug": step["slug"],
                "image": step["image"],
                "darkImage": dark_steps.get((jname, step["name"])),
                "width": step["width"],
                "height": step["height"],
                "logicalWidth": meta.get("logicalWidth", step["width"]),
                "logicalHeight": meta.get("logicalHeight", step["height"]),
                "pixelScale": meta.get("pixelScale", manifest.get("pixelScale", 1.0)),
                "videoTimeSeconds": step.get("videoTimeSeconds", 0.0),
                "narratedVideoTimeSeconds": step.get("narratedVideoTimeSeconds"),
                "darkVideoTimeSeconds": dark_step_times.get((jname, step["name"])),
                "darkNarratedVideoTimeSeconds": dark_narrated_step_times.get((jname, step["name"])),
                "inVideo": step.get("inVideo"),
                "findings": findings,
                "widgets": widgets,
                "diff": diff_info,
            })

        max_logical_w = max((s["logicalWidth"] for s in enriched_steps), default=0)
        for s in enriched_steps:
            if s["inVideo"] is None:
                is_secondary_resize = (
                    tier == "walkthrough"
                    and max_logical_w >= 1200
                    and s["logicalWidth"] < max_logical_w
                    and bool(re.search(r"\s+at\s+\d+x\d+$", s["name"]))
                )
                s["inVideo"] = not is_secondary_resize
            else:
                s["inVideo"] = bool(s["inVideo"])

        cover_step = None
        if enriched_steps:
            wide_steps = [s for s in enriched_steps if s["logicalWidth"] >= 1000]
            pool = wide_steps if wide_steps else enriched_steps
            if jname == "startPageDiscovery" or len(pool) <= 2:
                cover_step = pool[0]
            else:
                cover_step = pool[len(pool) // 2]

        cues = parse_vtt(capture_dir / journey["captions"]) if journey.get("captions") else []
        narrated_cues = (
            parse_vtt(capture_dir / journey["narratedCaptions"]) if journey.get("narratedCaptions") else []
        )

        enriched_journeys.append({
            "name": jname,
            "title": title,
            "domain": domain,
            "subcategory": subcategory,
            "tier": tier,
            "passed": journey.get("passed", True),
            "error": journey.get("error"),
            "durationMs": journey.get("durationMs", 0),
            "video": journey.get("video"),
            "captions": journey.get("captions"),
            "cues": cues,
            "narratedVideo": journey.get("narratedVideo"),
            "narratedCaptions": journey.get("narratedCaptions"),
            "narratedCues": narrated_cues,
            "darkVideo": dark_videos.get(jname),
            "darkCaptions": dark_captions.get(jname),
            "darkCues": dark_cues.get(jname, []),
            "darkNarratedVideo": dark_narrated_videos.get(jname),
            "darkNarratedCaptions": dark_narrated_captions.get(jname),
            "darkNarratedCues": dark_narrated_cues.get(jname, []),
            "coverImage": cover_step["image"] if cover_step else None,
            "coverDarkImage": cover_step["darkImage"] if cover_step else None,
            "findingCount": total_findings,
            "maxDiffPercent": round(max_diff, 3),
            "steps": enriched_steps,
        })

    present_domains = {j["domain"] for j in enriched_journeys}
    ordered_domains = [d for d in DOMAIN_ORDER if d in present_domains]
    for j in enriched_journeys:
        if j["domain"] not in ordered_domains:
            ordered_domains.append(j["domain"])

    domain_rank = {d: idx for idx, d in enumerate(ordered_domains)}

    def journey_sort_key(item):
        idx, j = item
        dom = j["domain"]
        sub_list = SUBCATEGORY_ORDER.get(dom, [])
        sub_rank = sub_list.index(j["subcategory"]) if j["subcategory"] in sub_list else len(sub_list)
        j_rank = JOURNEY_ORDER.get(j["name"], len(JOURNEY_ORDER))
        return (domain_rank.get(dom, len(ordered_domains)), sub_rank, j_rank, idx)

    enriched_journeys = [j for _, j in sorted(enumerate(enriched_journeys), key=journey_sort_key)]

    return {
        "theme": manifest.get("theme", "light"),
        "pixelScale": manifest.get("pixelScale", 1.0),
        "fps": manifest.get("fps", 30),
        "hasDark": bool(dark_steps or dark_videos),
        "hasBaseline": bool(baseline_steps),
        "domains": ordered_domains,
        "journeys": enriched_journeys,
    }


HTML_TEMPLATE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Materia Visual Usability Gallery</title>
<style>
  :root {
    --bg: #0d1016; --panel: #141821; --panel-2: #181d28; --card: #1b2130; --card-hover: #21283a;
    --border: #273044; --border-strong: #36425d;
    --text: #e8edf6; --muted: #93a0b8; --subtle: #6e7b94;
    --accent: #4f8cff; --accent-soft: rgba(79,140,255,0.14);
    --ok: #22c55e; --warn: #f59e0b; --err: #ef4444;
    --header-h: 56px; --sidebar-w: 292px;
  }
  * { box-sizing: border-box; }
  html, body { height: 100%; margin: 0; }
  body {
    font-family: system-ui, -apple-system, Segoe UI, Roboto, sans-serif;
    background: var(--bg); color: var(--text);
    display: flex; flex-direction: column; overflow: hidden;
  }

  /* Header */
  header {
    height: var(--header-h); flex-shrink: 0; z-index: 30;
    background: rgba(16,20,28,0.96); backdrop-filter: blur(8px);
    border-bottom: 1px solid var(--border);
    padding: 0 16px; display: flex; gap: 12px; align-items: center;
  }
  .brand { display: flex; align-items: center; gap: 10px; cursor: pointer; user-select: none; }
  .brand-dot { width: 9px; height: 9px; border-radius: 50%; background: var(--accent); box-shadow: 0 0 10px rgba(79,140,255,0.7); }
  header h1 { margin: 0; font-size: 15px; font-weight: 600; letter-spacing: 0.01em; white-space: nowrap; }
  .stats { display: flex; gap: 8px; align-items: center; overflow: hidden; }
  .pill {
    background: var(--card); border: 1px solid var(--border); border-radius: 999px;
    padding: 2px 9px; font-size: 11.5px; color: var(--muted); white-space: nowrap;
  }
  .pill.ok { border-color: rgba(34,197,94,0.38); color: #86efac; background: rgba(34,197,94,0.08); }
  .pill.err { border-color: rgba(239,68,68,0.48); color: #fca5a5; background: rgba(239,68,68,0.10); }
  .pill.warn { border-color: rgba(245,158,11,0.48); color: #fcd34d; background: rgba(245,158,11,0.09); }
  .pill.accent { border-color: rgba(79,140,255,0.45); color: #93c5fd; background: var(--accent-soft); }
  .controls { display: flex; gap: 8px; margin-left: auto; align-items: center; }
  input, button {
    background: var(--card); color: var(--text); border: 1px solid var(--border);
    border-radius: 7px; padding: 6px 10px; font-size: 12.5px; font-family: inherit;
  }
  input[type="search"] { width: 230px; }
  input[type="search"]:focus { outline: none; border-color: var(--accent); }
  button { cursor: pointer; transition: border-color 0.12s ease, background 0.12s ease; }
  button:hover { border-color: var(--accent); }
  button.active { background: var(--accent); border-color: var(--accent); color: #fff; }
  button:disabled { opacity: 0.4; cursor: default; }
  button:disabled:hover { border-color: var(--border); }
  .mobile-menu-btn { display: none; }

  /* App Shell */
  .shell { flex: 1; min-height: 0; display: flex; }

  /* Left Hierarchy Sidebar */
  .nav-tree {
    width: var(--sidebar-w); flex-shrink: 0;
    background: var(--panel); border-right: 1px solid var(--border);
    display: flex; flex-direction: column; min-height: 0;
  }
  .nav-scroll { flex: 1; overflow-y: auto; padding: 10px 8px 24px; }
  .nav-overview {
    width: 100%; text-align: left; display: flex; align-items: center; justify-content: space-between;
    padding: 8px 10px; margin-bottom: 10px; border-radius: 8px;
    background: transparent; border: 1px solid transparent; font-weight: 600; font-size: 13px;
  }
  .nav-overview:hover { background: var(--panel-2); border-color: var(--border); }
  .nav-overview.active { background: var(--accent-soft); border-color: rgba(79,140,255,0.45); color: #dbeafe; }

  .tree-domain { margin-bottom: 6px; }
  .tree-domain-row {
    display: flex; align-items: center; gap: 4px; border-radius: 7px;
    border: 1px solid transparent; padding: 2px 4px;
  }
  .tree-domain-row:hover { background: var(--panel-2); }
  .tree-domain-row.active { background: var(--accent-soft); border-color: rgba(79,140,255,0.4); }
  .tree-chev {
    width: 24px; height: 26px; padding: 0; border: none; background: transparent;
    color: var(--muted); display: flex; align-items: center; justify-content: center; font-size: 11px; flex-shrink: 0;
  }
  .tree-chev:hover { color: var(--text); }
  .tree-domain-btn {
    flex: 1; min-width: 0; text-align: left; border: none; background: transparent; padding: 5px 4px;
    display: flex; align-items: center; justify-content: space-between; gap: 6px; font-weight: 600; font-size: 12.5px;
  }
  .tree-domain-btn:hover { border: none; }
  .tree-domain-label { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .tree-count { font-size: 11px; color: var(--muted); font-variant-numeric: tabular-nums; flex-shrink: 0; }
  .tree-children { padding: 2px 0 4px 12px; display: flex; flex-direction: column; gap: 2px; }
  .tree-children.collapsed { display: none; }
  .tree-subcat {
    font-size: 10.5px; font-weight: 600; text-transform: uppercase; letter-spacing: 0.06em;
    color: var(--subtle); padding: 8px 8px 3px;
  }
  .tree-journey {
    width: 100%; text-align: left; border: 1px solid transparent; background: transparent;
    padding: 5px 8px; border-radius: 6px; display: flex; align-items: center; gap: 7px; font-size: 12.5px;
    color: var(--muted);
  }
  .tree-journey:hover { background: var(--panel-2); border-color: transparent; color: var(--text); }
  .tree-journey.active {
    background: var(--accent-soft); border-color: rgba(79,140,255,0.4); color: #fff; font-weight: 500;
  }
  .tree-journey .label { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .status-dot { width: 7px; height: 7px; border-radius: 50%; flex-shrink: 0; background: var(--ok); }
  .status-dot.err { background: var(--err); }
  .status-dot.warn { background: var(--warn); }
  .tree-badge {
    font-size: 10.5px; padding: 1px 5px; border-radius: 999px;
    background: var(--card); color: var(--muted); flex-shrink: 0; font-variant-numeric: tabular-nums;
  }
  .tree-badge.err { background: rgba(239,68,68,0.18); color: #fca5a5; }

  /* Main Workspace */
  .main-wrap { flex: 1; min-width: 0; display: flex; flex-direction: column; min-height: 0; }
  .breadcrumb-bar {
    flex-shrink: 0; padding: 9px 20px; background: var(--panel); border-bottom: 1px solid var(--border);
    display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap;
  }
  .crumbs { display: flex; align-items: center; gap: 6px; font-size: 12.5px; color: var(--muted); flex-wrap: wrap; }
  .crumb-btn {
    border: none; background: transparent; padding: 2px 6px; border-radius: 5px;
    color: var(--muted); font-size: 12.5px;
  }
  .crumb-btn:hover { background: var(--card); color: var(--text); border: none; }
  .crumb-current { color: var(--text); font-weight: 600; padding: 2px 4px; }
  .crumb-sep { color: var(--subtle); user-select: none; }
  .nav-actions { display: flex; gap: 6px; align-items: center; }

  main { flex: 1; overflow-y: auto; padding: 20px 24px 48px; }
  .content-inner { max-width: 1520px; margin: 0 auto; display: flex; flex-direction: column; gap: 24px; }

  /* Overview Domain Cards */
  .section-head { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; flex-wrap: wrap; }
  .section-head h2 { margin: 0; font-size: 18px; font-weight: 650; }
  .section-sub { color: var(--muted); font-size: 13px; margin: 4px 0 0; }

  .domains-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(310px, 1fr)); gap: 14px; }
  .domain-card {
    background: var(--panel); border: 1px solid var(--border); border-radius: 12px; overflow: hidden;
    cursor: pointer; transition: border-color 0.14s ease, transform 0.14s ease; display: flex; flex-direction: column;
  }
  .domain-card:hover { border-color: var(--accent); transform: translateY(-2px); }
  .domain-mosaic {
    display: grid; grid-template-columns: minmax(0, 2fr) minmax(0, 1fr); grid-template-rows: repeat(2, minmax(0, 1fr));
    gap: 2px; height: 156px; overflow: hidden; flex-shrink: 0;
    background: #0a0c10; border-bottom: 1px solid var(--border);
  }
  .domain-mosaic.single { grid-template-columns: minmax(0, 1fr); grid-template-rows: minmax(0, 1fr); }
  .domain-mosaic img { width: 100%; height: 100%; min-width: 0; min-height: 0; object-fit: cover; display: block; background: #0b0e14; }
  .domain-mosaic .hero { grid-row: 1 / span 2; }
  .domain-card-body { padding: 12px 14px 14px; display: flex; flex-direction: column; gap: 8px; }
  .domain-card-top { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
  .domain-card-top h3 { margin: 0; font-size: 15px; font-weight: 600; }
  .domain-subcats { font-size: 12px; color: var(--muted); line-height: 1.45; }
  .domain-meta { display: flex; flex-wrap: wrap; gap: 6px; }

  /* Subcategory Blocks & Journey Cards */
  .subcat-block { display: flex; flex-direction: column; gap: 10px; }
  .subcat-head {
    display: flex; align-items: center; gap: 10px; padding-bottom: 6px;
    border-bottom: 1px solid var(--border);
  }
  .subcat-head h3 { margin: 0; font-size: 14px; font-weight: 600; color: var(--text); }
  .subcat-head .count { font-size: 12px; color: var(--muted); }

  .journeys-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(280px, 1fr)); gap: 14px; }
  .journey-card {
    background: var(--panel); border: 1px solid var(--border); border-radius: 10px; overflow: hidden;
    cursor: pointer; transition: border-color 0.14s ease, transform 0.14s ease; display: flex; flex-direction: column;
  }
  .journey-card:hover { border-color: var(--accent); transform: translateY(-2px); }
  .journey-thumb {
    position: relative; aspect-ratio: 16 / 10; background: #0a0c10; border-bottom: 1px solid var(--border); overflow: hidden;
  }
  .journey-thumb img { width: 100%; height: 100%; object-fit: cover; display: block; }
  .thumb-badges { position: absolute; top: 8px; right: 8px; display: flex; gap: 5px; }
  .thumb-badge {
    background: rgba(13,16,22,0.82); backdrop-filter: blur(4px); border: 1px solid rgba(255,255,255,0.12);
    color: var(--text); border-radius: 6px; padding: 2px 7px; font-size: 11px; font-weight: 500;
  }
  .thumb-badge.err { background: rgba(127,29,29,0.9); border-color: rgba(239,68,68,0.5); color: #fecaca; }
  .journey-card-body { padding: 11px 13px; display: flex; flex-direction: column; gap: 6px; }
  .journey-card-title { font-size: 14px; font-weight: 600; display: flex; align-items: center; gap: 7px; }
  .journey-card-id { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 11px; color: var(--subtle); }
  .journey-card-meta { display: flex; flex-wrap: wrap; gap: 6px; align-items: center; font-size: 11.5px; color: var(--muted); }

  /* Focused Journey Detail */
  .journey-hero {
    background: var(--panel); border: 1px solid var(--border); border-radius: 12px;
    padding: 16px 18px; display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 12px;
  }
  .journey-hero-title { display: flex; flex-direction: column; gap: 4px; }
  .journey-hero-title h2 { margin: 0; font-size: 19px; font-weight: 650; }
  .journey-hero-pills { display: flex; flex-wrap: wrap; gap: 7px; align-items: center; }

  .video-card {
    background: var(--panel); border: 1px solid var(--border); border-radius: 12px; overflow: hidden;
  }
  .video-card-head {
    padding: 10px 16px; border-bottom: 1px solid var(--border);
    display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap;
  }
  .video-card-head h3 { margin: 0; font-size: 13px; font-weight: 600; color: var(--muted); text-transform: uppercase; letter-spacing: 0.05em; }
  .video-controls { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
  .speed-group {
    display: inline-flex; align-items: center; border: 1px solid var(--border-strong);
    border-radius: 7px; overflow: hidden; background: var(--card);
  }
  .speed-btn {
    border: none; border-radius: 0; border-right: 1px solid var(--border); background: transparent;
    padding: 4px 8px; font-size: 11.5px; font-variant-numeric: tabular-nums; color: var(--muted);
  }
  .speed-btn:last-child { border-right: none; }
  .speed-btn:hover { background: var(--card-hover); color: var(--text); }
  .speed-btn.active { background: var(--accent-soft); color: var(--text); font-weight: 600; }
  .video-panel { padding: 14px 16px; display: grid; grid-template-columns: minmax(0, 1fr) 290px; gap: 14px; align-items: start; }
  .video-col { display: flex; flex-direction: column; gap: 10px; min-width: 0; }
  .video-narration {
    background: var(--card); border: 1px solid var(--border); border-left: 3px solid var(--accent);
    border-radius: 8px; padding: 10px 14px; font-size: 13.5px; line-height: 1.45;
    color: var(--text); min-height: 44px; display: flex; align-items: center;
  }
  .video-narration.empty { color: var(--subtle); border-left-color: var(--border-strong); font-style: italic; }
  video { width: 100%; border-radius: 8px; border: 1px solid var(--border); background: #000; display: block; }
  .chapters { display: flex; flex-direction: column; gap: 5px; max-height: 460px; overflow-y: auto; padding-right: 4px; }
  .chapter {
    text-align: left; display: flex; justify-content: space-between; gap: 8px; align-items: center;
    padding: 7px 10px; border-radius: 6px; background: var(--card); border: 1px solid var(--border); font-size: 12px;
  }
  .chapter.current { border-color: var(--accent); background: var(--accent-soft); }
  .chapter .time { color: var(--muted); font-variant-numeric: tabular-nums; flex-shrink: 0; }

  .steps-section { display: flex; flex-direction: column; gap: 12px; }
  .steps-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(290px, 1fr)); gap: 13px; }
  .step-card {
    background: var(--panel); border: 1px solid var(--border); border-radius: 9px; overflow: hidden;
    cursor: pointer; transition: border-color 0.12s ease, transform 0.12s ease;
  }
  .step-card:hover { border-color: var(--accent); transform: translateY(-1px); }
  .step-card img { width: 100%; aspect-ratio: 16 / 10; object-fit: contain; background: #0a0c10; display: block; }
  .step-meta { padding: 9px 11px; display: flex; justify-content: space-between; gap: 8px; align-items: center; font-size: 12px; }
  .step-meta .name { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; font-weight: 500; }
  .step-meta .dim { color: var(--muted); font-size: 11px; flex-shrink: 0; font-variant-numeric: tabular-nums; }

  .search-group {
    background: var(--panel); border: 1px solid var(--border); border-radius: 11px; padding: 14px 16px;
    display: flex; flex-direction: column; gap: 12px;
  }
  .search-group-head { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; justify-content: space-between; }
  .search-group-title { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
  .search-group-title button { font-weight: 600; font-size: 14px; padding: 4px 9px; }

  .empty-state {
    background: var(--panel); border: 1px dashed var(--border-strong); border-radius: 12px;
    padding: 40px 24px; text-align: center; color: var(--muted); font-size: 14px;
  }

  /* Collapsible Overview Category Accordion */
  details.cat-accordion {
    background: var(--panel); border: 1px solid var(--border); border-radius: 11px; overflow: hidden;
  }
  details.cat-accordion summary {
    list-style: none; cursor: pointer; padding: 12px 16px; display: flex; align-items: center; gap: 10px;
    font-weight: 600; font-size: 14px; background: var(--panel); user-select: none;
  }
  details.cat-accordion summary::-webkit-details-marker { display: none; }
  details.cat-accordion summary:hover { background: var(--panel-2); }
  .acc-chev { color: var(--muted); font-size: 11px; transition: transform 0.14s ease; }
  details.cat-accordion[open] .acc-chev { transform: rotate(90deg); }
  .acc-body { padding: 14px 16px 18px; border-top: 1px solid var(--border); display: flex; flex-direction: column; gap: 18px; }

  /* Lightbox */
  .modal { position: fixed; inset: 0; z-index: 100; background: rgba(8,10,14,0.94); display: none; flex-direction: column; }
  .modal.open { display: flex; }
  .modal-bar {
    padding: 10px 16px; background: var(--panel); border-bottom: 1px solid var(--border);
    display: flex; flex-wrap: wrap; align-items: center; gap: 8px;
  }
  .modal-bar .title { font-weight: 600; font-size: 13.5px; margin-right: auto; }
  .modal-stage { flex: 1; min-height: 0; display: grid; grid-template-columns: minmax(0, 1fr) 320px; }
  .stage-view { position: relative; overflow: auto; display: flex; align-items: center; justify-content: center; padding: 16px; }
  .frame-wrap { position: relative; display: inline-block; max-width: 100%; max-height: 100%; line-height: 0; }
  .frame-wrap img { max-width: 100%; max-height: calc(100vh - 110px); display: block; border: 1px solid var(--border); border-radius: 6px; }
  .compare-layer { position: absolute; inset: 0; overflow: hidden; pointer-events: none; }
  .compare-layer img { width: 100%; height: 100%; max-height: none; object-fit: contain; border: none; }
  .compare-slider { position: absolute; inset: 0; width: 100%; height: 100%; opacity: 0; cursor: ew-resize; margin: 0; }
  .compare-line { position: absolute; top: 0; bottom: 0; width: 2px; background: var(--accent); pointer-events: none; }
  .overlay-svg { position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none; }
  .sidebar { background: var(--panel); border-left: 1px solid var(--border); padding: 14px; overflow-y: auto; font-size: 12px; display: flex; flex-direction: column; gap: 12px; }
  .sidebar h3 { margin: 0 0 6px; font-size: 11.5px; text-transform: uppercase; letter-spacing: 0.06em; color: var(--muted); }
  .finding-item { background: rgba(239,68,68,0.12); border: 1px solid rgba(239,68,68,0.35); border-radius: 6px; padding: 8px; margin-bottom: 6px; }
  .widget-item { padding: 4px 6px; border-radius: 4px; border: 1px solid transparent; cursor: pointer; display: flex; justify-content: space-between; gap: 6px; }
  .widget-item:hover { background: var(--card); border-color: var(--border); }

  @media (max-width: 1060px) {
    .stats { display: none; }
    .video-panel { grid-template-columns: 1fr; }
    .modal-stage { grid-template-columns: 1fr; }
  }
  @media (max-width: 860px) {
    .mobile-menu-btn { display: inline-flex; }
    .nav-tree {
      position: fixed; top: var(--header-h); bottom: 0; left: 0; z-index: 25;
      transform: translateX(-100%); transition: transform 0.16s ease;
      box-shadow: 12px 0 32px rgba(0,0,0,0.45);
    }
    .nav-tree.open { transform: translateX(0); }
    input[type="search"] { width: 150px; }
  }
</style>
</head>
<body>
<header>
  <button class="mobile-menu-btn" id="mobileMenuBtn" title="Toggle navigation">&#9776;</button>
  <div class="brand" id="brandHome" title="Back to Overview">
    <span class="brand-dot"></span>
    <h1>Materia Usability Gallery</h1>
  </div>
  <div class="stats" id="stats"></div>
  <div class="controls">
    <input id="search" type="search" placeholder="Search journeys or steps… (/)">
    <button id="qaToggle" style="display:none">Show QA tests</button>
    <button id="onlyFindings">Findings only</button>
    <button id="onlyDiff" style="display:none">Changed only</button>
    <button id="themeToggle" style="display:none">Dark theme</button>
  </div>
</header>

<div class="shell">
  <aside class="nav-tree" id="navTree">
    <div class="nav-scroll" id="navScroll"></div>
  </aside>
  <div class="main-wrap">
    <div class="breadcrumb-bar">
      <div class="crumbs" id="crumbs"></div>
      <div class="nav-actions" id="navActions"></div>
    </div>
    <main id="mainPane">
      <div class="content-inner" id="app"></div>
    </main>
  </div>
</div>

<div class="modal" id="modal">
  <div class="modal-bar">
    <div class="title" id="modalTitle"></div>
    <button id="btnPrev">&larr; Prev</button>
    <button id="btnNext">Next &rarr;</button>
    <button id="btnOverlayFindings" class="active">Audit boxes</button>
    <button id="btnOverlayWidgets">Widget boxes</button>
    <button id="btnCompareDark" style="display:none">Light / Dark slider</button>
    <button id="btnCompareDiff" style="display:none">Before / After</button>
    <button id="btnDiffMask" style="display:none">Diff mask</button>
    <button id="btnClose">Close (Esc)</button>
  </div>
  <div class="modal-stage">
    <div class="stage-view">
      <div class="frame-wrap" id="frameWrap">
        <img id="modalImg" alt="">
        <div class="compare-layer" id="compareLayer" style="display:none"><img id="compareImg" alt=""></div>
        <div class="compare-line" id="compareLine" style="display:none"></div>
        <input class="compare-slider" id="compareSlider" type="range" min="0" max="100" value="50" style="display:none">
        <svg class="overlay-svg" id="overlaySvg"></svg>
      </div>
    </div>
    <aside class="sidebar" id="sidebar"></aside>
  </div>
</div>

<script id="gallery-data" type="application/json">__GALLERY_JSON__</script>
<script>
const DATA = JSON.parse(document.getElementById("gallery-data").textContent);
const DOMAINS = DATA.domains || [...new Set(DATA.journeys.map(j => j.domain))];
const JOURNEY_MAP = new Map(DATA.journeys.map(j => [j.name, j]));

const state = {
  view: "overview",       // "overview" | "domain" | "journey"
  selectedDomain: null,
  selectedJourney: null,
  expandedDomains: new Set(DOMAINS.length <= 2 ? DOMAINS : [DOMAINS[0]]),
  showVideo: true,
  preferAudio: true,
  showOverlayCaptions: false,
  showQa: false,
  playbackRate: 1.0,
  pauseAtSteps: false,
  search: "",
  onlyFindings: false,
  onlyDiff: false,
  preferDark: false,
  flatSteps: [],
  modalIdx: -1,
  showFindings: true,
  showWidgets: false,
  compareMode: "none",
  split: 50,
  highlightWidget: -1
};

const QA_COUNT = DATA.journeys.filter(j => j.tier === "qa").length;
const qaToggleBtn = document.getElementById("qaToggle");
if (QA_COUNT > 0) {
  qaToggleBtn.style.display = "";
  qaToggleBtn.textContent = `Show QA tests (${QA_COUNT})`;
}
if (DATA.hasDark) document.getElementById("themeToggle").style.display = "";
if (DATA.hasBaseline) document.getElementById("onlyDiff").style.display = "";

function esc(s) {
  return String(s ?? "").replace(/[&<>"']/g, c => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
  }[c]));
}

function fmtTime(s) {
  const m = Math.floor(s / 60), sec = (s % 60).toFixed(1).padStart(4, "0");
  return `${m}:${sec}`;
}

function fmtDuration(ms) {
  if (ms >= 1000) return `${(ms / 1000).toFixed(1)} s`;
  return `${ms} ms`;
}

function stepImg(step) {
  return (state.preferDark && step.darkImage) ? step.darkImage : step.image;
}

function coverImg(journey) {
  return (state.preferDark && journey.coverDarkImage) ? journey.coverDarkImage : journey.coverImage;
}

function isFiltered() {
  return Boolean(state.search.trim() || state.onlyFindings || state.onlyDiff);
}

function filterStep(journey, step) {
  if (state.onlyFindings && step.findings.length === 0) return false;
  if (state.onlyDiff && (!step.diff || step.diff.percent === 0)) return false;
  const q = state.search.trim().toLowerCase();
  if (!q) return true;
  return journey.name.toLowerCase().includes(q)
      || (journey.title || "").toLowerCase().includes(q)
      || journey.domain.toLowerCase().includes(q)
      || (journey.subcategory || "").toLowerCase().includes(q)
      || step.name.toLowerCase().includes(q);
}

function getFilteredJourneys() {
  const out = [];
  for (const j of DATA.journeys) {
    if (j.tier === "qa" && !state.showQa) continue;
    const steps = j.steps.filter(s => filterStep(j, s));
    if (isFiltered() && steps.length === 0) continue;
    out.push({ journey: j, matchedSteps: steps });
  }
  return out;
}

function getVisibleTierJourneys() {
  return DATA.journeys.filter(j => state.showQa || j.tier !== "qa");
}

function groupBySubcategory(items) {
  const groups = new Map();
  for (const item of items) {
    const sub = item.journey.subcategory || "General";
    if (!groups.has(sub)) groups.set(sub, []);
    groups.get(sub).push(item);
  }
  return [...groups.entries()];
}

function syncHash(replace = false) {
  let hash = "#overview";
  if (state.modalIdx >= 0 && state.flatSteps[state.modalIdx]) {
    const { journey, step } = state.flatSteps[state.modalIdx];
    hash = `#step=${encodeURIComponent(journey.name)}/${step.index}`;
  } else if (state.view === "journey" && state.selectedJourney) {
    hash = `#journey=${encodeURIComponent(state.selectedJourney)}`;
  } else if (state.view === "domain" && state.selectedDomain) {
    hash = `#domain=${encodeURIComponent(state.selectedDomain)}`;
  }
  if (location.hash !== hash) {
    if (replace) history.replaceState(null, "", hash);
    else history.pushState(null, "", hash);
  }
}

function applyHash() {
  const h = location.hash || "";
  if (h.startsWith("#step=")) {
    const raw = h.slice(6);
    const slash = raw.lastIndexOf("/");
    if (slash > 0) {
      const jName = decodeURIComponent(raw.slice(0, slash));
      const idxNum = Number(raw.slice(slash + 1));
      const j = JOURNEY_MAP.get(jName);
      if (j) {
        if (j.tier === "qa" && !state.showQa) {
          state.showQa = true;
          qaToggleBtn.classList.add("active");
        }
        state.view = "journey";
        state.selectedDomain = j.domain;
        state.selectedJourney = j.name;
        state.expandedDomains.add(j.domain);
        render(false);
        const found = state.flatSteps.findIndex(e => e.journey.name === jName && e.step.index === idxNum);
        if (found >= 0) openModal(found, false);
        return;
      }
    }
  } else if (h.startsWith("#journey=")) {
    const jName = decodeURIComponent(h.slice(9));
    const j = JOURNEY_MAP.get(jName);
    if (j) {
      closeModal(false);
      if (j.tier === "qa" && !state.showQa) {
        state.showQa = true;
        qaToggleBtn.classList.add("active");
      }
      state.view = "journey";
      state.selectedDomain = j.domain;
      state.selectedJourney = j.name;
      state.expandedDomains.add(j.domain);
      render(false);
      return;
    }
  } else if (h.startsWith("#domain=")) {
    const dom = decodeURIComponent(h.slice(8));
    if (DOMAINS.includes(dom)) {
      closeModal(false);
      state.view = "domain";
      state.selectedDomain = dom;
      state.selectedJourney = null;
      state.expandedDomains.add(dom);
      render(false);
      return;
    }
  }
  closeModal(false);
  state.view = "overview";
  state.selectedDomain = null;
  state.selectedJourney = null;
  render(false);
}

function selectOverview() {
  state.view = "overview";
  state.selectedDomain = null;
  state.selectedJourney = null;
  document.getElementById("navTree").classList.remove("open");
  render(true);
  document.getElementById("mainPane").scrollTop = 0;
}

function selectDomain(dom) {
  state.view = "domain";
  state.selectedDomain = dom;
  state.selectedJourney = null;
  state.expandedDomains.add(dom);
  document.getElementById("navTree").classList.remove("open");
  render(true);
  document.getElementById("mainPane").scrollTop = 0;
}

function selectJourney(jName) {
  const j = JOURNEY_MAP.get(jName);
  if (!j) return;
  state.view = "journey";
  state.selectedDomain = j.domain;
  state.selectedJourney = j.name;
  state.expandedDomains.add(j.domain);
  document.getElementById("navTree").classList.remove("open");
  render(true);
  document.getElementById("mainPane").scrollTop = 0;
}

function renderHeaderStats() {
  const tierJourneys = getVisibleTierJourneys();
  let totalSteps = 0, totalFindings = 0, passedCount = 0;
  for (const j of tierJourneys) {
    if (j.passed) passedCount++;
    totalSteps += j.steps.length;
    totalFindings += j.findingCount;
  }
  const activeDomains = new Set(tierJourneys.map(j => j.domain)).size;
  document.getElementById("stats").innerHTML = `
    <span class="pill ${passedCount === tierJourneys.length ? 'ok' : 'err'}">${passedCount}/${tierJourneys.length} passed</span>
    <span class="pill">${activeDomains} categories</span>
    <span class="pill">${totalSteps} steps</span>
    <span class="pill ${totalFindings ? 'err' : 'ok'}">${totalFindings} findings</span>
    <span class="pill">${state.preferDark ? 'dark' : esc(DATA.theme)} &middot; ${DATA.pixelScale}x</span>
  `;
}

function renderSidebar(filtered) {
  const nav = document.getElementById("navScroll");
  nav.innerHTML = "";

  const byDomain = new Map(DOMAINS.map(d => [d, []]));
  for (const item of filtered) {
    if (!byDomain.has(item.journey.domain)) byDomain.set(item.journey.domain, []);
    byDomain.get(item.journey.domain).push(item);
  }

  const ovBtn = document.createElement("button");
  ovBtn.className = "nav-overview" + (state.view === "overview" ? " active" : "");
  ovBtn.innerHTML = `<span>All Categories</span><span class="tree-count">${filtered.length}</span>`;
  ovBtn.onclick = selectOverview;
  nav.appendChild(ovBtn);

  const autoExpand = isFiltered();
  for (const [dom, items] of byDomain.entries()) {
    if (autoExpand && items.length === 0) continue;
    const isExpanded = autoExpand || state.expandedDomains.has(dom);
    const hasErr = items.some(x => !x.journey.passed || x.journey.findingCount > 0);

    const wrap = document.createElement("div");
    wrap.className = "tree-domain";

    const row = document.createElement("div");
    row.className = "tree-domain-row" + (state.view === "domain" && state.selectedDomain === dom ? " active" : "");

    const chev = document.createElement("button");
    chev.className = "tree-chev";
    chev.textContent = isExpanded ? "▾" : "▸";
    chev.title = isExpanded ? "Collapse" : "Expand";
    chev.onclick = (e) => {
      e.stopPropagation();
      if (state.expandedDomains.has(dom)) state.expandedDomains.delete(dom);
      else state.expandedDomains.add(dom);
      renderSidebar(filtered);
    };

    const domBtn = document.createElement("button");
    domBtn.className = "tree-domain-btn";
    domBtn.innerHTML = `
      <span style="display:flex;align-items:center;gap:7px;min-width:0">
        <span class="status-dot ${hasErr ? 'err' : ''}"></span>
        <span class="tree-domain-label">${esc(dom)}</span>
      </span>
      <span class="tree-count">${items.length}</span>
    `;
    domBtn.onclick = () => selectDomain(dom);

    row.appendChild(chev);
    row.appendChild(domBtn);
    wrap.appendChild(row);

    const children = document.createElement("div");
    children.className = "tree-children" + (isExpanded ? "" : " collapsed");

    for (const [subcat, subItems] of groupBySubcategory(items)) {
      const sc = document.createElement("div");
      sc.className = "tree-subcat";
      sc.textContent = subcat;
      children.appendChild(sc);

      for (const { journey: j, matchedSteps } of subItems) {
        const jBtn = document.createElement("button");
        jBtn.className = "tree-journey" + (state.view === "journey" && state.selectedJourney === j.name ? " active" : "");
        const dotCls = !j.passed ? "err" : (j.findingCount ? "err" : "");
        const badge = j.findingCount
          ? `<span class="tree-badge err">${j.findingCount}!</span>`
          : `<span class="tree-badge">${matchedSteps.length}</span>`;
        jBtn.innerHTML = `
          <span class="status-dot ${dotCls}"></span>
          <span class="label" title="${esc(j.title)} (${esc(j.name)})">${esc(j.title)}</span>
          ${badge}
        `;
        jBtn.onclick = () => selectJourney(j.name);
        children.appendChild(jBtn);
      }
    }
    wrap.appendChild(children);
    nav.appendChild(wrap);
  }
}

function renderBreadcrumbs(filtered) {
  const crumbs = document.getElementById("crumbs");
  const actions = document.getElementById("navActions");
  crumbs.innerHTML = "";
  actions.innerHTML = "";

  const addBtn = (label, onClick) => {
    const b = document.createElement("button");
    b.className = "crumb-btn";
    b.textContent = label;
    b.onclick = onClick;
    crumbs.appendChild(b);
  };
  const addSep = () => {
    const s = document.createElement("span");
    s.className = "crumb-sep";
    s.textContent = "/";
    crumbs.appendChild(s);
  };
  const addCur = (label) => {
    const s = document.createElement("span");
    s.className = "crumb-current";
    s.textContent = label;
    crumbs.appendChild(s);
  };

  if (state.view === "overview") {
    addCur(isFiltered() ? `Filtered results (${filtered.length} journeys)` : "All Categories");
    return;
  }

  addBtn("All Categories", selectOverview);
  if (state.view === "domain") {
    addSep();
    addCur(state.selectedDomain);
    return;
  }

  const j = JOURNEY_MAP.get(state.selectedJourney);
  if (!j) return;
  addSep();
  addBtn(j.domain, () => selectDomain(j.domain));
  addSep();
  addBtn(j.subcategory || "General", () => selectDomain(j.domain));
  addSep();
  addCur(j.title);

  const ordered = filtered.map(x => x.journey);
  const pos = ordered.findIndex(x => x.name === j.name);
  const prevBtn = document.createElement("button");
  prevBtn.textContent = "← Prev journey";
  prevBtn.disabled = pos <= 0;
  prevBtn.title = "Previous journey ([)";
  prevBtn.onclick = () => { if (pos > 0) selectJourney(ordered[pos - 1].name); };

  const nextBtn = document.createElement("button");
  nextBtn.textContent = "Next journey →";
  nextBtn.disabled = pos < 0 || pos + 1 >= ordered.length;
  nextBtn.title = "Next journey (])";
  nextBtn.onclick = () => { if (pos >= 0 && pos + 1 < ordered.length) selectJourney(ordered[pos + 1].name); };

  actions.appendChild(prevBtn);
  actions.appendChild(nextBtn);
}

function createJourneyCard(j) {
  const card = document.createElement("div");
  card.className = "journey-card";
  const img = coverImg(j);
  const hasVid = Boolean((state.preferDark && j.darkVideo) || j.video);
  card.innerHTML = `
    <div class="journey-thumb">
      ${img ? `<img loading="lazy" src="${esc(img)}" alt="${esc(j.title)}">` : ""}
      <div class="thumb-badges">
        ${j.tier === "qa" ? `<span class="thumb-badge">QA</span>` : ""}
        ${hasVid ? `<span class="thumb-badge">&#9654; Video</span>` : ""}
        ${!j.passed ? `<span class="thumb-badge err">FAILED</span>` : ""}
        ${j.findingCount ? `<span class="thumb-badge err">${j.findingCount} findings</span>` : ""}
        ${j.maxDiffPercent > 0 ? `<span class="thumb-badge">${j.maxDiffPercent}% diff</span>` : ""}
      </div>
    </div>
    <div class="journey-card-body">
      <div class="journey-card-title">
        <span class="status-dot ${(!j.passed || j.findingCount) ? 'err' : ''}"></span>
        <span>${esc(j.title)}</span>
      </div>
      <div class="journey-card-id">${esc(j.name)}</div>
      <div class="journey-card-meta">
        <span>${j.steps.length} steps</span>
        <span>&middot;</span>
        <span>${fmtDuration(j.durationMs)}</span>
      </div>
    </div>
  `;
  card.onclick = () => selectJourney(j.name);
  return card;
}

function createStepCard(j, s) {
  const idx = state.flatSteps.length;
  state.flatSteps.push({ journey: j, step: s });
  const card = document.createElement("div");
  card.className = "step-card";
  card.innerHTML = `
    <img loading="lazy" src="${esc(stepImg(s))}" alt="${esc(j.name)} / ${esc(s.name)}">
    <div class="step-meta">
      <span class="name" title="${esc(s.name)}">${s.index}. ${esc(s.name)}</span>
      <span class="dim">${s.logicalWidth}&times;${s.logicalHeight}${s.findings.length ? ` &middot; <strong style="color:var(--err)">${s.findings.length}</strong>` : ""}${s.diff && s.diff.percent > 0 ? ` &middot; <strong style="color:var(--warn)">${s.diff.percent}%</strong>` : ""}</span>
    </div>
  `;
  card.onclick = () => openModal(idx);
  return card;
}

function renderOverview(app, filtered) {
  const byDomain = new Map(DOMAINS.map(d => [d, []]));
  for (const item of filtered) {
    if (!byDomain.has(item.journey.domain)) byDomain.set(item.journey.domain, []);
    byDomain.get(item.journey.domain).push(item);
  }

  if (isFiltered()) {
    if (filtered.length === 0) {
      app.innerHTML = `<div class="empty-state">No journeys or steps match the current filter.</div>`;
      return;
    }
    const head = document.createElement("div");
    head.className = "section-head";
    head.innerHTML = `<div><h2>Matching Results</h2><p class="section-sub">${filtered.length} matching journeys across categories</p></div>`;
    app.appendChild(head);

    for (const { journey: j, matchedSteps } of filtered) {
      const box = document.createElement("div");
      box.className = "search-group";
      const gHead = document.createElement("div");
      gHead.className = "search-group-head";
      const left = document.createElement("div");
      left.className = "search-group-title";
      const openBtn = document.createElement("button");
      openBtn.textContent = j.title;
      openBtn.onclick = () => selectJourney(j.name);
      left.appendChild(openBtn);
      left.insertAdjacentHTML("beforeend", `
        <span class="pill">${esc(j.domain)} &rsaquo; ${esc(j.subcategory || "General")}</span>
        <span class="pill">${matchedSteps.length} matched steps</span>
        ${j.findingCount ? `<span class="pill err">${j.findingCount} findings</span>` : ""}
      `);
      gHead.appendChild(left);
      box.appendChild(gHead);

      const grid = document.createElement("div");
      grid.className = "steps-grid";
      for (const s of matchedSteps) grid.appendChild(createStepCard(j, s));
      box.appendChild(grid);
      app.appendChild(box);
    }
    return;
  }

  const head = document.createElement("div");
  head.className = "section-head";
  head.innerHTML = `<div><h2>Categories</h2><p class="section-sub">Pick a category or expand any group below to inspect journey videos and step screenshots.</p></div>`;
  app.appendChild(head);

  const grid = document.createElement("div");
  grid.className = "domains-grid";
  for (const [dom, items] of byDomain.entries()) {
    if (items.length === 0) continue;
    const totalSteps = items.reduce((a, x) => a + x.journey.steps.length, 0);
    const totalFindings = items.reduce((a, x) => a + x.journey.findingCount, 0);
    const failed = items.filter(x => !x.journey.passed).length;
    const subcats = [...new Set(items.map(x => x.journey.subcategory || "General"))];
    const thumbs = items.map(x => coverImg(x.journey)).filter(Boolean).slice(0, 3);

    const card = document.createElement("div");
    card.className = "domain-card";
    const mosaicCls = thumbs.length <= 1 ? "domain-mosaic single" : "domain-mosaic";
    let mosaicHtml = "";
    if (thumbs.length >= 3) {
      mosaicHtml = `<img class="hero" loading="lazy" src="${esc(thumbs[0])}" alt=""><img loading="lazy" src="${esc(thumbs[1])}" alt=""><img loading="lazy" src="${esc(thumbs[2])}" alt="">`;
    } else if (thumbs.length === 2) {
      mosaicHtml = `<img class="hero" loading="lazy" src="${esc(thumbs[0])}" alt=""><img class="hero" loading="lazy" src="${esc(thumbs[1])}" alt="">`;
    } else if (thumbs.length === 1) {
      mosaicHtml = `<img loading="lazy" src="${esc(thumbs[0])}" alt="">`;
    }
    card.innerHTML = `
      <div class="${mosaicCls}">${mosaicHtml}</div>
      <div class="domain-card-body">
        <div class="domain-card-top">
          <h3>${esc(dom)}</h3>
          <span class="pill ${failed || totalFindings ? 'err' : 'ok'}">${items.length} journeys</span>
        </div>
        <div class="domain-subcats">${esc(subcats.join(" · "))}</div>
        <div class="domain-meta">
          <span class="pill">${totalSteps} steps</span>
          ${totalFindings ? `<span class="pill err">${totalFindings} findings</span>` : `<span class="pill ok">0 findings</span>`}
        </div>
      </div>
    `;
    card.onclick = () => selectDomain(dom);
    grid.appendChild(card);
  }
  app.appendChild(grid);

  // Collapsible per-category directory below the overview cards
  const dirHead = document.createElement("div");
  dirHead.className = "section-head";
  dirHead.innerHTML = `<div><h2>Journey Directory</h2><p class="section-sub">Expand any category to browse journeys grouped by workflow area.</p></div>`;
  app.appendChild(dirHead);

  for (const [dom, items] of byDomain.entries()) {
    if (items.length === 0) continue;
    const totalFindings = items.reduce((a, x) => a + x.journey.findingCount, 0);
    const det = document.createElement("details");
    det.className = "cat-accordion";
    const sum = document.createElement("summary");
    sum.innerHTML = `
      <span class="acc-chev">&#9656;</span>
      <span>${esc(dom)}</span>
      <span class="pill">${items.length} journeys</span>
      ${totalFindings ? `<span class="pill err">${totalFindings} findings</span>` : ""}
    `;
    det.appendChild(sum);

    const body = document.createElement("div");
    body.className = "acc-body";
    for (const [subcat, subItems] of groupBySubcategory(items)) {
      const block = document.createElement("div");
      block.className = "subcat-block";
      block.innerHTML = `<div class="subcat-head"><h3>${esc(subcat)}</h3><span class="count">${subItems.length}</span></div>`;
      const jGrid = document.createElement("div");
      jGrid.className = "journeys-grid";
      for (const { journey: j } of subItems) jGrid.appendChild(createJourneyCard(j));
      block.appendChild(jGrid);
      body.appendChild(block);
    }
    det.appendChild(body);
    app.appendChild(det);
  }
}

function renderDomain(app, filtered) {
  const dom = state.selectedDomain;
  const items = filtered.filter(x => x.journey.domain === dom);
  const totalSteps = items.reduce((a, x) => a + x.journey.steps.length, 0);
  const totalFindings = items.reduce((a, x) => a + x.journey.findingCount, 0);

  const head = document.createElement("div");
  head.className = "section-head";
  head.innerHTML = `
    <div>
      <h2>${esc(dom)}</h2>
      <p class="section-sub">${items.length} journeys &middot; ${totalSteps} steps</p>
    </div>
    <div class="journey-hero-pills">
      <span class="pill ${totalFindings ? 'err' : 'ok'}">${totalFindings} findings</span>
    </div>
  `;
  app.appendChild(head);

  if (items.length === 0) {
    app.innerHTML += `<div class="empty-state">No matching journeys in ${esc(dom)}.</div>`;
    return;
  }

  for (const [subcat, subItems] of groupBySubcategory(items)) {
    const block = document.createElement("div");
    block.className = "subcat-block";
    block.innerHTML = `<div class="subcat-head"><h3>${esc(subcat)}</h3><span class="count">${subItems.length} journeys</span></div>`;
    const grid = document.createElement("div");
    grid.className = "journeys-grid";
    for (const { journey: j } of subItems) grid.appendChild(createJourneyCard(j));
    block.appendChild(grid);
    app.appendChild(block);
  }
}

function renderJourney(app) {
  const j = JOURNEY_MAP.get(state.selectedJourney);
  if (!j) { selectOverview(); return; }

  const matchedSteps = j.steps.filter(s => filterStep(j, s));
  const hero = document.createElement("div");
  hero.className = "journey-hero";
  hero.innerHTML = `
    <div class="journey-hero-title">
      <h2>${esc(j.title)}</h2>
      <div class="journey-card-id">${esc(j.name)} &middot; ${esc(j.domain)} &rsaquo; ${esc(j.subcategory || "General")}</div>
    </div>
    <div class="journey-hero-pills">
      <span class="pill ${j.passed ? 'ok' : 'err'}">${j.passed ? "passed" : "FAILED"}</span>
      <span class="pill">${j.steps.length} steps &middot; ${fmtDuration(j.durationMs)}</span>
      ${j.findingCount ? `<span class="pill err">${j.findingCount} findings</span>` : `<span class="pill ok">0 findings</span>`}
      ${j.maxDiffPercent > 0 ? `<span class="pill warn">max diff ${j.maxDiffPercent}%</span>` : ""}
    </div>
  `;
  app.appendChild(hero);

  const silentVideo = (state.preferDark && j.darkVideo) ? j.darkVideo : j.video;
  const silentCaps = (state.preferDark && j.darkCaptions) ? j.darkCaptions : j.captions;
  const narratedVideo = (state.preferDark && j.darkNarratedVideo) ? j.darkNarratedVideo : j.narratedVideo;
  const narratedCaps = (state.preferDark && j.darkNarratedCaptions) ? j.darkNarratedCaptions : j.narratedCaptions;
  const silentCues = (state.preferDark && j.darkCues && j.darkCues.length) ? j.darkCues : (j.cues || []);
  const narratedCues = (state.preferDark && j.darkNarratedCues && j.darkNarratedCues.length)
    ? j.darkNarratedCues : (j.narratedCues || []);
  const hasNarrated = Boolean(narratedVideo);
  const usingNarrated = hasNarrated && state.preferAudio;
  const videoSrc = usingNarrated ? narratedVideo : (silentVideo || narratedVideo);
  const captionSrc = usingNarrated ? (narratedCaps || silentCaps) : (silentCaps || narratedCaps);
  const activeCues = usingNarrated
    ? (narratedCues.length ? narratedCues : silentCues)
    : (silentCues.length ? silentCues : narratedCues);
  if (videoSrc) {
    const vCard = document.createElement("div");
    vCard.className = "video-card";
    const vHead = document.createElement("div");
    vHead.className = "video-card-head";
    vHead.innerHTML = `<h3>Journey Recording (${state.preferDark && (j.darkVideo || j.darkNarratedVideo) ? "Dark" : "Light"}${usingNarrated ? " · Narrated" : ""})</h3>`;

    const vControls = document.createElement("div");
    vControls.className = "video-controls";

    if (hasNarrated && silentVideo) {
      const audioBtn = document.createElement("button");
      audioBtn.className = state.preferAudio ? "active" : "";
      audioBtn.textContent = state.preferAudio ? "Audio: Narrated" : "Audio: Silent";
      audioBtn.title = "Switch between TTS-narrated MP4 and silent MP4";
      audioBtn.onclick = () => { state.preferAudio = !state.preferAudio; render(false); };
      vControls.appendChild(audioBtn);
    }

    let vidRef = null;
    const speedGroup = document.createElement("div");
    speedGroup.className = "speed-group";
    speedGroup.setAttribute("role", "group");
    speedGroup.setAttribute("aria-label", "Playback speed");
    const speedButtons = [];
    for (const rate of [0.25, 0.5, 0.75, 1, 1.5, 2]) {
      const sb = document.createElement("button");
      sb.className = "speed-btn" + (state.playbackRate === rate ? " active" : "");
      sb.textContent = `${rate}×`;
      sb.title = `Set playback speed to ${rate}×`;
      sb.onclick = () => {
        state.playbackRate = rate;
        if (vidRef) vidRef.playbackRate = rate;
        speedButtons.forEach(({ btn, r }) => btn.classList.toggle("active", r === rate));
      };
      speedGroup.appendChild(sb);
      speedButtons.push({ btn: sb, r: rate });
    }
    vControls.appendChild(speedGroup);

    const pauseStepBtn = document.createElement("button");
    pauseStepBtn.className = state.pauseAtSteps ? "active" : "";
    pauseStepBtn.textContent = "Pause at steps";
    pauseStepBtn.title = "Automatically pause playback whenever the video reaches the next captured step";
    pauseStepBtn.onclick = () => {
      state.pauseAtSteps = !state.pauseAtSteps;
      pauseStepBtn.classList.toggle("active", state.pauseAtSteps);
    };
    vControls.appendChild(pauseStepBtn);

    if (captionSrc) {
      const ccBtn = document.createElement("button");
      ccBtn.className = state.showOverlayCaptions ? "active" : "";
      ccBtn.textContent = "CC";
      ccBtn.title = "Toggle subtitles directly over the video frame (useful in fullscreen)";
      ccBtn.onclick = () => {
        state.showOverlayCaptions = !state.showOverlayCaptions;
        ccBtn.classList.toggle("active", state.showOverlayCaptions);
        if (vidRef && vidRef.textTracks && vidRef.textTracks.length > 0) {
          vidRef.textTracks[0].mode = state.showOverlayCaptions ? "showing" : "hidden";
        }
      };
      vControls.appendChild(ccBtn);
    }

    const toggleBtn = document.createElement("button");
    toggleBtn.textContent = state.showVideo ? "Collapse video" : "Show video";
    toggleBtn.onclick = () => { state.showVideo = !state.showVideo; render(false); };
    vControls.appendChild(toggleBtn);
    vHead.appendChild(vControls);
    vCard.appendChild(vHead);

    if (state.showVideo) {
      const vp = document.createElement("div");
      vp.className = "video-panel";
      const vidCol = document.createElement("div");
      vidCol.className = "video-col";
      const vid = document.createElement("video");
      vidRef = vid;
      vid.controls = true; vid.preload = "metadata"; vid.src = videoSrc;
      vid.playbackRate = state.playbackRate;
      const narrationBar = document.createElement("div");
      narrationBar.className = "video-narration empty";
      narrationBar.setAttribute("aria-live", "polite");
      narrationBar.textContent = (activeCues.length || captionSrc) ? "Press play to follow milestone narration." : "";
      let activeTrack = null;
      const cueForTime = (cues, t) => {
        if (!cues || !cues.length) return null;
        for (const c of cues) {
          if (t >= c.start - 0.05 && t < c.end) return c;
        }
        let last = cues[0];
        for (const c of cues) {
          if (c.start <= t + 0.05) last = c;
        }
        return last;
      };
      const syncNarration = () => {
        if (activeCues.length > 0) {
          const cue = cueForTime(activeCues, vid.currentTime || 0);
          if (cue) {
            narrationBar.textContent = cue.text;
            narrationBar.classList.remove("empty");
            return;
          }
        }
        if (!activeTrack) return;
        const cues = activeTrack.activeCues;
        if (cues && cues.length > 0) {
          narrationBar.textContent = cues[0].text;
          narrationBar.classList.remove("empty");
        } else if (vid.currentTime < 0.05 && activeTrack.cues && activeTrack.cues.length > 0) {
          narrationBar.textContent = activeTrack.cues[0].text;
          narrationBar.classList.remove("empty");
        }
      };
      if (captionSrc) {
        const track = document.createElement("track");
        track.kind = "captions"; track.label = "Narration"; track.srclang = "en";
        track.src = captionSrc; track.default = true;
        vid.appendChild(track);
        track.addEventListener("load", () => {
          if (state.showOverlayCaptions) track.track.mode = "showing";
          else track.track.mode = "hidden";
          activeTrack = track.track;
          track.track.oncuechange = syncNarration;
          syncNarration();
        });
      }
      syncNarration();
      const chapters = document.createElement("div");
      chapters.className = "chapters";
      const chapterBtns = [];
      const findChapterIdx = (timeSec) => {
        const t = timeSec + 0.05;
        let idx = 0;
        for (let i = 0; i < chapterBtns.length; i++) {
          if (chapterBtns[i].time <= t) idx = i;
        }
        return idx;
      };
      const videoSteps = j.steps.filter(s => s.inVideo !== false);
      const chapterSteps = videoSteps.length ? videoSteps : j.steps;
      const stepVideoTime = (s) => {
        if (usingNarrated) {
          if (state.preferDark && typeof s.darkNarratedVideoTimeSeconds === "number") return s.darkNarratedVideoTimeSeconds;
          if (typeof s.narratedVideoTimeSeconds === "number") return s.narratedVideoTimeSeconds;
        }
        if (state.preferDark && typeof s.darkVideoTimeSeconds === "number") return s.darkVideoTimeSeconds;
        return s.videoTimeSeconds || 0;
      };
      const chapterLabel = (s) => j.tier !== "qa" ? s.name.replace(/\\s+at\\s+\\d+x\\d+$/, "") : s.name;
      let lastStepIdx = 0;
      for (let i = 0; i < chapterSteps.length; i++) {
        const s = chapterSteps[i];
        const tSec = stepVideoTime(s);
        const btn = document.createElement("button");
        btn.className = "chapter" + (i === 0 ? " current" : "");
        btn.innerHTML = `<span>${i + 1}. ${esc(chapterLabel(s))}${s.findings.length ? ` <strong style="color:var(--err)">(${s.findings.length})</strong>` : ""}</span>
                         <span class="time">${fmtTime(tSec)}</span>`;
        btn.onclick = () => {
          lastStepIdx = i;
          vid.currentTime = tSec;
          vid.playbackRate = state.playbackRate;
          syncNarration();
          vid.play().catch(() => {});
        };
        chapters.appendChild(btn);
        chapterBtns.push({ btn, time: tSec });
      }
      vid.onloadedmetadata = () => {
        vid.playbackRate = state.playbackRate;
        if (vid.textTracks && vid.textTracks.length > 0) {
          vid.textTracks[0].mode = state.showOverlayCaptions ? "showing" : "hidden";
          activeTrack = vid.textTracks[0];
          activeTrack.oncuechange = syncNarration;
        }
        syncNarration();
      };
      vid.onplay = () => {
        vid.playbackRate = state.playbackRate;
        lastStepIdx = findChapterIdx(vid.currentTime);
        syncNarration();
      };
      vid.onseeked = () => {
        lastStepIdx = findChapterIdx(vid.currentTime);
        syncNarration();
      };
      vid.ontimeupdate = () => {
        syncNarration();
        const activeIdx = findChapterIdx(vid.currentTime);
        chapterBtns.forEach((c, i) => c.btn.classList.toggle("current", i === activeIdx));
        if (state.pauseAtSteps && !vid.paused && activeIdx > lastStepIdx) {
          vid.pause();
          vid.currentTime = chapterBtns[activeIdx].time;
          lastStepIdx = activeIdx;
        } else if (!vid.paused) {
          lastStepIdx = activeIdx;
        }
      };
      vidCol.appendChild(vid);
      if (activeCues.length || captionSrc) vidCol.appendChild(narrationBar);
      vp.appendChild(vidCol);
      vp.appendChild(chapters);
      vCard.appendChild(vp);
    }
    app.appendChild(vCard);
  }

  const stepsSec = document.createElement("div");
  stepsSec.className = "steps-section";
  const sHead = document.createElement("div");
  sHead.className = "subcat-head";
  sHead.innerHTML = `<h3>Captured Steps</h3><span class="count">${matchedSteps.length} of ${j.steps.length} shown &middot; click any step to inspect</span>`;
  stepsSec.appendChild(sHead);

  if (matchedSteps.length === 0) {
    stepsSec.innerHTML += `<div class="empty-state">No steps in this journey match the active filter.</div>`;
  } else {
    const grid = document.createElement("div");
    grid.className = "steps-grid";
    for (const s of matchedSteps) grid.appendChild(createStepCard(j, s));
    stepsSec.appendChild(grid);
  }
  app.appendChild(stepsSec);
}

function render(updateUrl = false) {
  const filtered = getFilteredJourneys();
  state.flatSteps = [];
  renderHeaderStats();
  renderSidebar(filtered);
  renderBreadcrumbs(filtered);

  const app = document.getElementById("app");
  app.innerHTML = "";
  if (state.view === "journey") renderJourney(app);
  else if (state.view === "domain") renderDomain(app, filtered);
  else renderOverview(app, filtered);

  if (updateUrl) syncHash();
  const activeNav = document.querySelector(".nav-scroll .active");
  if (activeNav) activeNav.scrollIntoView({ block: "nearest" });
}

function openModal(idx, updateUrl = true) {
  state.modalIdx = idx;
  state.highlightWidget = -1;
  document.getElementById("modal").classList.add("open");
  renderModal();
  if (updateUrl) syncHash();
  const activeNav = document.querySelector(".nav-scroll .active");
  if (activeNav) activeNav.scrollIntoView({ block: "nearest" });
}

function closeModal(updateUrl = true) {
  document.getElementById("modal").classList.remove("open");
  state.modalIdx = -1;
  if (updateUrl) syncHash(true);
}

function renderModal() {
  if (state.modalIdx < 0 || state.modalIdx >= state.flatSteps.length) return;
  const { journey, step } = state.flatSteps[state.modalIdx];
  document.getElementById("modalTitle").textContent =
    `${journey.title} (${journey.name}) / ${step.index}. ${step.name} (${step.logicalWidth}x${step.logicalHeight} @ ${step.pixelScale}x)`;

  const primary = stepImg(step);
  const modalImg = document.getElementById("modalImg");
  const compareLayer = document.getElementById("compareLayer");
  const compareImg = document.getElementById("compareImg");
  const compareLine = document.getElementById("compareLine");
  const compareSlider = document.getElementById("compareSlider");

  document.getElementById("btnCompareDark").style.display = step.darkImage ? "" : "none";
  document.getElementById("btnCompareDiff").style.display = step.diff ? "" : "none";
  document.getElementById("btnDiffMask").style.display = (step.diff && step.diff.diffImage) ? "" : "none";

  if (state.compareMode === "dark" && !step.darkImage) state.compareMode = "none";
  if (state.compareMode === "diff" && !step.diff) state.compareMode = "none";
  if (state.compareMode === "mask" && !(step.diff && step.diff.diffImage)) state.compareMode = "none";

  if (state.compareMode === "mask") {
    modalImg.src = step.diff.diffImage;
    compareLayer.style.display = compareLine.style.display = compareSlider.style.display = "none";
  } else if (state.compareMode === "dark") {
    modalImg.src = step.image;
    compareImg.src = step.darkImage;
    compareLayer.style.display = compareLine.style.display = compareSlider.style.display = "";
    applySplit();
  } else if (state.compareMode === "diff") {
    modalImg.src = step.image;
    compareImg.src = step.diff.baselineImage;
    compareLayer.style.display = compareLine.style.display = compareSlider.style.display = "";
    applySplit();
  } else {
    modalImg.src = primary;
    compareLayer.style.display = compareLine.style.display = compareSlider.style.display = "none";
  }

  document.getElementById("btnOverlayFindings").classList.toggle("active", state.showFindings);
  document.getElementById("btnOverlayWidgets").classList.toggle("active", state.showWidgets);
  document.getElementById("btnCompareDark").classList.toggle("active", state.compareMode === "dark");
  document.getElementById("btnCompareDiff").classList.toggle("active", state.compareMode === "diff");
  document.getElementById("btnDiffMask").classList.toggle("active", state.compareMode === "mask");

  const svg = document.getElementById("overlaySvg");
  svg.setAttribute("viewBox", `0 0 ${step.logicalWidth} ${step.logicalHeight}`);
  let shapes = "";
  if (state.showWidgets) {
    step.widgets.forEach((w, i) => {
      const hi = i === state.highlightWidget;
      const stroke = hi ? "#f59e0b" : "rgba(79,140,255,0.65)";
      const fill = hi ? "rgba(245,158,11,0.22)" : "rgba(79,140,255,0.06)";
      shapes += `<rect x="${w.bounds.x}" y="${w.bounds.y}" width="${w.bounds.width}" height="${w.bounds.height}" fill="${fill}" stroke="${stroke}" stroke-width="${hi ? 2.5 : 1}"/>`;
    });
  }
  if (state.showFindings) {
    for (const f of step.findings) {
      shapes += `<rect x="${f.bounds.x}" y="${f.bounds.y}" width="${f.bounds.width}" height="${f.bounds.height}" fill="rgba(239,68,68,0.18)" stroke="#ef4444" stroke-width="2.5"/>`;
    }
  }
  svg.innerHTML = shapes;

  const sidebar = document.getElementById("sidebar");
  let sb = `<div><h3>Audit Findings (${step.findings.length})</h3>`;
  if (step.findings.length === 0) sb += `<div style="color:var(--ok)">No usability audit findings.</div>`;
  for (const f of step.findings) {
    sb += `<div class="finding-item"><strong>${esc(f.rule)}</strong>: ${esc(f.subject)}<br><span style="color:var(--muted)">${esc(f.detail)}</span></div>`;
  }
  sb += `</div>`;
  sb += `<div><h3>Visible Controls (${step.widgets.length})</h3><div id="widgetList"></div></div>`;
  sidebar.innerHTML = sb;
  const wl = document.getElementById("widgetList");
  step.widgets.forEach((w, i) => {
    const el = document.createElement("div");
    el.className = "widget-item";
    el.innerHTML = `<span title="${esc(w.label)}" style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(w.label)}</span>
                    <span style="color:var(--muted);flex-shrink:0">${esc(w.role)}</span>`;
    el.onmouseenter = () => { state.showWidgets = true; state.highlightWidget = i; renderModal(); };
    wl.appendChild(el);
  });
}

function applySplit() {
  const pct = state.split;
  document.getElementById("compareLayer").style.clipPath = `inset(0 ${100 - pct}% 0 0)`;
  document.getElementById("compareLine").style.left = pct + "%";
}

document.getElementById("brandHome").onclick = selectOverview;
document.getElementById("mobileMenuBtn").onclick = () => document.getElementById("navTree").classList.toggle("open");
document.getElementById("search").oninput = e => { state.search = e.target.value; render(false); };
qaToggleBtn.onclick = () => { state.showQa = !state.showQa; qaToggleBtn.classList.toggle("active", state.showQa); render(false); };
document.getElementById("onlyFindings").onclick = e => { state.onlyFindings = !state.onlyFindings; e.target.classList.toggle("active", state.onlyFindings); render(false); };
document.getElementById("onlyDiff").onclick = e => { state.onlyDiff = !state.onlyDiff; e.target.classList.toggle("active", state.onlyDiff); render(false); };
document.getElementById("themeToggle").onclick = e => { state.preferDark = !state.preferDark; e.target.classList.toggle("active", state.preferDark); render(false); };
document.getElementById("btnPrev").onclick = () => { if (state.modalIdx > 0) { state.modalIdx--; renderModal(); syncHash(true); } };
document.getElementById("btnNext").onclick = () => { if (state.modalIdx + 1 < state.flatSteps.length) { state.modalIdx++; renderModal(); syncHash(true); } };
document.getElementById("btnClose").onclick = () => closeModal(true);
document.getElementById("btnOverlayFindings").onclick = () => { state.showFindings = !state.showFindings; renderModal(); };
document.getElementById("btnOverlayWidgets").onclick = () => { state.showWidgets = !state.showWidgets; renderModal(); };
document.getElementById("btnCompareDark").onclick = () => { state.compareMode = state.compareMode === "dark" ? "none" : "dark"; renderModal(); };
document.getElementById("btnCompareDiff").onclick = () => { state.compareMode = state.compareMode === "diff" ? "none" : "diff"; renderModal(); };
document.getElementById("btnDiffMask").onclick = () => { state.compareMode = state.compareMode === "mask" ? "none" : "mask"; renderModal(); };
document.getElementById("compareSlider").oninput = e => { state.split = Number(e.target.value); applySplit(); };

window.addEventListener("hashchange", applyHash);
window.addEventListener("keydown", e => {
  if (e.target && (e.target.tagName === "INPUT" || e.target.tagName === "TEXTAREA")) {
    if (e.key === "Escape") e.target.blur();
    return;
  }
  if (state.modalIdx >= 0) {
    if (e.key === "Escape") closeModal(true);
    else if (e.key === "ArrowLeft" && state.modalIdx > 0) { state.modalIdx--; renderModal(); syncHash(true); }
    else if (e.key === "ArrowRight" && state.modalIdx + 1 < state.flatSteps.length) { state.modalIdx++; renderModal(); syncHash(true); }
    return;
  }
  if (e.key === "/") {
    e.preventDefault();
    document.getElementById("search").focus();
  } else if (state.view === "journey" && (e.key === "[" || e.key === "]")) {
    const ordered = getFilteredJourneys().map(x => x.journey);
    const pos = ordered.findIndex(x => x.name === state.selectedJourney);
    if (e.key === "[" && pos > 0) selectJourney(ordered[pos - 1].name);
    else if (e.key === "]" && pos >= 0 && pos + 1 < ordered.length) selectJourney(ordered[pos + 1].name);
  }
});

applyHash();
</script>
</body>
</html>
"""


def write_gallery(capture_dir: Path, dark_dir: Path = None, baseline_dir: Path = None) -> Path:
    manifest_path = capture_dir / "manifest.json"
    if manifest_path.is_file():
        manifest = load_json(manifest_path)
        if manifest.get("kind") == "component-lab" or ("stories" in manifest and "journeys" not in manifest):
            return write_lab_gallery(capture_dir, manifest)
    data = build_gallery_data(capture_dir, dark_dir, baseline_dir)
    payload = json.dumps(data, ensure_ascii=False).replace("</", "<\\/")
    out = capture_dir / "index.html"
    out.write_text(HTML_TEMPLATE.replace("__GALLERY_JSON__", payload), encoding="utf-8")
    return out


LAB_HTML_TEMPLATE = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Materia Component Lab Golden Gallery</title>
<style>
:root{--bg:#0f131a;--card:#171d27;--border:#2b3444;--fg:#e8eef8;--muted:#9aa8be;--accent:#4c9be8;}
*{box-sizing:border-box;}
body{margin:0;background:var(--bg);color:var(--fg);font:14px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;}
.top{position:sticky;top:0;z-index:10;display:flex;align-items:center;justify-content:space-between;gap:16px;padding:14px 24px;background:rgba(15,19,26,.94);backdrop-filter:blur(8px);border-bottom:1px solid var(--border);}
.top h1{margin:0;font-size:16px;font-weight:600;}.meta{color:var(--muted);font-size:12px;}
.controls{display:flex;gap:8px;}
.btn{border:1px solid var(--border);background:var(--card);color:var(--fg);padding:6px 12px;border-radius:6px;cursor:pointer;font-size:12px;font-weight:600;}
.btn.active{border-color:var(--accent);background:#1b3352;color:#fff;}
main{max-width:1680px;margin:0 auto;padding:24px;display:flex;flex-direction:column;gap:24px;}
.story{background:var(--card);border:1px solid var(--border);border-radius:10px;padding:18px;}
.story-head{display:flex;justify-content:space-between;align-items:flex-start;gap:12px;margin-bottom:14px;}
.eyebrow{display:block;font-size:11px;font-weight:700;letter-spacing:.08em;text-transform:uppercase;color:var(--accent);margin-bottom:2px;}
.story-head h2{margin:0;font-size:16px;}.story-head p{margin:4px 0 0;color:var(--muted);font-size:13px;}
.story-head code{color:var(--muted);background:#0d1117;border:1px solid var(--border);padding:3px 8px;border-radius:5px;font-size:12px;white-space:nowrap;}
.pair{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px;}
@media(max-width:980px){.pair{grid-template-columns:1fr;}}
figure{margin:0;background:#0b0e14;border:1px solid var(--border);border-radius:8px;overflow:hidden;}
figcaption{display:flex;justify-content:space-between;align-items:center;padding:8px 12px;font-size:12px;color:var(--muted);border-bottom:1px solid var(--border);}
figure img{display:block;width:100%;height:auto;cursor:zoom-in;}
#lightbox{position:fixed;inset:0;z-index:50;display:none;align-items:center;justify-content:center;background:rgba(0,0,0,.86);padding:24px;cursor:zoom-out;}
#lightbox.open{display:flex;}#lightbox img{max-width:100%;max-height:100%;border-radius:6px;box-shadow:0 16px 48px rgba(0,0,0,.6);}
</style>
</head>
<body>
<header class="top"><div><h1>Materia Component Lab Golden Gallery</h1>
<div class="meta">__META__</div></div>
<div class="controls">
<button class="btn active" id="scale1" type="button">1&times; Scale</button>
<button class="btn" id="scale2" type="button">2&times; HiDPI</button>
</div></header>
<main>
__CARDS__
</main>
<div id="lightbox"><img alt="Enlarged story capture"></div>
<script>
const s1=document.getElementById("scale1"),s2=document.getElementById("scale2");
function setScale(two){
  s1.classList.toggle("active",!two);s2.classList.toggle("active",two);
  document.querySelectorAll("img[data-1x]").forEach(img=>{
    img.src=two?img.dataset["2x"]:img.dataset["1x"];
    const dim=img.closest("figure").querySelector(".dim");
    if(dim)dim.textContent=two?img.dataset["dim2x"]:img.dataset["dim1x"];
  });
}
s1.onclick=()=>setScale(false);s2.onclick=()=>setScale(true);
const lb=document.getElementById("lightbox"),lbi=lb.querySelector("img");
document.querySelectorAll("figure img").forEach(img=>{
  img.onclick=()=>{lbi.src=img.src;lb.classList.add("open");};
});
lb.onclick=()=>lb.classList.remove("open");
window.addEventListener("keydown",e=>{if(e.key==="Escape")lb.classList.remove("open");});
</script>
</body>
</html>
"""


def _lab_shot_figure(label: str, shot_1x, shot_2x) -> str:
    s1 = shot_1x.get("image", "") if shot_1x else ""
    s2 = shot_2x.get("image", s1) if shot_2x else s1
    d1 = f"{shot_1x['width']}x{shot_1x['height']}" if shot_1x else ""
    d2 = f"{shot_2x['width']}x{shot_2x['height']}" if shot_2x else d1
    return (
        f'<figure><figcaption><span>{html.escape(label)}</span>'
        f'<span class="dim">{html.escape(d1)}</span></figcaption>'
        f'<img src="{html.escape(s1)}" data-1x="{html.escape(s1)}" data-2x="{html.escape(s2)}" '
        f'data-dim1x="{html.escape(d1)}" data-dim2x="{html.escape(d2)}" '
        f'alt="{html.escape(label)} capture"></figure>'
    )


def write_lab_gallery(capture_dir: Path, manifest: dict = None) -> Path:
    if manifest is None:
        manifest_path = capture_dir / "manifest.json"
        if not manifest_path.is_file():
            raise FileNotFoundError(f"No manifest.json in {capture_dir}")
        manifest = load_json(manifest_path)
    stories = manifest.get("stories", [])
    width = manifest.get("logicalWidth", 1280)
    height = manifest.get("logicalHeight", 800)
    cards = []
    for story in stories:
        by_variant = {shot["variant"]: shot for shot in story.get("shots", [])}
        cards.append(
            f'<section class="story" data-group="{html.escape(story.get("group", ""))}">'
            f'<header class="story-head">'
            f'<div><span class="eyebrow">{html.escape(story.get("group", ""))}</span>'
            f'<h2>{html.escape(story.get("title", story.get("id", "")))}</h2>'
            f'<p>{html.escape(story.get("description", ""))}</p></div>'
            f'<code>{html.escape(story.get("id", ""))}</code>'
            f'</header>'
            f'<div class="pair">'
            f'{_lab_shot_figure("Light", by_variant.get("light-1x"), by_variant.get("light-2x"))}'
            f'{_lab_shot_figure("Dark", by_variant.get("dark-1x"), by_variant.get("dark-2x"))}'
            f'</div></section>'
        )
    meta = f"{len(stories)} stories &middot; {width}&times;{height} logical px &middot; Light &amp; Dark &middot; 1&times; &amp; 2&times;"
    page = LAB_HTML_TEMPLATE.replace("__META__", meta).replace("__CARDS__", "\n".join(cards))
    out = capture_dir / "index.html"
    out.write_text(page, encoding="utf-8")
    return out


# --- Curated documentation asset exporter ---------------------------------------------------------------------------

def resolve_crop(crop_spec, meta: dict, img_size: tuple):
    """Computes a pixel crop box (left, top, right, bottom) from a declarative crop spec + step meta.json."""
    if not crop_spec or crop_spec == "full":
        return None
    scale = float(meta.get("pixelScale", 1.0))
    if isinstance(crop_spec, dict) and "rect" in crop_spec:
        rx, ry, rw, rh = [float(v) for v in crop_spec["rect"]]
        left = max(0, round(rx * scale))
        top = max(0, round(ry * scale))
        right = min(img_size[0], round((rx + rw) * scale))
        bottom = min(img_size[1], round((ry + rh) * scale))
        return (left, top, right, bottom) if right > left and bottom > top else None
    widgets = meta.get("widgets", [])
    pad = 0
    wanted_labels = []
    if crop_spec == "viewport":
        wanted_labels = ["Scene perspective GPU view", "2D floor plan"]
    elif isinstance(crop_spec, dict) and "widget" in crop_spec:
        wanted_labels = [crop_spec["widget"]]
        pad = int(crop_spec.get("padding", 0))
    else:
        return None

    matches = [w for w in widgets if w.get("label") in wanted_labels]
    if not matches:
        return None
    best = max(matches, key=lambda w: w["bounds"]["width"] * w["bounds"]["height"])
    b = best["bounds"]
    left = max(0, round((b["x"] - pad) * scale))
    top = max(0, round((b["y"] - pad) * scale))
    right = min(img_size[0], round((b["x"] + b["width"] + pad) * scale))
    bottom = min(img_size[1], round((b["y"] + b["height"] + pad) * scale))
    return (left, top, right, bottom) if right > left and bottom > top else None


def find_step(manifest: dict, journey_name: str, step_name: str):
    for j in manifest.get("journeys", []):
        if j["name"] != journey_name:
            continue
        for s in j.get("steps", []):
            if s["name"] == step_name:
                return j, s
    return None, None


def export_one_shot(entry: dict, capture_dir: Path, out_path: Path):
    from PIL import Image
    manifest = load_json(capture_dir / "manifest.json")
    _, step = find_step(manifest, entry["journey"], entry["step"])
    if step is None:
        raise RuntimeError(f"Step {entry['journey']}/{entry['step']} not found in {capture_dir}")
    meta = load_json(capture_dir / step["meta"])
    with Image.open(capture_dir / step["image"]) as im:
        img = im.convert("RGB")
        box = resolve_crop(entry.get("crop"), meta, img.size)
        if box is not None:
            img = img.crop(box)
        target_w = entry.get("width")
        if target_w and target_w < img.width:
            target_h = round(img.height * target_w / img.width)
            img = img.resize((target_w, target_h), Image.LANCZOS)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        if out_path.suffix.lower() == ".webp":
            img.save(out_path, format="WEBP", quality=int(entry.get("quality", 86)), method=6)
        else:
            img.save(out_path, optimize=True)


def burn_captions(src_mp4: Path, vtt_path: Path, dst_mp4: Path):
    """Burns a WebVTT caption track cleanly into a standalone MP4 (crisp dark bottom bar via libass)."""
    # Escape special characters for FFmpeg filtergraph filename parsing.
    escaped = str(vtt_path).replace("\\", "\\\\").replace(":", "\\:").replace("'", "\\'")
    style = (
        "FontName=DejaVu Sans,FontSize=15,PrimaryColour=&H00F4F6FA&,"
        "BackColour=&H9914171D&,OutlineColour=&H9914171D&,BorderStyle=4,"
        "Outline=6,Shadow=0,Alignment=2,MarginV=18"
    )
    vf = f"subtitles='{escaped}':force_style='{style}'"
    dst_mp4.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
            "-i", str(src_mp4),
            "-vf", vf,
            "-c:v", "libx264", "-preset", "fast", "-crf", "22",
            "-pix_fmt", "yuv420p", "-movflags", "+faststart", "-an",
            str(dst_mp4),
        ],
        check=True,
    )


def burn_capture_videos(capture_dir: Path):
    """Generates `journey-captioned.mp4` beside each journey video that has a `journey.vtt` track."""
    manifest_path = capture_dir / "manifest.json"
    if not manifest_path.is_file():
        return
    manifest = load_json(manifest_path)
    changed = False
    for j in manifest.get("journeys", []):
        if not j.get("video") or not j.get("captions"):
            continue
        src_mp4 = capture_dir / j["video"]
        vtt_path = capture_dir / j["captions"]
        if not src_mp4.is_file() or not vtt_path.is_file():
            continue
        out_rel = f"{j['name']}/journey-captioned.mp4"
        burn_captions(src_mp4, vtt_path, capture_dir / out_rel)
        j["captionedVideo"] = out_rel
        changed = True
    if changed:
        manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


def export_one_clip(entry: dict, capture_dir: Path, out_path: Path, is_dark: bool = False):
    manifest = load_json(capture_dir / "manifest.json")
    journey, start_step = find_step(manifest, entry["journey"], entry["startStep"])
    if journey is None or start_step is None or not journey.get("video"):
        raise RuntimeError(f"Video/startStep {entry['journey']}/{entry['startStep']} not found in {capture_dir}")
    end_step = None
    if entry.get("endStep"):
        _, end_step = find_step(manifest, entry["journey"], entry["endStep"])
    src_video = capture_dir / (journey["captionedVideo"] if entry.get("burnCaptions") and journey.get("captionedVideo") else journey["video"])
    start_t = max(0.0, float(start_step.get("videoTimeSeconds", 0.0)) - float(entry.get("leadSeconds", 0.3)))
    args = ["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-ss", f"{start_t:.3f}", "-i", str(src_video)]
    if end_step is not None:
        end_t = float(end_step.get("videoTimeSeconds", start_t + 4.0)) + float(entry.get("tailSeconds", 1.8))
        duration = max(0.5, end_t - start_t)
        args += ["-t", f"{duration:.3f}"]
    elif entry.get("durationSeconds"):
        args += ["-t", f"{float(entry['durationSeconds']):.3f}"]

    vf_parts = []
    if entry.get("width"):
        w = int(entry["width"])
        vf_parts.append(f"scale={w}:-2:flags=lanczos")
    if vf_parts:
        args += ["-vf", ",".join(vf_parts)]

    out_path.parent.mkdir(parents=True, exist_ok=True)
    base_args = list(args)
    if out_path.suffix.lower() == ".webm":
        args = base_args + ["-c:v", "libvpx-vp9", "-b:v", "0", "-crf", str(int(entry.get("crf", 34))),
                            "-row-mt", "1", "-cpu-used", "4", "-pix_fmt", "yuv420p", "-an", str(out_path)]
    else:
        args = base_args + ["-c:v", "libx264", "-preset", "medium", "-crf", str(int(entry.get("crf", 23))),
                            "-pix_fmt", "yuv420p", "-movflags", "+faststart", "-an", str(out_path)]
    subprocess.run(args, check=True)

    # Optionally emit a sibling WebM for tiny browser playback alongside MP4.
    if entry.get("webm") and out_path.suffix.lower() != ".webm":
        webm_path = out_path.with_suffix(".webm")
        webm_args = base_args + ["-c:v", "libvpx-vp9", "-b:v", "0", "-crf", str(int(entry.get("webmCrf", 34))),
                                 "-row-mt", "1", "-cpu-used", "4", "-pix_fmt", "yuv420p", "-an", str(webm_path)]
        subprocess.run(webm_args, check=True)

    # Also write a matching poster WebP beside the clip if requested.
    if entry.get("poster"):
        poster_path = ROOT / entry["poster"]
        if is_dark:
            poster_path = suffix_dark(poster_path)
        export_one_shot({"journey": entry["journey"], "step": entry.get("posterStep", entry["startStep"]),
                         "crop": entry.get("crop"), "width": entry.get("width")}, capture_dir, poster_path)


def suffix_dark(path: Path) -> Path:
    return path.with_name(f"{path.stem}-dark{path.suffix}")


def cmd_export_docs(args) -> int:
    spec = load_json(args.manifest)
    exported = 0
    for entry in spec.get("items", []):
        kind = entry.get("kind", "shot")
        out_path = ROOT / entry["output"]
        if kind == "shot":
            export_one_shot(entry, args.capture_dir, out_path)
            exported += 1
            print(f"shot {entry['id']} -> {out_path.relative_to(ROOT)}")
            if args.dark_dir and entry.get("dark", True):
                dark_out = suffix_dark(out_path)
                export_one_shot(entry, args.dark_dir, dark_out)
                exported += 1
                print(f"shot {entry['id']} (dark) -> {dark_out.relative_to(ROOT)}")
        elif kind == "clip":
            export_one_clip(entry, args.capture_dir, out_path)
            exported += 1
            print(f"clip {entry['id']} -> {out_path.relative_to(ROOT)}")
            if args.dark_dir and entry.get("dark", False):
                dark_out = suffix_dark(out_path)
                export_one_clip(entry, args.dark_dir, dark_out, is_dark=True)
                exported += 1
                print(f"clip {entry['id']} (dark) -> {dark_out.relative_to(ROOT)}")
        else:
            raise ValueError(f"Unknown export kind {kind!r} in {entry['id']}")
    print(f"Exported {exported} documentation assets.")
    return 0


def run_suite(out_dir: Path, video: bool, dark: bool, scale: float, fps: int, strict: bool, journeys: list,
              pace: float = 1.0):
    flag = f"--video={out_dir}" if video else f"--visual={out_dir}"
    cmd = [
        str(HAXEON), "run", "--project", str(USABILITY_PROJECT), "--",
        flag, f"--scale={scale}", f"--fps={fps}", f"--pace={pace}",
    ]
    if dark:
        cmd.append("--dark")
    if strict:
        cmd.append("--strict")
    cmd.extend(journeys)
    print("+", " ".join(cmd), flush=True)
    result = subprocess.run(cmd, cwd=ROOT)
    return result.returncode


def default_tts_voice(engine: str) -> str:
    if engine == "kokoro":
        return "af_heart"
    if engine == "edge":
        return "en-US-AndrewMultilingualNeural"
    if engine in ("mock", "silent"):
        return "mock-v1"
    return ""


def _write_pcm_wav(path: Path, samples: list, sample_rate: int = 24000):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        raw = bytearray()
        for s in samples:
            v = max(-32767, min(32767, int(round(s * 32767.0))))
            raw.extend(struct.pack("<h", v))
        wf.writeframes(bytes(raw))


def _wav_duration(path: Path) -> float:
    with wave.open(str(path), "rb") as wf:
        rate = wf.getframerate()
        return wf.getnframes() / float(rate) if rate > 0 else 0.0


def _read_wav_mono_pcm(path: Path, target_rate: int = 24000):
    """Reads a mono 16-bit PCM WAV, resampling simply if its rate differs from target_rate."""
    with wave.open(str(path), "rb") as wf:
        channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        rate = wf.getframerate()
        frames = wf.readframes(wf.getnframes())
    if sampwidth != 2:
        raise ValueError(f"Expected 16-bit PCM WAV at {path}, got sampwidth={sampwidth}")
    total_shorts = len(frames) // 2
    raw = struct.unpack(f"<{total_shorts}h", frames)
    if channels > 1:
        mono = [raw[i] for i in range(0, len(raw), channels)]
    else:
        mono = list(raw)
    if rate == target_rate or not mono:
        return mono
    ratio = rate / float(target_rate)
    out_len = max(1, int(round(len(mono) / ratio)))
    return [mono[min(len(mono) - 1, int(i * ratio))] for i in range(out_len)]


def synthesize_mock_wav(text: str, out_wav: Path, silent: bool = False, sample_rate: int = 24000):
    """Deterministic offline TTS stub: duration scales with word count (used for fast unit tests)."""
    words = max(1, len(text.split()))
    duration = max(0.6, min(6.0, 0.35 + words * 0.28))
    count = int(round(duration * sample_rate))
    if silent:
        samples = [0.0] * count
    else:
        freq = 330.0 + (hashlib.sha256(text.encode("utf-8")).digest()[0] % 180)
        fade = max(1, int(sample_rate * 0.03))
        samples = []
        for i in range(count):
            env = 1.0
            if i < fade:
                env = i / float(fade)
            elif i > count - fade:
                env = (count - i) / float(fade)
            samples.append(0.18 * env * math.sin(2.0 * math.pi * freq * (i / float(sample_rate))))
    _write_pcm_wav(out_wav, samples, sample_rate=sample_rate)


_KOKORO_CACHE = {}
DEFAULT_TTS_VENV = Path.home() / ".local/share/materia/tts-venv/bin/python"
DEFAULT_TTS_MODEL_DIRS = [
    Path.home() / ".local/share/materia/tts-models",
    ROOT / "app/build/tts-models",
    Path.cwd(),
]


def _resolve_kokoro_paths() -> tuple:
    model_env = os.environ.get("KOKORO_MODEL_PATH")
    voices_env = os.environ.get("KOKORO_VOICES_PATH")
    model_path = Path(model_env) if model_env else None
    voices_path = Path(voices_env) if voices_env else None
    if model_path is None:
        for d in DEFAULT_TTS_MODEL_DIRS:
            cand = d / "kokoro-v1.0.onnx"
            if cand.is_file():
                model_path = cand
                break
    if voices_path is None:
        for d in DEFAULT_TTS_MODEL_DIRS:
            cand = d / "voices-v1.0.bin"
            if cand.is_file():
                voices_path = cand
                break
    return str(model_path or "kokoro-v1.0.onnx"), str(voices_path or "voices-v1.0.bin")


def _get_kokoro(model_path: str, voices_path: str):
    key = (model_path, voices_path)
    inst = _KOKORO_CACHE.get(key)
    if inst is None:
        from kokoro_onnx import Kokoro
        inst = Kokoro(model_path, voices_path)
        _KOKORO_CACHE[key] = inst
    return inst


def _maybe_reexec_tts_venv(engine: str) -> None:
    """If the requested TTS engine isn't in this Python, transparently re-exec into the local TTS venv."""
    if engine not in ("kokoro", "edge") or os.environ.get("MATERIA_TTS_REEXEC"):
        return
    mod = "kokoro_onnx" if engine == "kokoro" else "edge_tts"
    try:
        __import__(mod)
        return
    except ImportError:
        pass
    venv_py = Path(os.environ.get("MATERIA_TTS_PYTHON", str(DEFAULT_TTS_VENV)))
    if venv_py.is_file() and os.access(venv_py, os.X_OK):
        env = dict(os.environ)
        env["MATERIA_TTS_REEXEC"] = "1"
        os.execve(str(venv_py), [str(venv_py), *sys.argv], env)


def synthesize_tts_clip(engine: str, voice: str, text: str, cache_dir: Path) -> tuple:
    """Synthesizes (or reuses from SHA-256 cache) a WAV narration clip. Returns (wav_path, cache_hit)."""
    cache_dir.mkdir(parents=True, exist_ok=True)
    digest = hashlib.sha256(f"{engine}|{voice}|{text}".encode("utf-8")).hexdigest()
    wav_path = cache_dir / f"{digest}.wav"
    if wav_path.is_file() and wav_path.stat().st_size > 44:
        return wav_path, True

    if engine == "mock":
        synthesize_mock_wav(text, wav_path, silent=False)
    elif engine == "silent":
        synthesize_mock_wav(text, wav_path, silent=True)
    elif engine == "kokoro":
        try:
            import soundfile as sf
            model_path, voices_path = _resolve_kokoro_paths()
            kokoro = _get_kokoro(model_path, voices_path)
        except ImportError as exc:
            raise RuntimeError(
                "TTS engine 'kokoro' requires 'kokoro-onnx' and 'soundfile' packages installed."
            ) from exc
        samples, sample_rate = kokoro.create(text, voice=voice, speed=1.0, lang="en-us")
        sf.write(str(wav_path), samples, sample_rate, subtype="PCM_16")
    elif engine == "edge":
        try:
            import asyncio
            import edge_tts
        except ImportError as exc:
            raise RuntimeError("TTS engine 'edge' requires the 'edge-tts' package installed.") from exc
        with tempfile.NamedTemporaryFile(suffix=".mp3", delete=False) as tmp:
            mp3_path = Path(tmp.name)
        try:
            async def _gen():
                communicate = edge_tts.Communicate(text, voice)
                await communicate.save(str(mp3_path))
            asyncio.run(_gen())
            subprocess.run(
                ["ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
                 "-i", str(mp3_path), "-ar", "24000", "-ac", "1", "-c:a", "pcm_s16le", str(wav_path)],
                check=True,
            )
        finally:
            mp3_path.unlink(missing_ok=True)
    else:
        raise ValueError(f"Unsupported TTS engine: {engine!r}")
    return wav_path, False


def _probe_duration(video_path: Path) -> float:
    out = subprocess.check_output(
        ["ffprobe", "-v", "error", "-show_entries", "format=duration",
         "-of", "default=noprint_wrappers=1:nokey=1", str(video_path)],
        text=True,
    ).strip()
    return float(out)


_VTT_TIME_RE = re.compile(
    r"^(?:(\d+):)?(\d{2}):(\d{2})[.,](\d{3})\s*-->\s*(?:(\d+):)?(\d{2}):(\d{2})[.,](\d{3})"
)


def _parse_vtt_seconds(hr, mn, sec, ms) -> float:
    return (int(hr or 0) * 3600) + (int(mn) * 60) + int(sec) + (int(ms) / 1000.0)


def parse_vtt(vtt_path: Path) -> list:
    """Parses a WebVTT file into JSON-serializable `[{start, end, text}]` cues for reliable browser playback."""
    if not vtt_path or not vtt_path.is_file():
        return []
    cues = []
    lines = vtt_path.read_text(encoding="utf-8", errors="replace").splitlines()
    i = 0
    while i < len(lines):
        m = _VTT_TIME_RE.match(lines[i].strip())
        if m:
            start = _parse_vtt_seconds(m.group(1), m.group(2), m.group(3), m.group(4))
            end = _parse_vtt_seconds(m.group(5), m.group(6), m.group(7), m.group(8))
            i += 1
            text_lines = []
            while i < len(lines) and lines[i].strip() != "":
                text_lines.append(lines[i].strip())
                i += 1
            text = " ".join(text_lines).strip()
            if text:
                cues.append({"start": round(start, 3), "end": round(end, 3), "text": text})
        else:
            i += 1
    return cues


def _format_vtt_time(seconds: float) -> str:
    total_ms = max(0, int(round(seconds * 1000.0)))
    ms = total_ms % 1000
    total_sec = total_ms // 1000
    sec = total_sec % 60
    total_min = total_sec // 60
    minute = total_min % 60
    hr = total_min // 60
    return f"{hr:02d}:{minute:02d}:{sec:02d}.{ms:03d}"


def _build_master_narration_wav(clips: list, total_duration: float, out_wav: Path, sample_rate: int = 24000):
    """Mixes `(start_sec, wav_path)` clips into one sample-exact mono 16-bit PCM WAV track."""
    total_samples = max(1, int(math.ceil(total_duration * sample_rate)))
    buf = [0] * total_samples
    for start_sec, wav_path in clips:
        pcm = _read_wav_mono_pcm(wav_path, target_rate=sample_rate)
        offset = max(0, int(round(start_sec * sample_rate)))
        end = min(total_samples, offset + len(pcm))
        for i in range(offset, end):
            mixed = buf[i] + pcm[i - offset]
            buf[i] = -32767 if mixed < -32767 else (32767 if mixed > 32767 else mixed)
    out_wav.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(out_wav), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(struct.pack(f"<{len(buf)}h", *buf))


def narrate_journey(jdir: Path, src_mp4: Path, events_path: Path, engine: str, voice: str, cache_dir: Path,
                    breath_seconds: float = NARRATION_BREATH_SECONDS) -> dict:
    """Synthesizes milestone TTS clips, freeze-pads video segments so narration never overlaps, muxes audio into
    `journey-narrated.mp4`, and writes time-shifted `journey-narrated.vtt`."""
    raw_events = load_json(events_path)
    cues = [e for e in raw_events if e.get("kind") == "step" and str(e.get("text", "")).strip()]
    if not cues:
        return {"skipped": True, "reason": "no milestone cues"}
    cues.sort(key=lambda e: float(e.get("startSeconds", 0.0)))

    orig_dur = _probe_duration(src_mp4)
    cache_hits = 0
    synthesized = 0
    clip_info = []
    for cue in cues:
        text = str(cue["text"]).strip()
        wav_path, hit = synthesize_tts_clip(engine, voice, text, cache_dir)
        if hit:
            cache_hits += 1
        else:
            synthesized += 1
        clip_info.append({
            "origStart": max(0.0, min(orig_dur, float(cue.get("startSeconds", 0.0)))),
            "phase": str(cue.get("phase", "after")),
            "holdSeconds": max(0.0, float(cue.get("holdSeconds", 0.0))),
            "text": text,
            "wav": wav_path,
            "clipDur": _wav_duration(wav_path),
        })

    # Compute freeze-pad duration needed so spoken audio + breathing room never overlaps or bleeds across steps:
    # - "after" cues with a known holdSeconds pad their settled hold frame before the next step's actions begin.
    # - "before" cues speak naturally over the actions they introduce, padding at the end of their step if needed.
    cum_pad = 0.0
    shifted_cues = []
    segments = []
    cursor = 0.0
    for i, item in enumerate(clip_info):
        next_start = clip_info[i + 1]["origStart"] if i + 1 < len(clip_info) else orig_dur
        full_gap = max(0.0, next_start - item["origStart"])
        if item["phase"] == "after" and item["holdSeconds"] > 0.05:
            available_gap = min(full_gap, item["holdSeconds"])
        else:
            available_gap = full_gap
        needed_gap = item["clipDur"] + breath_seconds
        pad_dur = max(0.0, needed_gap - available_gap)
        item["pad"] = pad_dur
        item["newStart"] = item["origStart"] + cum_pad

        if pad_dur > 0.01:
            if item["phase"] == "before":
                anchor = min(orig_dur, max(item["origStart"] + 0.05, next_start - 0.05))
            else:
                anchor = min(orig_dur, item["origStart"] + 0.05)
        else:
            anchor = next_start
        item["padAnchor"] = anchor
        if anchor > cursor + 0.005:
            segments.append((cursor, anchor, 0.0))
            cursor = anchor
        if pad_dur > 0.01:
            if not segments:
                segments.append((0.0, min(orig_dur, max(0.05, anchor)), pad_dur))
                cursor = min(orig_dur, max(0.05, anchor))
            else:
                s0, s1, prev_pad = segments[-1]
                segments[-1] = (s0, s1, prev_pad + pad_dur)
        cum_pad += pad_dur

    if cursor < orig_dur - 0.005:
        segments.append((cursor, orig_dur, 0.0))

    total_dur = orig_dur + cum_pad
    for i, item in enumerate(clip_info):
        next_new_start = clip_info[i + 1]["newStart"] if i + 1 < len(clip_info) else total_dur
        shifted_cues.append({
            "startSeconds": item["newStart"],
            "endSeconds": max(item["newStart"] + 0.2, next_new_start),
            "text": item["text"],
            "wav": item["wav"],
        })

    out_mp4 = jdir / "journey-narrated.mp4"
    out_vtt = jdir / "journey-narrated.vtt"

    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp_wav:
        master_wav = Path(tmp_wav.name)
    try:
        _build_master_narration_wav(
            [(c["startSeconds"], c["wav"]) for c in shifted_cues],
            total_duration=total_dur,
            out_wav=master_wav,
        )
        if not segments:
            segments = [(0.0, orig_dur, 0.0)]
        fc_parts = []
        concat_inputs = []
        for idx, (s0, s1, pad) in enumerate(segments):
            label = f"v{idx}"
            chain = f"[0:v]trim=start={s0:.3f}:end={s1:.3f},setpts=PTS-STARTPTS"
            if pad > 0.01:
                chain += f",tpad=stop_mode=clone:stop_duration={pad:.3f}"
            chain += f"[{label}]"
            fc_parts.append(chain)
            concat_inputs.append(f"[{label}]")
        fc_parts.append(f"{''.join(concat_inputs)}concat=n={len(segments)}:v=1:a=0[vout]")
        filter_complex = ";".join(fc_parts)

        subprocess.run(
            [
                "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
                "-i", str(src_mp4),
                "-i", str(master_wav),
                "-filter_complex", filter_complex,
                "-map", "[vout]",
                "-map", "1:a",
                "-c:v", "libx264", "-preset", "fast", "-crf", "22",
                "-pix_fmt", "yuv420p",
                "-c:a", "aac", "-b:a", "128k",
                "-movflags", "+faststart",
                "-shortest",
                str(out_mp4),
            ],
            check=True,
        )
    finally:
        master_wav.unlink(missing_ok=True)

    vtt_lines = ["WEBVTT", ""]
    for cue in shifted_cues:
        vtt_lines.append(f"{_format_vtt_time(cue['startSeconds'])} --> {_format_vtt_time(cue['endSeconds'])}")
        vtt_lines.append(cue["text"])
        vtt_lines.append("")
    out_vtt.write_text("\n".join(vtt_lines), encoding="utf-8")

    return {
        "skipped": False,
        "cues": len(shifted_cues),
        "cacheHits": cache_hits,
        "synthesized": synthesized,
        "originalDuration": round(orig_dur, 3),
        "narratedDuration": round(total_dur, 3),
        "padAdded": round(cum_pad, 3),
        "padPoints": [(item["padAnchor"], item["pad"]) for item in clip_info if item["pad"] > 0.01],
        "narratedVideo": f"{jdir.name}/journey-narrated.mp4",
        "narratedCaptions": f"{jdir.name}/journey-narrated.vtt",
    }


def narrate_capture_dir(capture_dir: Path, engine: str, voice: str = None,
                        cache_dir: Path = DEFAULT_TTS_CACHE, only: set = None) -> dict:
    if engine == "none":
        return {"narrated": 0, "skipped": 0}
    chosen_voice = voice or default_tts_voice(engine)
    manifest_path = capture_dir / "manifest.json"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"No manifest.json in {capture_dir}")
    manifest = load_json(manifest_path)
    changed = False
    narrated = 0
    skipped = 0
    for j in manifest.get("journeys", []):
        if only and j["name"] not in only:
            continue
        if not j.get("video"):
            skipped += 1
            continue
        jdir = capture_dir / j["name"]
        src_mp4 = capture_dir / j["video"]
        events_path = jdir / "events.json"
        if not src_mp4.is_file() or not events_path.is_file():
            skipped += 1
            continue
        stats = narrate_journey(jdir, src_mp4, events_path, engine=engine, voice=chosen_voice, cache_dir=cache_dir)
        if stats.get("skipped"):
            skipped += 1
            continue
        j["narratedVideo"] = stats["narratedVideo"]
        j["narratedCaptions"] = stats["narratedCaptions"]
        j["ttsEngine"] = engine
        j["ttsVoice"] = chosen_voice
        pad_points = stats.get("padPoints", [])
        for step in j.get("steps", []):
            orig_t = float(step.get("videoTimeSeconds", 0.0))
            shift = sum(pad for orig_s, pad in pad_points if orig_s < orig_t - 1e-3)
            step["narratedVideoTimeSeconds"] = round(orig_t + shift, 3)
        changed = True
        narrated += 1
        print(
            f"narrate {j['name']}: {stats['cues']} cues "
            f"({stats['cacheHits']} cached, {stats['synthesized']} synth), "
            f"{stats['originalDuration']:.2f}s -> {stats['narratedDuration']:.2f}s",
            flush=True,
        )
    if changed:
        manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    return {"narrated": narrated, "skipped": skipped}


def cmd_narrate(args) -> int:
    _maybe_reexec_tts_venv(args.tts_engine)
    only = {name.strip() for item in (args.only or []) for name in item.split(",") if name.strip()} or None
    capture_dir = args.capture_dir.resolve()
    narrate_capture_dir(
        capture_dir,
        engine=args.tts_engine,
        voice=args.tts_voice,
        cache_dir=args.cache_dir.resolve(),
        only=only,
    )
    dark_dir = args.dark_dir.resolve() if args.dark_dir else None
    if dark_dir and (dark_dir / "manifest.json").is_file():
        narrate_capture_dir(
            dark_dir,
            engine=args.tts_engine,
            voice=args.tts_voice,
            cache_dir=args.cache_dir.resolve(),
            only=only,
        )
    if not args.no_gallery:
        gallery = write_gallery(capture_dir, dark_dir=dark_dir)
        print(f"Gallery: file://{gallery}")
    return 0


def cmd_run(args) -> int:
    if args.narrate and args.video and args.tts_engine != "none":
        _maybe_reexec_tts_venv(args.tts_engine)
    journeys = [name.strip() for item in (args.only or []) for name in item.split(",") if name.strip()]
    out_dir = args.out.resolve()
    dark_dir = out_dir.with_name(out_dir.name + "-dark") if args.both_themes else None

    code = run_suite(out_dir, args.video, args.dark and not args.both_themes, args.scale, args.fps, args.strict,
                     journeys, pace=args.pace)
    if dark_dir is not None:
        dark_code = run_suite(dark_dir, args.video, True, args.scale, args.fps, args.strict, journeys, pace=args.pace)
        code = code or dark_code

    if (out_dir / "manifest.json").is_file():
        if args.narrate and args.video and args.tts_engine != "none":
            narrate_capture_dir(out_dir, engine=args.tts_engine, voice=args.tts_voice,
                                cache_dir=args.tts_cache.resolve())
            if dark_dir is not None and (dark_dir / "manifest.json").is_file():
                narrate_capture_dir(dark_dir, engine=args.tts_engine, voice=args.tts_voice,
                                    cache_dir=args.tts_cache.resolve())
        if args.burn_captions and args.video:
            burn_capture_videos(out_dir)
            if dark_dir is not None and (dark_dir / "manifest.json").is_file():
                burn_capture_videos(dark_dir)
        gallery = write_gallery(out_dir, dark_dir=dark_dir, baseline_dir=args.baseline)
        print(f"Gallery: file://{gallery}")
        if args.export_docs:
            export_args = argparse.Namespace(manifest=args.export_docs, capture_dir=out_dir, dark_dir=dark_dir)
            export_code = cmd_export_docs(export_args)
            code = code or export_code
    return code


def cmd_gallery(args) -> int:
    gallery = write_gallery(args.capture_dir.resolve(),
                            dark_dir=args.dark_dir.resolve() if args.dark_dir else None,
                            baseline_dir=args.baseline.resolve() if args.baseline else None)
    print(f"Gallery: file://{gallery}")
    return 0


def cmd_lab(args) -> int:
    gallery = write_lab_gallery(args.capture_dir.resolve())
    print(f"Component Lab gallery: file://{gallery}")
    return 0


_RANGE_RE = re.compile(r"^bytes=(\d*)-(\d*)$")


class RangeRequestHandler(SimpleHTTPRequestHandler):
    """HTTP/1.1 static file handler with RFC 7233 byte-range support so HTML5 <video> scrubbing works cleanly."""
    protocol_version = "HTTP/1.1"

    def send_head(self):
        path = self.translate_path(self.path)
        if os.path.isdir(path) or not os.path.isfile(path):
            return super().send_head()

        ctype = self.guess_type(path)
        try:
            f = open(path, "rb")
        except OSError:
            self.send_error(HTTPStatus.NOT_FOUND, "File not found")
            return None

        try:
            fs = os.fstat(f.fileno())
            size = fs.st_size
            range_hdr = self.headers.get("Range")
            self._byte_range = None

            if range_hdr:
                m = _RANGE_RE.match(range_hdr.strip())
                if not m or (m.group(1) == "" and m.group(2) == ""):
                    f.close()
                    self.send_response(HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE)
                    self.send_header("Content-Range", f"bytes */{size}")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return None
                if m.group(1) == "":
                    suffix = int(m.group(2))
                    start = max(0, size - suffix)
                    end = size - 1
                else:
                    start = int(m.group(1))
                    end = int(m.group(2)) if m.group(2) else size - 1
                if size == 0 or start >= size or start > end:
                    f.close()
                    self.send_response(HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE)
                    self.send_header("Content-Range", f"bytes */{size}")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return None
                end = min(end, size - 1)
                length = end - start + 1
                f.seek(start)
                self._byte_range = (start, length)
                self.send_response(HTTPStatus.PARTIAL_CONTENT)
                self.send_header("Content-type", ctype)
                self.send_header("Accept-Ranges", "bytes")
                self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
                self.send_header("Content-Length", str(length))
                self.send_header("Last-Modified", self.date_time_string(fs.st_mtime))
                self.end_headers()
                return f

            self.send_response(HTTPStatus.OK)
            self.send_header("Content-type", ctype)
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(size))
            self.send_header("Last-Modified", self.date_time_string(fs.st_mtime))
            self.end_headers()
            return f
        except Exception:
            f.close()
            raise

    def copyfile(self, source, outputfile):
        byte_range = getattr(self, "_byte_range", None)
        try:
            if byte_range is None:
                shutil.copyfileobj(source, outputfile)
                return
            remaining = byte_range[1]
            while remaining > 0:
                chunk = source.read(min(65536, remaining))
                if not chunk:
                    break
                outputfile.write(chunk)
                remaining -= len(chunk)
        except (BrokenPipeError, ConnectionResetError):
            pass


def make_gallery_server(directory: Path, host: str = "127.0.0.1", port: int = 4322) -> ThreadingHTTPServer:
    root = str(directory.resolve())

    class _BoundHandler(RangeRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=root, **kwargs)

    return ThreadingHTTPServer((host, port), _BoundHandler)


def audit_journey(capture_dir: Path, journey: dict, cache_dir: Path = DEFAULT_TTS_CACHE,
                  check_frames: bool = False, max_burst_seconds: float = 16.0) -> list:
    """Audits a recorded walkthrough journey for video/narration quality regressions."""
    warnings = []
    name = journey["name"]
    tier = journey.get("tier") or ("qa" if name in QA_JOURNEYS else "walkthrough")
    if tier == "qa" or not journey.get("video"):
        return warnings

    jdir = capture_dir / name
    events_path = jdir / "events.json"
    src_mp4 = capture_dir / journey["video"]
    events = load_json(events_path) if events_path.is_file() else []
    cues = [e for e in events if e.get("kind") == "step" and str(e.get("text", "")).strip()]

    if not cues:
        warnings.append("no milestone narration cues recorded in events.json")
    else:
        orig_dur = _probe_duration(src_mp4) if src_mp4.is_file() else float(cues[-1].get("endSeconds", 0.0))
        engine = journey.get("ttsEngine") or "kokoro"
        voice = journey.get("ttsVoice") or default_tts_voice(engine)
        for i, cue in enumerate(cues):
            text = str(cue.get("text", "")).strip()
            phase = str(cue.get("phase", "after"))
            hold_sec = float(cue.get("holdSeconds", 0.0))
            start_s = float(cue.get("startSeconds", 0.0))
            next_s = float(cues[i + 1].get("startSeconds", orig_dur)) if i + 1 < len(cues) else orig_dur
            span = max(0.0, next_s - start_s)

            if text.lower() == "launch":
                warnings.append(f"cue {i + 1}: boilerplate 'Launch' cue at {start_s:.1f}s")
            elif len(text.split()) <= 4:
                warnings.append(f"cue {i + 1}: terse non-explanatory cue ({text!r})")

            limit = max_burst_seconds if phase == "before" else max(8.0, max_burst_seconds - 4.0)
            active_span = span if phase == "before" else max(0.0, span - (hold_sec or 1.8))
            if active_span > limit:
                warnings.append(
                    f"cue {i + 1} ({start_s:.1f}s): long un-narrated burst ({active_span:.1f}s > {limit:.1f}s)"
                )

            if phase == "after" and hold_sec <= 0.0 and span > 2.5 and journey.get("narratedVideo"):
                wav = cache_dir / f"{engine}-{tts_cache_key(engine, voice, text)}.wav"
                if wav.is_file():
                    tts_dur = _wav_duration(wav)
                    if tts_dur > 2.2 and (span - 1.8) > 0.5:
                        warnings.append(
                            f"cue {i + 1} ({start_s:.1f}s): legacy 'after' cue ({tts_dur:.1f}s TTS) may bleed into next action"
                        )

    vid_steps = [s for s in journey.get("steps", []) if s.get("inVideo", True)]
    for i in range(1, len(vid_steps)):
        prev_t = float(vid_steps[i - 1].get("videoTimeSeconds", 0.0))
        curr_t = float(vid_steps[i].get("videoTimeSeconds", 0.0))
        if abs(curr_t - prev_t) < 0.05:
            warnings.append(
                f"step '{vid_steps[i]['name']}': 0.0s gap after '{vid_steps[i - 1]['name']}' (possible teleport)"
            )

    if check_frames and src_mp4.is_file():
        probe = json.loads(subprocess.check_output(
            ["ffprobe", "-v", "error", "-select_streams", "v:0",
             "-show_entries", "stream=width,height", "-of", "json", str(src_mp4)],
            text=True,
        ))
        streams = probe.get("streams", [])
        if streams:
            w = int(streams[0]["width"])
            h = int(streams[0]["height"])
            if w >= 1200 and h >= 700:
                raw = subprocess.check_output(
                    ["ffmpeg", "-v", "error", "-i", str(src_mp4),
                     "-vf", "fps=2", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"]
                )
                fb = w * h * 3
                n_frames = len(raw) // fb
                pts = [(50, 50), (50, h // 2), (w - 50, h // 2), (w // 2, 50)]
                hits = 0
                for fi in range(n_frames):
                    off = fi * fb
                    if all(
                        abs(raw[off + (y * w + x) * 3] - 24) <= 6
                        and abs(raw[off + (y * w + x) * 3 + 1] - 26) <= 6
                        and abs(raw[off + (y * w + x) * 3 + 2] - 31) <= 6
                        for x, y in pts
                    ):
                        hits += 1
                if hits > 0:
                    warnings.append(f"video contains {hits} letterboxed resize frame(s) (#181A1F border)")

    return warnings


def audit_capture_dir(capture_dir: Path, only: set = None, cache_dir: Path = DEFAULT_TTS_CACHE,
                      check_frames: bool = False, max_burst_seconds: float = 16.0) -> dict:
    manifest_path = capture_dir / "manifest.json"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"No manifest.json in {capture_dir}")
    manifest = load_json(manifest_path)
    results = {}
    for j in manifest.get("journeys", []):
        if only and j["name"] not in only:
            continue
        tier = j.get("tier") or ("qa" if j["name"] in QA_JOURNEYS else "walkthrough")
        if tier == "qa" or not j.get("video"):
            continue
        results[j["name"]] = audit_journey(
            capture_dir, j, cache_dir=cache_dir, check_frames=check_frames, max_burst_seconds=max_burst_seconds
        )
    return results


def cmd_audit(args) -> int:
    only = {name.strip() for item in (args.only or []) for name in item.split(",") if name.strip()} or None
    results = audit_capture_dir(
        args.capture_dir.resolve(),
        only=only,
        cache_dir=args.cache_dir.resolve(),
        check_frames=args.check_frames,
        max_burst_seconds=args.max_burst,
    )
    total_warnings = 0
    for name, warns in results.items():
        if warns:
            total_warnings += len(warns)
            print(f"WARN {name} ({len(warns)}):")
            for w in warns:
                print(f"  - {w}")
        else:
            print(f"OK   {name}")
    print(f"Audited {len(results)} walkthrough video(s): {total_warnings} warning(s)")
    return 1 if (args.strict and total_warnings > 0) else 0


def cmd_serve(args) -> int:
    directory = args.directory.resolve()
    server = make_gallery_server(directory, host=args.bind, port=args.port)
    actual_port = server.server_address[1]
    print(f"Serving {directory} at http://{args.bind}:{actual_port}/ (HTTP/1.1 with Range support)", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    p_run = sub.add_parser("run", help="run UsabilitySuite headlessly with GPU capture and generate index.html")
    p_run.add_argument("--out", type=Path, default=DEFAULT_OUT, help="output directory (default: app/build/usability-visual)")
    p_run.add_argument("--video", action="store_true", help="record smooth MP4 journey videos in addition to step PNGs")
    p_run.add_argument("--burn-captions", action="store_true",
                       help="also render journey-captioned.mp4 with WebVTT captions burned in")
    p_run.add_argument("--narrate", action="store_true",
                       help="synthesize hash-cached TTS voiceover and write journey-narrated.mp4")
    p_run.add_argument("--tts-engine", choices=["kokoro", "edge", "mock", "silent", "none"], default="kokoro",
                       help="TTS backend used with --narrate (default: kokoro)")
    p_run.add_argument("--tts-voice", default=None, help="optional voice id override for the TTS backend")
    p_run.add_argument("--tts-cache", type=Path, default=DEFAULT_TTS_CACHE,
                       help="directory for SHA-256 cached TTS WAV clips")
    p_run.add_argument("--dark", action="store_true", help="capture in dark theme")
    p_run.add_argument("--both-themes", action="store_true", help="capture light and dark themes and link side-by-side")
    p_run.add_argument("--scale", type=float, default=1.0, help="pixel scale (1.0 default, 2.0 for HiDPI docs)")
    p_run.add_argument("--fps", type=int, default=30, help="video frame rate (default: 30)")
    p_run.add_argument("--pace", type=float, default=1.0,
                       help="video pacing multiplier (1.0 default human-readable, <1 faster, >1 slower)")
    p_run.add_argument("--strict", action="store_true", help="fail on UiAudit findings and observations")
    p_run.add_argument("--only", action="append", metavar="NAME[,NAME]", help="journeys to run (repeatable)")
    p_run.add_argument("--baseline", type=Path, help="previous capture directory for pixel diffing")
    p_run.add_argument("--export-docs", type=Path, help="also export curated doc shots/clips from this manifest")
    p_run.set_defaults(func=cmd_run)

    p_gal = sub.add_parser("gallery", help="generate index.html from an existing capture directory")
    p_gal.add_argument("capture_dir", type=Path)
    p_gal.add_argument("--dark-dir", type=Path, help="dark-theme capture directory to pair with light")
    p_gal.add_argument("--baseline", type=Path, help="baseline capture directory for pixel diffing")
    p_gal.set_defaults(func=cmd_gallery)

    p_lab = sub.add_parser("lab", help="generate Component Lab golden index.html from manifest.json")
    p_lab.add_argument("capture_dir", type=Path)
    p_lab.set_defaults(func=cmd_lab)

    p_exp = sub.add_parser("export-docs", help="export curated documentation screenshots and clips from a manifest")
    p_exp.add_argument("--manifest", type=Path, required=True)
    p_exp.add_argument("--capture-dir", type=Path, required=True)
    p_exp.add_argument("--dark-dir", type=Path, help="optional dark-theme capture directory")
    p_exp.set_defaults(func=cmd_export_docs)

    p_nar = sub.add_parser("narrate", help="synthesize hash-cached TTS voiceover into journey-narrated.mp4")
    p_nar.add_argument("capture_dir", type=Path)
    p_nar.add_argument("--dark-dir", type=Path, help="optional dark-theme capture directory")
    p_nar.add_argument("--tts-engine", choices=["kokoro", "edge", "mock", "silent", "none"], default="kokoro")
    p_nar.add_argument("--tts-voice", default=None)
    p_nar.add_argument("--cache-dir", type=Path, default=DEFAULT_TTS_CACHE)
    p_nar.add_argument("--only", action="append", metavar="NAME[,NAME]", help="journeys to narrate (repeatable)")
    p_nar.add_argument("--no-gallery", action="store_true", help="skip regenerating index.html")
    p_nar.set_defaults(func=cmd_narrate)

    p_srv = sub.add_parser("serve", help="serve a gallery directory over HTTP/1.1 with byte-range video seeking")
    p_srv.add_argument("--dir", dest="directory", type=Path, default=ROOT / "app/build",
                       help="directory to serve (default: app/build)")
    p_srv.add_argument("--bind", default="127.0.0.1", help="bind address (default: 127.0.0.1)")
    p_srv.add_argument("--port", type=int, default=4322, help="TCP port (default: 4322)")
    p_srv.set_defaults(func=cmd_serve)

    p_aud = sub.add_parser("audit", help="audit recorded walkthrough videos for pacing, cue quality, and resize flashes")
    p_aud.add_argument("capture_dir", type=Path)
    p_aud.add_argument("--only", action="append", metavar="NAME[,NAME]", help="journeys to audit (repeatable)")
    p_aud.add_argument("--cache-dir", type=Path, default=DEFAULT_TTS_CACHE)
    p_aud.add_argument("--check-frames", action="store_true",
                       help="decode videos at 2 fps via ffmpeg to detect letterboxed resize frames")
    p_aud.add_argument("--max-burst", type=float, default=16.0,
                       help="maximum un-narrated action burst in seconds before warning (default: 16.0)")
    p_aud.add_argument("--strict", action="store_true", help="exit non-zero if any warnings are found")
    p_aud.set_defaults(func=cmd_audit)

    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
