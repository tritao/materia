import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.LinearPatternFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;

/**
  Names are document format (plans/TOPOLOGICAL_NAMING.md, TN-D13): the face names of a small corpus are pinned
  here, so a change to the naming rules fails this test and has to bump the naming scheme on purpose.
  `CADKIT_NAMING_GOLDEN=print` prints the current names instead of checking them.
 */
class NamingGoldenSmoke {
  static var GOLDEN:Map<String, String> = [
    "box fillet" =
      > "f1:box.+x ; f1:box.+y ; f1:box.+z ; f1:box.-x ; f1:box.-y ; f1:box.-z ; f2:corner(V(f1:box.+x|f1:box.+y|f1:box.+z)) ; f2:corner(V(f1:box.+x|f1:box.+y|f1:box.-z)) ; f2:corner(V(f1:box.+x|f1:box.+z|f1:box.-y)) ; f2:corner(V(f1:box.+x|f1:box.-y|f1:box.-z)) ; f2:corner(V(f1:box.+y|f1:box.+z|f1:box.-x)) ; f2:corner(V(f1:box.+y|f1:box.-x|f1:box.-z)) ; f2:corner(V(f1:box.+z|f1:box.-x|f1:box.-y)) ; f2:corner(V(f1:box.-x|f1:box.-y|f1:box.-z)) ; f2:fillet(E(f1:box.+x|f1:box.+y)) ; f2:fillet(E(f1:box.+x|f1:box.+z)) ; f2:fillet(E(f1:box.+x|f1:box.-y)) ; f2:fillet(E(f1:box.+x|f1:box.-z)) ; f2:fillet(E(f1:box.+y|f1:box.+z)) ; f2:fillet(E(f1:box.+y|f1:box.-x)) ; f2:fillet(E(f1:box.+y|f1:box.-z)) ; f2:fillet(E(f1:box.+z|f1:box.-x)) ; f2:fillet(E(f1:box.+z|f1:box.-y)) ; f2:fillet(E(f1:box.-x|f1:box.-y)) ; f2:fillet(E(f1:box.-x|f1:box.-z)) ; f2:fillet(E(f1:box.-y|f1:box.-z))",
    "plate hole slot" =
      > "f1:box.+x ; f1:box.+y{f1:box.+x,f4:box.+x} ; f1:box.+y{f1:box.-x,f4:box.-x} ; f1:box.+z{f1:box.+x,f4:box.+x} ; f1:box.+z{f1:box.-x,f2:cyl.side,f4:box.-x} ; f1:box.-x ; f1:box.-y{f1:box.+x,f4:box.+x} ; f1:box.-y{f1:box.-x,f4:box.-x} ; f1:box.-z{f1:box.+x,f4:box.+x} ; f1:box.-z{f1:box.-x,f2:cyl.side,f4:box.-x} ; f2:cyl.side ; f4:box.+x ; f4:box.-x",
    "sketch extrude" =
      > "f2:end(f1:r.line0+line1+line2+line3) ; f2:side(f1:e.line0) ; f2:side(f1:e.line1) ; f2:side(f1:e.line2) ; f2:side(f1:e.line3) ; f2:start(f1:r.line0+line1+line2+line3)",
    "pattern" =
      > "f1:box.+x ; f1:box.+y ; f1:box.+z ; f1:box.-x ; f1:box.-y ; f1:box.-z ; f4:i0:f2:cyl.side ; f4:i0:f2:cyl.top ; f4:i1:f2:cyl.side ; f4:i1:f2:cyl.top"
  ];

  public static function run():Void {
    final printing = std.process.Environment.variable("CADKIT_NAMING_GOLDEN") == "print";
    final failures:Array<String> = [];
    for (model in ["box fillet", "plate hole slot", "sketch extrude", "pattern"]) {
      final document = Document();
      final output = build(model, document);
      document.recompute();
      final shape = output.currentShape();
      if (shape == null) throw 'NamingGoldenSmoke: $model produced no shape';
      final names = shape.elementNames(CadKit.ShapeKind.Face).copy();
      std.Comparison.sort(names);
      final text = names.join(" ; ");
      if (printing) println('\t\t"$model" => "$text",');
      else if (GOLDEN.get(model)
        != text) {
        failures.push('$model:\n    expected ${GOLDEN.get(model)}\n    got      $text');
      }
      document.close();
    }
    if (Shape.namingScheme()
      != 2) {
      failures.push("naming scheme changed: update GOLDEN and the documents' migration together");
    }
    if (!printing && failures.length > 0) throw "NamingGoldenSmoke:\n  " + failures.join("\n  ");
  }

  static function build(model:String, document:Document):Feature {
    if (model == "box fillet") return document.add(FilletFeature(document.add(BlockFeature.corner(10, 20, 30)), 1));
    if (model == "plate hole slot") {
      final plate = document.add(BlockFeature.corner(60, 40, 10));
      final hole = document.add(PlaceFeature.offset(document.add(CylinderAlongFeature.upZ(3, 30)), 15, 20, -5));
      final slot = document.add(PlaceFeature.offset(document.add(BlockFeature.corner(4, 60, 30)), 28, -10, -5));
      final drilled = document.add(BooleanFeature(plate, hole, BooleanOperation.Cut));
      return document.add(BooleanFeature(drilled, slot, BooleanOperation.Cut));
    }
    if (model == "sketch extrude") {
      final sketch = ConstrainedSketch();
      final corners = [[0.0, 0.0], [20.0, 0.0], [20.0, 10.0], [0.0, 10.0]];
      for (index in 0...4) {
        sketch.addPoint(SketchPoint("p" + index, corners[index][0], corners[index][1]));
        sketch.addConstraint(SketchConstraint.fixed("fixed" + index, "p" + index));
      }
      for (index in 0...4) sketch.addEntity(SketchEntity.line("line" + index, "p" + index, "p" + ((index + 1) % 4)));
      return document.add(ExtrudeFeature.along(document.add(ConstrainedSketchFeature(sketch)), 5, Vector.Z()));
    }
    final plate = document.add(BlockFeature.corner(80, 30, 10));
    final boss = document.add(PlaceFeature.offset(document.add(CylinderAlongFeature.upZ(3, 5)), 40, 15, 10));
    final bosses = document.add(LinearPatternFeature(boss, 2, 15, Vector.X()));
    return document.add(BooleanFeature(plate, bosses, BooleanOperation.Fuse));
  }
}
