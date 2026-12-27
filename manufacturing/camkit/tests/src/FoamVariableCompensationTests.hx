import camkit.foam.FoamBoundaryDistance;
import camkit.foam.FoamCutSettings;
import camkit.foam.FoamKerfField;
import camkit.foam.FoamProfile;
import camkit.foam.FoamVariableCompensation;
import camkit.foam.RuledProfiles.ProfileSync;
import spatialkit.Vec3;
import toolpathkit.foam.HotWireMaterial;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;

class FoamVariableCompensationTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function p(x:Float, y:Float, z:Float):Vec3 return new Vec3(x, y, z);

  static function polygon(points:Array<Vec3>):FoamProfile
    return new FoamProfile([for (i in 0...points.length) Line(points[i], points[(i + 1) % points.length])]);

  static function rectangle(scale:Float, z:Float):FoamProfile
    return polygon([p(0, 0, z), p(0.1 * scale, 0, z), p(0.1 * scale, 0.08 * scale, z), p(0, 0.08 * scale, z)]);

  static function refuses(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }

  static function outside(compensated:FoamProfile, nominal:FoamProfile):Void {
    for (segment in compensated.segments) {
      var length = GeometryTools.length(segment);
      for (i in 0...5) {
        var point = GeometryTools.pointAt(segment, i == 4 ? length : length * (i / 4));
        check(!FoamBoundaryDistance.contains(nominal, point), "closed compensation stays outside retained section");
      }
    }
    compensated.toContour(1e-6);
    check(compensated.signedArea * nominal.signedArea > 0, "winding retained");
  }

  static function boundaryDistance(profile:FoamProfile, point:Vec3):Float {
    var distance = Math.POSITIVE_INFINITY;
    for (curve in profile.segments) distance = Math.min(distance, FoamBoundaryDistance.segment(point, point, curve));
    return distance;
  }

  public static function run():Int {
    checks = 0;
    var field = new FoamKerfField(HotWireMaterial.eps(), 20, 0.0001);
    var materialSettings = FoamCutSettings.forMaterial(0.005, 30, 2, field);
    check(Math.abs(materialSettings.parallelKerf() - 0.00035) < 1e-12, "parallel slicing consumes the calibrated law");
    check(materialSettings.radius() == field.material.maxKerf / 2,
      "all phases reserve the full material kerf envelope");
    refuses(() -> {
      new FoamCutSettings(0.005, 30, 0.0001, 2, 0.0004, null, 0.01, 1e-5, 100000, field);
    }, "replaces explicit");
    refuses(() -> {
      new FoamCutSettings(0.005, 30, 0.0004, 2, null, null, 0.01, 1e-5, 100000, field);
    }, "same physical wire");
    var root = rectangle(1, 0);
    var tip = rectangle(0.5, 0.4);
    for (reverse in [false, true]) {
      var a = reverse ? root.reversed() : root;
      var b = reverse ? tip.reversed() : tip;
      var result = new FoamVariableCompensation(a, b, field, 0.005);
      check(result.syncPoints.length == 4, "original corners retain root/tip correspondence");
      check(result.a.segments.length > 4 && result.b.segments.length > 4,
        "variable fields and outward joins form closed paths");
      outside(result.a, a);
      outside(result.b, b);
      for (chord in result.trace.chords) {
        check(boundaryDistance(result.a, chord.start.centerA) < 1e-10,
          "closed root boundary retains variable-field targets");
        check(boundaryDistance(result.b, chord.start.centerB) < 1e-10,
          "closed tip boundary retains its independent kerf targets");
      }
      var wide = false;
      for (chord in result.trace.chords) {
        if (chord.start.kerfB > chord.start.kerfA + 1e-6) wide = true;
      }
      check(wide, "emitted compensation consumes slow-face kerf law");
    }
    var vertices = [
      for (i in 0...10) p((i % 2 == 0 ? 0.05 : 0.022) * Math.cos(i * Math.PI / 5),
        (i % 2 == 0 ? 0.05 : 0.022) * Math.sin(i * Math.PI / 5), 0)
    ];
    var star = polygon(vertices);
    var starTip = polygon([for (v in vertices) p(v.x, v.y, 0.4)]);
    var constant = new FoamKerfField(new HotWireMaterial("diameter floor", 0, 1e-12, 1e-5, 0.003), 1, 0.0004);
    var concave = new FoamVariableCompensation(star, starTip, constant, 0.005);
    check(concave.syncPoints.length == 10, "trimming re-entrant branches keeps every star feature");
    outside(concave.a, star);
    outside(concave.b, starTip);
    var reversedStar = new FoamVariableCompensation(star.reversed(), starTip.reversed(), constant, 0.005);
    outside(reversedStar.a, star.reversed());
    outside(reversedStar.b, starTip.reversed());
    check(reversedStar.syncPoints.length == 10, "clockwise re-entrant trimming preserves every feature");
    for (segment in concave.a.segments) {
      var length = GeometryTools.length(segment);
      for (i in 0...5) {
        var point = GeometryTools.pointAt(segment, i == 4 ? length : length * (i / 4));
        var distance = Math.POSITIVE_INFINITY;
        for (edge in star.segments) distance = Math.min(distance, FoamBoundaryDistance.segment(point, point, edge));
        check(Math.abs(distance - 0.0002) < 0.000005,
          "concave trim and outward joins retain physical-radius clearance");
      }
    }
    var circles = new FoamVariableCompensation(new FoamProfile([Arc(p(0, 0, 0), 0.05, 0, 2 * Math.PI)]),
      new FoamProfile([Arc(p(0.01, 0, 0.4), 0.025, 0, 2 * Math.PI)]), field, 0.005, null, 0.00002);
    check(circles.syncPoints.length == 1 && circles.curves.spans.length > 4,
      "smooth variable boundaries close without synthetic features");
    var explicit = new FoamVariableCompensation(root, tip, field, 0.005,
      [new ProfileSync(0, 0), new ProfileSync(2, 2)]);
    check(explicit.syncPoints.length == 2, "explicit synchronization survives variable joins");
    var splitTip = polygon([
      p(0, 0, 0.4),
      p(0.025, 0, 0.4),
      p(0.05, 0, 0.4),
      p(0.05, 0.02, 0.4),
      p(0.05, 0.04, 0.4),
      p(0.025, 0.04, 0.4),
      p(0, 0.04, 0.4),
      p(0, 0.02, 0.4)
    ]);
    var unequal = new FoamVariableCompensation(root, splitTip, field, 0.005, [
      new ProfileSync(0, 0),
      new ProfileSync(1, 2),
      new ProfileSync(2, 4),
      new ProfileSync(3, 6)
    ]);
    check(unequal.syncPoints.length == 4, "unequal segmentation keeps the four authored feature pairs");
    outside(unequal.a, root);
    outside(unequal.b, splitTip);
    var narrow = polygon([
      p(-0.01, -0.01, 0),
      p(0.01, -0.01, 0),
      p(0.01, 0.01, 0),
      p(0.00005, 0.01, 0),
      p(0.00005, 0, 0),
      p(-0.00005, 0, 0),
      p(-0.00005, 0.01, 0),
      p(-0.01, 0.01, 0)
    ]);
    var narrowTip = polygon([for (curve in narrow.segments) switch curve {
      case Line(a, _): p(a.x, a.y, 0.4);
      case _: throw "Expected notch lines";
    }]);
    refuses(() -> {
      new FoamVariableCompensation(narrow, narrowTip, constant, 0.005);
    }, "compensation");
    refuses(() -> {
      new FoamVariableCompensation(root, tip, field, 0.005, null, 1e-5, 100000, 1);
    }, "budget");
    refuses(() -> {
      new FoamVariableCompensation(root, tip, field, 0.005, null, 1e-5, 3);
    }, "budget");
    println('Variable foam compensation tests passed ($checks assertions)');
    return checks;
  }
}
