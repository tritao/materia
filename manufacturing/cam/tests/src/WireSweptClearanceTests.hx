import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.WireFrame;
import materia.toolpath.setup.WireSweptClearance;

class WireSweptClearanceTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);

  static function travel(x:Float):PathGeometry return Ruled(Line(p(x, 0, 0), p(x, 1, 0)), Line(p(x, 0, 1), p(x, 1, 1)));

  public static function run():Int {
    checks = 0;
    final frame = WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 1, 0), 0, 1);
    final box = Fixture("block", -1, 1, -0.5, 0.5, 0, 1);
    check(WireSweptClearance.clear(travel(-2), frame, box, 0.0002), "cold traverse outside stock is clear");
    check(!WireSweptClearance.clear(travel(0), frame, box, 0.0002), "a cold wire through stock is refused");
    check(!WireSweptClearance.clear(Ruled(Line(p(0, 0, 0), p(0, 0, 0)), Line(p(0, 0, 1), p(0, 0, 1))), frame, box,
      0.0002), "stationary wire clearance is checked without inventing a motion");
    check(WireSweptClearance.clear(travel(-1.0003), frame, box, 0.0002), "wire radius leaves a positive gap");
    check(!WireSweptClearance.clear(travel(-1.0001), frame, box, 0.0002),
      "wire radius is checked beyond its centreline");
    final diagonal = Ruled(Line(p(-2, 0, 0), p(-2, 0.1, 0)), Line(p(0, 2, 1), p(0, 2.1, 1)));
    check(WireSweptClearance.clear(diagonal, frame, Fixture("diagonal gap", -1.9, -1.7, 1.7, 1.9, 0.4, 0.6), 0),
      "a separating plane proves clearance despite overlapping coordinate bounds");
    check(!WireSweptClearance.clear(diagonal, frame, Fixture("beyond material", 1.9, 2.1, 3.9, 4.1, 1.9, 2.1), 0),
      "wire extrapolation reaches fixtures beyond the material faces");
    final arc = Ruled(Arc(p(0, 0, 0), 1, 0, Math.PI), Arc(p(0, 0, 1), 1, 0, Math.PI));
    check(!WireSweptClearance.clear(arc, frame, Fixture("arc bulge", -0.1, 0.1, 0.95, 1.05, 0.4, 0.6), 0),
      "arc bulges cannot disappear into their endpoint chord");
    check(WireSweptClearance.clear(arc, frame, Fixture("outside arc", -0.1, 0.1, 1.01, 1.02, 0.4, 0.6), 0.0002),
      "bounded arc chords certify an outside fixture");
    final large = Fixture("large finite coordinates", 1e308, 1.1e308, -0.5, 0.5, 0, 1);
    check(!WireSweptClearance.clear(travel(1.05e308), frame, large, 0),
      "finite box centre arithmetic cannot overflow into false clearance");
    check(WireSweptClearance.clear(travel(1.2e308), frame, large, 0),
      "large finite coordinates still permit a separating axis");
    println('Wire swept clearance tests passed ($checks assertions)');
    return checks;
  }
}
