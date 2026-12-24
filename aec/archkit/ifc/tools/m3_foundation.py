"""M3 rectangular raft and service reservations. All working coordinates in world mm."""
import argparse
import csv
import hashlib
import math
from pathlib import Path
import uuid

import ifcopenshell as ifc
import ifcopenshell.geom
import ifcopenshell.util.placement as placement
import ifcopenshell.util.shape
import ifcopenshell.util.unit
import numpy as np


def rows(path):
    with path.open(newline="", encoding="utf-8") as file:
        return list(csv.DictReader(file))


def write(path, records):
    with path.open("w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=list(records[0]), lineterminator="\n")
        writer.writeheader()
        writer.writerows(records)


# North raft face at 8490 plus its waterproofing, insulation and coating.
EDGE_FACE = 8558


def vertices(part):
    settings = ifc.geom.settings()
    settings.set(settings.USE_WORLD_COORDS, True)
    shape = ifc.geom.create_shape(settings, part)
    return np.round(ifcopenshell.util.shape.get_vertices(shape.geometry)*1000, 4)


def north_crossing(a, b, diameter, inner, outer, underside):
    """Minimum vertical envelope gap between the two edge faces, for a northbound line."""
    if not a[1] < inner < outer < b[1] or a[2] <= b[2]:
        raise ValueError("Expected a falling northbound crossing")
    def centre(y):
        return a[2] + (b[2]-a[2])*(y-a[1])/(b[1]-a[1])
    slope = (a[2]-b[2])/math.dist(a[:2], b[:2])
    gap = underside-centre(inner)-diameter/2*math.hypot(1, slope)
    return centre(inner), centre(outer), gap


def opening(mark, xy, diameter, extra, inner, anchors):
    if not 0 <= extra < math.inf or diameter <= 0:
        raise ValueError("Invalid radial study allowance or pipe diameter")
    west, south, east, north = inner
    x, y = xy
    radius = diameter/2 + extra
    clear = min(x-west, east-x, y-south, north-y) - radius
    distance, ref = min((math.dist(xy, pt), tag) for tag, pt in anchors.items())
    if clear <= 0 or distance <= radius + 6:
        raise ValueError(f"{mark} reaches the edge beam or a nominal 12 mm anchor bore")
    return dict(mark=mark, x_mm=x, y_mm=y, route_mm=diameter, study_diameter_mm=2*radius,
                edge_gap_mm=round(clear, 2), nearest_anchor=ref, axis_distance_mm=round(distance, 2))


def reserve(model, drops, bottom, top):
    storey, = model.by_type("IfcBuildingStorey")
    context = model.by_type("IfcGeometricRepresentationContext")[0]
    history = model.by_type("IfcOwnerHistory")[0]
    create = model.create_entity

    def guid(key):
        return ifc.guid.compress(uuid.uuid5(uuid.NAMESPACE_URL, storey.GlobalId+"/raft-review/"+key).hex)

    origin = create("IfcAxis2Placement3D", create("IfcCartesianPoint", [0., 0., 0.]))
    up = create("IfcDirection", [0., 0., 1.])
    style = create("IfcSurfaceStyle", "Raft review", "BOTH", [
        create("IfcSurfaceStyleShading", create("IfcColourRgb", None, .85, .26, .12), .45)])
    items = []
    for r in drops:
        point = [float(v/1000) for v in (r["x_mm"], r["y_mm"], bottom)]
        axis = create("IfcAxis2Placement3D", create("IfcCartesianPoint", point))
        pose = create("IfcLocalPlacement", None, axis)
        profile = create("IfcCircleProfileDef", "AREA", None, None, float(r["study_diameter_mm"]/2000))
        solid = create("IfcExtrudedAreaSolid", profile, origin, up, float((top-bottom)/1000))
        create("IfcStyledItem", solid, [style])
        rep = create("IfcShapeRepresentation", context, "Body", "SweptSolid", [solid])
        shape = create("IfcProductDefinitionShape", None, None, [rep])
        items.append(create("IfcBuildingElementProxy", guid(r["mark"]), history, r["mark"]+" raft study",
                            "Review envelope only. No concrete opening authorised.", None, pose, shape,
                            r["mark"], "PROVISIONFORVOID"))
    create("IfcRelContainedInSpatialStructure", guid("storey"), history, None, None, items, storey)


def review(folder, coordinated, output, extra):
    output.mkdir(parents=True, exist_ok=True)
    digest = hashlib.sha256()
    for path in (folder/"frame.ifc", folder/"services.csv"):
        with path.open("rb") as stream:
            digest.update(hashlib.file_digest(stream, "sha256").digest())
    revision = digest.hexdigest()
    register = rows(coordinated/"housing-review.csv")
    if {r["revision"] for r in register} != {revision}:
        raise ValueError("Stale penetration register")
    model = ifc.open(str(coordinated/"housing-services.ifc"))
    if model.schema != "IFC4" or ifc.util.unit.calculate_unit_scale(model) != 1:
        raise ValueError("Expected IFC4 in metres")
    foundation, = [p for p in model.by_type("IfcBuildingElementPart") if p.ObjectType == "foundation"]
    xyz = vertices(foundation)
    # Guard the issue-specific drawings against a changed slab or shifted building.
    if not (np.array_equal(xyz.min(axis=0), [-90, -90, -480]) and
            np.array_equal(xyz.max(axis=0), [10890, 8490, 0])):
        raise ValueError("Review updated raft extents")
    corners = {(x, y) for x, y, z in xyz if z == -180}
    if corners != {(x, y) for x in (400, 10400) for y in (400, 8000)}:
        raise ValueError("Review updated mat or edge geometry")
    anchors = {}
    refs = {r["fastener"]: r for r in rows(folder/"house-fixings.csv")}
    for pin in model.by_type("IfcMechanicalFastener"):
        if pin.ObjectType == "base-anchor":
            r = refs[pin.Tag]
            x, y, z = np.round(placement.get_local_placement(pin.ObjectPlacement)[:3, 3]*1000, 4)
            if not np.allclose([x, y, z], [float(r["world_"+a+"_mm"]) for a in "xyz"], atol=0.00051, rtol=0):
                raise ValueError("Anchor position mismatch "+pin.Tag)
            anchors[r["ref"]] = (x, y)
    if len(anchors) != 108 or anchors.get("J680") != (4387.5, 8400):
        raise ValueError("Review updated anchor layout")
    services = {p.Tag: p for p in model.by_type("IfcPipeSegment")}
    drops, slopes = [], []
    crossing = None
    for r in rows(folder/"services.csv"):
        if r["system"] != "waste":
            continue
        a, b = [tuple(float(r[c+str(i)+"_mm"]) for c in "xyz") for i in (1, 2)]
        dia = float(r["diameter_mm"])
        part = services["/".join(r[k] for k in ("run", "start", "end"))]
        solid, = part.Representation.Representations[0].Items
        pose = placement.get_local_placement(part.ObjectPlacement) @ placement.get_axis2placement(solid.Position)
        end = pose[:3, 3] + pose[:3, :3] @ np.asarray(solid.ExtrudedDirection.DirectionRatios)*solid.Depth
        if not (np.allclose([a,b], np.array([pose[:3,3],end])*1000, atol=1e-5, rtol=0)
                and math.isclose(solid.SweptArea.Radius*2000, dia)):
            raise ValueError("Waste geometry mismatch "+part.Tag)
        if b[2] >= a[2]:
            raise ValueError("Review path direction "+part.Tag)
        if a[2] >= 0 > b[2]:
            if a[:2] != b[:2] or b[2] >= -180:
                raise ValueError("Expected vertical through drop")
            contacts = [j for j in register if (j["run"], j["segment"]) == (r["run"], r["segment"])]
            if (sorted(j["category"] for j in contacts) != ["finish", "raft"]
                    or len({j["mark"] for j in contacts}) != 1
                    or any((float(j["x_mm"]), float(j["y_mm"])) != a[:2] for j in contacts)):
                raise ValueError("Unmatched floor and raft reviews")
            drop = opening(contacts[0]["mark"], a[:2], dia, extra, (400, 400, 10400, 8000), anchors)
            drops.append(dict(**drop, run=r["run"], name=r["name"], bottom_z_mm=b[2],
                              status="HOLD", approved_sleeve="", seal_system="", reviewer="", revision=revision))
        else:
            span = math.dist(a[:2], b[:2])
            if not span:
                raise ValueError("Unexpected vertical branch")
            slopes.append(dict(run=r["run"], segment=r["segment"], start=r["start"], end=r["end"],
                               diameter_mm=dia, plan_mm=round(span, 2), from_z_mm=a[2], to_z_mm=b[2],
                               fall_pct=round(100*(a[2]-b[2])/span, 3)))
            if r["run"] == "ae15":
                crossing = north_crossing(a, b, dia, 8000, EDGE_FACE, -480)
    if sorted(r["mark"] for r in drops) != ["P08","P09","P10","P11","P12"] or len(slopes) != 6:
        raise ValueError("Expected M3 drainage layout")
    for i, d in enumerate(drops):
        for other in drops[:i]:
            if math.hypot(other["x_mm"]-d["x_mm"], other["y_mm"]-d["y_mm"]) <= (
                    other["study_diameter_mm"]+d["study_diameter_mm"])/2:
                raise ValueError("Overlapping study envelopes")
    if crossing is None or crossing[2] <= 0:
        raise ValueError("Waste envelope intersects edge")
    if any(p.PredefinedType == "PROVISIONFORVOID" for p in model.by_type("IfcBuildingElementProxy")):
        raise ValueError("Choose the unmodified service coordination IFC")
    reserve(model, drops, -180, 0)
    model.write(str(output/"m3-raft-review.ifc"))
    write(output/"sleeves.csv", drops)
    write(output/"falls.csv", slopes)
    write(output/"north-edge.csv", [dict(inner_y_mm=8000, outer_y_mm=EDGE_FACE, underside_z_mm=-480,
        inner_centre_z_mm=round(crossing[0], 3), outer_centre_z_mm=round(crossing[1], 3),
        crown_gap_mm=round(crossing[2], 3), status="HOLD")])
    print("North crossing, inner and outer Z and minimum gap (mm)", *[round(x, 3) for x in crossing])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("coordinated", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--extra", type=float, default=25, help="Study radius added in mm, not a sleeve specification")
    args = parser.parse_args()
    review(args.folder, args.coordinated, args.output, args.extra)
