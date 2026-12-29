"""Capture laid-out face boards, opening liners, and frame members from FreeCAD."""
import json
import os
from pathlib import Path

import FreeCAD as App
from LightSteelFraming import Settings
from LightSteelFraming.Framing import Framing
from LightSteelFraming.FramingSheating import sheatFrameElement
from LightSteelFraming.Sheating import WallAssemblyName, get_wall_assembly_layers
from LightSteelFraming.WallData import WallData, WallType, WindowData
from LightSteelFraming.elements.WallFrame import (
    WallFrame,
    build_frame_generation_data_from_wall_data,
    get_opening_liner_expansion_thickness,
)


def capture(name, length, window_x):
    profile = Settings.GetCProfileType()
    layers = get_wall_assembly_layers(name)
    exterior = name.value.startswith("Exterior")
    wall = WallData(
        bim_wall=None, type=WallType.EXTERIOR if exterior else WallType.INTERIOR,
        origin=App.Vector(), end=App.Vector(length, 0, 0), length=length, height=3000,
        windows=[WindowData(1100, 0, 900, 2100), WindowData(window_x, 900, 1200, 1200)],
        sheating_data=layers, stud_profile=profile, track_profile=profile,
        interior_on_positive_y=exterior,
    )
    data, _ = build_frame_generation_data_from_wall_data(wall)
    frame = Framing(data)
    cuts = [(o.x, o.y, o.x + o.width, o.y + o.height) for o in data.windows]
    gauge = get_opening_liner_expansion_thickness(layers)
    negative, positive = WallFrame._get_wall_side_thicknesses(wall)
    sheets = []
    for layer in layers:
        layer.thickness_offset = sum(
            other.thickness for other in layers
            if layer.stacking_key is not None and other.stacking_key == layer.stacking_key
            and other.outer_index < layer.outer_index
        )
        for obj in sheatFrameElement(data, layer, cuts, length, wall.height, gauge,
                                    total_wall_width=negative + positive,
                                    negative_side_thickness=negative,
                                    interior_on_positive_y=exterior):
            obj.recompute()
            box = obj.Shape.BoundBox
            assert box.isValid() and obj.Shape.Volume > 0
            sheets.append(dict(
                material=layer.material_type.name, thickness=layer.thickness,
                bounds=[box.XMin, box.YMin - profile.web / 2, box.ZMin,
                        box.XMax, box.YMax - profile.web / 2, box.ZMax],
                volume=obj.Shape.Volume,
            ))
    members = []
    for stud in frame.handleStuds():
        p = stud.placement.Base
        members.append(dict(role="stud", profile=profile.name, length=stud.length, along=p.x,
                            elevation=p.z, flipped=stud.flipped))
    for track in frame.handleLowerTracks() + frame.handleUpperTracks() + frame.handleDoorsAndWindowsTracks():
        p = track.placement.Base
        role = ("bottom-track" if p.z == 0 else "top-track" if p.z == wall.height else
                "sill" if track.flipped else "header")
        members.append(dict(role=role, profile=profile.name, length=track.length, along=p.x,
                            elevation=p.z, flipped=track.flipped))
    return dict(assembly=name.value, length=length, windowAlong=window_x, sheets=sheets, members=members)


if __name__ == "__main__":
    cases = []
    original = (WallAssemblyName.INTERIOR_GYPSUM_BOTH_SIDES, WallAssemblyName.EXTERIOR_WITH_EPS_60)
    for name in [*original, *(n for n in WallAssemblyName if n not in original)]:
        edits = [(6000, 3800), (6400, 3800)] if name in original else []
        for length, window_x in [(6000, 3600), *edits]:
            document = App.newDocument("FramingKitAssembly")
            try:
                cases.append(capture(name, length, window_x))
            finally:
                App.closeDocument(document.Name)
    Path(os.environ["FRAMINGKIT_ASSEMBLY_OUTPUT"]).write_text(json.dumps(cases, indent=2) + "\n", encoding="utf-8")
