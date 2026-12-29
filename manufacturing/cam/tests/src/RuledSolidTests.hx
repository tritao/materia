import materia.cad.modeling.Curve;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cam.foam.FoamProfile;
import materia.cam.foam.RuledSolid;
import materia.cam.hotwire.HotWireTestParts;
import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;

class RuledSolidTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function refuses(action:() -> Void, text:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(text), 'Expected "$text" refusal, got "$message"');
  }

  static function verify(part:Part, length:Float, label:String):RuledSolid {
    final result = RuledSolid.fromPart(part, Plane.XZ(), 0, -length);
    check(result.report.deviationBound <= 0.00005, '$label profiles reproduce CAD sections');
    check(result.a.station == 0 && result.b.station == -length, '$label station units and direction');
    check(result.attempts > 0 && result.attempts <= result.b.segments.length,
      '$label correspondence search is recorded');
    check(part.volume() > 0, '$label caller keeps the solid');
    println('Solid profiles $label: ${result.a.segments.length}/${result.b.segments.length} segments, '
      + '${result.attempts} correspondences tested, ${result.report.deviationBound * 1e6} um section bound');
    return result;
  }

  public static function run():Int {
    checks = 0;
    final star = HotWireTestParts.starPrism();
    var result = verify(star, 0.3, "star");
    star.close();
    check(result.a.segments.length == 10, "star CAD section retains its exact ten lines");
    final frustum = HotWireTestParts.frustum();
    result = verify(frustum, 0.4, "frustum");
    check(Math.abs(result.a.signedArea - 0.04) < 1e-10 && Math.abs(result.b.signedArea - 0.01) < 1e-10,
      "extracted frustum areas are square metres");
    refuses(() -> RuledSolid.fromPart(frustum, Plane.XZ(), 0, -0.4, {
      tolerance: 0.00005,
      intermediatePlanes: 9,
      maxSamples: 100000,
      maxCandidates: 1
    }), "correspondence budget");
    refuses(() -> RuledSolid.fromPart(frustum, Plane.XZ(), 0, 0), "distinct finite stations");
    refuses(() -> RuledSolid.fromPart(frustum, Plane.XZ(), 0, -0.4, {
      tolerance: 0.00005,
      intermediatePlanes: 9,
      maxSamples: 1
    }), "budget");
    frustum.close();
    final wing = HotWireTestParts.wingPanel();
    result = verify(wing, 0.6, "wing");
    wing.close();
    check(result.a.segments.length >= 100 && result.b.segments.length >= 100,
      "wing sections retain sampled spline/profile features");
    final mixed = HotWireTestParts.mismatched();
    result = verify(mixed, 0.3, "circle-to-square loft");
    mixed.close();

    // Exact circular sections survive extraction. Their different sampling
    // counts must pair without roundoff-sized duplicate contour edges.
    final a = Curve.circle(100.5);
    final b = Curve.circle(25, Plane.XY().offset(400));
    final cone = Part.loft([a, b], true);
    a.close();
    b.close();
    result = RuledSolid.fromPart(cone, Plane.XY(), 0, 0.4);
    var arcs = 0;
    for (profile in [result.a, result.b]) {
      for (geometry in profile.segments) {
        switch geometry {
          case Arc(_, _, _, _): arcs++;
          case _: throw "Circular solid sections lost their exact arcs";
        }
      }
    }
    check(arcs >= 2, "circular sections retain exact arc geometry");
    check(Math.abs(result.a.signedArea - Math.PI * 0.1005 * 0.1005) < 1e-10, "exact arc area uses SI units");
    check(result.report.deviationBound <= 0.00005, "conical solid validates with unequal polygon sample counts");
    cone.close();

    final sphere = HotWireTestParts.notRuled();
    refuses(() -> RuledSolid.fromPart(sphere, Plane.XZ(), -0.025, -0.175), "measured deviation");
    check(sphere.volume() > 0, "failed correspondence search does not close the sphere");
    sphere.close();
    final circle = FoamProfile([Arc(Vec3(0, 0, 0.2), 0.1, 0, 2 * Math.PI)]);
    check(Math.abs(circle.length - 2 * Math.PI * 0.1) < 1e-12, "authored circle retains exact arc length");
    check(Math.abs(circle.pointAt(0.25).y - 0.1) < 1e-12 && circle.pointAt(0.25).z == 0.2,
      "profile fractions evaluate exact geometry in the station plane");
    refuses(() -> circle.sample(0.00001, 4), "point budget");
    refuses(() -> FoamProfile([Line(Vec3(0, 0, 0), Vec3(1, 0, 0))]), "closed and continuous");
    println('Solid-to-profile tests passed ($checks assertions)');
    return checks;
  }
}
