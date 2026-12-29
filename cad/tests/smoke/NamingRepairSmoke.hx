import CadKit;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.TopologyResolution.ResolutionMethod;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;

/**
  Repairing a broken reference (plans/TOPOLOGICAL_NAMING.md, TN5): a slot splits the face a sketch sits on; the
  reference reports the two pieces; retargeting it to one is one undoable change that the next recompute resolves by
  name.
 */
class NamingRepairSmoke {
  public static function run():Void {
    final document = Document();
    final plate = document.add(BlockFeature.corner(60, 40, 10));
    final slot = document.add(PlaceFeature.offset(document.add(BlockFeature.corner(4, 60, 30)), -50, -10, -5));
    final body = document.add(BooleanFeature(plate, slot, BooleanOperation.Cut));
    document.recompute();
    final shape = body.currentShape();
    if (shape == null) throw "NamingRepairSmoke: expected body shape";
    var top = -1;
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      if (shape.elementName(CadKit.ShapeKind.Face,
        index) == "f1:box.+z") {
        top = index;
      }
    }
    final face = shape.subshape(CadKit.ShapeKind.Face, top);
    final sketch = document.add(ConstrainedSketchFeature(square(), {
      support: body,
      xDirection: Vector.X(),
      offset: 0,
      flipped: false,
      face: face
    }));
    face.close();
    document.recompute();
    final reference = sketch.supportFaceReference;
    if (reference == null) throw "NamingRepairSmoke: expected supportFaceReference";
    check(reference.resolvedBy() == ResolutionMethod.Name && document.brokenReferences().length == 0,
      "the sketch sits on the top face");

    // The slot moves across the plate: the top face splits and the recompute stops, reporting both pieces.
    slot.x.set(28);
    var failed = false;
    try document.recompute() catch (_:Exception) failed = true;
    final candidates = reference.candidates();
    check(failed && reference.state == ReferenceState.Ambiguous && candidates.length == 2,
      "a split support face is ambiguous between its pieces");
    check(document.brokenReferences().length == 1 && document.brokenReferences()[0] == reference,
      "the document lists the broken reference");
    final right = candidates[0].x > candidates[1].x ? candidates[0] : candidates[1];
    final desc = right.describe();
    final unitAt = desc.find("mm²");
    check(desc.startsWith("planar face at (") && unitAt != null && !unitAt.equals(desc.startIndex()),
      "candidates describe themselves: " + desc);

    // Choosing the right-hand piece is one change; the next recompute finds it by name.
    reference.retarget(right);
    document.recompute();
    final repairedShape = reference.currentShape();
    check(reference.isResolved()
      && reference.resolvedBy() == ResolutionMethod.Name && repairedShape != null
      && repairedShape.center().get_x() > 30,
      "the retargeted reference resolves to the chosen piece");
    check(document.brokenReferences().length == 0, "nothing is broken after the repair");

    // Undo puts the broken identity back; redo the choice.
    check(document.undo(), "undo the repair");
    check(reference.state == ReferenceState.Ambiguous && reference.fingerprintData().name == "f1:box.+z",
      "undo restores the broken reference");
    check(document.redo(), "redo the repair");
    document.recompute();
    final redoneShape = reference.currentShape();
    check(reference.isResolved() && redoneShape != null && redoneShape.center().get_x() > 30,
      "redo resolves the chosen piece again");
    document.close();
  }

  static function square():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final corners = [[-2.0, -2.0], [2.0, -2.0], [2.0, 2.0], [-2.0, 2.0]];
    for (index in 0...4) {
      sketch.addPoint(SketchPoint("p" + index, corners[index][0], corners[index][1]));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + index, "p" + index));
    }
    for (index in 0...4) sketch.addEntity(SketchEntity.line("edge" + index, "p" + index, "p" + ((index + 1) % 4)));
    return sketch;
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition) throw "NamingRepairSmoke: " + message;
  }
}
