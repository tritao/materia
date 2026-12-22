"""Measure FreeCAD gable cassettes and the associated insulation report."""
import json
import os
from dataclasses import asdict
from pathlib import Path

import FreeCAD as App
import Part
from LightSteelFraming.RoofCassetteData import build_roof_cassettes_data
from LightSteelFraming.elements.RoofCassetteFrame import (
    collect_roof_top_insulation_panel_records,
    makeRoofCassetteFrameFromCassetteData,
)


def capture(rise):
    doc = App.newDocument("CassetteReference")
    try:
        roof = doc.addObject("Part::Feature", "Gable")
        roof.addProperty("App::PropertyString", "IfcType")
        roof.IfcType = "Roof"
        faces = []
        for y in (0, 1000):
            points = [App.Vector(x, station, rise if station == 1000 else 0)
                      for x, station in [(0, y), (2000, y), (2000, y + 1000), (0, y + 1000)]]
            faces.append(Part.Face(Part.makePolygon(points + points[:1])))
        roof.Shape = Part.makeShell(faces)
        units = []
        for data in build_roof_cassettes_data(roof, doc=doc):
            frame = makeRoofCassetteFrameFromCassetteData("Cassette", data)
            doc.recompute()
            joists = [child for child in frame.Group if getattr(getattr(child, "Proxy", None), "Type", "") == "LatticeJoist"]
            assert joists and all(joist.Group for joist in joists)
            units.append(dict(
                index=data.unit_index, origin=list(data.origin), x=list(data.x_axis),
                y=list(data.y_axis), normal=list(data.normal), slopeDegrees=data.slope_degrees,
                length=data.length, width=data.width, depth=data.depth,
                edges=[asdict(edge) for edge in data.edge_conditions],
                joistSpacing=frame.JoistSpacing.Value,
                joists=[dict(origin=list(joist.Placement.Base), rotation=joist.Placement.Rotation.Q,
                             length=joist.Length.Value, height=joist.Height.Value) for joist in joists],
                insulation=collect_roof_top_insulation_panel_records([frame]),
            ))
        assert len(units) == 2
        return dict(length=2000, span=2000, rise=rise, cassettes=units)
    finally:
        App.closeDocument(doc.Name)


if __name__ == "__main__":
    Path(os.environ["FRAMINGKIT_FIXTURE_OUTPUT"]).write_text(
        json.dumps([capture(200), capture(300)], indent=2, allow_nan=False) + "\n", encoding="utf-8")
