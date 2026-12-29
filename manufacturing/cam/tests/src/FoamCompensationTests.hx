import materia.cam.foam.FoamCompensation;
import materia.cam.foam.FoamProfile;
import materia.cam.foam.RuledProfiles.ProfileSync;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.RuledGeometry;

class FoamCompensationTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function near(a:Float, b:Float, message:String):Void
    check(Math.abs(a - b) <= 2e-10, '$message: expected $b, got $a');

  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);

  static function square(scale:Float, z:Float):FoamProfile {
    final points = [p(0, 0, z), p(0.1 * scale, 0, z), p(0.1 * scale, 0.08 * scale, z), p(0, 0.08 * scale, z)];
    return FoamProfile([for (i in 0...4) Line(points[i], points[(i + 1) % 4])]);
  }

  static function taper(compensated:FoamCompensation):Void {
    for (span in compensated.curves.spans) {
      final length = GeometryTools.length(span);
      for (i in 0...11) {
        final pair = RuledGeometry.pointsAt(span, i == 10 ? length : length * (i / 10));
        near(pair.b.x, pair.a.x / 2, "corresponding compensated X retains the taper");
        near(pair.b.y, pair.a.y / 2, "corresponding compensated Y retains the taper");
        near(pair.a.z, 0, "root station");
        near(pair.b.z, 0.4, "tip station");
      }
    }
  }

  public static function run():Int {
    checks = 0;
    for (reverse in [false, true]) {
      for (seam in [0, 1, 3]) {
        var a = square(1, 0).startingAt(seam);
        var b = square(0.5, 0.4).startingAt(seam);
        if (reverse) {
          a = a.reversed();
          b = b.reversed();
        }
        final result = FoamCompensation(a, b, 0.0005, 0.00025);
        check(result.syncPoints.length == 4, "four original corners remain paired despite new join arcs");
        check(result.a.segments.length > a.segments.length, "compensation adds exact join features");
        check(result.a.signedArea * a.signedArea > 0, "compensation retains winding");
        taper(result);
      }
    }
    final corners = FoamCompensation(square(1, 0), square(0.5, 0.4), 0.0005, 0.00025,
      [ProfileSync(0, 0), ProfileSync(2, 2)]);
    final first = corners.a.pointAt(0);
    final second = GeometryTools.pointAt(corners.a.segments[corners.syncPoints[1].a], 0);
    near(first.x, -0.0005 / Math.sqrt(2), "opening corner anchor selects its bisector X");
    near(first.y, -0.0005 / Math.sqrt(2), "opening corner anchor selects its bisector Y");
    near(second.x, 0.1 + 0.0005 / Math.sqrt(2), "opposite feature keeps authored correspondence X");
    near(second.y, 0.08 + 0.0005 / Math.sqrt(2), "opposite feature keeps authored correspondence Y");
    taper(corners);
    final circleA = FoamProfile([for (i in 0...4) Arc(p(0, 0, 0), 0.05, i * Math.PI / 2, Math.PI / 2)]);
    final circleB = FoamProfile([Arc(p(0, 0, 0.4), 0.025, 0, 2 * Math.PI)]);
    taper(FoamCompensation(circleA, circleB, 0.0005, 0.00025));
    for (winding in [1, -1]) {
      final angle = Math.PI / 7;
      final root = FoamProfile([
        for (i in 0...4) Arc(p(0, 0, 0), 0.05, angle + winding * i * Math.PI / 2, winding * Math.PI / 2)
      ]);
      final tip = FoamProfile([Arc(p(0, 0, 0.4), 0.025, angle, winding * 2 * Math.PI)]);
      final result = FoamCompensation(root, tip, 0.0005, 0.00025);
      near(result.a.pointAt(0).x,
        0.0505 * Math.cos(angle),
        "circular compensation preserves an authored non-cardinal seam X");
      near(result.a.pointAt(0).y,
        0.0505 * Math.sin(angle),
        "circular compensation preserves an authored non-cardinal seam Y");
      taper(result);
    }
    taper(FoamCompensation(square(1, 0), square(0.5, 0.4), -0.0005, -0.00025));
    taper(FoamCompensation(square(1, 0), square(0.5, 0.4), 0, 0));
    final vertices = [p(0, 0, 0), p(0.0499, 0, 0), p(0.05, 0, 0), p(0.05, 0.02, 0), p(0, 0.02, 0)];
    final narrow =
      FoamProfile([for (i in 0...vertices.length) Line(vertices[i], vertices[(i + 1) % vertices.length])]);
    var message = "";
    try {
      FoamCompensation(narrow, FoamProfile([
        for (segment in narrow.segments) GeometryOffset.translate(segment, [0.0, 0, 0.4])
      ]), -0.001, -0.001);
    } catch (error:Exception) message = '$error';
    check(message.contains("collapses or reorders"), 'a removed synchronized feature is refused: $message');
    println('Foam compensation tests passed ($checks assertions)');
    return checks;
  }
}
