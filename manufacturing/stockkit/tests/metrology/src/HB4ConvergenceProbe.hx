import gearkit.ConjugateRack;
import gearkit.GearInspection;
import gearkit.GearSpec;
import gearkit.HobDesign;
import gearkit.Involute;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import stockkit.hobbing.HobbingSweep;
import stockkit.hobbing.HobbingSweepProgress;
import stockkit.hobbing.IdealHobbingJob;
import stockkit.hobbing.errors.InspectionRingStock;
import stockkit.ring.RingGrid;
import stockkit.ring.RingInterval;
import stockkit.ring.RingStock;

/** Diagnostic only: exact reference circles and schedule, with full original tool/probes. */
class HB4ConvergenceProbe {
  static function intervalJson(interval:RingInterval):JsonValue return Object(JsonObject.of([
    new JsonField("lo", Number(interval.lo)),
    new JsonField("hi", Number(interval.hi)),
    new JsonField("loGash", Integer(Int64.ofInt(interval.loGash))),
    new JsonField("loPass", Integer(Int64.ofInt(interval.loPass))),
    new JsonField("hiGash", Integer(Int64.ofInt(interval.hiGash))),
    new JsonField("hiPass", Integer(Int64.ofInt(interval.hiPass)))
  ]));

  static function sweepEventJson(event:HobbingSweepProgress):JsonValue return switch event {
    case Start(level, pathToleranceMm, domains, windows):
      Object(JsonObject.of([
        new JsonField("phase", Text("start")),
        new JsonField("level", Integer(Int64.ofInt(level))),
        new JsonField("pathToleranceMm", Number(pathToleranceMm)),
        new JsonField("domains", Integer(Int64.ofInt(domains))),
        new JsonField("windows", Integer(Int64.ofInt(windows)))
      ]));
    case Cut(level, completed, windows, poses, seconds):
      Object(JsonObject.of([
        new JsonField("phase", Text("cut")),
        new JsonField("level", Integer(Int64.ofInt(level))),
        new JsonField("completed", Integer(Int64.ofInt(completed))),
        new JsonField("windows", Integer(Int64.ofInt(windows))),
        new JsonField("poses", Integer(Int64.ofInt(poses))),
        new JsonField("seconds", Number(seconds))
      ]));
    case Comparison(level, pathToleranceMm, toleranceMm, maxArcChangeMm, converged, worst, domains, poses, seconds):
      Object(JsonObject.of([
        new JsonField("phase", Text("comparison")),
        new JsonField("level", Integer(Int64.ofInt(level))),
        new JsonField("pathToleranceMm", Number(pathToleranceMm)),
        new JsonField("maxArcChangeMm", Number(maxArcChangeMm)),
        new JsonField("toleranceMm", Number(toleranceMm)),
        new JsonField("converged", Bool(converged)),
        new JsonField("worstDomain", Integer(Int64.ofInt(worst?.domain ?? -1))),
        new JsonField("radialIndex", Integer(Int64.ofInt(worst?.radialIndex ?? -1))),
        new JsonField("axialIndex", Integer(Int64.ofInt(worst?.axialIndex ?? -1))),
        new JsonField("domains",
          List([for (d in domains) Object(JsonObject.of([
            new JsonField("domain", Integer(Int64.ofInt(d.domain))),
            new JsonField("maxArcChangeMm", Number(d.maxArcChangeMm)),
            new JsonField("radialIndex", Integer(Int64.ofInt(d.radialIndex))),
            new JsonField("axialIndex", Integer(Int64.ofInt(d.axialIndex))),
            new JsonField("radiusMm", d.radiusMm == null ? Null : Number(d.radiusMm)),
            new JsonField("zMm", d.zMm == null ? Null : Number(d.zMm))
          ]))])),
        new JsonField("poses", Integer(Int64.ofInt(poses))),
        new JsonField("seconds", Number(seconds))
      ]));
  }

  public static function run():Void {
    var spec = new GearSpec(0.3, 200, 8, new Involute(20 * Math.PI / 180)), profile = spec.profile();
    var lo = profile.rootJoinRadius() + 0.002, hi = profile.tipJoinRadius() - 0.002;
    var grid = new RingGrid(lo, hi, -0.02, 8.02, (hi - lo) / 185, 0.04);
    var cfg = new GearInspection(spec, lo + 0.015 * (hi - lo), null, 4, 4, hi - 0.015 * (hi - lo));
    var cross = InspectionRingStock.create(grid, cfg);
    if (cross == null) throw "reference inspection domains unavailable";
    // Worst lead circle at levels 1, 2 and 3, plus the worst profile circle at level 3.
    var coordinates = [
      {r: cross.stocks[1].grid.radius(1), z: cross.stocks[1].grid.z(186)},
      {r: cross.stocks[1].grid.radius(1), z: cross.stocks[1].grid.z(83)},
      {r: cross.stocks[1].grid.radius(1), z: cross.stocks[1].grid.z(81)},
      {r: cross.stocks[0].grid.radius(63), z: cross.stocks[0].grid.z(0)}
    ];
    cross.dispose();
    var stocks:Array<RingStock> = [];
    function bounds(center:Float):Array<Float> {
      var d = 1.0 / 1024, low = center - d, high = center + d;
      function ulp(v:Float):Float return Math.pow(2, Math.floor(Math.log(Math.abs(v)) / Math.log(2)) - 52);
      for (a in -4...5) {
        for (b in -4...5) {
          var l = low + a * ulp(low), h = high + b * ulp(high);
          if (l + 0.5 * (h - l) == center) return [l, h];
        }
      }
      throw 'cannot isolate exact circle coordinate $center';
    }
    for (p in coordinates) {
      var r = bounds(p.r), z = bounds(p.z), g = new RingGrid(r[0], r[1], z[0], z[1], 1, 1);
      if (g.radialCount != 1
        || g.axialCount != 1 || g.radius(0) != p.r || g.z(0) != p.z) {
        throw "probe coordinates are not bit-identical";
      }
      var stock = RingStock.annulus(g);
      stock.setThreads(4);
      stocks.push(stock);
    }
    var hob = new HobDesign(ConjugateRack.of(profile), 1, 32, 12),
      motion = new IdealHobbingJob(spec,
        hob,
        3000,
        1.1,
        0,
        4);
    var sweep = new HobbingSweep(hob, -28, 28, 0.00005),
      passes = motion.schedule(grid),
      began = std.time.Clock.unixTime();
    var output = std.process.Environment.variable("HB4_PROBE_EVIDENCE");
    if (output == null) throw "HB4_PROBE_EVIDENCE required";
    var events:Array<JsonValue> = [], previous:Array<Array<RingInterval>> = [];
    function save(event:JsonValue):Void {
      events.push(event);
      std.fs.Files.writeText(output + "/progress.json", Json.print(List(events))).unwrap();
      println("HB4_PROBE " + Json.print(event));
      _ = std.io.Stdio.stdout().flush();
    }
    save(Object(JsonObject.of([
      new JsonField("phase", Text("settings")),
      new JsonField("coordinates",
        List([
          for (c in coordinates)
            Object(JsonObject.of([new JsonField("r", Number(c.r)), new JsonField("z", Number(c.z))]))
        ])),
      new JsonField("threads", Integer(Int64.ofInt(4))),
      new JsonField("pairedDomains", Bool(std.process.Environment.variable("STOCKKIT_RAKE_BATCH_DOMAINS") == "1")),
      new JsonField("sweepToleranceMm", Number(0.00005)),
      new JsonField("maxRefinements", Integer(Int64.ofInt(5))),
      new JsonField("windows", Integer(Int64.ofInt(passes.length))),
      new JsonField("toolFirstTooth", Integer(Int64.ofInt(-28))),
      new JsonField("toolLastTooth", Integer(Int64.ofInt(28))),
      new JsonField("scope",
        Text("diagnostic circles only; original complete schedule and tool; no reference acceptance claim"))
    ])));
    try {
      var report = sweep.cutMany(stocks, motion.axesAt, passes, 5, 0.001, event -> switch event {
        case Cut(level, completed, windows, poses, seconds) if (completed == windows):
          var current = [for (stock in stocks) stock.circle(0, 0)], changes:Array<JsonValue> = [];
          if (previous.length > 0) {
            for (i in 0...current.length) {
              var a = previous[i], b = current[i], peak = 0.0, total = 0.0, worst = -1;
              if (a.length == b.length) {
                for (j in 0...a.length) {
                  var low = Math.abs(a[j].lo - b[j].lo) * coordinates[i].r,
                    high = Math.abs(a[j].hi - b[j].hi) * coordinates[i].r;
                  total += low + high;
                  if (Math.max(low, high) > peak) {
                    peak = Math.max(low, high);
                    worst = j;
                  }
                }
              }
              changes.push(Object(JsonObject.of([
                new JsonField("domain", Integer(Int64.ofInt(i))),
                new JsonField("previousIntervals", Integer(Int64.ofInt(a.length))),
                new JsonField("intervals", Integer(Int64.ofInt(b.length))),
                new JsonField("sameTopology", Bool(a.length == b.length)),
                new JsonField("maximumEndpointShiftMm", Number(peak)),
                new JsonField("sumEndpointShiftsMm", Number(total)),
                new JsonField("worstInterval", Integer(Int64.ofInt(worst))),
                new JsonField("previousWorst", worst < 0 ? Null : intervalJson(a[worst])),
                new JsonField("currentWorst", worst < 0 ? Null : intervalJson(b[worst]))
              ])));
            }
          }
          save(Object(JsonObject.of([
            new JsonField("phase", Text("endpoints")),
            new JsonField("level", Integer(Int64.ofInt(level))),
            new JsonField("changes", List(changes)),
            new JsonField("poses", Integer(Int64.ofInt(poses))),
            new JsonField("seconds", Number(seconds))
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
        new JsonField("phase", Text("result")),
        new JsonField("converged", Bool(true)),
        new JsonField("refinement", Integer(Int64.ofInt(report.refinement))),
        new JsonField("maxArcChangeMm", Number(report.maxArcChange)),
        new JsonField("seconds", Number(std.time.Clock.unixTime() - began))
      ])));
    } catch (error:Exception) {
      save(Object(JsonObject.of([
        new JsonField("phase", Text("result")),
        new JsonField("converged", Bool(false)),
        new JsonField("error", Text('$error')),
        new JsonField("seconds", Number(std.time.Clock.unixTime() - began))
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
