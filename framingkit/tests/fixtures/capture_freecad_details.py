"""Capture FreeCAD's feature-enabled solids and member-local measurements."""
import json
import importlib
import os
from pathlib import Path

import FreeCAD as App
import Part
from LightSteelFraming import Settings
from LightSteelFraming.Framing import Framing
from LightSteelFraming.FramingData import FramingAssemblyType, FramingProfileData
from LightSteelFraming.Profile import ProfileElementType
from LightSteelFraming.ProfileData import ProfileFeatureType
from LightSteelFraming.ProfileGeometry import ProfileGeometry
from LightSteelFraming.WallData import WallData, WallType, WindowData
from LightSteelFraming.elements.WallFrame import build_frame_generation_data_from_wall_data


def describe(record):
    obj = ProfileGeometry.generate(record)
    obj.recompute()
    shape = obj.Shape
    bounds = shape.BoundBox
    assert shape.isValid() and len(shape.Solids) == 1, (obj.Name, shape.Volume)
    rotation = FramingProfileData.getOrientationPlacement(record).Rotation
    # Small sections centred on representative operations distinguish a correct
    # cut at the specified station from the same amount of material elsewhere.
    stations = {1.0, record.length - 1.0}
    for kind, values in record.features.items():
        if not values:
            continue
        value = values[len(values) // 2]
        station = value[0] + 4 if kind == ProfileFeatureType.CHAMFER else value
        if kind in (ProfileFeatureType.WEB_NOTCH, ProfileFeatureType.LIP_NOTCH, ProfileFeatureType.SWAGE):
            station += 5
        stations.add(max(1, min(record.length - 1, station)))
    sections = []
    for station in sorted(stations):
        slab = Part.makeBox(record.profile.web + 2, 0.5, record.profile.flange + 2, App.Vector(-1, station - 0.25, -1))
        sections.append([station, shape.common(slab).Volume])


    def vector(v):
        return [v.x, v.y, v.z]

    return dict(
        length=record.length, flipped=record.flipped,
        features={kind.name: stations for kind, stations in record.features.items()},
        volume=shape.Volume, sections=sections,
        bounds=[bounds.XMin, bounds.YMin, bounds.ZMin, bounds.XMax, bounds.YMax, bounds.ZMax],
        basis=[vector(rotation.multVec(axis)) for axis in (App.Vector(1, 0, 0), App.Vector(0, 1, 0), App.Vector(0, 0, 1))],
    )


def window(window_x):
    profile = Settings.GetCProfileType()
    wall = WallData(
        bim_wall=None, type=WallType.INTERIOR, origin=App.Vector(), end=App.Vector(6000, 0, 0),
        length=6000, height=3000, windows=[WindowData(1100, 0, 900, 2100),
                                           WindowData(window_x, 900, 1200, 1200)],
        sheating_data=[], stud_profile=profile, track_profile=profile,
    )
    data, _ = build_frame_generation_data_from_wall_data(wall)
    frame = Framing(data)
    studs = frame.handleStuds()
    tracks = frame.handleLowerTracks() + frame.handleUpperTracks() + frame.handleDoorsAndWindowsTracks()
    frame.handleTrackStudFeatures(tracks, studs)
    members = {}
    for member in studs + tracks:
        point = member.placement.Base
        if member.element_type == ProfileElementType.STUD:
            if point.x == window_x - profile.flange:
                members["jamb-start"] = describe(member)
            elif point.x == window_x + 1200:
                members["jamb-end"] = describe(member)
        elif point.x == window_x - profile.flange:
            members["sill" if member.flipped else "header"] = describe(member)
    assert len(members) == 4
    return dict(windowAlong=window_x, members=members)


if __name__ == "__main__":
    Settings.GENERATE_FEATURES = True
    # The workbench defaults to plain Part profiles and disabled feature pockets.
    # Detailed references require its native Part Design feature path.
    importlib.import_module("LightSteelFraming.ProfileGeometry").USE_PART_DESIGN = True
    Settings.GEOMETRY_CACHE = False
    document = App.newDocument("FramingKitDetails")
    try:
        extra = FramingProfileData(
            profile=Settings.GetCProfileType(), assembly_type=FramingAssemblyType.WALL,
            element_type=ProfileElementType.STUD, length=900,
            features={ProfileFeatureType.CHAMFER: [(0, False), (900 - 41 / 3, True)],
                      ProfileFeatureType.WEB_SERVICE_HOLE: [450]},
        )
        output = dict(windows=[window(3600), window(3800)], chamferAndServiceHole=describe(extra))
        Path(os.environ["FRAMINGKIT_DETAIL_OUTPUT"]).write_text(json.dumps(output, indent=2) + "\n", encoding="utf-8")
    finally:
        App.closeDocument(document.Name)
