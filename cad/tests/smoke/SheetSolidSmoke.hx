import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.SheetSolid;
import materia.cad.sheetmetal.SheetState;
import materia.cad.sheetmetal.WallOutline;
import materia.drawing.dxf.Segment;
import materia.material.sheetmetal.KFactorTable;
import materia.spatial.Vec2;

/** Native shape validity, graph-derived volumes and permanent names (SM2). */
class SheetSolidSmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function near(actual:Float, expected:Float, label:String, tolerance:Float = 1e-6):Void {
    check(Math.isFinite(actual) && Math.abs(actual - expected) <= tolerance,
      label + ": expected " + expected + ", got " + actual);
  }
  public static function run():Int {
    final parts = [
      SheetDemoParts.p1(),
      SheetDemoParts.p2(),
      SheetDemoParts.p3(),
      SheetDemoParts.p4(),
      SheetDemoParts.p5()
    ];
    for (sheet in parts) {
      final flat = SheetSolid.build(sheet, sheet.flat());
      final folded = SheetSolid.build(sheet, sheet.folded());
      check(CadKit.shapeValidChecked(flat.borrowHandle()) != 0, "valid flat sheet");
      check(CadKit.shapeValidChecked(folded.borrowHandle()) != 0, "valid folded sheet");
      near(flat.subshapeCount(CadKit.ShapeKind.Solid), 1, "flat pieces fuse into one solid");
      near(folded.subshapeCount(CadKit.ShapeKind.Solid), 1, "folded pieces fuse into one solid");
      var walls = 0.0;
      for (w in sheet.walls()) walls += w.outline.area() * sheet.thickness();
      var flatVolume = walls;
      var foldedVolume = walls;
      for (b in sheet.bends()) {
        final length = b.edgeA.span.length();
        flatVolume += sheet.bendAllowance(b) * length * sheet.thickness();
        foldedVolume += Math.abs(b.angle) * length * sheet.thickness() * (b.radius + sheet.thickness() / 2);
      }
      near(flat.volume(), flatVolume, "flat volume", flatVolume * 1e-6);
      near(folded.volume(), foldedVolume, "folded volume", foldedVolume * 1e-6);
      check(Math.abs(flat.volume() - folded.volume()) > 1, "K != .5 changes flat versus folded volume");
      names(flat);
      names(folded);
      axes(sheet, folded, sheet.folded());
      final original = sortedNames(folded);
      check(sortedNames(flat) == original, "flat and folded faces have the same graph identities");
      final b = sheet.bends()[0];
      for (parameters in [[b.angle * 0.8, b.radius], [b.angle, b.radius * 1.3]]) {
        sheet.updateBend(b.id, parameters[0], parameters[1]);
        final changed = SheetSolid.build(sheet, sheet.folded());
        check(sortedNames(changed) == original, "names survive angle or radius edit");
        changed.close();
      }
      sheet.updateBend(b.id, b.angle, b.radius);
      final state = SheetState();
      for (bend in sheet.bends()) state.set(bend.id, bend.angle / 2);
      final partial = SheetSolid.build(sheet, state);
      check(CadKit.shapeValidChecked(partial.borrowHandle()) != 0, "valid partial sheet");
      names(partial);
      axes(sheet, partial, state);
      partial.close();
      folded.close();
      flat.close();
    }
    final sheet = SheetDemoParts.p1();
    final initial = SheetSolid.build(sheet, sheet.folded());
    sheet.updateWall(2, WallOutline.rectangle(45, 100));
    final changed = SheetSolid.build(sheet, sheet.folded());
    check(sortedNames(initial) == sortedNames(changed), "names survive straight flange length edit");
    initial.close();
    changed.close();
    curvesAndNeutralMidplane();
    return checks;
  }
  static function curvesAndNeutralMidplane():Void {
    final sheetPart = SheetBuilder(SheetDemoParts.materialA());
    final sheet = sheetPart.sheet;
    final outline = WallOutline([Segment.arc(Vec2(0, 0), 10, 0, 2 * Math.PI)],
      [[Segment.arc(Vec2(2, 1), 2, 0, -2 * Math.PI)]]);
    final wall = sheetPart.wall(outline);
    final curved = SheetSolid.build(sheet, sheet.flat());
    near(curved.volume(), 96 * Math.PI * 1.5, "circular outline and hole volume");
    names(curved);
    curved.close();
    final semicircle = WallOutline([
      Segment.arc(Vec2(0, 0), 10, 0, Math.PI),
      Segment.line(Vec2(-10, 0), Vec2(10, 0))
    ]);
    sheet.updateWall(wall.id, semicircle);
    final half = SheetSolid.build(sheet, sheet.flat());
    near(half.volume(), 50 * Math.PI * 1.5, "partial arc outline volume");
    names(half);
    half.close();
    final centeredPart = SheetBuilder(SheetMaterial("neutral-midplane", 1.5, {kFactors: KFactorTable([0], [0.5])}));
    final centered = centeredPart.sheet;
    final base = centeredPart.wall(WallOutline.rectangle(30, 20));
    centeredPart.flange(base, 1, 15, Math.PI / 2);
    final flat = SheetSolid.build(centered, centered.flat());
    final folded = SheetSolid.build(centered, centered.folded());
    near(flat.volume(), folded.volume(), "K=.5 preserves flat and folded volume");
    flat.close();
    folded.close();
  }
  static function sortedNames(shape:Shape):String {
    final names = shape.elementNames(CadKit.ShapeKind.Face).copy();
    names.sort((a:String, b:String) -> {
      return std.Comparison.compare(a, b);
    });
    return names.join("\n");
  }
  static function names(shape:Shape):Void {
    final names = shape.elementNames(CadKit.ShapeKind.Face);
    final seen:Map<String, Bool> = Map();
    for (name in names) {
      check(name != "", "every face has a name");
      check(!seen.exists(name), "face names are unique: " + name);
      check(!name.contains("#") && !name.contains("@") && !name.contains("~"), "face names are strong: " + name);
      seen.set(name, true);
    }
  }
  static function axes(sheet:Sheet, shape:Shape, state:SheetState):Void {
    final evaluation = sheet.evaluate(state);
    var cylinders = 0;
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      if (face.surfaceKind() == CadKit.SurfaceKind.Cylinder) {
        cylinders++;
        final axis = face.faceAxis();
        final origin = Vector.fromNative(axis.get_origin());
        final direction = Vector.fromNative(axis.get_direction());
        var matches = 0;
        for (b in sheet.bends()) {
          final zone = evaluation.bend(b.id);
          final radius = zone.curvedInnerRadius();
          final distance = origin.subtract(zone.axis()).cross(zone.frame.plane.yDirection).length();
          if (distance < 1e-6 && Math.abs(Math.abs(direction.dot(zone.frame.plane.yDirection)) - 1) < 1e-6
            && (Math.abs(axis.get_radius() - radius) < 1e-6
            || Math.abs(axis.get_radius() - radius - sheet.thickness()) < 1e-6)) {
            matches++;
          }
        }
        check(matches == 1, "cylindrical face axis and radius match one evaluated bend");
      } else {
        check(face.surfaceKind() == CadKit.SurfaceKind.Plane, "other faces are planar");
      }
      face.close();
    }
    near(cylinders, 2 * sheet.bends().length, "two cylindrical skins per bend");
  }
}
