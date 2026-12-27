import camkit.foam.FoamProfile;
import camkit.foam.RuledCurves;
import camkit.foam.RuledProfiles.ProfileSync;
import spatialkit.Vec3;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.Provenance;
import toolpathkit.path.RuledGeometry;
import toolpathkit.path.ToolpathOp;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Setup;
import toolpathkit.setup.WireFrame;
import toolpathkit.tool.ToolLibrary;

class RuledCurvesTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function near(actual:Float, expected:Float, message:String):Void
    check(Math.abs(actual - expected) < 1e-11, '$message: expected $expected, got $actual');

  static function refuses(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }

  static function p(x:Float, y:Float, z:Float):Vec3 return new Vec3(x, y, z);

  static function circle(radius:Float, z:Float, quarters:Bool = false):FoamProfile
    return new FoamProfile(quarters ? [for (i in 0...4) Arc(p(0, 0, z), radius, i * Math.PI / 2, Math.PI / 2)] : [
      Arc(p(0, 0, z), radius, 0, 2 * Math.PI)
    ]);

  static function square(z:Float):FoamProfile {
    var points = [p(1, 0, z), p(0, 1, z), p(-1, 0, z), p(0, -1, z)];
    return new FoamProfile([for (i in 0...4) Line(points[i], points[(i + 1) % 4])]);
  }

  static function closedProgram(curves:RuledCurves):Void {
    var ops:Array<ToolpathOp> = [for (curve in curves.spans) Move(Cut, curve, 0.01, 0, Provenance.cam(9))];
    var program = new ToolpathProgram(ops, new ToolLibrary(), [
      new Setup("wire", p(0, 0, 0), null, new WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 1, 0), 0, 1))
    ]);
    check(program.wireFindings.length == 0, "exact profile output is valid paired IR");
    var start = RuledGeometry.pointsAt(curves.spans[0], 0);
    var last = curves.spans[curves.spans.length - 1];
    var end = RuledGeometry.pointsAt(last, GeometryTools.length(last));
    near(start.a.distanceTo(end.a), 0, "station A closes");
    near(start.b.distanceTo(end.b), 0, "station B closes");
  }

  public static function run():Int {
    checks = 0;
    var cone = new RuledCurves(circle(0.1005, 0), circle(0.025, 1));
    check(cone.spans.length == 1, "two circular faces stay one exact paired arc");
    switch cone.spans[0] {
      case Ruled(Arc(_, ra, _, sa), Arc(_, rb, _, sb)):
        near(ra, 0.1005, "root radius");
        near(rb, 0.025, "tip radius");
        near(sa, 2 * Math.PI, "root sweep");
        near(sb, 2 * Math.PI, "tip sweep");
      case _: throw "circular faces were polygonized";
    }
    for (fraction in [0.0, 0.137, 0.25, 0.731, 1.0]) {
      var pair = RuledGeometry.pointsAt(cone.spans[0], GeometryTools.length(cone.spans[0]) * fraction);
      near(pair.a.x, 0.1005 * Math.cos(2 * Math.PI * fraction), "analytic cone root X");
      near(pair.b.y, 0.025 * Math.sin(2 * Math.PI * fraction), "analytic cone tip Y");
    }
    closedProgram(cone);
    var quarters = new RuledCurves(circle(1, 0), circle(0.5, 1, true));
    check(quarters.spans.length == 4, "tip arc boundaries split the root arc");
    for (span in quarters.spans) {
      switch span {
        case Ruled(Arc(_, _, _, a), Arc(_, _, _, b)):
          near(a, Math.PI / 2, "split root sweep");
          near(b, Math.PI / 2, "tip sweep");
        case _: throw "splitting arcs lost their exact geometry";
      }
    }
    closedProgram(quarters);
    var irregular = new FoamProfile([
      Arc(p(0, 0, 1), 0.5, 0, 1.2),
      Arc(p(0, 0, 1), 0.5, 1.2, 3.3),
      Arc(p(0, 0, 1), 0.5, 4.5, 2 * Math.PI - 4.5)
    ]);
    var uneven = new RuledCurves(circle(1, 0), irregular);
    check(uneven.spans.length == 3, "unequal arc feature lengths all survive");
    var totalRoot = 0.0;
    var totalTip = 0.0;
    for (span in uneven.spans) {
      var sides = RuledGeometry.sides(span);
      totalRoot += GeometryTools.length(sides.a);
      totalTip += GeometryTools.length(sides.b);
    }
    near(totalRoot, 2 * Math.PI, "exact root circumference is conserved");
    near(totalTip, Math.PI, "exact tip circumference is conserved");
    closedProgram(uneven);
    var clockwise = new RuledCurves(new FoamProfile([Arc(p(0, 0, 0), 1, 0, -2 * Math.PI)]),
      new FoamProfile([Arc(p(0, 0, 1), 0.5, 0, -2 * Math.PI)]));
    var clockwisePoint = RuledGeometry.pointsAt(clockwise.spans[0], Math.PI / 2);
    near(clockwisePoint.a.y, -1, "clockwise root direction");
    near(clockwisePoint.b.y, -0.5, "clockwise tip direction");
    closedProgram(clockwise);
    var mixed = new RuledCurves(circle(1, 0), square(1));
    check(mixed.spans.length == 4, "circle-to-square exact pairing retains corners");
    for (i in 0...mixed.spans.length) {
      var span = mixed.spans[i];
      check(switch span {
        case Ruled(Arc(_, _, _, _), Line(_, _)): true;
        case _: false;
      }, "mixed span keeps arc and line");
      var mid = RuledGeometry.pointsAt(span, GeometryTools.length(span) / 2);
      near(mid.a.x * mid.a.x + mid.a.y * mid.a.y, 1, "root remains on its circle");
      near(Math.abs(mid.b.x) + Math.abs(mid.b.y), 1, "tip remains on its diamond edge");
    }
    closedProgram(mixed);
    var featurePair = new RuledCurves(square(0), square(1));
    check(featurePair.spans.length == 4, "equal counts pair features");
    closedProgram(featurePair);
    // Explicit sync points deliberately group two segments per region.
    var synced = new RuledCurves(circle(1, 0, true), square(1), [new ProfileSync(0, 0), new ProfileSync(2, 2)]);
    closedProgram(synced);
    var asymmetricRoot = new FoamProfile([
      Arc(p(0, 0, 0), 1, 0, Math.PI / 2),
      Arc(p(0, 0, 0), 1, Math.PI / 2, 3 * Math.PI / 2)
    ]);
    var featureSync = new RuledCurves(asymmetricRoot, circle(0.5, 1, true),
      [new ProfileSync(0, 0), new ProfileSync(1, 2)]);
    var knot = RuledGeometry.pointsAt(featureSync.spans[1], GeometryTools.length(featureSync.spans[1]));
    near(knot.a.x, 0, "explicit sync root quarter");
    near(knot.a.y, 1, "explicit sync root quarter Y");
    near(knot.b.x, -0.5, "explicit sync tip half");
    near(knot.b.y, 0, "explicit sync tip half Y");
    closedProgram(featureSync);
    refuses(() -> {
      new RuledCurves(circle(1, 0), circle(1, 0));
    }, "distinct stations");
    refuses(() -> {
      new RuledCurves(circle(1, 0), square(1), null, 3);
    }, "span budget");
    refuses(() -> {
      new RuledCurves(square(0), square(1), [new ProfileSync(1, 1)]);
    }, "start at (0,0)");
    refuses(() -> {
      new RuledCurves(square(0), square(1), [new ProfileSync(0, 0), new ProfileSync(2, 1), new ProfileSync(1, 2)]);
    }, "non-increasing");
    refuses(() -> {
      new RuledCurves(square(0), square(1), [new ProfileSync(0, 0), new ProfileSync(4, 4)]);
    }, "synchronization");
    refuses(() -> {
      new RuledCurves(square(0), new FoamProfile([Arc(p(0, 0, 1), 1, 0, -2 * Math.PI)]));
    }, "matching winding");
    println('Exact ruled curve tests passed ($checks assertions)');
    return checks;
  }
}
