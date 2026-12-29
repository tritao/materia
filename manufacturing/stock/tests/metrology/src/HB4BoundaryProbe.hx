import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.stock.hobbing.HobbingSweep;
import materia.stock.hobbing.IdealHobbingJob;
import materia.stock.ring.RingGrid;
import materia.stock.ring.RingInterval;
import materia.stock.ring.RingStock;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

private typedef BoundaryProbeInput = {
  radius:Float,
  z:Float,
  targetAngle:Float,
  radialLow:Float,
  radialHigh:Float,
  zLow:Float,
  zHigh:Float,
  passes:Array<Int>,
  expected:Array<{lo:Float, hi:Float, loPass:Int, hiPass:Int}>,
  source:String
};

/** Local diagnostic, validated against full-stroke endpoint snapshots before refinement. */
class HB4BoundaryProbe {
  static function requireNumber(obj:JsonObject, name:String):Float {
    final v = obj.number(name);
    if (v == null) throw 'Missing numeric field $name';
    return v;
  }

  static function requireInt(obj:JsonObject, name:String):Int {
    final v = obj.int(name);
    if (v == null) throw 'Missing integer field $name';
    return v;
  }

  static function intervalJson(interval:RingInterval):JsonValue return Object(JsonObject.of([
    JsonField("lo", Number(interval.lo)),
    JsonField("hi", Number(interval.hi)),
    JsonField("loGash", Integer(Int64.ofInt(interval.loGash))),
    JsonField("loPass", Integer(Int64.ofInt(interval.loPass))),
    JsonField("hiGash", Integer(Int64.ofInt(interval.hiGash))),
    JsonField("hiPass", Integer(Int64.ofInt(interval.hiPass)))
  ]));

  public static function run():Void {
    final output = std.process.Environment.variable("HB4_BOUNDARY_EVIDENCE");
    if (output == null) throw "HB4_BOUNDARY_EVIDENCE required";
    var inputPath = std.process.Environment.variable("HB4_BOUNDARY_INPUT");
    if (inputPath == null) inputPath = output + "/input.json";
    final raw = Json.parse(std.fs.Files.readText(inputPath).unwrap()).unwrap().asObject();
    if (raw == null) throw "boundary probe input must be a JSON object";
    final rawPasses = raw.array("passes");
    final rawExpected = raw.array("expected");
    if (rawPasses == null || rawExpected == null) throw "boundary probe input missing passes or expected";
    final source = raw.string("source");
    if (source == null) throw "boundary probe input missing source";
    final input:BoundaryProbeInput = {radius: requireNumber(raw, "radius"),
      z: requireNumber(raw, "z"),
      targetAngle: requireNumber(raw, "targetAngle"),
      radialLow: requireNumber(raw, "radialLow"),
      radialHigh: requireNumber(raw, "radialHigh"),
      zLow: requireNumber(raw, "zLow"),
      zHigh: requireNumber(raw, "zHigh"),
      passes: [for (p in rawPasses) {
        final n = p.asNumber();
        if (n == null) throw "boundary probe pass must be numeric";
        n.toInt();
      }],
        expected: [for (entry in rawExpected) {
      final e = entry.asObject();
      if (e == null) throw "boundary probe expected entry must be object";
      {
        lo: requireNumber(e, "lo"),
        hi: requireNumber(e, "hi"),
        loPass: requireInt(e, "loPass"),
        hiPass: requireInt(e, "hiPass")
      };
    }],
      source: source};
    final spec = GearSpec(0.3, 200,
      8, Involute(20 * Math.PI / 180));
    final p = spec.profile();
    final lo = p.rootJoinRadius() + 0.002;
    final hi = p.tipJoinRadius() - 0.002;
    final original = RingGrid(lo, hi, -0.02, 8.02, (hi - lo) / 185, 0.04);
    final hob = HobDesign(ConjugateRack.of(p), 1, 32, 12);
    final motion = IdealHobbingJob(spec, hob, 3000, 1.1, 0, 4);
    final grid = RingGrid(input.radialLow, input.radialHigh, input.zLow, input.zHigh, 1, 1);
    if (grid.radialCount != 1 || grid.axialCount != 1
      || grid.radius(0) != input.radius || grid.z(0) != input.z) {
      throw "boundary probe circle moved";
    }
    final passes = [for (pass in motion.schedule(original)) if (input.passes.contains(pass.pass)) pass];
    if (passes.length != input.passes.length) throw "boundary probe pass ids unavailable";
    final stock = RingStock.annulus(grid);
    final sweep = HobbingSweep(hob, -28, 28, 0.00005);
    final initial = stock.snapshot();
    stock.setThreads(4);
    final results:Array<JsonValue> = [];
    var previous:Null<RingInterval> = null;
    final began = std.time.Clock.unixTime();
    defer {
      initial.dispose();
      stock.dispose();
      sweep.dispose();
    }
    for (level in 0...6) {
      stock.restore(initial);
      var poses = 0;
      final step = 0.00005 / (4 * Math.pow(4, level));
      final started = std.time.Clock.unixTime();
      for (pass in passes) poses += sweep.cutPass(stock, motion.axesAt, pass, step, 0.001);
      var interval:Null<RingInterval> = null;
      for (candidate in stock.circle(0,
        0)) {
        if (candidate.lo <= input.targetAngle && candidate.hi >= input.targetAngle) {
          interval = candidate;
          break;
        }
      }
      if (interval == null) throw "target tooth interval missing";
      // Require exact endpoints and source provenance at both completed full-stroke levels.
      if (level < input.expected.length) {
        final expected = input.expected[level];
        if (interval.lo != expected.lo
          || interval.hi != expected.hi || interval.loPass != expected.loPass || interval.hiPass
          != expected.hiPass) {
          throw 'localized window does not reproduce full stroke at level $level';
        }
      }
      final row = Object(JsonObject.of([
        JsonField("level", Integer(Int64.ofInt(level))),
        JsonField("passes", Integer(Int64.ofInt(passes.length))),
        JsonField("poses", Integer(Int64.ofInt(poses))),
        JsonField("pathToleranceMm", Number(step)),
        JsonField("seconds", Number(std.time.Clock.unixTime() - started)),
        JsonField("interval", intervalJson(interval)),
        JsonField("maximumEndpointShiftMm",
          previous == null ? Null : Number(Math.max(Math.abs(interval.lo - previous.lo),
          Math.abs(interval.hi - previous.hi)) * input.radius)),
        JsonField("sumEndpointShiftsMm",
          previous == null ? Null : Number((Math.abs(interval.lo - previous.lo)
          + Math.abs(interval.hi - previous.hi)) * input.radius)),
        JsonField("fullStrokeEndpointValidated", Bool(level < input.expected.length))
      ]));
      results.push(row);
      std.fs.Files.writeText(output + "/levels.json", Json.print(List(results))).unwrap();
      println("HB4_BOUNDARY " + Json.print(row));
      _ = std.io.Stdio.stdout().flush();
      previous = interval;
    }
    std.fs.Files.writeText(output + "/result.json",
      Json.print(Object(JsonObject.of([
        JsonField("levels", List(results)),
        JsonField("seconds", Number(std.time.Clock.unixTime() - began)),
        JsonField("radius", Number(input.radius)),
        JsonField("z", Number(input.z)),
        JsonField("threads", Integer(Int64.ofInt(4))),
        JsonField("sweepToleranceMm", Number(0.00005)),
        JsonField("source", Text(input.source)),
        JsonField("scope",
          Text("one boundary neighbourhood, diagnostic only; no full-circle convergence or reference acceptance claim"))
      ])))).unwrap();
  }
}
