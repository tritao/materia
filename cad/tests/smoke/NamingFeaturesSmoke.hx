import CadKit;
import materia.cad.ElementNames;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.Feature;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ChamferFeature;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.GridFeature;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.LinearPatternFeature;
import materia.cad.parametric.features.LoftFeature;
import materia.cad.parametric.features.MirrorFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.parametric.features.PolarPatternFeature;
import materia.cad.parametric.features.PolylineFeature;
import materia.cad.parametric.features.RevolveFeature;
import materia.cad.parametric.features.RotationFeature;
import materia.cad.parametric.features.ShellFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.parametric.features.SweepFeature;
import materia.cad.parametric.features.ToolCollectionFeature;
import materia.cad.parametric.features.WireFeature;

/**
  Every built-in solid feature names every face of its output strongly and uniquely (plans/TOPOLOGICAL_NAMING.md,
  TN4.5): a weak or repeated name could only be found again by geometry, so references to it would not survive edits.
 */
class NamingFeaturesSmoke {
  public static function run():Void {
    final failures:Array<String> = [];
    for (model in MODELS) {
      final document = Document();
      final output = build(model, document);
      document.recompute();
      final shape = output.currentShape();
      if (shape == null) throw 'NamingFeaturesSmoke: $model produced no shape';
      final names = shape.elementNames(CadKit.ShapeKind.Face);
      final seen:Map<String, Bool> = [];
      final bad:Array<String> = [];
      for (name in names) {
        if (!ElementNames.isStrong(name) || seen.exists(name)) bad.push(name);
        seen.set(name, true);
      }
      if (bad.length > 0) failures.push('$model: ${bad.join(", ")}');
      document.close();
    }
    if (failures.length > 0) throw "NamingFeaturesSmoke: weak or repeated face names\n  " + failures.join("\n  ");
  }

  static final MODELS = [
    "box",
    "cylinder",
    "fillet",
    "chamfer",
    "fuse",
    "cut",
    "common",
    "extrude rectangle",
    "extrude circle",
    "extrude slot",
    "revolve",
    "loft",
    "sweep",
    "shell",
    "pocket",
    "hole",
    "counterbore",
    "countersink",
    "counterbore pattern",
    "linear pattern",
    "polar pattern",
    "grid",
    "mirror both",
    "mirror fuse",
    "rotation",
    "tool collection"
  ];

  static function build(model:String, d:Document):Feature {
    final top = SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1);
    if (model == "box") return d.add(BlockFeature.corner(10, 20, 30));
    if (model == "cylinder") return d.add(CylinderAlongFeature.upZ(5, 10));
    if (model == "fillet") return d.add(FilletFeature(d.add(BlockFeature.corner(10, 20, 30)), 1));
    if (model == "chamfer") return d.add(ChamferFeature(d.add(BlockFeature.corner(10, 20, 30)), 1));
    if (model == "fuse" || model == "cut" || model == "common") {
      final a = d.add(BlockFeature.corner(20, 20, 10));
      final b = d.add(PlaceFeature.offset(d.add(CylinderAlongFeature.upZ(4, 30)), 10, 10, -5));
      return d.add(BooleanFeature(a,
        b,
        if (model == "fuse") BooleanOperation.Fuse else if (model == "cut") BooleanOperation.Cut
        else BooleanOperation.Common));
    }
    if (model == "extrude rectangle") {
      return d.add(ExtrudeFeature.along(d.add(SketchFeature("rectangle", 20, 10)),
        5,
        Vector.Z()));
    }
    if (model == "extrude circle") {
      return d.add(ExtrudeFeature.along(d.add(SketchFeature("circle", 4)),
        5,
        Vector.Z()));
    }
    if (model == "extrude slot") {
      return d.add(ExtrudeFeature.along(d.add(SketchFeature("slot", 20, 6)),
        5,
        Vector.Z()));
    }
    if (model == "revolve") {
      final plane = Plane(Vector(15, 0, 0), Vector.X(), Vector(0, -1, 0));
      return d.add(RevolveFeature(d.add(SketchFeature("rectangle", 10, 20, plane)), Vector(), Vector.Z(), Math.PI));
    }
    if (model == "loft") {
      final wire = d.add(WireFeature(d.add(SketchFeature("rectangle", 10, 10))));
      return d.add(LoftFeature([wire, d.add(PlaceFeature.offset(wire, 0, 0, 5))]));
    }
    if (model == "sweep") {
      final path = d.add(PolylineFeature([Vector(), Vector(0, 0, 10), Vector(10, 0, 20)]));
      return d.add(SweepFeature(d.add(SketchFeature("rectangle", 2, 2)), path));
    }
    if (model == "shell") return d.add(ShellFeature(d.add(BlockFeature.corner(10, 10, 10)), -1, top));
    if (model == "pocket") {
      final box = d.add(BlockFeature.corner(20, 30, 10));
      final profile = d.add(materia.cad.parametric.features.ConstrainedSketchFeature(rectangle(8, 6), {
        support: box,
        selection: top,
        xDirection: Vector.X()
      }));
      return d.add(PocketFeature.blind(box, profile, 3));
    }
    if (model == "hole" || model == "counterbore" || model == "countersink" || model == "counterbore pattern") {
      final target = d.add(BlockFeature.corner(30, 30, 10));
      final place = {selection: top, xDirection: Vector.X(), x: 0.0, y: 0.0};
      var tool:Feature = if (model == "hole") d.add(HoleFeature.plain(target,
        place, "blind", 4, 3)) else if (model == "countersink") d.add(HoleFeature.countersink(target,
        place,
        "through-all",
        4,
        1,
        8,
        Math.PI / 2)) else d.add(HoleFeature.counterbore(target,
        place,
        "through-all",
        4,
        1,
        8,
        2));
      if (model == "counterbore pattern") {
        tool = d.add(LinearPatternFeature(tool,
          2,
          16,
          Vector.X(),
          2,
          16,
          Vector.Y()));
      }
      return d.add(BooleanFeature(target, tool, BooleanOperation.Cut));
    }
    final plate = d.add(BlockFeature.corner(80, 80, 10));
    final boss = d.add(PlaceFeature.offset(d.add(CylinderAlongFeature.upZ(3, 5)), 40, 40, 10));
    if (model == "linear pattern") {
      return d.add(BooleanFeature(plate,
        d.add(LinearPatternFeature(boss, 3, 15, Vector.X())),
        BooleanOperation.Fuse));
    }
    if (model == "polar pattern") {
      return d.add(PolarPatternFeature(d.add(CylinderAlongFeature.upZ(2, 5)),
        4,
        20,
        2 * Math.PI,
        {origin: Vector(), direction: Vector.Z(), radialDirection: Vector.X()}));
    }
    if (model == "grid") {
      return d.add(BooleanFeature(plate,
        d.add(GridFeature(boss, 2, 2, 15, 15)),
        BooleanOperation.Fuse));
    }
    final offCenter = d.add(PlaceFeature.offset(d.add(BlockFeature.corner(10, 10, 10)), 5, 0, 0));
    if (model == "mirror both") return d.add(MirrorFeature(offCenter, Vector(), Vector.X(), "both"));
    if (model == "mirror fuse") {
      return d.add(MirrorFeature(d.add(PlaceFeature.offset(d.add(BlockFeature.corner(10, 10, 10)), -2, 0, 0)),
        Vector(),
        Vector.X(),
        "fuse"));
    }
    if (model == "rotation") return d.add(RotationFeature(offCenter, Vector(), Vector.Z(), Math.PI / 2));
    final first = d.add(CylinderAlongFeature.upZ(2, 5));
    final second = d.add(PlaceFeature.offset(d.add(CylinderAlongFeature.upZ(2, 5)), 10, 0, 0));
    return d.add(ToolCollectionFeature([first, second], ["first", "second"]));
  }

  static function rectangle(width:Float, height:Float):materia.cad.sketch.ConstrainedSketch {
    final sketch = materia.cad.sketch.ConstrainedSketch();
    final corners = [
      [-width / 2, -height / 2],
      [width / 2, -height / 2],
      [width / 2, height / 2],
      [-width / 2, height / 2]
    ];
    for (index in 0...4) {
      sketch.addPoint(materia.cad.sketch.SketchPoint("p" + index, corners[index][0], corners[index][1]));
      sketch.addConstraint(materia.cad.sketch.SketchConstraint.fixed("fixed" + index, "p" + index));
    }
    for (index in 0...4) {
      sketch.addEntity(materia.cad.sketch.SketchEntity.line("edge" + index,
        "p" + index,
        "p" + ((index + 1) % 4)));
    }
    return sketch;
  }
}
