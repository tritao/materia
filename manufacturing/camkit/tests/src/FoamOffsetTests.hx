import camkit.foam.FoamOffset;
import camkit.foam.FoamProfile;
import spatialkit.Vec3;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;

class FoamOffsetTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function near(a:Float, b:Float, message:String, tolerance:Float = 1e-10):Void
    check(Math.abs(a - b) <= tolerance, '$message: expected $b, got $a');

  static function p(x:Float, y:Float):Vec3 return new Vec3(x, y, 0.37);

  static function polygon(points:Array<Vec3>):FoamProfile
    return new FoamProfile([for (i in 0...points.length) Line(points[i], points[(i + 1) % points.length])]);

  static function refuses(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }

  static function distance(point:Vec3, a:Vec3, b:Vec3):Float {
    var dx = b.x - a.x;
    var dy = b.y - a.y;
    var t = Math.max(0, Math.min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / (dx * dx + dy * dy)));
    var x = point.x - a.x - t * dx;
    var y = point.y - a.y - t * dy;
    return Math.sqrt(x * x + y * y);
  }

  public static function run():Int {
    checks = 0;
    var square = polygon([p(0, 0), p(0.1, 0), p(0.1, 0.08), p(0, 0.08)]);
    var d = 0.0005;
    var grown = FoamOffset.apply(square, d);
    var shrunk = FoamOffset.apply(square, -d);
    near(grown.signedArea, 0.008 + 0.36 * d + Math.PI * d * d, "outside square has round compensation joins");
    near(shrunk.signedArea, (0.1 - 2 * d) * (0.08 - 2 * d), "inside square trims adjacent edges");
    near(grown.station, 0.37, "offset retains its material station");
    check(grown.segments.length == 8, "square compensation retains four lines and four exact arcs");
    var radius = 0.025;
    for (winding in [1, -1]) {
      var circle = new FoamProfile([Arc(p(0.03, -0.02), radius, 0, winding * 2 * Math.PI)]);
      for (offset in [d, -d]) {
        var result = FoamOffset.apply(circle, offset);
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
    var mixed = new FoamProfile([Arc(p(0, 0), 0.05, 0, Math.PI), Line(p(-0.05, 0), p(0.05, 0))]);
    var mixedOffset = FoamOffset.apply(mixed, d);
    near(mixedOffset.signedArea, mixed.signedArea + mixed.length * d + Math.PI * d * d, "mixed line/arc Steiner area");
    // A concave star checks the boundary against independent point-to-edge
    // distances, including trimmed re-entrant joins and round outer joins.
    var vertices = [
      for (i in 0...10) p((i % 2 == 0 ? 0.05 : 0.022) * Math.cos(i * Math.PI / 5),
        (i % 2 == 0 ? 0.05 : 0.022) * Math.sin(i * Math.PI / 5))
    ];
    var star = FoamOffset.apply(polygon(vertices), d);
    for (segment in star.segments) {
      var length = GeometryTools.length(segment);
      for (i in 0...9) {
        var point = GeometryTools.pointAt(segment, i == 8 ? length : length * (i / 8));
        var nearest = Math.POSITIVE_INFINITY;
        for (j in 0...vertices.length) {
          nearest = Math.min(nearest, distance(point, vertices[j], vertices[(j + 1) % vertices.length]));
        }
        near(nearest, d, "star compensation is the requested normal distance", 2e-9);
      }
    }
    var original = FoamOffset.apply(square, 0);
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
      FoamOffset.apply(new FoamProfile([Arc(p(0, 0), 0.001, 0, 2 * Math.PI)]), -0.002);
    }, "one outer boundary");
    var neck = polygon([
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
