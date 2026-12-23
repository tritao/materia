"""Capture FreeCAD's generated floor, ceiling and lattice joist members in mm."""
import json
import os
from pathlib import Path

import FreeCAD as App
from Materia.BOM import BOM, process_obj
from LightSteelFraming import Settings
from LightSteelFraming.Framing import FrameGenerationData, Framing, FramingTrussType
from LightSteelFraming.FramingData import FramingAssemblyType


class RecordingFrame(Framing):
    # generate() returns joists and diagonal braces only as bodies.
    def __init__(self, data):
        super().__init__(data)
        self.records = []

    def generate_element(self, data):
        self.records.append(data)
        return super().generate_element(data)


def capture(assembly, spacing, truss=None):
    doc = App.newDocument("JoistReference")
    try:
        profile = Settings.GetProfileTypeByName("C90S41")
        data = FrameGenerationData(
            assembly_type=assembly, stud_profile=profile, track_profile=profile,
            joist_profile=profile, length=2400, width=0 if truss else 1800,
            height=300 if truss else 0, stud_spacing=spacing, windows=[], doors=[],
            openings=[], truss_type=truss or FramingTrussType.HOWE,
        )
        if assembly == FramingAssemblyType.CEILING_JOIST:
            data.frame_placement = App.Placement(App.Vector(250, 500, 2790), App.Rotation())
        frame = RecordingFrame(data)
        result = frame.generate()
        doc.recompute()
        members = []
        bom = BOM()
        for record, body in zip(frame.records, result.bodies, strict=True):
            process_obj(bom, body)
            bounds = body.Shape.BoundBox
            assert bounds.isValid() and body.Shape.Volume > 0, body.Name
            members.append(dict(
                role=record.element_type.name, profile=record.profile.name,
                length=record.length, flipped=record.flipped,
                origin=list(record.placement.Base), rotation=record.placement.Rotation.Q,
                bounds=[bounds.XMin, bounds.YMin, bounds.ZMin, bounds.XMax, bounds.YMax, bounds.ZMax],
                features=json.loads(body.FeaturesJson),
            ))
        lines = [dict(role=entry.name, sku=q.item.guid, mm=q.quantity.getValueAs("mm").Value,
                      kg=q.weight.getValueAs("kg").Value)
                 for entry in bom.entries for q in entry.quantities]
        return dict(bom=lines, assembly=assembly.name, spacing=spacing, length=data.length, width=data.width,
                    depth=300 if truss else None, truss=truss.name if truss else None, members=members)
    finally:
        App.closeDocument(doc.Name)


if __name__ == "__main__":
    cases = [capture(assembly, spacing)
             for assembly in (FramingAssemblyType.FLOOR_JOIST, FramingAssemblyType.CEILING_JOIST)
             for spacing in (400, 600)]
    cases.extend(capture(FramingAssemblyType.LATTICE_JOIST, 600, truss) for truss in FramingTrussType)
    Path(os.environ["FRAMINGKIT_FIXTURE_OUTPUT"]).write_text(
        json.dumps(cases, indent=2, allow_nan=False) + "\n", encoding="utf-8")
