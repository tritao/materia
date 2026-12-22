import camkit.foam.FoamProfile;
import camkit.foam.RuledCurves;
import camkit.foam.RuledLeadClearance;
import spatialkit.Vec3;
import toolpathkit.geometry.GeometryOffset;
import toolpathkit.geometry.PathGeometry;

class RuledLeadClearanceTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function p(x:Float, y:Float, z:Float):Vec3 return new Vec3(x, y, z);

  static function polygon(points:Array<Vec3>):FoamProfile
    return new FoamProfile([for (i in 0...points.length) Line(points[i], points[(i + 1) % points.length])]);

  static function square(z:Float, angle:Float = 0):FoamProfile
    return polygon([
      for (point in [p(-1, -1, z), p(1, -1, z), p(1, 1, z), p(-1, 1, z)])
        p(point.x * Math.cos(angle) - point.y * Math.sin(angle),
        point.x * Math.sin(angle) + point.y * Math.cos(angle),
        z)
    ]);

  static function other(profile:FoamProfile, z:Float):FoamProfile
    return new FoamProfile([
      for (segment in profile.segments) GeometryOffset.translate(segment, [0.0, 0, z - profile.station])
    ]);

  static function refuses(action:Void->Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.indexOf(fragment) >= 0, 'Expected "$fragment", got "$message"');
  }

  public static function run():Int {
    checks = 0;
    var root = square(0);
    var tip = square(1);
    var curves = new RuledCurves(root, tip).spans;
    check(RuledLeadClearance.clear(curves, p(-2, -2, 0), p(-2, -2, 1), 1),
      "diagonal lead stays outside the whole prism");
    check(!RuledLeadClearance.clear(curves, p(0, 0, 0), p(0, 0, 1), 1),
      "a lead entering the section interior is refused");
    check(!RuledLeadClearance.clear(curves, p(2, -1, 0), p(2, -1, 1), 1),
      "overlapping a target edge is not certified clear");
    check(RuledLeadClearance.clear(new RuledCurves(root.reversed(), tip.reversed()).spans, p(-2, -2, 0), p(-2, -2, 1),
      -1), "clockwise sections keep the same exterior");
    var circleA = new FoamProfile([Arc(p(0, 0, 0), 1, 0, 2 * Math.PI)]);
    var angle = Math.PI / 7;
    var circleB = new FoamProfile([Arc(p(0, 0, 1), 0.5, angle, 2 * Math.PI)]);
    check(RuledLeadClearance.clear(new RuledCurves(circleA, circleB).spans, p(2, 0, 0),
      p(Math.cos(angle), Math.sin(angle), 1), 1),
      "exact circular curves with a twisted correspondence have a clear outward lead");
    // Both end-face leads are outside, but their interpolation enters the
    // diamond section halfway through this 90-degree twisted square.
    var twisted = square(1, Math.PI / 2);
    var left = p(-3, 0, 0);
    var right = p(3, 0, 1);
    check(RuledLeadClearance.clear(new RuledCurves(root, other(root, 1)).spans, left, p(left.x, left.y, 1), 1),
      "root lead alone is clear");
    check(RuledLeadClearance.clear(new RuledCurves(other(twisted, 0), twisted).spans, p(right.x, right.y, 0), right, 1),
      "tip lead alone is clear");
    check(!RuledLeadClearance.clear(new RuledCurves(root, twisted).spans, left, right, 1),
      "end-face clearance cannot hide an interior-station collision");
    var u = polygon([
      p(-2, -2, 0),
      p(2, -2, 0),
      p(2, 2, 0),
      p(1, 2, 0),
      p(1, -1, 0),
      p(-1, -1, 0),
      p(-1, 2, 0),
      p(-2, 2, 0)
    ]).startingAt(4);
    check(!RuledLeadClearance.clear(new RuledCurves(u, other(u, 1)).spans, p(-3, -0.8, 0), p(-3, -0.8, 1), 1),
      "an outward lead that hits another concave lobe is refused");
    check(RuledLeadClearance.clear(new RuledCurves(u, other(u, 1)).spans, p(0, 3, 0), p(0, 3, 1), 1),
      "the open notch admits a certified lead");
    var turn = Math.PI / 3;
    var rotated = new FoamProfile([for (segment in u.segments) switch segment {
      case Line(a, b): Line(p(a.x * Math.cos(turn) - a.y * Math.sin(turn),
        a.x * Math.sin(turn) + a.y * Math.cos(turn), 1),
        p(b.x * Math.cos(turn) - b.y * Math.sin(turn), b.x * Math.sin(turn) + b.y * Math.cos(turn), 1));
      case _: throw "U fixture uses lines";
    }]);
    var farTip = p(-9 * Math.cos(turn) - 39 * Math.sin(turn), -9 * Math.sin(turn) + 39 * Math.cos(turn), 1);
    check(RuledLeadClearance.clear(new RuledCurves(other(rotated, 0), rotated).spans, p(farTip.x, farTip.y, 0), farTip,
      1), "the long rotated end-face lead is clear on its own");
    check(!RuledLeadClearance.clear(new RuledCurves(u, rotated).spans, p(0, 3, 0), farTip, 1),
      "a locally outward twisted lead cannot cross a remote lobe at an interior station");
    check(RuledLeadClearance.clear(new RuledCurves(u, rotated).spans, p(0, 3, 0),
      p(-3 * Math.sin(turn), 3 * Math.cos(turn), 1), 1),
      "a lead transformed with the twisted concave profile stays clear at every station");
    var arcPoints = [
      p(0, 0, 0),
      p(2, 0, 0),
      p(2, 2, 0),
      p(-2, 2, 0),
      p(-2, 1, 0),
      p(-1.8, 1, 0),
      p(-0.2, 1, 0),
      p(1, 1, 0),
      p(1, 0.5, 0),
      p(0, 0.5, 0)
    ];
    var chordProfile = polygon(arcPoints);
    var curved = new FoamProfile([
      for (i in 0...arcPoints.length) i == 5 ? Arc(p(-1, 1, 0), 0.8, Math.PI, Math.PI) : Line(arcPoints[i],
        arcPoints[(i + 1) % arcPoints.length])
    ]);
    check(RuledLeadClearance.clear(new RuledCurves(chordProfile, other(chordProfile, 1)).spans, p(-3, 1, 0),
      p(-3, 1, 1), 1), "the chord-only reference admits the lead");
    check(!RuledLeadClearance.clear(new RuledCurves(curved, other(curved, 1)).spans, p(-3, 1, 0), p(-3, 1, 1), 1),
      "an arc bulging across the lead is detected despite its clear endpoint chord");
    refuses(() -> {
      RuledLeadClearance.clear(curves, left, p(-3, 0, 1), -1);
    }, "winding");
    refuses(() -> {
      RuledLeadClearance.clear(curves, left, p(-3, 0, 1), 1, 0);
    }, "positive tolerance");
    refuses(() -> {
      RuledLeadClearance.clear(curves, left, p(-3, 0, 1), 1, 0.000001, 1);
    }, "budget exhausted");
    println('Ruled lead clearance tests passed ($checks assertions)');
    return checks;
  }
}
