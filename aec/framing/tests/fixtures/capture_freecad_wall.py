"""Capture the FramingKit straight-wall fixture inside FreeCADCmd."""
import json
import os
from pathlib import Path

import FreeCAD as App
from LightSteelFraming import Settings
from LightSteelFraming.elements.WallFrame import build_frame_generation_data_from_wall_data
from LightSteelFraming.Framing import Framing
from LightSteelFraming.WallData import WallData, WallType, WindowData


def capture_window_position(window_x):
    stud = Settings.GetCProfileType()
    track = Settings.GetProfileByType(Settings.GetTrackProfileType())
    wall = WallData(
        bim_wall=None, type=WallType.INTERIOR, origin=App.Vector(), end=App.Vector(6000, 0, 0),
        length=6000, height=3000, windows=[WindowData(1100, 0, 900, 2100),
                                           WindowData(window_x, 900, 1200, 1200)],
        sheating_data=[], stud_profile=stud, track_profile=track,
    )
    document = App.newDocument("FramingKitFixture")
    try:
        data, _ = build_frame_generation_data_from_wall_data(wall)
        result = Framing(data).generate()
        document.recompute()
        members = []
        for record, body in zip(result.studs + result.tracks, result.bodies, strict=True):
            role = "stud"
            if record in result.tracks:
                x, z = record.placement.Base.x, record.placement.Base.z
                if z == 0:
                    role = "bottom-track"
                elif z == wall.height:
                    role = "top-track"
                elif record.flipped:
                    role = "sill"
                else:
                    role = "header"
            bounds = body.Shape.BoundBox
            assert bounds.isValid(), body.Name
            members.append(dict(
                role=role, profile=record.profile.name, length=record.length,
                along=record.placement.Base.x, elevation=record.placement.Base.z,
                flipped=record.flipped,
                features=json.loads(body.FeaturesJson),
            ))
        measures = Settings.GetCurrentFramingSystem().profileMeasures(stud)
        return dict(
            windowAlong=window_x, spacing=data.stud_spacing, members=members,
            machiningMeasures={kind.name: value for kind, value in measures.items()
                               if kind.name in {"WEB_NOTCH_SIZE", "LIP_NOTCH_SIZE", "LIP_NOTCH_STEP_HEIGHT",
                                                "FLANGE_DIMPLE_DIAMETER", "SWAGE_NOTCH_LENGTH",
                                                "SWAGE_STEP_SIZE", "SWAGE_STEP_OFFSET"}},
        )
    finally:
        App.closeDocument(document.Name)


if __name__ == "__main__":
    Path(os.environ["FRAMINGKIT_FIXTURE_OUTPUT"]).write_text(
        json.dumps([capture_window_position(3600), capture_window_position(3800)], indent=2) + "\n",
        encoding="utf-8",
    )
