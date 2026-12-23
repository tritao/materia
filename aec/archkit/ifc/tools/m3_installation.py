"""Reconcile the M3 installation register to IFC4 geometry and draw review sections."""
import argparse
import csv
from collections import Counter
from pathlib import Path

import ifcopenshell as ifc
import ifcopenshell.geom as geom
import ifcopenshell.util.shape as shape
import ifcopenshell.util.unit as unit
import numpy as np
from shapely import box

from m3_envelope import drawing, frame_points, section, solids

def volume(points, faces):
    # Shift towards the origin before summing signed tetrahedra.
    a, b, c = (points[faces] - points[0]).transpose(1, 0, 2)
    return abs(np.einsum("ij,ij->", a, np.cross(b, c))) / 6


def conflicts(mesh, indices, axes):
    """Conservative bounds test. Resolve the intentional triangular tray/dam fit in section."""
    low = np.array([p.min(axis=0) for *_, p, f in mesh])
    high = np.array([p.max(axis=0) for *_, p, f in mesh])
    for i in indices:
        _, tag, _, role, p, f = mesh[i]
        hits = np.minimum(high, high[i])-np.maximum(low, low[i])
        for j in np.flatnonzero((hits > .001).all(axis=1)):
            if j == i or (j in indices and j < i):
                continue
            _, other, _, kind, q, g = mesh[j]
            if role == "drain-tray" and "/sheathing/" in other:
                # The lip below the opening is outside the wall. Test the constant
                # swept section against the entire projected board bounds.
                axis = axes[tag.split("/")[2]]
                at = (low[i, axis]+high[i, axis])*.5
                tray = section(p, f, axis, at, 7)
                board = box(low[j, 1-axis], low[j, 2], high[j, 1-axis], high[j, 2])
                if tray is not None and tray.intersection(board).area < .001:
                    continue
            if ("drain-tray" in (role, kind) and {role, kind} & {"end-dam", "threshold-support"}
                    and tag.split("/")[:3] == other.split("/")[:3]):
                axis = axes[tag.split("/")[2]]
                at = max(low[i, axis], low[j, axis]) + hits[j, axis] * .5
                tray, dam = section(p, f, axis, at, 7), section(q, g, axis, at, 7)
                if tray is not None and dam is not None and tray.intersection(dam).area < .001:
                    continue
            yield tag, other


def read(path):
    with path.open(newline="", encoding="utf-8") as file:
        return list(csv.DictReader(file))


def check(mesh, register, schedule):
    products = {r["id"]: r for r in schedule}
    axes = {k: 0 if r["face"] in ("north", "south") else 1 for k, r in products.items()}
    parts = {r["part"]: r for r in register}
    indices = {i for i, item in enumerate(mesh) if "/installation/" in item[1]}
    if not parts or len(parts) != len(register) or Counter(mesh[i][1] for i in indices) != Counter(parts.keys()):
        raise ValueError("Missing or repeated installation parts")
    result = []
    for key in sorted({r["opening"] for r in register}):
        row = products[key]
        axis = axes[key]
        frame = frame_points(row, mesh, axis)
        lo, hi = frame.min(axis=0), frame.max(axis=0)
        base = lo[2] - float(row["sill_mm"]) - float(row["threshold_mm"])
        chosen = [mesh[i] for i in indices if parts[mesh[i][1]]["opening"] == key]
        membrane = any(item[3] == "threshold-membrane" for item in chosen)
        counts = Counter()
        for _, tag, _, role, pts, faces in chosen:
            r = parts[tag]
            if role != r["role"] or not tag.startswith(f'{row["wall"]}/installation/{key}/'):
                raise ValueError("Unexpected part "+tag)
            counts[role] += 1
            np.testing.assert_allclose(volume(pts, faces), float(r["volume_mm3"]), atol=.01, err_msg=tag)
            extrusion = 2 if r["axis"] == "up" else axis
            np.testing.assert_allclose(np.ptp(pts[:, extrusion]), float(r["length_mm"]), atol=.001, err_msg=tag)
            if role == "bracket":
                expected = lo[axis] if "/start/" in tag else hi[axis]
                edge = pts[:, axis].max() if "/start/" in tag else pts[:, axis].min()
                np.testing.assert_allclose(edge, expected, atol=.001, err_msg=tag)
            if role.endswith("-support") or role in ("drain-tray", "threshold-membrane"):
                datum = base - (1 if membrane and role != "threshold-membrane" else 0)
                np.testing.assert_allclose([pts[:, axis].min(), pts[:, axis].max(), pts[:, 2].max()],
                                           [lo[axis], hi[axis], datum], atol=.001, err_msg=tag)
            if role == "drain-tray":
                # The lowest edge must discharge outside the frame, including on mirrored walls.
                v = 1-axis
                sign = 1 if row["face"] in ("south", "west") else -1
                lip = pts[pts[:, 2] == pts[:, 2].min(), v] * sign
                if lip.max() >= (frame[:, v]*sign).min():
                    raise ValueError("Inward drip "+tag)
        support = "threshold-support" if row["kind"] == "door" else "sill-support"
        required = {support: 1, "drain-tray": 1, "end-dam": 2, "reveal": 3,
                    "air-seal": 3, "weather-seal": 3, "bracket": counts["bracket"]}
        if membrane and row["kind"] == "door":
            required["threshold-membrane"] = 1
        if counts != required or counts["bracket"] < 4:
            raise ValueError("Incomplete installation on "+key)
        result.append((row["tag"], key, len(chosen), counts["bracket"], support, hi[axis]-lo[axis], "REVIEW"))
    if {r[0] for r in result} != {"D01", "D02", "W01", "W02", "W03", "W04", "W05"}:
        raise ValueError("Expected the seven exterior M3 openings")
    collisions = list(conflicts(mesh, indices, axes))
    if collisions:
        raise ValueError(f"Check {len(collisions)} potential overlaps: {collisions[:8]}")
    return sorted(result)


def local_views(mesh, row):
    """Put the exterior on the left in sections and below the frame in plan."""
    axis = 0 if row["face"] in ("north", "south") else 1
    sign = 1 if row["face"] in ("south", "west") else -1
    frame = frame_points(row, mesh, axis)
    x0 = frame[:, axis].min()
    outside = (frame[:, 1-axis]*sign).min()-float(row["exterior_reveal_mm"])
    sill = frame[:, 2].min()
    base = float(row["cut_base_mm"])
    width, height = float(row["width_mm"]), float(row["height_mm"])
    group = []
    levels = []
    for kind, tag, name, role, points, faces in mesh:
        if points[:, axis].max() < x0-155 or points[:, axis].min() > x0+width+155:
            continue
        v = points[:, 1-axis]*sign-outside
        if v.min() > 350 or v.max() < -140:
            continue
        group.append((kind, tag, name, role, np.column_stack((points[:,axis]-x0, v, points[:,2])), faces))
        if f"/installation/{row['id']}/bracket/start/" in tag:
            levels.append((points[:,2].max()+points[:,2].min())*.5)
    levels.sort()
    if not levels:
        raise ValueError("No clips for "+row["tag"])
    centre = width/2+.25
    z = levels[0]+.25
    views = [
        ("Jamb in plan", (2, z, (-140, -24, 305, 312))),
        ("Bracket in plan", (2, z, (-35, 75, 76, 128))),
        ("Head section", (0, centre, (-55, sill+height-98, 350, 184))),
        ("Base section", (0, centre, (-62, base-57, 354, 150))),
        ("Tray at end dam", (0, .5, (-57, base-27, 180, 59))),
    ]
    return levels, [(caption, drawing(group, *spec)) for caption, spec in views]


def report_html(mesh, schedule, rows):
    from html import escape
    from m3_envelope import INSTALLATION_INK

    page = Path(__file__).with_name("m3_installation.html").read_text(encoding="utf-8")
    if any(item[3] == "threshold-membrane" for item in mesh):
        page = page.replace("M3-C01", "M3-D01").replace("an accessible path across the terrace joint",
                                                       "movement capacity and access across the joint")
    marks, panels = [], []
    products = {r["id"]: r for r in schedule}
    for tag, key, count, clips, support, width, status in rows:
        row = products[key]
        levels, views = local_views(mesh, row)
        marks.append(f'<button data-mark="{tag}">{tag}</button>')
        levels_text = " / ".join(f"{z:g}" for z in levels)
        title = escape(row["location"])+" · "+escape(row["face"])+" wall"
        description = (f'{width:g} × {row["height_mm"]} frame · {row["exterior_reveal_mm"]} reveal · '
                       f'{count} pieces · {clips} brackets')
        block = "threshold" if support == "threshold-support" else "sill"
        edge = "25" if block == "threshold" else row["sill_projection_mm"]
        notes = [
            "The insulated return runs from the finish to the outer frame face. The exterior is below the frame.",
            "The folded clip sits between liner and frame. Fixings through the liner require supplier review.",
            "The return and seals run across the head. Any shade outside the wall needs its own flashing.",
            ("A 1 mm membrane laps 30 mm over the tray in a rebated support. Confirm bearing and seal continuity."
             if block == "threshold" and any(item[3] == "threshold-membrane" for item in mesh)
             else f"The 153 × 10 strip supports the {block} over the lined core. Confirm bearing and the front overhang."),
            f"The tray drops 5 towards a lip {edge} beyond the façade. Review the end closure against the {block} and jamb seals.",
        ]
        figures = "".join(f'<figure><h3>{caption}</h3>{svg}<figcaption>{note}</figcaption></figure>'
                          for (caption, svg), note in zip(views, notes))
        panels.append(f'<section id="{tag}"><h2>{tag} &nbsp; {title}</h2><p>{description}</p>'
                      f'<p><b>Bracket centres above storey datum, both jambs</b> &nbsp; {levels_text} mm</p>'
                      f'<div class="grid">{figures}</div></section>')
    legend = "".join(f'<span><i style="background:{INSTALLATION_INK[k]}"></i>{label}</span>' for k, label in [
        ("bracket","Clip / tray"), ("reveal","Insulated reveal"), ("weather-seal","Weather seal"),
        ("air-seal","Air seal"), ("sill-support","Support")])
    return page.replace("<!--MARKS-->", "".join(marks)).replace("<!--LEGEND-->", legend).replace(
        "<!--PANELS-->", "".join(panels))


def export(path, output):
    model = ifc.open(str(path/"frame.ifc"))
    if model.schema != "IFC4" or unit.calculate_unit_scale(model) != 1:
        raise ValueError("Expected IFC4 in metres")
    # Opening subtraction on a parent wall can silently erase its descendants.
    # Check normal product tessellation in addition to the item-level register.
    settings = geom.settings()
    settings.set(settings.USE_WORLD_COORDS, True)
    products = {r["id"]: r["location"] for r in read(path/"openings.csv")}
    for part in model.by_type("IfcBuildingElementPart"):
        tag = part.Tag or ""
        if "/installation/" not in tag:
            continue
        parent, = part.Decomposes
        host = parent.RelatingObject
        if host.is_a() not in ("IfcWindow", "IfcDoor") or host.Name != products[tag.split("/")[2]]:
            raise ValueError("Wrong installation host "+tag)
        body = geom.create_shape(settings, part)
        if not len(shape.get_vertices(body.geometry)):
            raise ValueError("Empty installation body "+tag)
    mesh = list(solids(model, all_walls=True))
    output.mkdir(parents=True, exist_ok=True)
    schedule = read(path/"openings.csv")
    rows = check(mesh, read(path/"parts.csv"), schedule)
    (output/"installation.html").write_text(report_html(mesh, schedule, rows), encoding="utf-8")
    with (output/"installation-check.csv").open("w", newline="", encoding="utf-8") as file:
        report = csv.writer(file, lineterminator="\n")
        report.writerow(["tag", "id", "parts", "brackets", "support", "support_mm", "status"])
        report.writerows(rows)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    export(args.path, args.output)
