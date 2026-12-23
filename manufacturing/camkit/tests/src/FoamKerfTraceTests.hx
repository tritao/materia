import camkit.foam.FoamKerfField;
import camkit.foam.FoamKerfTrace;
import camkit.foam.FoamProfile;
import camkit.foam.RuledCurves;
import spatialkit.Vec3;
import toolpathkit.foam.HotWireMaterial;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.RuledGeometry;

class FoamKerfTraceTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function p(x:Float, y:Float, z:Float):Vec3 return new Vec3(x, y, z);

  static function polygon(points:Array<Vec3>):FoamProfile
    return new FoamProfile([for (i in 0...points.length) Line(points[i], points[(i + 1) % points.length])]);

  static function refuses(action:Void->Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.indexOf(fragment) >= 0, 'Expected "$fragment", got "$message"');
  }

  static function mix(a:Vec3, b:Vec3, t:Float):Vec3
    return p(a.x + t * (b.x - a.x), a.y + t * (b.y - a.y), a.z + t * (b.z - a.z));

  static function verify(curves:RuledCurves, field:FoamKerfField, winding:Float, tolerance:Float):FoamKerfTrace {
    var trace = new FoamKerfTrace(curves, field, 0.005, winding, tolerance);
    var index = 0;
    var through = 0.0;
    check(trace.chords.length > 0 && trace.maxError <= tolerance, "trace has bounded chords");
    for (chord in trace.chords) {
      if (chord.sourceSpan != index) {
        check(chord.sourceSpan == index + 1 && through == 1, "ordered trace completely covers each source span");
        index = chord.sourceSpan;
        through = 0;
      }
      check(chord.from == through && chord.to > chord.from, "source fractions form a gap-free partition");
      through = chord.to;
      var geometry = curves.spans[chord.sourceSpan];
      var length = RuledGeometry.length(geometry);
      for (i in 0...17) {
        var t = i / 16;
        var distance = length * (chord.from + t * (chord.to - chord.from));
        var actual = field.at(geometry, distance, 0.005, winding);
        check(actual.centerA.distanceTo(mix(chord.start.centerA, chord.end.centerA, t)) <= chord.errorBound,
          "independent root field queries lie inside analytic chord error bound");
        check(actual.centerB.distanceTo(mix(chord.start.centerB, chord.end.centerB, t)) <= chord.errorBound,
          "independent tip field queries lie inside analytic chord error bound");
      }
    }
    check(index == curves.spans.length - 1 && through == 1, "last span completely covered");
    return trace;
  }

  public static function run():Int {
    checks = 0;
    var field = new FoamKerfField(HotWireMaterial.eps(), 20, 0.0001);
    var root = polygon([p(-0.05, -0.04, 0), p(0.05, -0.04, 0), p(0.05, 0.04, 0), p(-0.05, 0.04, 0)]);
    var tip = polygon([p(-0.025, -0.02, 0.12), p(0.025, -0.02, 0.12), p(0.025, 0.02, 0.12), p(-0.025, 0.02, 0.12)]);
    var frustum = new RuledCurves(root, tip);
    var tapered = verify(frustum, field, root.signedArea, 0.000002);
    check(tapered.chords.length > 4, "varying tilt/normal speed forces line-span subdivision");
    check(tapered.chords[0].start.kerfB > tapered.chords[0].start.kerfA, "slow frustum face keeps its wider kerf");
    var circles = new RuledCurves(new FoamProfile([Arc(p(0, 0, 0), 0.05, 0, 2 * Math.PI)]),
      new FoamProfile([Arc(p(0.01, 0, 0.2), 0.02, 0, 2 * Math.PI)]));
    var curved = verify(circles, field, 1, 0.00001);
    check(curved.chords.length > 4, "arc offset and varying kerf both require refinement");
    var reversed = new RuledCurves(new FoamProfile([Arc(p(0, 0, 0), 0.05, 0, -2 * Math.PI)]),
      new FoamProfile([Arc(p(0.01, 0, 0.2), 0.02, 0, -2 * Math.PI)]));
    verify(reversed, field, -1, 0.00001);
    // Clamping is part of the bound, including intervals crossing saturation.
    var saturated = new FoamKerfField(new HotWireMaterial("low ceiling", 0.00015, 5e-8, 0.0001, 0.00057), 20, 0.0001);
    verify(frustum, saturated, root.signedArea, 0.000003);
    var straight = new RuledCurves(root, new FoamProfile([for (curve in root.segments) switch curve {
      case Line(a, b): Line(p(a.x, a.y, 0.12), p(b.x, b.y, 0.12));
      case _: throw "Expected rectangle";
    }]));
    var constant = verify(straight, field, 1, 0.000001);
    check(constant.chords.length == 4, "constant straight offsets need no subdivision");
    refuses(() -> {
      new FoamKerfTrace(circles, field, 0.005, 1, 0.000001, 1);
    }, "cell budget");
    refuses(() -> {
      new FoamKerfTrace(circles, field, 0.005, 1, 0.000001, 1000, 0);
    }, "depth budget");
    refuses(() -> {
      new FoamKerfTrace(circles, field, 0, 1);
    }, "positive feed");
    println('Foam kerf trace tests passed ($checks assertions)');
    return checks;
  }
}
