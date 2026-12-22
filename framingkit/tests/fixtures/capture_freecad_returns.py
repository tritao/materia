"""Capture catalog wall end finishes and the exterior tee notch from FreeCAD."""
import json
import os
from pathlib import Path

import FreeCAD as App
from LightSteelFraming import Settings
from LightSteelFraming.Sheating import WallAssemblyName, get_wall_assembly_layers
from LightSteelFraming.WallData import WallData, WallExposureKind, WallType
from LightSteelFraming.WallJunctions import WallJunction, WallJunctionType, WallJunctionRole
from LightSteelFraming.WallPlanGeometry import WallPlanData, compute_exterior_layer_cutouts_from_branch_walls
from LightSteelFraming.elements.WallFrame import makeWallFrameFromWallData


def capture(key, name, length, positive, start=None, end=None, tee=None, wrap_start=False, wrap_end=False):
    height = 2400
    profile = Settings.GetCProfileType()
    exterior = name == WallAssemblyName.EXTERIOR_WITH_EPS_60
    document = App.newDocument("FramingKitReturns")
    try:
        cutouts = []
        if tee is not None:
            # The branch passes through the exterior layer stack to the through wall's core.
            branch = document.addObject("Part::Feature", "Branch")
            left = App.Vector(tee - 45, -2000, 0)
            right = App.Vector(tee + 45, -2000, 0)
            reach = App.Vector(0, 2000, 0)
            plan = WallPlanData(App.Vector(tee, -2000, 0), App.Vector(tee, 0, 0), True, 45, 45,
                                left, left + reach, right, right + reach,
                                left, left + reach, right, right + reach)
            cutouts = compute_exterior_layer_cutouts_from_branch_walls(
                origin=App.Vector(), end=App.Vector(length, 0, 0), wall_height=height,
                interior_on_positive_y=not positive, branch_walls=[branch],
                wall_plan_data_by_object={branch: plan},
            )
            assert len(cutouts) == 1
        free = WallJunction(WallJunctionType.FREE)
        data = WallData(
            bim_wall=None, type=WallType.EXTERIOR if exterior else WallType.INTERIOR,
            origin=App.Vector(), end=App.Vector(length, 0, 0), length=length, height=height,
            windows=[], sheating_data=get_wall_assembly_layers(name), stud_profile=profile, track_profile=profile,
            assembly_name=name, interior_on_positive_y=not positive,
            exposure_kind=WallExposureKind.OUTER_ENVELOPE if exterior else WallExposureKind.INTERIOR,
            left_junction=start or free, right_junction=end or free,
            exterior_layer_cutouts=cutouts,
            # Reserve the stock owned by the closure face strip.
            exterior_start_trim=(174 if positive else 84) if wrap_start else 0,
            exterior_end_trim=(174 if positive else 84) if wrap_end else 0,
        )
        frame = makeWallFrameFromWallData(data, key)
        document.recompute()
        pieces = []
        for obj in frame.Group:
            if "MaterialType" not in obj.PropertiesList:
                continue
            box = obj.Shape.BoundBox
            assert box.isValid() and obj.Shape.Volume > 0
            pieces.append(dict(
                role=obj.UsageType, material=obj.MaterialType,
                bounds=[box.XMin, box.YMin - profile.web / 2, box.ZMin,
                        box.XMax, box.YMax - profile.web / 2, box.ZMax],
                volume=obj.Shape.Volume,
            ))
        assert pieces
        return dict(case=key, pieces=pieces)
    finally:
        App.closeDocument(document.Name)


if __name__ == "__main__":
    App.ParamGet("User parameter:BaseApp/Preferences/Document").SetBool("EnableAsyncRecompute", False)
    gypsum = WallAssemblyName.INTERIOR_GYPSUM_BOTH_SIDES
    eps = WallAssemblyName.EXTERIOR_WITH_EPS_60
    wrap = WallJunction(WallJunctionType.CORNER, WallJunctionRole.CONTINUING)
    butt = WallJunction(WallJunctionType.CORNER, WallJunctionRole.TERMINATING)
    tee_end = WallJunction(WallJunctionType.TEE, WallJunctionRole.TERMINATING)
    fixtures = [
        capture("gypsum", gypsum, 3000, True),
        capture("eps", eps, 3000, False),
        capture("corner", eps, 3129, False, end=wrap, wrap_end=True),
        capture("corner-return", eps, 2942.5, False, start=butt),
        capture("mirrored-corner", eps, 3129, True, start=wrap, wrap_start=True),
        capture("tee", eps, 6000, False, tee=1500),
        capture("tee-moved", eps, 6000, False, tee=2400),
        capture("tee-branch", gypsum, 1871, True, end=tee_end),
    ]
    Path(os.environ["FRAMINGKIT_RETURNS_OUTPUT"]).write_text(json.dumps(fixtures, indent=2) + "\n", encoding="utf-8")
