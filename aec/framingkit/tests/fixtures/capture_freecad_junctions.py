"""Capture square-cut corner runs and a tee against the connected steel core."""
import json
import os
from pathlib import Path

import FreeCAD as App
import Part
from LightSteelFraming import Settings
from LightSteelFraming.elements.WallFrame import build_frame_generation_data_from_wall_data
from LightSteelFraming.Framing import Framing
from LightSteelFraming.WallData import WallData, WallType
from LightSteelFraming.WallJunctions import get_wall_junctions
from LightSteelFraming.WallPlanGeometry import WallPlanData, compute_frame_extensions_from_junctions


def capture(branch_x):
    document = App.newDocument("FramingKitJunctions")
    try:
        # The corner is authored as two square-cut runs. The tee stops at the
        # through wall's finish face and lets FreeCAD resolve the core extension.
        runs = {
            "a1": ((0, 0), (3045, 0), 90),
            "a2": ((3000, 45), (3000, 2000), 90),
            "b1": ((0, 4000), (3000, 4000), 140),
            "b2": ((branch_x, 4070), (branch_x, 6000), 90),
        }
        segments, plans, objects = {}, {}, {}
        for key, (start, end, thickness) in runs.items():
            origin, finish = App.Vector(*start, 0), App.Vector(*end, 0)
            vertical = start[0] == end[0]
            box_start = App.Vector(start[0] - thickness / 2 if vertical else start[0],
                                   start[1] if vertical else start[1] - thickness / 2, 0)
            obj = document.addObject("Part::Feature", "Wall" + key)
            obj.Shape = Part.makeBox(thickness if vertical else end[0] - start[0],
                                     end[1] - start[1] if vertical else thickness, 3000, box_start)
            objects[key] = obj
            segments[obj] = origin, finish
            normal = App.Vector(-1, 0, 0) if vertical else App.Vector(0, 1, 0)
            face = normal * (thickness / 2)
            core = normal * 45
            plans[obj] = WallPlanData(origin, finish, True, thickness / 2, thickness / 2,
                                      origin + face, finish + face, origin - face, finish - face,
                                      origin + core, finish + core, origin - core, finish - core)
        result = {}
        stud = Settings.GetCProfileType()
        track = Settings.GetProfileByType(Settings.GetTrackProfileType())
        for key, obj in objects.items():
            origin, end = segments[obj]
            left, right = get_wall_junctions(obj, origin, end, segments)
            start, finish = compute_frame_extensions_from_junctions(
                origin=origin, end=end, left_junction=left, right_junction=right,
                wall_plan_data_by_object=plans,
            )
            wall = WallData(None, WallType.INTERIOR, origin, end, (end - origin).Length, 3000,
                            [], [], stud, track, frame_start_extension=start, frame_end_extension=finish)
            data, _ = build_frame_generation_data_from_wall_data(wall)
            frame = Framing(data).generate()
            members = []
            for role, records in (("stud", frame.studs), ("track", frame.tracks)):
                for member in records:
                    point = member.placement.Base
                    member_role = role if role == "stud" else ("top-track" if member.flipped else "bottom-track")
                    members.append([member_role, member.profile.name, member.length,
                                    point.x - start, point.z, member.flipped])
            result[key] = {"origin": [origin.x, origin.y], "extensions": [start, finish], "members": members}
        return result
    finally:
        App.closeDocument(document.Name)


if __name__ == "__main__":
    fixtures = [dict(branchX=x, walls=capture(x)) for x in (1500, 1900)]
    Path(os.environ["FRAMINGKIT_FIXTURE_OUTPUT"]).write_text(json.dumps(fixtures, indent=2) + "\n", encoding="utf-8")
