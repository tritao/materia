"""Reconcile Casa Pátio's closed joinery solids with its enquiry schedule."""
import csv
import sys
from zipfile import ZipFile

import ifcopenshell
import numpy as np
from ifcopenshell.util.element import get_psets
from ifcopenshell.util.placement import get_local_placement


def verify(issue, schedule, lots=None):
    quoted = {}
    if lots:
        with open(lots, encoding="utf-8", newline="") as stream:
            for lot in csv.DictReader(stream):
                marks = lot["marks"].split()
                assert len(marks) == int(lot["units"]), lot
                for mark in marks:
                    key = (mark, lot["kind"])
                    assert key not in quoted, key
                    quoted[key] = lot
    with ZipFile(issue) as archive:
        model = ifcopenshell.file.from_string(archive.read("building.ifc").decode())
    with open(schedule, encoding="utf-8", newline="") as stream:
        rows = list(csv.DictReader(stream))
    products = model.by_type("IfcWindow") + model.by_type("IfcDoor")
    assert len(products) == len(rows) == len({row["tag"] for row in rows})
    by_id = {get_psets(p)["CadKitProperties"]["ifc.ArchKit.Source"]: p for p in products}
    for row in rows:
        item = by_id.pop(row["id"])
        tag = row["tag"]

        def mm(key):
            return float(row[key + "_mm"])

        assert item.is_a("IfcWindow" if row["kind"] == "window" else "IfcDoor")
        opening = item.FillsVoids[0].RelatingOpeningElement
        wall = opening.VoidsElements[0].RelatingBuildingElement
        assert get_psets(wall)["CadKitProperties"]["ifc.ArchKit.Source"] == row["wall"]
        level = get_local_placement(item.ObjectPlacement)[2, 3] * 1000
        np.testing.assert_allclose([level, level + item.OverallHeight*1000, item.OverallWidth*1000],
                                   [mm("base"), mm("head"), mm("width")], atol=0.001, err_msg=tag)
        solids = [np.array(s.Coordinates.CoordList)*1000 for s in item.Representation.Representations[0].Items]
        extent = np.array([np.ptp(s, axis=0) for s in solids])
        points = np.vstack(solids)
        np.testing.assert_allclose([points[:, 2].min() + level, points[:, 2].max() + level],
                                   [mm("cut_base"), mm("head") + mm("shade_thickness")], atol=0.001, err_msg=tag)
        # Exclude rails and hardware from the large panel count.
        panels = (extent[:, 0] > mm("frame_width")) & (extent[:, 2] > mm("height")/2)
        assert panels.sum() == int(row["panels"]), tag
        np.testing.assert_allclose(extent[panels, 1], mm("panel"), atol=0.001, err_msg=tag)
        if lots:
            lot = quoted.pop((tag, row["kind"]))
            for field in ("operation", "hinge", "swing", "frame", "panel", "panels",
                          "threshold", "threshold_mm", "width_mm", "panel_mm"):
                assert lot[field] == row[field], (tag, field)
            assert lot["height_or_projection_mm"] == row["height_mm"], tag
            if row["kind"] == "window":
                glass = (extent[panels, 0] * extent[panels, 2]).sum() / 1e6
                np.testing.assert_allclose(glass, float(lot["window_glass_each_m2"]), atol=1e-6, err_msg=tag)
            if mm("shade_projection"):
                hood = quoted.pop((tag, "hood"))
                assert hood["width_mm"] == row["width_mm"], tag
                assert hood["height_or_projection_mm"] == row["shade_projection_mm"], tag
                assert hood["panel_mm"] == row["shade_thickness_mm"], tag
        jamb = [mm("frame_width"), mm("frame_depth"), mm("height")]
        assert np.all(np.isclose(extent, jamb, atol=0.001), axis=1).sum() == 2, tag
        wall_depth = mm("frame_depth") + 2 * mm("exterior_reveal")  # centred frames in this study
        outside_low = row["face"] in ("south", "east")
        for key, thickness in [("shade_projection", "shade_thickness"), ("sill_projection", "sill"),
                               (None, "threshold")]:
            if not mm(thickness):
                continue
            projection = mm(key) if key else 0
            depth = projection if key == "shade_projection" else projection + wall_depth
            idx, = np.flatnonzero(np.all(np.isclose(extent, [mm("width"), depth, mm(thickness)], atol=0.001), axis=1))
            face = solids[idx][:, 1]
            np.testing.assert_allclose(face.min() if outside_low else face.max(),
                                       -projection if outside_low else wall_depth + projection, atol=0.001, err_msg=tag)
    assert not quoted, quoted
    assert not by_id
    print(f"Verified {len(rows)} openings against {schedule}")


if __name__ == "__main__":
    verify(*sys.argv[1:])
