import materia.gear.ConjugateRack;
import materia.gear.GearInspection;
import materia.gear.GearMeasurement;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.gear.Iso1328;
import materia.stock.hobbing.HobbingSweep;
import materia.stock.hobbing.HobbingSweepProgress;
import materia.stock.hobbing.IdealHobbingJob;
import materia.stock.hobbing.errors.FaceEndpointStock;
import materia.stock.hobbing.errors.InspectionRingStock;
import materia.stock.ring.RingGearTarget;
import materia.stock.ring.RingGrid;
import materia.stock.ring.RingStock;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

class RingMetrologyTests {
  static var assertions = 0;
  static function check(ok:Bool, msg:String):Void {
    assertions++;
    if (!ok) throw msg;
  }
  public static function run():Void {
    final spec = GearSpec(0.5, 100, 10, Involute(20 * Math.PI / 180));
    final p = spec.profile();
    final grid = RingGrid(p.rootJoinRadius() + 0.00001,
      p.tipJoinRadius() - 0.00001,
      -0.025,
      10.025,
      (p.tipJoinRadius() - p.rootJoinRadius()) / 181,
      0.05);
    final stock = RingGearTarget.create(grid, spec);
    final cfg = GearInspection(spec, p.rootJoinRadius() + 0.02 * (p.tipJoinRadius() - p.rootJoinRadius()));
    final report = GearMeasurement.fromRings(stock, spec, cfg);
    check(report.isoClass == 1, 'native ideal gear numerical class 1: ${report.warnings}');
    for (k in Iso1328.parameters) check(report.value(k) < 1e-6, 'native perfect $k');
    check(report.thickness.length == 100 && report.profiles.length == 200 && report.helices.length == 200,
      "shared report has all traces");
    stock.dispose();
    println('RingMetrologyTests: $assertions assertions passed');
  }
  /** Actual full-profile/reference-face rake sweep; expensive acceptance mode.
      Source spacing resolves 150 profile samples and 5*b/cutoff axial samples.
      The standard excludes module 0.3, so this must report extrapolated grades. */
  static function reference():Void {
    final spec = GearSpec(0.3, 200, 8, Involute(20 * Math.PI / 180));
    final p = spec.profile();
    final lo = p.rootJoinRadius() + 0.002;
    final hi = p.tipJoinRadius() - 0.002;
    final grid = RingGrid(lo, hi, -0.02, 8.02, (hi - lo) / 185, 0.04);
    final stock = RingStock.annulus(grid);
    stock.setThreads(8);
    println("RING_METROLOGY_SETTINGS " + Json.print(Object(JsonObject.of([
      JsonField("threads", Integer(Int64.ofInt(8))),
      JsonField("pairedDomains", Bool(std.process.Environment.variable("STOCKKIT_RAKE_BATCH_DOMAINS") == "1")),
      JsonField("maxRefinements", Integer(Int64.ofInt(5))),
      JsonField("sweepToleranceMm", Number(0.00005)),
      JsonField("radialStepMm", Number((hi - lo) / 185)),
      JsonField("axialStepMm", Number(0.04)),
      JsonField("scope", Text("fine full-profile grading; sweep convergence tolerance unchanged"))
    ]))));
    final hob = HobDesign(ConjugateRack.of(p), 1, 32, 12);
    final job = IdealHobbingJob(spec, hob, 3000, 1.1, 0, 4);
    final sweep = HobbingSweep(hob, -28, 28, 0.00005);
    final began = std.time.Clock.unixTime();
    final cfg = GearInspection(spec, lo + 0.015 * (hi - lo), {
      pitchZ: 4,
      profileZ: 4,
      tipFormRadius: hi - 0.015 * (hi - lo)
    });
    final cross = InspectionRingStock.create(grid, cfg);
    if (cross == null) {
      stock.dispose();
      sweep.dispose();
      throw "exact HB4 inspection sampling unavailable";
    }
    stock.dispose();
    final ends = FaceEndpointStock(cross, cross.stocks, grid, spec.faceWidth);
    for (part in ends.stocks) part.setThreads(8);
    var output = std.process.Environment.variable("HB4_EVIDENCE");
    if (output == null) output = "build/flexspline-hb4-accelerated";
    final comparisons:Array<JsonValue> = [];
    final convergence = sweep.cutMany(ends.stocks,
      job.axesAt, job.schedule(grid), 5, 0.001, function(event:HobbingSweepProgress):Void {
        final encoded = @:privateAccess HB4ConvergenceProbe.sweepEventJson(event);
        println("RING_SWEEP_PROGRESS " + Json.print(encoded));
        _ = std.io.Stdio.stdout().flush();
        if (event is Comparison(_, _, _, _, _, _, _, _, _)) {
          comparisons.push(encoded);
          std.fs.Files.writeText(output + "/convergence.json", Json.print(List(comparisons))).unwrap();
        }
      });
    cross.assertOverlap();
    final report = GearMeasurement.fromRings(ends, spec, cfg);
    check(!report.warnings.contains("Face endpoints not sampled; end excess material unchecked"),
      "reference physically samples both face ends");
    std.fs.Files.writeText(output + "/result.json",
      Json.print(Object(JsonObject.of([JsonField("threads", Integer(Int64.ofInt(8))),
      JsonField("pairedDomains", Bool(std.process.Environment.variable("STOCKKIT_RAKE_BATCH_DOMAINS") == "1")),
      JsonField("maxRefinements", Integer(Int64.ofInt(5))),
      JsonField("sweepToleranceMm", Number(0.00005)),
      JsonField("pathToleranceMm", Number(0.00005 / (4 * Math.pow(4, convergence.refinement)))),
      JsonField("convergenceMm", Number(convergence.maxArcChange)),
      JsonField("refinement", Integer(Int64.ofInt(convergence.refinement))),
      JsonField("wallSeconds", Number(std.time.Clock.unixTime() - began)),
      JsonField("grades",
      List([for (k in Iso1328.parameters) {
        final g = report.grades.get(k);
        Object(JsonObject.of([
          JsonField("parameter", Text(k)),
          JsonField("valueUm", Number(report.value(k))),
          JsonField("grade", g == null ? Null : Integer(Int64.ofInt(g)))
        ]));
      }])),
        JsonField("isoClass", report.isoClass == null ? Null : Integer(Int64.ofInt(report.isoClass))),
        JsonField("warnings", List([for (w in report.warnings) Text(w)])),
        JsonField("extrapolation", List([for (e in report.extrapolation) Text(e)])),
        JsonField("sampling",
        Text("exact inspection circles plus physical face endpoints; complete HB4 stroke; unchanged fine grid and convergence tolerance"))]))))
        .unwrap();
    for (k in Iso1328.parameters) {
      final grade = report.grades.get(k);
      println('$k: ${report.value(k)} um, extrapolated grade $grade');
      check(grade != null && grade <= 3, 'reference $k must reach extrapolated grade <=3');
    }
    check(report.overallGrade != null && report.overallGrade <= 3, "reference overall extrapolated grade <=3");
    check(report.isoClass == null && report.extrapolation.length > 0, "module 0.3 cannot be ISO-certified");
    println('reference threads=8 sweep_tolerance_mm=0.00005 path_tolerance_mm=${0.00005/(4*Math.pow(4,convergence.refinement))} convergence_mm=${convergence.maxArcChange} time_s=${std.time.Clock.unixTime()-began} warnings=${report.warnings}');
    sweep.dispose();
    for (part in ends.stocks) part.dispose();
  }
  public static function main():Void {
    if (std.process.Environment.arguments().length > 0
      && std.process.Environment.arguments()[0] == "boundary-probe") {
      HB4BoundaryProbe.run();
    }
    else if (std.process.Environment.arguments().length > 0
      && std.process.Environment.arguments()[0] == "convergence-probe") {
      HB4ConvergenceProbe.run();
    }
    else if (std.process.Environment.arguments().length > 0
      && std.process.Environment.arguments()[0] == "reference") {
      reference();
    }
    else {
      run();
    }
  }
}
