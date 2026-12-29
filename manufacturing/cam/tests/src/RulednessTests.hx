import materia.cad.modeling.Axis;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.cam.CamContour;
import materia.cam.foam.RuledProfiles;
import materia.cam.foam.Ruledness;
import materia.cam.hotwire.HotWireTestParts;
import materia.cam.hotwire.Naca4;
import materia.spatial.Vec3;

class RulednessTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function refuses(action:() -> Void, message:String):Void {
    var caught = false;
    try action() catch (_:Exception) caught = true;
    check(caught, message);
  }

  static function paired(a:Array<Vector>, b:Array<Vector>, frame:Plane):RuledProfiles {
    function contour(points:Array<Vector>):CamContour return CamContour([for (point in points) {
      final local = frame.toLocal(point);
      Vec3(local.x / 1000, local.y / 1000, local.z / 1000);
    }]);
    return RuledProfiles(contour(a), contour(b));
  }

  static function square(side:Float, y:Float):Array<Vector>
    return [
      Vector(-side / 2, y, (200 - side) / 2),
      Vector(side / 2, y, (200 - side) / 2),
      Vector(side / 2, y, (200 + side) / 2),
      Vector(-side / 2, y, (200 + side) / 2)
    ];

  public static function run():Int {
    checks = 0;
    final frame = Plane.XZ(); // local Y is world Z; local station Z is -world Y.
    final outline = HotWireTestParts.starOutline();
    function starAt(y:Float):Array<Vector> return [for (p in outline) Vector(p.x, y, p.z)];
    final star = HotWireTestParts.starPrism();
    var report = Ruledness.validate(star, frame, paired(starAt(0), starAt(300), frame));
    check(report.deviationBound <= report.tolerance && report.worstDeviation < 1e-7,
      "star prism matches independent CAD sections");
    check(report.sections == 9 && report.samples > 0, "report identifies finite checked section coverage");
    star.close();

    final frustum = HotWireTestParts.frustum();
    final profiles = paired(square(200, 0), square(100, 400), frame);
    report = Ruledness.validate(frustum, frame, profiles);
    check(report.deviationBound <= 0.00005 && report.worstDeviation < 1e-7,
      "frustum sections match the proposed ruled faces");
    check(report.station < 0 && report.station > -0.4,
      "stations are frame coordinates in metres, including negative direction");
    final wrong = Ruledness.measure(frustum, frame, paired(square(200, 0), square(200, 400), frame));
    check(wrong.worstDeviation > 0.02, "wrong end profile is detected from the target solid, not self-consistency");
    check(Math.abs(wrong.worstDeviation - Math.sqrt(2) * 0.05 * 0.9) < 1e-7,
      "wrong frustum has the analytic corner-to-corner error at the last checked plane");
    refuses(() -> wrong.requireRuled(), "wrong profile pairing is refused");
    refuses(() -> Ruledness.measure(frustum, frame, profiles, Math.NaN), "nonfinite tolerance refused");
    refuses(() -> Ruledness.measure(frustum, frame, profiles, 0.00005, 9, 1), "sample budget is enforced");
    check(frustum.volume() > 0, "failed checks do not close the caller's solid");

    final placement = Location.rotation(Axis.Z(), 0.4).compose(Location.translation(Vector(30, 20, 10)));
    final placed = frustum.placed(placement);
    final placedFrame = placement.compose(frame.location()).plane;
    report = Ruledness.validate(placed, placedFrame, paired([
      for (p in square(200, 0)) placement.plane.toWorld(p)
    ], [for (p in square(100, 400)) placement.plane.toWorld(p)], placedFrame), 0.00005, 3);
    check(report.deviationBound <= 0.00005, "rigidly placed CAD and section frame give the same result");
    placed.close();
    frustum.close();

    // Every vertex of either boundary lies within 10 mm of the other,
    // but the proposed top edge spans a wide notch: its middle misses by
    // 40 mm. Bidirectional vertex-only checks would under-report this.
    final notch = Sketch.polygon([
      Vector(0, 0),
      Vector(100, 0),
      Vector(100, 100),
      Vector(90, 100),
      Vector(90, 10),
      Vector(10, 10),
      Vector(10, 100),
      Vector(0, 100)
    ]);
    final notched = notch.extrude(100);
    notch.close();
    function rectangle(z:Float):CamContour return CamContour([
      Vec3(0, 0, z),
      Vec3(0.1, 0, z),
      Vec3(0.1, 0.1, z),
      Vec3(0, 0.1, z)
    ]);
    report = Ruledness.measure(notched, Plane.XY(), RuledProfiles(rectangle(0), rectangle(0.1)), 0.00005, 1);
    check(Math.abs(report.worstDeviation - 0.04) < 0.00005 && report.deviationBound >= 0.04,
      "adaptive boundary check finds the 40 mm miss between otherwise nearby vertices");
    notched.close();

    final wing = HotWireTestParts.wingPanel();
    final foil = Naca4.parse("2412");
    report = Ruledness.validate(wing, frame, paired(HotWireTestParts.wingSectionPoints(foil, 250, 0, 0, 0),
      HotWireTestParts.wingSectionPoints(foil, 160, 600, 40, -2), frame));
    check(report.deviationBound <= 0.00005, "swept, tapered and twisted wing matches CAD intermediate sections");
    check(report.worstDeviation <= report.deviationBound, "reported upper bound covers observed wing deviation");
    final wingBound = report.deviationBound;
    wing.close();

    // Nondegenerate stations through the sphere: its equal-radius end circles
    // suggest a cylinder, while the independent middle section has 100 mm radius.
    final sphere = HotWireTestParts.notRuled();
    final radius = Math.sqrt(100 * 100 - 75 * 75);
    function circle(y:Float):Array<Vector> return [for (i in 0...96) {
      final angle = 2 * Math.PI * i / 96;
      Vector(radius * Math.cos(angle), y, 100 + radius * Math.sin(angle));
    }];
    report = Ruledness.measure(sphere, frame, paired(circle(25), circle(175), frame));
    check(report.worstDeviation > 0.03 && report.deviationBound >= report.worstDeviation,
      "sphere has a measured deviation over 30 mm from the ruled cylinder");
    check(Math.abs(report.worstDeviation - (0.1 - radius / 1000)) < 0.00005,
      "sphere error agrees with its analytic middle-radius difference within profile chord tolerance");
    check(report.deviationBound - report.worstDeviation <= 3 * report.tolerance / 8 + 1e-12,
      "adaptive distance bound closes to its stated resolution and chord allowances");
    var diagnostic = "";
    try report.requireRuled() catch (error:Exception) diagnostic = '$error';
    check(diagnostic.contains("deviation") && diagnostic.contains("station"),
      "non-ruled solid diagnostic names its deviation and section station");
    sphere.close();
    println('Ruledness: wing section bound ${wingBound * 1e6} um; sphere deviation ${report.worstDeviation * 1000} mm '
      + '(${report.samples} points/queries)');
    println('Ruledness CAD section tests passed ($checks assertions)');
    return checks;
  }
}
