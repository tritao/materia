"""Reopen the Casa Pátio coordination IFC and compare the placed solids to the schedule."""
import csv
from pathlib import Path
import sys

import ifcopenshell as ifc
import ifcopenshell.util.placement
import numpy as np


def verify(filename, schedule, electrical=None, zones=None):
    model = ifc.open(filename)
    groups = model.by_type("IfcDistributionSystem", include_subtypes=False)
    systems = {part.GlobalId: group.Name for group in groups
               for relation in group.IsGroupedBy for part in relation.RelatedObjects}
    with Path(schedule).open(newline="") as stream:
        rows = list(csv.DictReader(stream))
    parts = model.by_type("IfcFlowSegment")
    by_tag = {p.Tag: p for p in parts}
    # Variants can shorten paths or introduce tees. Require the complete
    # scheduled tag set and all systems, independently of segment count.
    expected = {"/".join(r[k] for k in ("run","start","end")) for r in rows}
    assert len(by_tag) == len(parts) == len(rows) > 0
    assert set(by_tag) == expected
    assert {r["system"] for r in rows} == {g.Name for g in groups}
    for row in rows:
        part = by_tag.pop("/".join(row[k] for k in ("run","start","end")))
        assert systems[part.GlobalId] == row["system"]
        expected_type = {"extract": "IfcDuctSegment", "electrical": "IfcCableCarrierSegment",
                         "telecom": "IfcCableCarrierSegment"}
        assert part.is_a(expected_type.get(row["system"], "IfcPipeSegment"))
        assert len(part.ContainedInStructure) == 1
        solid, = part.Representation.Representations[0].Items
        pose = (ifc.util.placement.get_local_placement(part.ObjectPlacement)
                @ ifc.util.placement.get_axis2placement(solid.Position))
        origin = pose[:3, 3]
        end = origin + pose[:3, :3] @ np.asarray(solid.ExtrudedDirection.DirectionRatios)*solid.Depth
        for n, point in enumerate([origin, end], 1):
            expected = [float(row[f"{axis}{n}_mm"]) for axis in "xyz"]
            np.testing.assert_allclose(point*1000, expected, atol=1e-5, rtol=0)
        assert abs(solid.SweptArea.Radius*2000 - float(row["diameter_mm"])) < 1e-6
    if electrical:
        with Path(electrical).open(newline="") as stream:
            schedule_rows = list(csv.DictReader(stream))
        circuits = model.by_type("IfcDistributionCircuit")
        assert {c.Name for c in circuits} == {d["circuit"] for d in schedule_rows} - {""}
        assigned = {p.Tag: group.Name for group in circuits for rel in group.IsGroupedBy
                    for p in rel.RelatedObjects}
        devices = {part.Tag: part for group in groups if group.Name in ("electrical", "telecom", "refrigerant")
                   for rel in group.IsGroupedBy for part in rel.RelatedObjects
                   if not part.is_a("IfcFlowSegment")}
        assert len(devices) == len(schedule_rows)
        assert len(assigned) == sum(bool(d["circuit"]) for d in schedule_rows)
        kinds = {"board":"IfcElectricDistributionBoard", "light":"IfcLightFixture",
                 "socket":"IfcOutlet", "switch":"IfcSwitchingDevice", "appliance":"IfcJunctionBox",
                 "cabinet":"IfcJunctionBox", "outlet":"IfcOutlet", "main-outlet":"IfcOutlet",
                 "street-entry":"IfcJunctionBox", "roof-entry":"IfcJunctionBox",
                 "spare":"IfcJunctionBox", "outdoor-unit":"IfcCondenser"}
        for d in schedule_rows:
            part = devices.pop(d["point"])
            assert part.is_a(kinds[d["device"]])
            assert assigned.get(part.Tag, "") == d["circuit"]
            assert part.Name == d["tag"]+" "+d["name"]
            pose = ifc.util.placement.get_local_placement(part.ObjectPlacement)
            np.testing.assert_allclose(pose[:3,3]*1000, [float(d[k+"_mm"]) for k in "xyz"])
        assert not devices
        print(f"Verified {len(schedule_rows)} device locations and {len(circuits)} circuit groups")
    if zones:
        import ifcopenshell.geom as geom
        from ifcopenshell.util.shape import get_vertices

        settings = geom.settings()
        settings.set(settings.USE_WORLD_COORDS, True)
        volumes = [p for p in model.by_type("IfcBuildingElementProxy")
                   if p.PredefinedType == "PROVISIONFORSPACE"]
        by_tag = {p.Tag: p for p in volumes}
        assert len(by_tag) == len(volumes) > 0
        with Path(zones).open(newline="", encoding="utf-8") as stream:
            for row in csv.DictReader(stream):
                volume = by_tag.pop(row["tag"])
                assert volume.Name == row["name"] and len(volume.ContainedInStructure) == 1
                shape = geom.create_shape(settings, volume)
                vertices = get_vertices(shape.geometry) * 1000
                for end, coords in [("min", vertices.min(axis=0)), ("max", vertices.max(axis=0))]:
                    expected = [float(row[f"{a}_{end}_mm"]) for a in "xyz"]
                    np.testing.assert_allclose(coords, expected, atol=1e-5, rtol=0)
        assert not by_tag
        print(f"Verified {len(volumes)} service reservations")
    print(f"Verified {len(parts)} service solids in {len(groups)} systems")


if __name__ == "__main__":
    verify(*sys.argv[1:])
