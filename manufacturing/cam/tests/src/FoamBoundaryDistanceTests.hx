import materia.cam.foam.FoamBoundaryDistance;
import materia.cam.foam.FoamProfile;
import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;

class FoamBoundaryDistanceTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function p(x:Float, y:Float):Vec3 return Vec3(x, y, 0);

  static function near(value:Float, expected:Float, message:String):Void check(Math.abs(value - expected) < 1e-12,
    message);

  public static function run():Int {
    checks = 0;
    near(FoamBoundaryDistance.lines(p(0, 0), p(2, 0), p(1, 0), p(3, 0)), 0, "collinear overlap has zero distance");
    near(FoamBoundaryDistance.lines(p(0, 0), p(1, 0), p(1, 0), p(1, 1)), 0, "endpoint contact has zero distance");
    near(FoamBoundaryDistance.lines(p(0, 0), p(1, 0), p(0, 0.2), p(1, 0.2)), 0.2, "parallel segment distance");
    near(FoamBoundaryDistance.lines(p(0, 0), p(1, 0), p(2, 1), p(2, 2)), Math.sqrt(2), "closest endpoint pair");
    near(FoamBoundaryDistance.lines(p(0, 0), p(1, 1), p(0, 1), p(1, 0)), 0, "interior crossing");
    for (winding in [1, -1]) {
      final circle:PathGeometry = Arc(p(0, 0), 1, 0, winding * 2 * Math.PI);
      near(FoamBoundaryDistance.segment(p(-2, 0), p(2, 0), circle), 0, "line crosses full circle");
      near(FoamBoundaryDistance.segment(p(-2, 1), p(2, 1), circle), 0, "line tangent to full circle");
      near(FoamBoundaryDistance.segment(p(-2, 1.2), p(2, 1.2), circle), 0.2, "line normal stationary point on circle");
      near(FoamBoundaryDistance.segment(p(0, 0), p(0, 0), circle), 1, "stationary point inside circle");
      near(FoamBoundaryDistance.segment(p(2, 0), p(2, 0), circle), 1, "stationary point outside circle");
      final profile = FoamProfile([circle]);
      check(FoamBoundaryDistance.contains(profile, p(0, 0)), "circle interior with ray through seam");
      check(FoamBoundaryDistance.contains(profile, p(0.5, 0.5)), "circle interior away from seam");
      check(!FoamBoundaryDistance.contains(profile, p(-2, 0)), "two circle crossings cancel");
      check(!FoamBoundaryDistance.contains(profile, p(-2, 1)), "tangent ray does not change parity");
      check(!FoamBoundaryDistance.contains(profile, p(2, 0)), "circle exterior to right");
      final split = FoamProfile([for (i in 0...4) Arc(p(0, 0), 1, winding * i * Math.PI / 2, winding * Math.PI / 2)]);
      for (y in [-0.75, 0.0, 0.75]) {
        check(FoamBoundaryDistance.contains(split, p(0, y)), "split-arc endpoint parity");
        check(!FoamBoundaryDistance.contains(split, p(-2, y)), "split arcs exterior parity");
      }
    }
    final quarter:PathGeometry = Arc(p(0, 0), 1, 0, Math.PI / 2);
    near(FoamBoundaryDistance.segment(p(-2, -2), p(-2, -1), quarter),
      Math.sqrt(8),
      "closest arc endpoint outside angular extent");
    final half = FoamProfile([Arc(p(0, 0), 1, 0, Math.PI), Line(p(-1, 0), p(1, 0))]);
    check(FoamBoundaryDistance.contains(half, p(0, 0.5)), "mixed line/arc interior");
    check(!FoamBoundaryDistance.contains(half, p(0, -0.5)), "mixed line/arc exterior");
    check(!FoamBoundaryDistance.contains(half, p(-2, 0.5)), "mixed line/arc two crossings cancel");
    println('Foam boundary distance tests passed ($checks assertions)');
    return checks;
  }
}
