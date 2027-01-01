"""Shared paths, journey taxonomy, and JSON helpers for visual-gallery."""

import json
import os
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[3]


def get_haxeon_bin() -> Path:
    """Returns the configured `haxeon` executable, honoring `HAXEON_BIN` over the submodule wrapper."""
    env_bin = os.environ.get("HAXEON_BIN", "").strip()
    if env_bin:
        return Path(env_bin).expanduser().resolve()
    return ROOT / "haxeon/scripts/haxeon"


def find_hl_binary(haxeon_bin: Path = None):
    """Resolves a sibling `hl` VM next to `haxeon_bin` (or under `haxeon/out/sdk/bin/hl`), or returns None."""
    hx = haxeon_bin if haxeon_bin is not None else get_haxeon_bin()
    candidates = [
        hx.parent / "hl",
        ROOT / "haxeon/out/sdk/bin/hl",
    ]
    for cand in candidates:
        if cand.is_file() and os.access(cand, os.X_OK):
            return cand.resolve()
    return None


HAXEON = get_haxeon_bin()
USABILITY_PROJECT = ROOT / "app/tests/usability/haxeon.toml"
DEFAULT_OUT = ROOT / "app/build/usability-visual"
DEFAULT_TTS_CACHE = ROOT / "app/build/tts-cache"
NARRATION_BREATH_SECONDS = 0.45

FLAGSHIP_JOURNEYS = frozenset({
    "startPageDiscovery",
    "basicSceneEditing",
    "sketchPreservation",
    "cadFirstPartFromScratch",
    "cadPartInspectAndEdit",
    "cadPartHistoryAndRecovery",
    "cadMultiPartAssemblyAuthoring",
    "extensionsManagerJourney",
    "bimBeginnerWorkflow",
    "sheetMetalAndAssemblyJourney",
    "machineControlAndCnc",
    "roboticsTendingVisionJourney",
})


def resolve_flagship_journeys(manifest: dict) -> set:
    """Returns flagship journey names from `manifest.json` (`flagship: true`), falling back to `FLAGSHIP_JOURNEYS`
    for pre-existing manifests that omit the `flagship` field."""
    journeys = manifest.get("journeys", [])
    if any("flagship" in j for j in journeys):
        return {j["name"] for j in journeys if j.get("flagship") is True}
    return set(FLAGSHIP_JOURNEYS)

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

