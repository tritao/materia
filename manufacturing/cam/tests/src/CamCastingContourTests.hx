import materia.cam.CamCastingContours;
import materia.cam.CamJob;
import materia.casting.CastingProfile.CastingSegment;
import materia.casting.CastingProfiles;
import materia.spatial.Vec3;
import materia.toolpath.tool.Tool;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Neutral contours reach CAM without panel-shaped placeholder operations. */
class CamCastingContourTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 1e-9,
    message + ": " + actual + " vs " + expected);
  static function rejects(action:() -> Void, expected:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(expected), 'Expected "' + expected + '", got "' + message + '"');
  }

  static function profileJson(profile:Array<CastingSegment>):String {
    function pt(p:Null<materia.casting.CastingPrism.CastingPoint2>):JsonValue
      return p == null ? Null : Object(JsonObject.of([
        JsonField("x", Number(p.x)),
        JsonField("y", Number(p.y))
      ]));
    return Json.print(List([for (seg in profile) Object(JsonObject.of([
      JsonField("kind", Text(seg.kind)),
      JsonField("start", pt(seg.start)),
      JsonField("end", pt(seg.end)),
      JsonField("center", pt(seg.center)),
      JsonField("sweep", Number(seg.sweep))
    ]))]));
  }

  public static function run():Int {
    assertions = 0;
    final profile = CastingProfiles.roundedRectangle(-7, 3, 40, 25, 5);
    final original = profileJson(profile);
    final tolerance = 0.00001;
    final converted = CamCastingContours.fromProfile(profile, tolerance, {
      mirrorX: true,
      minX: -20,
      minY: -10,
      widthMm: 80,
      margin: 0.004,
      z: 0.0123
    });
    final exact = converted.exactBoundary;
    check(exact != null && exact.length == profile.length, "conversion retains each exact source line/arc");
    if (exact == null) throw "Missing exact neutral CAM boundary";
    var area = 0.0;
    var arcs = 0;
    var lowX = Math.POSITIVE_INFINITY;
    var highX = Math.NEGATIVE_INFINITY;
    var lowY = Math.POSITIVE_INFINITY;
    var highY = Math.NEGATIVE_INFINITY;
    for (edge in exact) {
      area += edge.area();
      if (!edge.isLine()) {
        arcs++;
        near(edge.radius, 0.005, "source radius is scaled once, without cutter compensation");
        near(edge.sweep, -Math.PI / 2, "reflection reverses each exact quarter arc");
      }
      for (point in edge.extrema()) {
        lowX = Math.min(lowX, point.x);
        highX = Math.max(highX, point.x);
        lowY = Math.min(lowY, point.y);
        highY = Math.max(highY, point.y);
      }
    }
    check(arcs == 4, "all four neutral rounded corners remain arcs");
    near(area, -(40 * 25 - (4 - Math.PI) * 25) * 1e-6, "exact analytic area survives scaling and reflection");
    near(lowX, 0.031, "reflected and translated minimum X");
    near(highX, 0.071, "reflected and translated maximum X");
    near(lowY, 0.017, "translated minimum Y");
    near(highY, 0.042, "translated maximum Y");
    near(converted.z, 0.0123, "a tooling section keeps its declared work-plane height");
    check(converted.signedArea < 0 && converted.chordTolerance == tolerance,
      "the chordal contour retains reflection and its declared tolerance");
    check(profileJson(profile) == original, "CAM conversion leaves neutral finished geometry intact");

    final circle = CastingProfiles.circle(30, 40, 10);
    final fine = CamCastingContours.fromProfile(circle, tolerance);
    final coarse = CamCastingContours.fromProfile(circle, 0.0001);
    check(fine.vertices.length > coarse.vertices.length, "tighter chord tolerance refines only the CAM representation");
    for (index in 0...fine.vertices.length) {
      final a = fine.vertices[index];
      final b = fine.vertices[(index + 1) % fine.vertices.length];
      near(Math.sqrt(Math.pow(a.x - 0.03, 2) + Math.pow(a.y - 0.04, 2)),
        0.01,
        "each sampled circle vertex lies on the analytic source boundary");
      final x = (a.x + b.x) / 2 - 0.03;
      final y = (a.y + b.y) / 2 - 0.04;
      check(0.01 - Math.sqrt(x * x + y * y) <= tolerance + 1e-12,
        "every chord respects the declared sagitta tolerance");
    }
    final tool = Tool(9, 0, 0.006);
    final program = CamJob(0.005, 10000, Vec3(0.05, 0.05, 0.02), 0, tolerance).profile(fine,
      tool,
      -0.002,
      0.005,
      "outside",
      0.002,
      {plungeFeed: 0.001, featureRef: "neutral-prism"}).finish();
    var compensatedArcs = 0;
    for (operation in program.ops) {
      if (operation is Move(Cut, Arc(_, radius, _, _), _, _, span)) {
        compensatedArcs++;
        near(radius, 0.013, "CamJob applies the cutter radius to the unchanged source circle");
        check(span.featureRef == "neutral-prism", "CAM motion retains its source feature identity");
      }
    }
    check(compensatedArcs > 0, "neutral source curves produce real compensated arc motion");
    rejects(() -> CamCastingContours.fromProfile(circle, 0), "positive chord tolerance");
    rejects(() -> CamCastingContours.fromProfile(circle, tolerance, {z: Math.NaN}), "finite work plane");
    final damaged = CastingProfiles.circle(30, 40, 10);
    damaged[0] = {
      kind: damaged[0].kind,
      start: damaged[0].start,
      end: {x: damaged[0].end.x + 0.2, y: damaged[0].end.y},
      center: damaged[0].center,
      sweep: damaged[0].sweep
    };
    rejects(() -> CamCastingContours.fromProfile(damaged, tolerance, {context: "former-pocket"}),
      "former-pocket: Invalid profile arc");
    return assertions;
  }
}
