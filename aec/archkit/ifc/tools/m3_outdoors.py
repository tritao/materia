"""Measure the two sloping M3-D01 floors and threshold joints in the exported IFC."""
import argparse
import csv
from itertools import combinations
from pathlib import Path

import ifcopenshell as ifc
import ifcopenshell.util.unit as unit
import numpy as np
from shapely import Polygon

from m3_envelope import drawing, section, solids
from m3_installation import volume

# Deck, door, title, low X, width, run, drop over run, cut station. All in mm.
DETAILS = [
    ("f20", "d1", "Entrance landing", 750, 1800, 1500, 30, 1510.25),
    ("f2", "d2", "Garden terrace", 6600, 3600, 2400, 48, 8150.25),
]


def outline(start, end, top, height, grade):
    """Expected section in world YZ. The wall is at Y -174.5."""
    def point(r, dz):
        return -174.5-r, top+(76-r)*grade+dz
    return Polygon([point(start, 0), point(end, 0), point(end, -height), point(start, -height)])


def check(mesh, detail):
    deck, door, title, x, width, run, fall, at = detail
    grade = fall/run
    specification = {
        "base": (76, 76+run, 94, 180),
        "surface-fa3": (76, 76+run, 124, 30),
        "surface-fa4": (76, 76+run, 144, 20),
        "movement-seal": (0, 6, 144, 4),
        "joint-cover": (6, 76, 144, 6),
        "edge-web": (72, 76, 138, 94),
        "edge-seat": (42, 72, 138, 6),
    }
    profiles = {}
    courses = []
    for _, tag, _, role, points, faces in mesh:
        if not tag.startswith(deck+"/exterior/"):
            continue
        if role in profiles or role not in specification:
            raise ValueError("Unexpected or duplicate part "+tag)
        start, end, top, thickness = specification[role]
        np.testing.assert_allclose([points[:,0].min(), points[:,0].max()], [x,x+width], atol=.001, err_msg=tag)
        design = outline(start, end, top, thickness, grade)
        shape = section(points, faces, 0, at, 7)
        if shape is None or shape.symmetric_difference(design).area > .005:
            raise ValueError("Unexpected cross-section on "+tag)
        profiles[role] = shape
        net = volume(points, faces)
        np.testing.assert_allclose(net, design.area*width, atol=.1, err_msg=tag)
        courses.append((deck, role, width, end-start, thickness, round(net/1e9, 8)))
    if profiles.keys() != specification.keys():
        raise ValueError("Missing deck parts "+deck)
    for a, b in combinations(profiles, 2):
        if profiles[a].intersection(profiles[b]).area > .001:
            raise ValueError(f"{deck} overlaps between {a} and {b}")
    for a, b in [("edge-web","base"), ("edge-seat","edge-web"), ("joint-cover","edge-seat"),
                 ("joint-cover","surface-fa4"), ("joint-cover","movement-seal")]:
        if profiles[a].distance(profiles[b]) > .001:
            raise ValueError(f"{deck} gap between {a} and {b}")
    # Project the two constant sweeps at a common station. The 1 mm sheet laps the rebated tray.
    installation = {role:section(p, f, 0, at, 7) for _,tag,_,role,p,f in mesh
                    if tag.startswith("b1/installation/"+door+"/") and role in
                    ("drain-tray", "threshold-support", "threshold-membrane")}
    membrane = installation["threshold-membrane"]
    tray = installation["drain-tray"]
    np.testing.assert_allclose([membrane.area, membrane.bounds[3], tray.bounds[3]], [153,134,133], atol=.001)
    lap = tray.bounds[2]-membrane.bounds[0]
    np.testing.assert_allclose(lap, 30, atol=.001)
    if tray.distance(membrane) > .001 or installation["threshold-support"].distance(membrane) > .001:
        raise ValueError("Discontinuous threshold assembly "+door)
    clearance = profiles["joint-cover"].distance(tray)
    if clearance <= 0:
        raise ValueError("Tray touches the cover "+door)
    return courses, (door[0].upper()+door[1:].zfill(2), title, width, run, fall, 100*grade, 144, 144-fall, 145.52, round(clearance,2))


def export(frame, out):
    model = ifc.open(str(frame))
    if model.schema != "IFC4" or unit.calculate_unit_scale(model) != 1:
        raise ValueError("Expected IFC4 in metres")
    mesh = list(solids(model))
    out.mkdir(parents=True, exist_ok=True)
    views, courses, levels = [], [], []
    for spec in DETAILS:
        deck, door, title, x, width, run, fall, at = spec
        pieces, row = check(mesh, spec)
        courses.extend(pieces)
        levels.append(row)
        full = drawing(mesh, 0, at, (-300-run, -180, run+500, 485))
        joint = drawing(mesh, 0, at, (-309, -14, 460, 243))
        lap = drawing(mesh, 0, at, (-227, 98, 260, 74))
        views.append(f'''<article><h2>{title} &nbsp; / &nbsp; {width} × {run} mm</h2>
          <div class="read"><b>Outside edge +{144-fall}</b><span>← {fall} mm fall over {run} mm</span>
          <b>Paving +144 &nbsp; / &nbsp; Interior +150</b></div>{full}
          <div class="details"><div><h3>Support and movement joint</h3>{joint}
          <p>The metal edge bears on the exterior slab. The flexible strip meets the house at +145.52.
          The slab starts 50.5 beyond the raft edge.</p></div><div><h3>Waterproofing at the door</h3>{lap}
          <p>The membrane laps the tray by 30. The tray clears the cover by {row[-1]} in this section.
          Its discharge beneath the cover needs a free exit and a water test.</p></div></div>
          <small>IFC cut at X {at} mm · Outside to the left · No vertical exaggeration</small></article>''')
    for name, headings, data in [
        ("levels", "door,area,width_mm,run_mm,fall_mm,percent,paving_mm,outer_edge_mm,joint_at_house_mm,cover_to_tray_mm", levels),
        ("outdoor-parts", "deck,role,length_mm,plan_depth_mm,vertical_thickness_mm,net_m3", courses),
    ]:
        with (out/(name+".csv")).open("w", newline="", encoding="utf-8") as file:
            report = csv.writer(file, lineterminator="\n")
            report.writerow(headings.split(","))
            report.writerows(data)
    html = Path(__file__).with_suffix(".html").read_text(encoding="utf-8")
    (out/"outdoors.html").write_text(html.replace("<!--SECTIONS-->", "".join(views)), encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("frame", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    export(args.frame, args.out)
