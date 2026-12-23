"""M3 envelope review. Slice the IFC4 solids and compare opening returns to frame geometry."""
import argparse
import csv
from html import escape
from pathlib import Path

import ifcopenshell as ifc
import ifcopenshell.geom as geom
import ifcopenshell.util.placement as placement
import ifcopenshell.util.shape as shape
import ifcopenshell.util.unit as unit
import numpy as np
from shapely import MultiLineString, box, build_area, union_all


def solids(model, all_walls=False):
    for kind in ("IfcRoof", "IfcWindow", "IfcDoor", "IfcBuildingElementPart", "IfcMember"):
        for product in model.by_type(kind):
            tag = product.Tag or product.Name
            if kind == "IfcBuildingElementPart" and not all_walls and product.ObjectType != "opening" and "/installation/" not in tag and "/exterior/" not in tag and not tag.startswith(
                    ("b1/", "b3/", "b2/sheathing/", "b4/sheathing/", "b5/sheathing/",
                     "b6/sheathing/", "b9/sheathing/", "a1:derived:", "10:derived:raft")):
                continue
            if kind == "IfcMember" and not all_walls and not tag.startswith(("b1/", "b3/", "f9/")):
                continue
            if not product.Representation:
                continue
            transform = placement.get_local_placement(product.ObjectPlacement)
            for rep in product.Representation.Representations:
                if rep.RepresentationIdentifier != "Body":
                    continue
                for item in rep.Items:
                    if item.is_a("IfcTriangulatedFaceSet"):
                        vertices = np.asarray(item.Coordinates.CoordList)
                        faces = np.asarray(item.CoordIndex) - 1
                    else:
                        mesh = geom.create_shape(geom.settings(), item)
                        vertices = shape.get_vertices(mesh)
                        faces = shape.get_faces(mesh).copy()
                    world = vertices @ transform[:3, :3].T + transform[:3, 3]
                    yield kind, tag, product.Name, product.ObjectType, (world*1000).round(5), faces


def section(vertices, faces, axis, station, decimals=4):
    """Join triangle-plane intersections. Slice away from coincident faces."""
    triangles = vertices[faces]
    dist = triangles[:, :, axis] - station
    cross = (dist.min(axis=1) < 0) & (dist.max(axis=1) > 0)
    if not cross.any():
        return None
    triangles = triangles[cross]
    dist = dist[cross]
    i, j = np.nonzero((dist < 0) != (np.roll(dist, -1, axis=1) < 0))
    k = (j+1) % 3
    ratio = dist[i,j] / (dist[i,j] - dist[i,k])
    points = triangles[i,j] + ratio[:,None]*(triangles[i,k] - triangles[i,j])
    lines = np.delete(points, axis, axis=1).round(decimals).reshape(-1, 2, 2)
    return build_area(MultiLineString(lines.tolist()))


INSTALLATION_INK = {
    "threshold-membrane": "#af2272", "joint-cover": "#315967", "movement-seal": "#af2272",
    "edge-web": "#315967", "edge-seat": "#315967", "surface-fa3": "#dcc8af", "surface-fa4": "#af8059",
    "base": "#b6c4c6",
    "bracket": "#da582a", "air-seal": "#654da1", "weather-seal": "#177b9b",
    "reveal": "#8fcb95", "sill-support": "#247666", "threshold-support": "#247666",
    "drain-tray": "#da582a", "end-dam": "#da582a",
}


def ink(kind, name, role):
    if role in INSTALLATION_INK:
        return INSTALLATION_INK[role]
    if kind == "IfcMember":
        return "#294b5c"
    if kind in ("IfcDoor", "IfcWindow"):
        return "#658da1"
    if "PIR" in name or "EPS" in name or "insulation" in name.lower():
        return "#f4c368"
    if "wool" in name.lower():
        return "#f6dda0"
    if "Gypsum" in name:
        return "#e7e1d6"
    if role == "foundation":
        return "#c3ced1"
    if "Render" in name:
        return "#ad7255"
    return "#92b8af"


def drawing(mesh, axis, station, bounds):
    x, y, w, h = bounds
    u, v = [a for a in range(3) if a != axis]
    paths = []
    for kind, tag, name, role, points, faces in mesh:
        low, high = points.min(axis=0), points.max(axis=0)
        if not low[axis] < station < high[axis] or high[u] < x or low[u] > x+w or high[v] < y or low[v] > y+h:
            continue
        area = section(points, faces, axis, station)
        if area is None or area.is_empty:
            continue
        for poly in getattr(area, "geoms", [area]):
            outline = ""
            for ring in [poly.exterior, *poly.interiors]:
                outline += "M"+" ".join(f"{a:.3f},{-b:.3f}" for a,b in ring.coords)+"Z"
            color = ink(kind, name, role)
            paths.append(f'<path fill="{color}" d="{outline}"><title>{escape(tag+" · "+name)}</title></path>')
    if not paths:
        raise ValueError(f"No section geometry at {station}")
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{x} {-y-h} {w} {h}" '
            f'stroke="#264955" stroke-width="{w/930}" fill-rule="evenodd">'+"".join(paths)+"</svg>")


def frame_points(row, mesh, axis):
    # The full-height side frame solids exclude protruding sills, handles and shades.
    jambs = [pts for kind,_,name,_,pts,_ in mesh if kind in ("IfcWindow", "IfcDoor")
             and name == row["location"] and abs(np.ptp(pts[:,2])-float(row["height_mm"])) < .01
             and abs(np.ptp(pts[:,axis])-float(row["frame_width_mm"])) < .01]
    if len(jambs) != 2:
        raise ValueError("Check frame "+row["tag"])
    return np.vstack(jambs)


def void_checks(model, rows, mesh):
    """Measure the exported wall void independently of the modeled lining."""
    products = {p.Name: p for kind in ("IfcWindow", "IfcDoor") for p in model.by_type(kind)}
    settings = geom.settings()
    settings.set(settings.USE_WORLD_COORDS, True)
    for row in rows:
        product = products[row["location"]]
        void, = product.FillsVoids
        solid = geom.create_shape(settings, void.RelatingOpeningElement)
        points = shape.get_vertices(solid.geometry) * 1000
        axis = 0 if row["face"] in ("north", "south") else 1
        frame = frame_points(row, mesh, axis)
        gaps = [frame[:, axis].min()-points[:, axis].min(), points[:, axis].max()-frame[:, axis].max(),
                points[:, 2].max()-frame[:, 2].max(), frame[:, 2].min()-points[:, 2].min()
                -float(row["sill_mm"])-float(row["threshold_mm"])]
        yield row["tag"], *(round(x, 4) for x in gaps)


def opening(row, mesh):
    axis = 0 if row["face"] in ("north","south") else 1
    prefix = row["wall"]+"/sheathing/"+row["id"]+"/"
    returns = {tag[len(prefix):]: pts for _,tag,_,_,pts,_ in mesh if tag.startswith(prefix)}
    if set(returns) != {"start","end","sill","head"}:
        raise ValueError("Check opening "+row["tag"])
    frame = frame_points(row, mesh, axis)
    left, right = sorted([returns["start"], returns["end"]], key=lambda pts: pts[:,axis].min())
    return dict(tag=row["tag"], wall=row["wall"], location=row["location"],
                frame_width_mm=np.ptp(frame[:,axis]), frame_height_mm=np.ptp(frame[:,2]),
                frame_depth_mm=np.ptp(frame[:,1-axis]), reveal_mm=row["exterior_reveal_mm"],
                start_gap_mm=frame[:,axis].min()-left[:,axis].max(),
                end_gap_mm=right[:,axis].min()-frame[:,axis].max(),
                head_gap_mm=returns["head"][:,2].min()-frame[:,2].max(),
                base_gap_mm=frame[:,2].min()-returns["sill"][:,2].max()
                -float(row["sill_mm"])-float(row["threshold_mm"]), status="REVIEW")


# Axis held constant, world station and crop in remaining world axes (mm).
CUTS = {
    "corner": (2, 775.25, (-310,-240,750,640)),
    "base": (0, 3020.25, (-290,-510,815,835)),
    "jamb": (2, 1540.25, (3940,-260,560,420)),
    "head": (0, 4800.25, (-830,2070,1090,440)),
    "sill": (0, 4800.25, (-290,900,520,340)),
    "threshold": (0, 8150.25, (-530,-260,1020,650)),
    "eave": (0, 5346.25, (-595,2710,1120,830)),
    "ridge": (0, 5111.25, (3660,3830,1080,565)),
    "rake": (1, 1290.25, (-455,3020,905,820)),
}


def corner_checks(mesh):
    """Check all three M3 outer layers against concentric rings in the corner crops."""
    z = CUTS["corner"][1]
    for layer, inner, outer in [("cb2", 76.5, 88.5), ("cb3", 88.5, 168.5), ("cb4", 168.5, 174.5)]:
        def footprint(d):
            return box(-d, -d, 10800+d, 8400+d)
        ring = footprint(outer).difference(footprint(inner))
        slices = []
        for _, tag, _, _, points, faces in mesh:
            if "/sheathing/" not in tag or layer not in tag.split("/"):
                continue
            cut = section(points, faces, 2, z)
            if cut is not None:
                slices.append(cut)
        for label, x, y in [("SW", 0, 0), ("SE", 10800, 0), ("NW", 0, 8400), ("NE", 10800, 8400)]:
            crop = box(x-300, y-300, x+300, y+300)
            expected = ring.intersection(crop)
            pieces = [s.intersection(crop) for s in slices if s.intersects(crop)]
            actual = union_all(pieces)
            missing = expected.difference(actual).area
            excess = actual.difference(expected).area
            overlap = sum(p.area for p in pieces) - actual.area
            yield label, layer, z, round(missing, 3), round(excess, 3), round(overlap, 3), (
                "CLEAR" if max(missing, excess, overlap) < .001 else "REVIEW")


def export(frame, schedule, output):
    model = ifc.open(str(frame))
    if model.schema != "IFC4" or unit.calculate_unit_scale(model) != 1:
        raise ValueError("Expected IFC4 in metres")
    mesh = list(solids(model))
    with schedule.open(newline="", encoding="utf-8") as file:
        schedule_rows = [r for r in csv.DictReader(file) if r["wall"] in ("b1","b3","b6","b7","b9")]
    rows = [opening(r, mesh) for r in schedule_rows]
    if sorted(r["tag"] for r in rows) != ["D01","D02","W01","W02","W03","W04","W05"]:
        raise ValueError("Expected the M3 exterior opening schedule")
    output.mkdir(parents=True, exist_ok=True)
    with (output/"opening-check.csv").open("w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=list(rows[0]), lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    with (output/"void-check.csv").open("w", newline="", encoding="utf-8") as file:
        report = csv.writer(file, lineterminator="\n")
        report.writerow(["tag", "start_mm", "end_mm", "head_mm", "base_mm"])
        report.writerows(void_checks(model, schedule_rows, mesh))
    with (output/"corner-check.csv").open("w", newline="", encoding="utf-8") as file:
        report = csv.writer(file, lineterminator="\n")
        report.writerow(["corner", "layer", "z_mm", "missing_mm2", "excess_mm2", "overlap_mm2", "status"])
        report.writerows(corner_checks(mesh))
    for name, spec in CUTS.items():
        (output/(name+".svg")).write_text(drawing(mesh,*spec),encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("frame", type=Path)
    parser.add_argument("schedule", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    export(args.frame, args.schedule, args.output)
