import materia.gear.ConjugateRack;
import materia.gear.GearInspection;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.stock.hobbing.HobbingSweep;
import materia.stock.hobbing.HobbingSweepProgress;
import materia.stock.hobbing.IdealHobbingJob;
import materia.stock.hobbing.errors.InspectionRingStock;
import materia.stock.ring.RingGrid;
import materia.stock.ring.RingInterval;
import materia.stock.ring.RingStock;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Diagnostic only: exact reference circles and schedule, with full original tool/probes. */
class HB4ConvergenceProbe {
  static function intervalJson(interval:RingInterval):JsonValue return Object(JsonObject.of([
    JsonField("lo", Number(interval.lo)),
    JsonField("hi", Number(interval.hi)),
    JsonField("loGash", Integer(Int64.ofInt(interval.loGash))),
    JsonField("loPass", Integer(Int64.ofInt(interval.loPass))),
    JsonField("hiGash", Integer(Int64.ofInt(interval.hiGash))),
    JsonField("hiPass", Integer(Int64.ofInt(interval.hiPass)))
  ]));

  static function sweepEventJson(event:HobbingSweepProgress):JsonValue return switch event {
    case Start(level, pathToleranceMm, domains, windows):
      Object(JsonObject.of([
        JsonField("phase", Text("start")),
        JsonField("level", Integer(Int64.ofInt(level))),
        JsonField("pathToleranceMm", Number(pathToleranceMm)),
        JsonField("domains", Integer(Int64.ofInt(domains))),
        JsonField("windows", Integer(Int64.ofInt(windows)))
      ]));
    case Cut(level, completed, windows, poses, seconds):
      Object(JsonObject.of([
        JsonField("phase", Text("cut")),
        JsonField("level", Integer(Int64.ofInt(level))),
        JsonField("completed", Integer(Int64.ofInt(completed))),
        JsonField("windows", Integer(Int64.ofInt(windows))),
        JsonField("poses", Integer(Int64.ofInt(poses))),
        JsonField("seconds", Number(seconds))
      ]));
    case Comparison(level, pathToleranceMm, toleranceMm, maxArcChangeMm, converged, worst, domains, poses, seconds):
      Object(JsonObject.of([
        JsonField("phase", Text("comparison")),
        JsonField("level", Integer(Int64.ofInt(level))),
        JsonField("pathToleranceMm", Number(pathToleranceMm)),
        JsonField("maxArcChangeMm", Number(maxArcChangeMm)),
        JsonField("toleranceMm", Number(toleranceMm)),
        JsonField("converged", Bool(converged)),
        JsonField("worstDomain", Integer(Int64.ofInt(worst?.domain ?? -1))),
        JsonField("radialIndex", Integer(Int64.ofInt(worst?.radialIndex ?? -1))),
        JsonField("axialIndex", Integer(Int64.ofInt(worst?.axialIndex ?? -1))),
        JsonField("domains",
          List([for (d in domains) Object(JsonObject.of([
            JsonField("domain", Integer(Int64.ofInt(d.domain))),
            JsonField("maxArcChangeMm", Number(d.maxArcChangeMm)),
            JsonField("radialIndex", Integer(Int64.ofInt(d.radialIndex))),
            JsonField("axialIndex", Integer(Int64.ofInt(d.axialIndex))),
            JsonField("radiusMm", d.radiusMm == null ? Null : Number(d.radiusMm)),
            JsonField("zMm", d.zMm == null ? Null : Number(d.zMm))
          ]))])),
        JsonField("poses", Integer(Int64.ofInt(poses))),
        JsonField("seconds", Number(seconds))
      ]));
  }

  public static function run():Void {
    final spec = GearSpec(0.3, 200, 8, Involute(20 * Math.PI / 180));
    final profile = spec.profile();
    final lo = profile.rootJoinRadius() + 0.002;
    final hi = profile.tipJoinRadius() - 0.002;
    final grid = RingGrid(lo, hi, -0.02, 8.02, (hi - lo) / 185, 0.04);
    final cfg = GearInspection(spec, lo + 0.015 * (hi - lo), {
      pitchZ: 4,
      profileZ: 4,
      tipFormRadius: hi - 0.015 * (hi - lo)
    });
    final cross = InspectionRingStock.create(grid, cfg);
    if (cross == null) throw "reference inspection domains unavailable";
    // Worst lead circle at levels 1, 2 and 3, plus the worst profile circle at level 3.
    final coordinates = [
      {r: cross.stocks[1].grid.radius(1), z: cross.stocks[1].grid.z(186)},
      {r: cross.stocks[1].grid.radius(1), z: cross.stocks[1].grid.z(83)},
      {r: cross.stocks[1].grid.radius(1), z: cross.stocks[1].grid.z(81)},
      {r: cross.stocks[0].grid.radius(63), z: cross.stocks[0].grid.z(0)}
    ];
    cross.dispose();
    final stocks:Array<RingStock> = [];
    function bounds(center:Float):Array<Float> {
      final d = 1.0 / 1024;
      final low = center - d;
      final high = center + d;
      function ulp(v:Float):Float return Math.pow(2, Math.floor(Math.log(Math.abs(v)) / Math.log(2)) - 52);
      for (a in -4...5) {
        for (b in -4...5) {
          final l = low + a * ulp(low);
          final h = high + b * ulp(high);
          if (l + 0.5 * (h - l) == center) return [l, h];
        }
      }
      throw 'cannot isolate exact circle coordinate $center';
    }
    for (p in coordinates) {
      final r = bounds(p.r);
      final z = bounds(p.z);
      final g = RingGrid(r[0], r[1], z[0], z[1], 1, 1);
      if (g.radialCount != 1
        || g.axialCount != 1 || g.radius(0) != p.r || g.z(0) != p.z) {
        throw "probe coordinates are not bit-identical";
      }
      final stock = RingStock.annulus(g);
      stock.setThreads(4);
      stocks.push(stock);
    }
    final hob = HobDesign(ConjugateRack.of(profile), 1, 32, 12);
    final motion = IdealHobbingJob(spec,
      hob,
      3000,
      1.1,
      0,
      4);
    final sweep = HobbingSweep(hob, -28, 28, 0.00005);
    final passes = motion.schedule(grid);
    final began = std.time.Clock.unixTime();
    final output = std.process.Environment.variable("HB4_PROBE_EVIDENCE");
    if (output == null) throw "HB4_PROBE_EVIDENCE required";
    final events:Array<JsonValue> = [];
    var previous:Array<Array<RingInterval>> = [];
    function save(event:JsonValue):Void {
      events.push(event);
      std.fs.Files.writeText(output + "/progress.json", Json.print(List(events))).unwrap();
      println("HB4_PROBE " + Json.print(event));
      _ = std.io.Stdio.stdout().flush();
    }
    save(Object(JsonObject.of([
      JsonField("phase", Text("settings")),
      JsonField("coordinates",
        List([
          for (c in coordinates)
            Object(JsonObject.of([JsonField("r", Number(c.r)), JsonField("z", Number(c.z))]))
        ])),
      JsonField("threads", Integer(Int64.ofInt(4))),
      JsonField("pairedDomains", Bool(std.process.Environment.variable("STOCKKIT_RAKE_BATCH_DOMAINS") == "1")),
      JsonField("sweepToleranceMm", Number(0.00005)),
      JsonField("maxRefinements", Integer(Int64.ofInt(5))),
      JsonField("windows", Integer(Int64.ofInt(passes.length))),
      JsonField("toolFirstTooth", Integer(Int64.ofInt(-28))),
      JsonField("toolLastTooth", Integer(Int64.ofInt(28))),
      JsonField("scope",
        Text("diagnostic circles only; original complete schedule and tool; no reference acceptance claim"))
    ])));
    try {
      final report = sweep.cutMany(stocks, motion.axesAt, passes, 5, 0.001, event -> switch event {
        case Cut(level, completed, windows, poses, seconds) if (completed == windows):
          final current = [for (stock in stocks) stock.circle(0, 0)], changes:Array<JsonValue> = [];
          if (previous.length > 0) {
            for (i in 0...current.length) {
              var a = previous[i], b = current[i], peak = 0.0, total = 0.0, worst = -1;
              if (a.length == b.length) {
                for (j in 0...a.length) {
                  final low = Math.abs(a[j].lo - b[j].lo) * coordinates[i].r,
                    high = Math.abs(a[j].hi - b[j].hi) * coordinates[i].r;
                  total += low + high;
                  if (Math.max(low, high) > peak) {
                    peak = Math.max(low, high);
                    worst = j;
                  }
                }
              }
              changes.push(Object(JsonObject.of([
                JsonField("domain", Integer(Int64.ofInt(i))),
                JsonField("previousIntervals", Integer(Int64.ofInt(a.length))),
                JsonField("intervals", Integer(Int64.ofInt(b.length))),
                JsonField("sameTopology", Bool(a.length == b.length)),
                JsonField("maximumEndpointShiftMm", Number(peak)),
                JsonField("sumEndpointShiftsMm", Number(total)),
                JsonField("worstInterval", Integer(Int64.ofInt(worst))),
                JsonField("previousWorst", worst < 0 ? Null : intervalJson(a[worst])),
                JsonField("currentWorst", worst < 0 ? Null : intervalJson(b[worst]))
              ])));
            }
          }
          save(Object(JsonObject.of([
            JsonField("phase", Text("endpoints")),
            JsonField("level", Integer(Int64.ofInt(level))),
            JsonField("changes", List(changes)),
            JsonField("poses", Integer(Int64.ofInt(poses))),
            JsonField("seconds", Number(seconds))
          ])));
          std.fs.Files.writeText(output + '/circles-level-$level.json',
            Json.print(List([for (circle in current) List([for (interval in circle) intervalJson(interval)])])))
            .unwrap();
          previous = current;
        case Comparison(_, _, _, _, _, _, _, _, _):
          save(sweepEventJson(event));
        case Start(_, _, _, _), Cut(_, _, _, _, _):
      });
      save(Object(JsonObject.of([
        JsonField("phase", Text("result")),
        JsonField("converged", Bool(true)),
        JsonField("refinement", Integer(Int64.ofInt(report.refinement))),
        JsonField("maxArcChangeMm", Number(report.maxArcChange)),
        JsonField("seconds", Number(std.time.Clock.unixTime() - began))
      ])));
    } catch (error:Exception) {
      save(Object(JsonObject.of([
        JsonField("phase", Text("result")),
        JsonField("converged", Bool(false)),
        JsonField("error", Text('$error')),
        JsonField("seconds", Number(std.time.Clock.unixTime() - began))
      ])));
      dispose(stocks, sweep);
      throw error;
    }
    dispose(stocks, sweep);
  }
  static function dispose(stocks:Array<RingStock>, sweep:HobbingSweep):Void {
    for (stock in stocks) stock.dispose();
    sweep.dispose();
  }
}
