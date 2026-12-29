import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.CornerGeometry;
import materia.cad.sheetmetal.CornerJoin;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.WallOutlineEditor;
import materia.material.sheetmetal.SheetDiagnosis;

/** Independent slab-distance checks cover orthogonal and oblique corner edge offsets. */
class SheetCornerGeometrySmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function near(actual:Float, expected:Float, label:String):Void {
    check(Math.isFinite(actual) && Math.abs(actual - expected) < 1e-8, label + ": " + actual + " != " + expected);
  }
  static function diagnosis(code:String, action:() -> Void):Void {
    checks++;
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      if (failure.code == code) return;
      throw failure;
    }
    throw "Expected " + code;
  }
  public static function run():Int {
    checks = 0;
    final outline = WallOutline.rectangle(20, 40);
    final edge = WallEdge(1);
    final first = Plane.XY();
    final second = Plane(Vector(30, 0, 10), Vector.Z().scale(-1), Vector.X());
    final firstSide = {outline: outline, edge: edge, plane: first};
    final secondSide = {outline: outline, edge: edge, plane: second};
    final result = CornerGeometry.of(firstSide, secondSide, 2, Gap, 0.5);
    near(result.first, 7.5, "first edge stops before mate side B plus gap");
    near(result.second, -10.5, "second edge stops before mate side A plus gap");
    final lapped = CornerGeometry.of(firstSide, secondSide, 2, OverlapFirst, 0.5, 3);
    near(lapped.first, 13, "first overlap passes mate side A by the stated amount");
    near(lapped.second, result.second, "mate retains its stand-off");
    final reversed = CornerGeometry.of(secondSide, firstSide, 2, OverlapSecond, 0.5, 3);
    near(reversed.first, lapped.second, "swapping flange order preserves mate offset");
    near(reversed.second, lapped.first, "swapping flange order preserves overlap offset");
    final changed = WallOutlineEditor.offset(outline, edge, result.first);
    near(changed.segment(0, 1).start.x, 27.5, "supporting edge moves by the derived offset");
    check(changed.identity(0, 1) == outline.identity(0, 1), "corner edge retains its authored identity");
    near(outline.area(), 800, "derived corner geometry leaves source untouched");
    // At an oblique corner, check every depth endpoint against the mate slab independently.
    for (angle in [Math.PI / 6, Math.PI / 3, 2 * Math.PI / 3, 5 * Math.PI / 6]) {
      final mate = Plane(Vector(35, 0, 8),
        Vector(Math.cos(angle), 0, -Math.sin(angle)),
        Vector(Math.sin(angle), 0, Math.cos(angle)));
      final mateSide = {outline: outline, edge: edge, plane: mate};
      final offsets = CornerGeometry.of(firstSide, mateSide, 2, Gap, 0.75);
      var signed:Array<Float> = [];
      for (depth in [0.0, -2.0]) {
        signed.push(first.toWorld(Vector(20 + offsets.first,
          20, depth)).subtract(mate.origin).dot(mate.normal));
      }
      near(Math.max(signed[0], signed[1]), -2.75, "oblique entire thickness clears mate slab");
      signed = [];
      for (depth in [0.0, -2.0]) signed.push(-mate.toWorld(Vector(20 + offsets.second, 20, depth)).z);
      near(Math.max(signed[0], signed[1]), -0.75, "other oblique flange clears the opposite slab face");
      final swapped = CornerGeometry.of(mateSide, firstSide, 2, Gap, 0.75);
      near(swapped.first, offsets.second, "oblique gap is independent of selection order");
      near(swapped.second, offsets.first, "oblique mate gap is independent of selection order");
      final overlap = CornerGeometry.of(firstSide, mateSide, 2, OverlapFirst, 0.75, 1.25);
      signed = [];
      for (depth in [0.0, -2.0]) {
        signed.push(first.toWorld(Vector(20 + overlap.first,
          20, depth)).subtract(mate.origin).dot(mate.normal));
      }
      near(Math.min(signed[0], signed[1]), 1.25, "oblique overlap clears far face over entire thickness");
    }
    diagnosis("sheet.corner-planes", () -> {
      CornerGeometry.of(firstSide, firstSide, 2, Gap, 0);
    });
    diagnosis("sheet.corner-boundary", () -> {
      CornerGeometry.of({outline: outline, edge: WallEdge(0), plane: first}, secondSide, 2, Gap, 0);
    });
    diagnosis("sheet.invalid-corner-dimension", () -> {
      CornerGeometry.of(firstSide, secondSide, 2, Gap, -1);
    });
    diagnosis("sheet.invalid-corner-dimension", () -> {
      CornerGeometry.of(firstSide, secondSide, 2, Gap, 0, 1);
    });
    diagnosis("sheet.invalid-corner-dimension", () -> {
      CornerGeometry.of(firstSide, secondSide, 2, OverlapFirst, 0);
    });
    return checks;
  }
  static function main():Void {
    trace("Sheet corner geometry smoke passed (" + run() + " assertions)");
  }
}
