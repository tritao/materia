"""Capture FreeCAD Cabinetry's standard base carcass blank dimensions."""
import json
import os
from pathlib import Path

from Cabinetry.Core import Defaults
from Cabinetry.Core.CabinetBodyPlan import build_cabinet_body_plan
from Cabinetry.Core.Model import CabinetSpec


spec = CabinetSpec(
    width_mm=Defaults.DEFAULT_CABINET_WIDTH_MM,
    height_mm=Defaults.DEFAULT_CABINET_HEIGHT_MM,
    depth_mm=Defaults.DEFAULT_CABINET_DEPTH_MM,
    left_side_thickness_mm=Defaults.DEFAULT_PANEL_THICKNESS_MM,
    right_side_thickness_mm=Defaults.DEFAULT_PANEL_THICKNESS_MM,
    top_thickness_mm=Defaults.DEFAULT_TOP_THICKNESS_MM,
    bottom_thickness_mm=Defaults.DEFAULT_BOTTOM_THICKNESS_MM,
    back_thickness_mm=Defaults.DEFAULT_BACK_THICKNESS_MM,
    toe_kick_height_mm=Defaults.DEFAULT_TOE_KICK_HEIGHT_MM,
    toe_kick_setback_mm=Defaults.DEFAULT_TOE_KICK_SETBACK_MM,
    carcass_material="carcass", back_material="back", front_material="front",
    cabinet_id="reference", front_thickness_mm=18, shelf_thickness_mm=18, shelf_setback_mm=0,
)
panel_keys = {"left_side": "left", "right_side": "right", "toe_kick": "plinth"}
records = []
for panel in build_cabinet_body_plan(spec).panels:
    key = panel.panel_id.split(":")[-1]
    records.append([panel_keys.get(key, key), panel.material, panel.length_mm, panel.width_mm, panel.thickness_mm])
Path(os.environ["CABINETRYKIT_FIXTURE_OUTPUT"]).write_text(json.dumps(records, indent=2) + "\n", encoding="utf-8")
