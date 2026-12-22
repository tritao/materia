"""Capture C90/C150 corner and tee member placements and cuts in FreeCAD."""
import json
import os
from pathlib import Path

import FreeCAD as App
import Part
from LightSteelFraming import Settings
from LightSteelFraming.Framing import Framing
from LightSteelFraming.WallData import WallData, WallType
from LightSteelFraming.WallJunctions import get_wall_junctions
from LightSteelFraming.WallPlanGeometry import WallPlanData, compute_frame_extensions_from_junctions
from LightSteelFraming.elements.WallFrame import build_frame_generation_data_from_wall_data


def capture(corner_x, tee_x):
    doc = App.newDocument("FramingKitSteelJunctions")
    try:
        # FreeCAD uses authored square-cut runs at the corner. Author those at
        # the core faces. At the tee author to the finish, then let FreeCAD's
        # own terminating-junction rule extend the branch to the host steel.
        specs = {
            "a1": ((0, 0), (corner_x + 45, 0), 90, 129, 57.5),
            "a2": ((corner_x, 45), (corner_x, 2000), 90, 70, 70),
            "b1": ((0, 4000), (6000, 4000), 150, 159, 87.5),
            "b2": ((tee_x, 2500), (tee_x, 3841), 90, 70, 70),
            "b3": ((4700, 4087.5), (4700, 6000), 90, 70, 70),
        }
        objects, segments, plans = {}, {}, {}
        for key, (start, end, web, negative, positive) in specs.items():
            origin, finish = App.Vector(*start, 0), App.Vector(*end, 0)
            vertical = start[0] == end[0]
            box_start = App.Vector(start[0] - positive if vertical else start[0],
                                   start[1] if vertical else start[1] - negative, 0)
            obj = doc.addObject("Part::Feature", "Wall" + key)
            obj.Shape = Part.makeBox(negative + positive if vertical else finish.x - origin.x,
                                     finish.y - origin.y if vertical else negative + positive, 3000, box_start)
            objects[key] = obj
            segments[obj] = origin, finish
            normal = App.Vector(-1, 0, 0) if vertical else App.Vector(0, 1, 0)
            face_positive, face_negative = normal * positive, normal * negative
            core = normal * (web / 2)
            plans[obj] = WallPlanData(origin, finish, True, negative, positive,
                                      origin + face_positive, finish + face_positive,
                                      origin - face_negative, finish - face_negative,
                                      origin + core, finish + core, origin - core, finish - core)

        result = {}
        for key, obj in objects.items():
            origin, finish = segments[obj]
            left, right = get_wall_junctions(obj, origin, finish, segments)
            if key.startswith("a"):
                # The core runs already own their square-cut corner ends.
                # Reclassifying them against larger finish solids would treat
                # that authored butt as a separate tee extension.
                start_extension, end_extension = 0, 0
            else:
                start_extension, end_extension = compute_frame_extensions_from_junctions(
                    origin=origin, end=finish, left_junction=left, right_junction=right,
                    wall_plan_data_by_object=plans,
                )
            name = "C150S41" if key == "b1" else "C90S41"
            profile = Settings.GetProfileTypeByName(name)
            wall = WallData(None, WallType.EXTERIOR, origin, finish, (finish - origin).Length, 3000,
                            [], [], profile, profile, frame_start_extension=start_extension,
                            frame_end_extension=end_extension)
            data, _ = build_frame_generation_data_from_wall_data(wall)
            frame = Framing(data).generate()
            baseline = origin.y if origin.x == finish.x else origin.x
            rows = []
            for role, records in (("stud", frame.studs), ("track", frame.tracks)):
                for member in records:
                    point = member.placement.Base
                    member_role = role if role == "stud" else ("top-track" if member.flipped else "bottom-track")
                    rows.append(dict(role=member_role, profile=profile.name, length=member.length,
                                     along=baseline + point.x - start_extension, elevation=point.z,
                                     flipped=member.flipped,
                                     features={kind.name: stations for kind, stations in member.features.items()}))
            result[key] = dict(extensions=[start_extension, end_extension], members=rows)
        assert result["b2"]["extensions"] == [0, 84]
        assert result["b3"]["extensions"] == [12.5, 0]
        return dict(corner=corner_x, tee=tee_x, walls=result)
    finally:
        App.closeDocument(doc.Name)


if __name__ == "__main__":
    fixtures = [capture(3000, 1500), capture(3400, 1900)]
    Path(os.environ["FRAMINGKIT_FIXTURE_OUTPUT"]).write_text(json.dumps(fixtures, indent=2) + "\n", encoding="utf-8")
