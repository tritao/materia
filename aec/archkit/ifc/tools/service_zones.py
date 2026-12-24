"""Optional service space reservations for the single-storey housing IFC in metres."""
import csv
import uuid

import ifcopenshell as ifc
import numpy as np

from service_geometry import hits


def read_zones(path, runs, boxes):
    """Check declared contacts, including the nominal radius of each service."""
    zones = {}
    with path.open(newline="", encoding="utf-8") as stream:
        for row in csv.DictReader(stream):
            tag = row["tag"].strip()
            lo, hi = [np.array([float(row[f"{a}_{end}_mm"]) for a in "xyz"]) for end in ("min", "max")]
            if (not tag or tag in zones or not np.isfinite([lo, hi]).all() or (hi <= lo).any()):
                raise ValueError(f"Invalid service reservation {tag}")
            contacts = {r["run"] for r, a, b, radius in runs
                        if any(hits(a, b, radius, lo[None, :], hi[None, :]))}
            if not contacts or contacts != set(row["runs"].split()):
                raise ValueError(f"{tag} has unexpected service contacts {sorted(contacts)}")
            # Adjacent surfaces can touch. Ignore sub-micron coordinate noise.
            def overlaps(low, high):
                return np.all(np.minimum(high, hi) - np.maximum(low, lo) > 0.001)

            conflicts = {key for key, _, low, high in boxes if overlaps(low, high)}
            conflicts.update(key for key, (_, low, high) in zones.items() if overlaps(low, high))
            if conflicts:
                raise ValueError(f"{tag} overlaps {sorted(conflicts)}")
            zones[tag] = row["name"], lo, hi
    if not zones:
        raise ValueError("Empty service reservation file")
    return zones


def add_zones(model, zones):
    storey, = model.by_type("IfcBuildingStorey")
    context = model.by_type("IfcGeometricRepresentationContext")[0]
    history = model.by_type("IfcOwnerHistory")[0]
    create = model.create_entity

    def guid(key):
        return ifc.guid.compress(uuid.uuid5(uuid.NAMESPACE_URL, storey.GlobalId+"/service-zones/"+key).hex)

    origin = create("IfcAxis2Placement3D", create("IfcCartesianPoint", [0., 0., 0.]))
    up = create("IfcDirection", [0., 0., 1.])
    style = create("IfcSurfaceStyle", "Service space", "BOTH", [
        create("IfcSurfaceStyleShading", create("IfcColourRgb", None, .96, .59, .14), .72)])
    parts = []
    for tag, (name, lo, hi) in zones.items():
        w, d, h = ((hi-lo)/1000).tolist()
        centre = ((lo+hi)/2000).tolist()
        centre[2] = float(lo[2]/1000)
        axis = create("IfcAxis2Placement3D", create("IfcCartesianPoint", centre))
        placement = create("IfcLocalPlacement", None, axis)
        profile = create("IfcRectangleProfileDef", "AREA", None, None, w, d)
        solid = create("IfcExtrudedAreaSolid", profile, origin, up, h)
        create("IfcStyledItem", solid, [style])
        rep = create("IfcShapeRepresentation", context, "Body", "SweptSolid", [solid])
        shape = create("IfcProductDefinitionShape", None, None, [rep])
        parts.append(create("IfcBuildingElementProxy", guid("space/"+tag), history, name,
                            "Coordination volume only. Exclude from physical quantities.",
                            None, placement, shape, tag, "PROVISIONFORSPACE"))
    create("IfcRelContainedInSpatialStructure", guid("storey"), history, None, None, parts, storey)
