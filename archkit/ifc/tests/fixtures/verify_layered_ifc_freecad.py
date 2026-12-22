"""Open the exported samples with FreeCAD's native IFC importer and verify their parts."""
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
import ifcopenshell.util.placement
import ifcopenshell.validate
from nativeifc import ifc_tools

FIXTURES = Path(__file__).resolve().parents[4] / "framingkit/tests/fixtures"


def key(material, bounds, volume):
    return material.upper(), tuple(round(float(value), 3) for value in bounds), round(volume)


def local_bounds(box, wall, baseline):
    matrix = ifcopenshell.util.placement.get_local_placement(wall.ObjectPlacement)
    origin = matrix[:3, 3] * 1000
    rotation = matrix[:3, :3]
    coords = [
        ((x, y, z) - origin) @ rotation - (0, baseline, 0)
        for x in (box.XMin, box.XMax)
        for y in (box.YMin, box.YMax)
        for z in (box.ZMin, box.ZMax)
    ]
    return [min(p[axis] for p in coords) for axis in range(3)] + [
        max(p[axis] for p in coords) for axis in range(3)
    ]


def verify_part(part, obj, wall, baseline):
    shape = obj.Shape
    assert shape.isValid() and len(shape.Solids) == 1, part.Tag
    assert obj.GlobalId == part.GlobalId
    assert part.Decomposes[0].RelatingObject == wall and not part.ContainedInStructure
    quantities = ifcopenshell.util.element.get_psets(part, qtos_only=True)["Qto_MateriaPart"]
    material = ifcopenshell.util.element.get_material(part).Name
    bounds = local_bounds(shape.BoundBox, wall, baseline)
    if part.is_a("IfcMember"):
        settings = ifcopenshell.util.element.get_psets(part)["Pset_MateriaPart"]
        assert material == "Steel" and settings["Profile"] == "C90S41", part.Tag
        is_stud = part.ObjectType == "stud"
        length = quantities["Length"] * 1000
        assert math.isclose(length, bounds[5] - bounds[2] if is_stud else bounds[3] - bounds[0],
                            abs_tol=0.001), part.Tag
        flange = bounds[3] - bounds[0] if is_stud else bounds[5] - bounds[2]
        assert math.isclose(flange, 41, abs_tol=0.001)
        assert math.isclose(bounds[4] - bounds[1], 90, abs_tol=0.001)
        exact_volume = quantities["NetVolume"] * 1e9
        assert math.isclose(shape.Volume, exact_volume, abs_tol=max(2, length * 0.001)), part.Tag
        if part.Representation.Representations[0].RepresentationType == "SweptSolid":
            assert math.isclose(exact_volume, length * 273, abs_tol=0.01), part.Tag
        flipped = part.ObjectType in ("top-track", "sill")
        elevation = bounds[5] if flipped else bounds[2]
        return (part.ObjectType, round(length, 3), round(bounds[0], 3), round(elevation, 3))
    assert math.isclose(quantities["NetVolume"] * 1e9, shape.Volume, abs_tol=0.01), part.Tag
    thickness = ifcopenshell.util.element.get_psets(part)["Pset_MateriaPart"]["Thickness"]
    assert math.isclose(quantities["NetArea"] * 1e6, shape.Volume / (thickness * 1000), abs_tol=0.01)
    return key(material, bounds, shape.Volume)


def verify(path, references):
    model = ifcopenshell.open(str(path))
    logger = ifcopenshell.validate.json_logger()
    ifcopenshell.validate.validate(model, logger)
    assert not logger.statements, logger.statements
    document = App.newDocument("LayeredIfc")
    try:
        # NativeIFC normally combines decomposed elements on initial import.
        # Expand walls to inspect the individual CAD solids under each parent.
        ifc_tools.create_document_object(document, str(path), shapemode=0, strategy=2, silent=True)
        for obj in list(document.Objects):
            if getattr(obj, "IfcClass", None) == "IfcWall":
                ifc_tools.create_children(obj, assemblies=True, recursive=True)
        document.recompute()
        imported = {obj.GlobalId: obj for obj in document.Objects if hasattr(obj, "GlobalId")}
        parts_by_tag = {}
        for wall in model.by_type("IfcWall"):
            source = ifcopenshell.util.element.get_psets(wall)["CadKitProperties"]["ifc.ArchKit.Source"]
            assert wall.Representation is None
            baseline = 129 if source in references["negative_eps"] else 57.5
            pieces, members = [], []
            for part in wall.IsDecomposedBy[0].RelatedObjects:
                parts_by_tag[part.Tag] = part.GlobalId
                verified = verify_part(part, imported[part.GlobalId], wall, baseline)
                if part.is_a("IfcMember"):
                    members.append(verified)
                elif not references["exclude_caps"] or part.ObjectType != "cap":
                    pieces.append(verified)
            reference = references["walls"].get(source)
            if reference is None:
                continue
            expected = [key(p["material"], p["bounds"], p["volume"])
                        for p in reference.get("sheets", reference.get("pieces", []))]
            assert sorted(pieces) == sorted(expected), (path, source)
            if "members" in reference:
                expected_members = [
                    (m["role"], round(m["length"], 3), round(m["along"], 3), round(m["elevation"], 3))
                    for m in reference["members"]
                ]
                assert sorted(members) == sorted(expected_members), (path, source)
                assert len(wall.HasOpenings) == 2
                for rel in wall.HasOpenings:
                    opening = rel.RelatedOpeningElement
                    fills = opening.HasFillings
                    assert len(fills) == 1 and fills[0].RelatedBuildingElement.is_a() in ("IfcDoor", "IfcWindow")
                    shape = imported[opening.GlobalId].Shape
                    box = local_bounds(shape.BoundBox, wall, baseline)
                    is_window = fills[0].RelatedBuildingElement.is_a("IfcWindow")
                    along, sill, width, height = (
                        (reference["windowAlong"], 900, 1200, 1200) if is_window else (1100, 0, 900, 2100)
                    )
                    positive_face = max(p["bounds"][4] for p in reference["sheets"])
                    expected_opening = [along, sill, along + width, sill + height]
                    assert all(math.isclose(a, b, abs_tol=0.001) for a, b in zip(
                        (box[0], box[2], box[3], box[5]), expected_opening
                    )), (path, source, box, expected_opening)
                    # NativeIFC clips the one-millimetre boolean overlap to the finished faces.
                    assert -baseline - 1.001 <= box[1] <= -baseline + 0.001
                    assert positive_face - 0.001 <= box[4] <= positive_face + 1.001
                    solid = opening.Representation.Representations[0].Items[0]
                    assert math.isclose(solid.SweptArea.YDim * 1000, baseline + positive_face + 2, abs_tol=0.001)
        print(f"Verified {len(parts_by_tag)} imported parts in {path.name}", flush=True)
        return parts_by_tag
    finally:
        App.closeDocument(document.Name)


if __name__ == "__main__":
    App.ParamGet("User parameter:BaseApp/Preferences/Document").SetBool("EnableAsyncRecompute", False)
    directory = Path(os.environ["LAYERED_IFC_DIR"])
    assembly_cases = json.loads((FIXTURES / "freecad-assemblies.json").read_text())
    returns_cases = {case["case"]: case for case in json.loads((FIXTURES / "freecad-returns.json").read_text())}
    assembly_ids, return_ids = [], []
    for moved in (False, True):
        suffix = "-moved" if moved else ""
        index = 1 if moved else 0
        assembly_ids.append(verify(directory / f"lgs-wall-assemblies{suffix}.ifc", {
            "walls": {"a1": assembly_cases[index], "a2": assembly_cases[index + 3]},
            "negative_eps": {"a2"}, "exclude_caps": True,
        }))
        return_ids.append(verify(directory / f"lgs-wall-returns{suffix}.ifc", {
            "walls": {"a1": returns_cases["gypsum"], "a2": returns_cases["eps"],
                      "b1": returns_cases["corner"], "b2": returns_cases["corner-return"],
                      "c2": returns_cases["mirrored-corner"], "d1": returns_cases["tee" + suffix],
                      "d2": returns_cases["tee-branch"]},
            "negative_eps": {"a2", "b1", "b2", "d1"}, "exclude_caps": False,
        }))
    assert assembly_ids[0]["a1/b1/header"] == assembly_ids[1]["a1/b1/header"]
    cap = "d2/sheathing/cap/start/c1/interior-gypsum"
    assert return_ids[0][cap] == return_ids[1][cap]
