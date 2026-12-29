import materia.cam.foam.FoamOffset;
import materia.cam.foam.FoamProfile;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;

class FoamOffsetTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function near(a:Float, b:Float, message:String, tolerance:Float = 1e-10):Void
    check(Math.abs(a - b) <= tolerance, '$message: expected $b, got $a');

  static function p(x:Float, y:Float):Vec3 return Vec3(x, y, 0.37);

  static function polygon(points:Array<Vec3>):FoamProfile
    return FoamProfile([for (i in 0...points.length) Line(points[i], points[(i + 1) % points.length])]);

  static function refuses(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }

  static function distance(point:Vec3, a:Vec3, b:Vec3):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final t = Math.max(0, Math.min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / (dx * dx + dy * dy)));
    final x = point.x - a.x - t * dx;
    final y = point.y - a.y - t * dy;
    return Math.sqrt(x * x + y * y);
  }

  public static function run():Int {
    checks = 0;
    final square = polygon([p(0, 0), p(0.1, 0), p(0.1, 0.08), p(0, 0.08)]);
    final d = 0.0005;
    final grown = FoamOffset.apply(square, d);
    final shrunk = FoamOffset.apply(square, -d);
    near(grown.signedArea, 0.008 + 0.36 * d + Math.PI * d * d, "outside square has round compensation joins");
    near(shrunk.signedArea, (0.1 - 2 * d) * (0.08 - 2 * d), "inside square trims adjacent edges");
    near(grown.station, 0.37, "offset retains its material station");
    check(grown.segments.length == 8, "square compensation retains four lines and four exact arcs");
    final radius = 0.025;
    for (winding in [1, -1]) {
      final circle = FoamProfile([Arc(p(0.03, -0.02), radius, 0, winding * 2 * Math.PI)]);
      for (offset in [d, -d]) {
        final result = FoamOffset.apply(circle, offset);
        near(result.signedArea,
          winding * Math.PI * (radius + offset) * (radius + offset),
          "circle keeps winding and analytic area");
        for (segment in result.segments) {
          switch segment {
            case Arc(center, r, _, _):
              near(r, radius + offset, "circular compensation remains exact");
              near(center.x, 0.03, "circle centre X");
              near(center.y, -0.02, "circle centre Y");
            case _: throw "circular compensation became lines";
          }
        }
      }
    }
    final mixed = FoamProfile([Arc(p(0, 0), 0.05, 0, Math.PI), Line(p(-0.05, 0), p(0.05, 0))]);
    final mixedOffset = FoamOffset.apply(mixed, d);
    near(mixedOffset.signedArea, mixed.signedArea + mixed.length * d + Math.PI * d * d, "mixed line/arc Steiner area");
    // A concave star checks the boundary against independent point-to-edge
    // distances, including trimmed re-entrant joins and round outer joins.
    final vertices = [
      for (i in 0...10) p((i % 2 == 0 ? 0.05 : 0.022) * Math.cos(i * Math.PI / 5),
        (i % 2 == 0 ? 0.05 : 0.022) * Math.sin(i * Math.PI / 5))
    ];
    final star = FoamOffset.apply(polygon(vertices), d);
    for (segment in star.segments) {
      final length = GeometryTools.length(segment);
      for (i in 0...9) {
        final point = GeometryTools.pointAt(segment, i == 8 ? length : length * (i / 8));
        var nearest = Math.POSITIVE_INFINITY;
        for (j in 0...vertices.length) {
          nearest = Math.min(nearest, distance(point, vertices[j], vertices[(j + 1) % vertices.length]));
        }
        near(nearest, d, "star compensation is the requested normal distance", 2e-9);
      }
    }
    final original = FoamOffset.apply(square, 0);
    near(original.signedArea, square.signedArea, "zero compensation keeps geometry");
    refuses(() -> {
      FoamOffset.apply(square, Math.NaN);
    }, "finite distance");
    refuses(() -> {
      FoamOffset.apply(square, d, 0);
    }, "tolerance/budget");
    refuses(() -> {
      FoamOffset.apply(square, 0, 0.000001, 3);
    }, "segment budget");
    refuses(() -> {
      FoamOffset.apply(FoamProfile([Arc(p(0, 0), 0.001, 0, 2 * Math.PI)]), -0.002);
    }, "one outer boundary");
    final neck = polygon([
      p(-0.05, -0.02),
      p(-0.01, -0.02),
      p(-0.01, -0.001),
      p(0.01, -0.001),
      p(0.01, -0.02),
      p(0.05, -0.02),
      p(0.05, 0.02),
      p(0.01, 0.02),
      p(0.01, 0.001),
      p(-0.01, 0.001),
      p(-0.01, 0.02),
      p(-0.05, 0.02)
    ]);
    refuses(() -> {
      FoamOffset.apply(neck, -0.002);
    }, "one outer boundary");
    println('Foam offset tests passed ($checks assertions)');
    return checks;
  }
}
