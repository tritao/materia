"""Screen the Casa Pátio service schedule against the unmodified framing IFC (metres)."""
import argparse
import csv
import hashlib
from pathlib import Path
import uuid

import ifcopenshell as ifc
import ifcopenshell.geom
import ifcopenshell.util.placement
import ifcopenshell.util.shape
import ifcopenshell.util.unit
import numpy as np

from penetration_review import Review
from service_zones import add_zones, read_zones
from service_geometry import hits, separation


def bounds(model, parts=None):
    settings = ifc.geom.settings()
    settings.set(settings.USE_WORLD_COORDS, True)
    boxes = []
    for kind in ("IfcMember", "IfcMechanicalFastener", "IfcDoor", "IfcWindow",
                 "IfcRoof", "IfcBuildingElementPart"):
        for part in model.by_type(kind):
            tag = part.Tag or part.Name or part.GlobalId
            review = kind == "IfcBuildingElementPart"
            if review:
                if "/sheathing/" in tag:
                    tag = tag.split("/")[0]
                elif ":derived:" in tag:
                    tag = tag.split("/")[0].split("-")[0]
            if not part.Representation and kind == "IfcRoof":  # Assembly container
                continue
            mat = ifc.util.placement.get_local_placement(part.ObjectPlacement)
            for rep in part.Representation.Representations:
                for item in rep.Items:
                    if item.is_a("IfcTriangulatedFaceSet"):
                        xyz = np.asarray(item.Coordinates.CoordList) @ mat[:3, :3].T + mat[:3, 3]
                        faces = np.asarray(item.CoordIndex)-1
                    else:
                        shape = ifc.geom.create_shape(settings, part)
                        xyz = ifc.util.shape.get_vertices(shape.geometry)
                        faces = ifc.util.shape.get_faces(shape.geometry)
                    if not len(xyz):
                        raise ValueError(f"Empty geometry on {tag}")
                    spans = strips(xyz, faces) if kind == "IfcRoof" else [(xyz.min(axis=0), xyz.max(axis=0))]
                    for low, high in spans:
                        if parts is not None:
                            parts.append((kind, part.GlobalId, part.Tag or tag))
                        boxes.append((tag, review, low*1000, high*1000))
    return boxes


def strips(xyz, faces, width=.1):
    """Boxes that follow a sloping solid. One box over a pitched panel would fill the loft below it."""
    tri = xyz[faces]
    y0, y1 = xyz[:, 1].min(), xyz[:, 1].max()
    edges = np.linspace(y0, y1, max(1, int(np.ceil((y1-y0)/width)))+1)
    for south, north in zip(edges, edges[1:]):
        points = []
        for start, end in ((0, 1), (1, 2), (2, 0)):
            a, b = tri[:, start], tri[:, end]
            points.append(a[(a[:, 1] >= south) & (a[:, 1] <= north)])
            for at in (south, north):
                cut = (a[:, 1]-at)*(b[:, 1]-at) < 0
                p, q = a[cut], b[cut]
                points.append(p+(q-p)*((at-p[:, 1])/(q[:, 1]-p[:, 1]))[:, None])
        found = np.concatenate(points)
        if len(found):
            yield found.min(axis=0), found.max(axis=0)


def read_runs(path):
    with path.open(newline="") as stream:
        for row in csv.DictReader(stream):
            a, b = [np.array([float(row[f"{axis}{n}_mm"]) for axis in "xyz"]) for n in (1, 2)]
            radius = float(row["diameter_mm"])/2
            if not np.isfinite([*a, *b, radius]).all() or radius <= 0 or np.array_equal(a,b):
                raise ValueError(row)
            yield row, a, b, radius


def screen(runs, boxes, report=None):
    lo, hi = [np.array(x) for x in list(zip(*boxes))[2:]]
    reviews, clashes = [], []
    for n, (row, a, b, radius) in enumerate(runs):
        label = row["name"] + "/" + row["segment"]
        for other, c, d, r in runs[:n]:
            shared = {row["start"], row["end"]} & {other["start"], other["end"]}
            if shared:
                # A tee or bend is intentional. A line doubling back is a conflict.
                u = b-a if row["start"] in shared else a-b
                v = d-c if other["start"] in shared else c-d
                if u@v <= 0 or np.linalg.norm(np.cross(u, v)) > 1e-8:
                    continue
            if separation(a, b, c, d) <= radius+r:
                clashes.append((label, other["name"] + "/" + other["segment"]))
        hosts = {}
        contacts = {}
        for i, t0, t1 in hits(a,b,radius,lo,hi):
            tag, review = boxes[i][:2]
            if report is not None:
                contacts.setdefault((tag, review), []).append((i,t0,t1))
            if review:
                hosts.setdefault(tag, []).extend([t0,t1])
            elif (label, tag) not in clashes:
                clashes.append((label, tag))
        if report is not None:
            report.record(n, contacts)
        for host, ts in sorted(hosts.items()):
            mid = a + (b-a)*((min(ts)+max(ts))/2)
            # Reference slab sleeves to the raft top, independent of edge thickening.
            if host.endswith(":derived:raft") and a[2] != b[2]:
                top = max(high[2] for tag, _, _, high in boxes if tag == host)
                t = (top-a[2])/(b[2]-a[2])
                if 0 <= t <= 1:
                    mid = a + (b-a)*t
            reviews.append([row["run"], label, row["system"], host, radius*2, *mid.round(1), "REVIEW"])
    return reviews, clashes


def read_devices(path, runs):
    points, starts, ends, outdoor, feeds = {}, set(), set(), set(), {}
    for row, a, b, _ in runs:
        if row["system"] in ("electrical", "telecom", "refrigerant"):
            if row["system"] == "refrigerant":
                outdoor.add(row["end"])
                outdoor.discard(row["start"])
            else:
                starts.add(row["start"])
                ends.add(row["end"])
                feeds[row["end"]] = row["start"]
            for key, xyz in [(row["start"], a), (row["end"], b)]:
                points[key] = xyz
    if not points and not path:
        return []
    if not path:
        raise ValueError("Provide --electrical with the device schedule for these routes")
    with path.open(newline="") as stream:
        devices = list(csv.DictReader(stream))
    kinds = {d["point"]: d["device"] for d in devices}

    def empty(point):
        """Whether the nearest device before an open conduit end is a spare box."""
        while point in feeds:
            point = feeds[point]
            if point in kinds:
                return kinds[point] == "spare"
        return False

    terminals = starts ^ ends
    # An empty conduit may leave a spare box and end without a device.
    expected = {p for p in terminals if p in kinds or not empty(p)} | outdoor
    expected |= {p for p, kind in kinds.items() if kind == "spare" and p in ends}
    if len(kinds) != len(devices) or set(kinds) != expected:
        raise ValueError("Electrical terminals differ from the route schedule")
    for d in devices:
        if not np.array_equal(points[d["point"]], [float(d[k+"_mm"]) for k in "xyz"]):
            raise ValueError("Stale coordinates at " + d["point"])
    return devices


def add_services(model, runs, devices=()):
    storey, = model.by_type("IfcBuildingStorey")
    context = model.by_type("IfcGeometricRepresentationContext")[0]
    history = model.by_type("IfcOwnerHistory")[0]
    create = model.create_entity

    def guid(key):
        return ifc.guid.compress(uuid.uuid5(uuid.NAMESPACE_URL, storey.GlobalId+"/services/"+key).hex)

    def direction(v):
        return create("IfcDirection", (v/np.linalg.norm(v)).tolist())

    local = create("IfcAxis2Placement3D", create("IfcCartesianPoint", [0.,0.,0.]))
    z = create("IfcDirection", [0.,0.,1.])
    systems = {"cold": ("DOMESTICCOLDWATER", (.07,.40,.68)),
               "hot": ("DOMESTICHOTWATER", (.78,.24,.15)),
               "waste": ("WASTEWATER", (.47,.26,.15)),
               "rain": ("STORMWATER", (.23,.44,.56)),
               "extract": ("VENTILATION", (.0,.52,.44)),
               "refrigerant": ("REFRIGERATION", (.69,.28,.60)),
               "condensate": ("DRAINAGE", (.18,.56,.66)),
               "electrical": ("ELECTRICAL", (.40,.20,.63)),
               "telecom": ("DATA", (.54,.39,.0))}
    products = []
    for system, (kind, color) in systems.items():
        members = []
        shading = create("IfcSurfaceStyleShading", create("IfcColourRgb", None, *color))
        style = create("IfcSurfaceStyle", system, "BOTH", [shading])
        for row, a, b, radius in runs:
            if row["system"] != system:
                continue
            axis = b-a
            normal = np.cross(axis, np.eye(3)[np.argmin(abs(axis))])
            origin = create("IfcCartesianPoint", (a/1000).tolist())
            pose = create("IfcAxis2Placement3D", origin, direction(axis), direction(normal))
            placement = create("IfcLocalPlacement", None, pose)
            profile = create("IfcCircleProfileDef", "AREA", None, None, radius/1000)
            solid = create("IfcExtrudedAreaSolid", profile, local, z, float(np.linalg.norm(axis)/1000))
            create("IfcStyledItem", solid, [style])
            rep = create("IfcShapeRepresentation", context, "Body", "SweptSolid", [solid])
            shape = create("IfcProductDefinitionShape", None, None, [rep])
            tag = "/".join(row[k] for k in ("run","start","end"))
            segment, subtype = {
                "extract": ("IfcDuctSegment", "RIGIDSEGMENT"),
                "electrical": ("IfcCableCarrierSegment", "CONDUITSEGMENT"),
                "telecom": ("IfcCableCarrierSegment", "CONDUITSEGMENT")
            }.get(system, ("IfcPipeSegment", "RIGIDSEGMENT"))
            member = create(segment,
                            guid(tag), history, row["name"], "Coordination envelope only",
                            None, placement, shape, tag, subtype)
            members.append(member)
        if system in ("electrical", "telecom", "refrigerant"):
            types = {"board": ("IfcElectricDistributionBoard", "DISTRIBUTIONBOARD"),
                     "light": ("IfcLightFixture", "POINTSOURCE"),
                     "switch": ("IfcSwitchingDevice", "TOGGLESWITCH"),
                     "appliance": ("IfcJunctionBox", "POWER"),
                     "socket": ("IfcOutlet", "POWEROUTLET"),
                     "cabinet": ("IfcJunctionBox", "DATA"),
                     "outlet": ("IfcOutlet", "DATAOUTLET"),
                     "main-outlet": ("IfcOutlet", "DATAOUTLET"),
                     "street-entry": ("IfcJunctionBox", "DATA"),
                     "roof-entry": ("IfcJunctionBox", "DATA"),
                     "spare": ("IfcJunctionBox", "POWER"),
                     "outdoor-unit": ("IfcCondenser", "AIRCOOLED")}
            owners = {"cabinet": "telecom", "outlet": "telecom", "main-outlet": "telecom",
                      "street-entry": "telecom", "roof-entry": "telecom", "outdoor-unit": "refrigerant"}
            circuits = {}
            for device in devices:
                if owners.get(device["device"], "electrical") != system:
                    continue
                key = device["point"]
                entity, subtype = types[device["device"]]
                centre = [float(device[k+"_mm"])/1000 for k in "xyz"]
                pose = create("IfcAxis2Placement3D", create("IfcCartesianPoint", centre))
                placement = create("IfcLocalPlacement", None, pose)
                marker = create("IfcSphere", local, .035)
                create("IfcStyledItem", marker, [style])
                rep = create("IfcShapeRepresentation", context, "Body", "CSG", [marker])
                shape = create("IfcProductDefinitionShape", None, None, [rep])
                item = create(entity, guid(key), history, device["tag"]+" "+device["name"],
                              "Location marker only", None, placement, shape, key, subtype)
                members.append(item)
                if device["circuit"]:
                    circuits.setdefault(device["circuit"], []).append(item)
            for code, items in circuits.items():
                group = create("IfcDistributionCircuit", guid("circuit/"+code), history,
                               code, PredefinedType="ELECTRICAL")
                create("IfcRelAssignsToGroup", guid("circuit/"+code+"/members"), history,
                       None, None, items, None, group)
        if members:
            group = create("IfcDistributionSystem", guid(system), history, system, PredefinedType=kind)
            create("IfcRelAssignsToGroup", guid(system+"/members"), history, None, None, members, None, group)
            products.extend(members)
    if len(products) != len(runs) + len(devices):
        raise ValueError("Unrecognised system")
    create("IfcRelContainedInSpatialStructure", guid("storey"), history, None, None, products, storey)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("building", type=Path)
    parser.add_argument("schedule", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--electrical", type=Path)
    parser.add_argument("--zones", type=Path, help="Optional service space reservations in world mm")
    parser.add_argument("--supplier-rules", type=Path, help="Location-specific supplier CSV for this revision")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    target = args.output/"housing-services.ifc"
    if any(args.output.glob("housing-*")):
        raise SystemExit("Use a fresh output directory to avoid mixing revisions")
    runs = list(read_runs(args.schedule))
    devices = read_devices(args.electrical, runs)
    model = ifc.open(str(args.building))
    if (model.schema != "IFC4" or ifc.util.unit.calculate_unit_scale(model) != 1
            or model.by_type("IfcFlowSegment") or not runs):
        raise ValueError("Expected the original IFC4 framing export in metres")
    parts = []
    boxes = bounds(model, parts)
    revision = hashlib.sha256()
    for path in (args.building, args.schedule):
        with path.open("rb") as stream:
            revision.update(hashlib.file_digest(stream, "sha256").digest())
    report = Review(runs, boxes, parts, revision.hexdigest(), args.supplier_rules)
    reviews, clashes = screen(runs, boxes, report)
    report.write(args.output, clashes)
    locations = {row["mark"] for row in report.rows}
    steel = [row for row in report.rows if row["category"] == "steel"]
    print(f"{len(locations)} review locations, {len(steel)} member contacts, "
          f"{sum(bool(row['hole_mm']) for row in steel)} factory hole candidates")
    for filename, header, rows in [
        ("housing-penetrations.csv", "run,segment,system,host,envelope_mm,x_mm,y_mm,z_mm,status", reviews),
        ("housing-clashes.csv", "segment,conflict", clashes)
    ]:
        with (args.output/filename).open("w", newline="") as stream:
            csv.writer(stream, lineterminator="\n").writerows([header.split(","), *rows])
    print(f"{len(runs)} segments, {len(reviews)} host reviews, {len(clashes)} potential clashes")
    if clashes:
        raise SystemExit("Resolve potential clashes before exporting")
    add_services(model, runs, devices)
    if args.zones:
        zones = read_zones(args.zones, runs, boxes)
        add_zones(model, zones)
        print(f"{len(zones)} service space reservations")
    model.write(str(target))


if __name__ == "__main__":
    main()
