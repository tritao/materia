"""Compare authored steel cuts imported through NativeIFC with FreeCAD's profile fixtures."""
import json
import math
import os
from pathlib import Path
import sys

if os.environ.get("IFC_PYTHON_PATH"):
    sys.path.insert(0, os.environ["IFC_PYTHON_PATH"])

import FreeCAD as App
import ifcopenshell
import ifcopenshell.util.element
import ifcopenshell.validate
from nativeifc import ifc_tools

FIXTURES = Path(__file__).resolve().parents[4] / "framingkit/tests/fixtures"
TARGETS = ("b1/jamb-start", "b1/header", "top-track")


def section_volume(vertices, triangles, low, high):
    """Integrate the clipped shell. The end planes have zero flux in the X direction."""
    def clip(points, station, above):
        result = []
        previous = points[-1]
        previous_inside = previous.y >= station if above else previous.y <= station
        for point in points:
            inside = point.y >= station if above else point.y <= station
            if inside != previous_inside:
                fraction = (station - previous.y) / (point.y - previous.y)
                result.append(previous + (point - previous) * fraction)
            if inside:
                result.append(point)
            previous, previous_inside = point, inside
        return result

    volume = 0.0
    for indices in triangles:
        points = [vertices[index] for index in indices]
        if max(p.y for p in points) < low or min(p.y for p in points) > high:
            continue
        clipped = clip(points, low, True)
        if not clipped:
            continue
        polygon = clip(clipped, high, False)
        for j in range(1, len(polygon) - 1):
            a, b, c = polygon[0], polygon[j], polygon[j + 1]
            volume += (b - a).cross(c - a).x * (a.x + b.x + c.x) / 6
    return abs(volume)


def verify(path, reference, web):
    model = ifcopenshell.open(str(path))
    logger = ifcopenshell.validate.json_logger()
    ifcopenshell.validate.validate(model, logger)
    assert not logger.statements, logger.statements
    document = App.newDocument("MachinedIfc")
    try:
        root = ifc_tools.create_document_object(document, str(path), shapemode=0, strategy=0, silent=True)
        members = {member.Tag: member for member in model.by_type("IfcMember")}
        imported = {}
        for label in TARGETS:
            member = members["a1/" + label]
            obj = ifc_tools.create_object(member, document, model)
            root.Proxy.addObject(root, obj)
            imported[member.GlobalId] = obj
        document.recompute()
        result = []
        for label in TARGETS:
            member = members["a1/" + label]
            body = member.Representation.Representations[0]
            assert body.RepresentationType == "Tessellation" and body.Items[0].Closed, label
            obj = imported[member.GlobalId]
            shape = obj.Shape.copy()
            assert shape.isValid() and len(shape.Solids) == 1, (label, len(shape.Solids))
            shape.Placement = obj.Placement.inverse().multiply(shape.Placement)
            capture = reference["details"][label]
            qto = ifcopenshell.util.element.get_psets(member, qtos_only=True)["Qto_MateriaPart"]
            assert math.isclose(qto["Length"] * 1000, capture["length"], abs_tol=0.001), label
            assert math.isclose(qto["NetVolume"] * 1e9, capture["volume"], abs_tol=0.01), label
            assert math.isclose(shape.Volume, capture["volume"], abs_tol=8), (label, shape.Volume, capture["volume"])
            box = shape.BoundBox
            actual = [box.XMin, box.YMin, box.ZMin, box.XMax, box.YMax, box.ZMax]
            assert all(math.isclose(a, b, abs_tol=0.015) for a, b in zip(actual, capture["bounds"])), (
                label, actual, capture["bounds"]
            )
            vertices, triangles = shape.tessellate(0.01)
            for station, volume in capture["sections"]:
                section = section_volume(vertices, triangles, station - 0.25, station + 0.25)
                assert math.isclose(section, volume, abs_tol=0.10), (label, station, section, volume)
            result.append(member.GlobalId)
        print(f"Verified the jamb, header and top track in {path.name}", flush=True)
        return result
    finally:
        App.closeDocument(document.Name)


if __name__ == "__main__":
    App.ParamGet("User parameter:BaseApp/Preferences/Document").SetBool("EnableAsyncRecompute", False)
    directory = Path(os.environ["MACHINED_IFC_DIR"])
    capture = json.loads((FIXTURES / "freecad-authored.json").read_text())
    ids = [
        verify(directory / f"machined-ifc-{name}.ifc", reference, 90)
        for name, reference in zip(("original", "moved", "resized"), capture)
    ]
    assert ids[0] == ids[1] == ids[2]
