import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.stock.hobbing.GashPass;
import materia.stock.hobbing.HobbingSweep;
import materia.stock.hobbing.IdealHobbingJob;
import materia.stock.hobbing.forces.HobbingForceHistory;
import materia.stock.hobbing.forces.HobbingForces;
import materia.stock.ring.RingSnapshot;
import materia.stock.ring.RingStock;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

typedef ForceSpeedSummary = {
  peakTangentialN:Float,
  meanRadialN:Float,
  peakRadialN:Float,
  radialStdDevN:Float,
  perPassRadialMaxStepN:Float,
  perPassRadialRmsStepN:Float,
  volumeMm3:Float,
  toleranceMm:Float,
  pathToleranceMm:Float,
  threads:Int,
  windows:Int,
  wallSeconds:Float
};

typedef ForceSpeedResult = {
  summary:ForceSpeedSummary,
  stockHash:String,
  loadHash:String,
  seconds:Float,
  stockValues:Array<Float>,
  stockSources:Array<Int>,
  loadValues:Array<Float>
};
/** Reference geometry, short virgin engagement and a common-precut mid-face band.
    No coarse result is used for grading. Seed stock is identical for every trial. */
class ForceSpeedChecks {
  static final fine = 0.00005;
  static function signature(stock:RingStock):{hash:String, values:Array<Float>, sources:Array<Int>} {
    final text = StringBuilder(), values:Array<Float> = [], sources:Array<Int> = [];
    for (z in 0...stock.grid.axialCount) {
      for (r in 0...stock.grid.radialCount) {
        final intervals = stock.circle(r, z);
        sources.push(intervals.length);
        for (i in intervals) {
          text.append('${z}/${r}:${i.lo},${i.hi},${i.loGash},${i.loPass},${i.hiGash},${i.hiPass};');
          values.push(i.lo);
          values.push(i.hi);
          for (id in [i.loGash, i.loPass, i.hiGash, i.hiPass]) sources.push(id);
        }
      }
    }
    return {
      hash: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(text.toString())).toHex(),
      values: values,
      sources: sources
    };
  }
  static function cut(spec:GearSpec,
      hob:HobDesign,
      motion:IdealHobbingJob,
      passes:Array<GashPass>,
      tol:Float,
      threads:Int,
      ?seed:RingSnapshot):ForceSpeedResult {
    final stock = RingStock.fromGearBlank(spec, 0.6, 0.05, 1);
    stock.setThreads(threads);
    if (seed != null) stock.restore(seed);
    final sweep = HobbingSweep(hob, -10, 10, tol);
    final loads = HobbingForces(stock,
      spec.pitchRadius(),
      spec.form.pressureAngle(),
      1);
    final history = HobbingForceHistory();
    final started = std.time.Clock.unixTime();
    defer {
      loads.dispose();
      sweep.dispose();
      stock.dispose();
    }
    for (p in passes) {
      sweep.cutPass(stock, motion.axesAt, p, tol / 16);
      history.add(loads.afterPass(p, motion.axesAt(p.start), motion.axesAt(p.end), 16));
    }
    final elapsed = std.time.Clock.unixTime() - started;
    final stats = history.statistics(passes[0].start, passes[passes.length - 1].end);
    final text = StringBuilder();
    final loadValues:Array<Float> = [];
    for (s in history.samples) {
      text.append('${s.removedVolume},${s.radialForce},${s.tangentialForce},${s.power};');
      for (value in [
        s.removedVolume,
        s.radialForce,
        s.tangentialForce,
        s.power,
        s.hobTorque,
        s.tableTorqueBound,
        s.energy
      ]) {
        loadValues.push(value);
      }
    }
    final geometry = signature(stock);
    final result:ForceSpeedResult = {
      summary: {
        peakTangentialN: loads.maxTangential,
        meanRadialN: stats.radialMeanN,
        peakRadialN: loads.maxRadial,
        radialStdDevN: stats.radialStdDevN,
        perPassRadialMaxStepN: stats.perPassRadialMaxStepN,
        perPassRadialRmsStepN: stats.perPassRadialRmsStepN,
        volumeMm3: loads.volume,
        toleranceMm: tol,
        pathToleranceMm: tol / 16,
        threads: threads,
        windows: passes.length,
        wallSeconds: elapsed
      },
      stockHash: geometry.hash,
      stockValues: geometry.values,
      stockSources: geometry.sources,
      loadValues: loadValues,
      loadHash: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(text.toString())).toHex(),
      seconds: elapsed
    };
    return result;
  }
  static function sameFloats(a:Array<Float>, b:Array<Float>):Bool {
    if (a.length != b.length) return false;
    for (i in 0...a.length) {
      if (a[i] != b[i] || (a[i] == 0 && 1 / a[i] != 1 / b[i])) return false;
    }
    return true;
  }
  static function sameInts(a:Array<Int>, b:Array<Int>):Bool {
    if (a.length != b.length) return false;
    for (i in 0...a.length) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
  static function summaryJson(s:ForceSpeedSummary):JsonValue return Object(JsonObject.of([
    JsonField("peakTangentialN", Number(s.peakTangentialN)),
    JsonField("meanRadialN", Number(s.meanRadialN)),
    JsonField("peakRadialN", Number(s.peakRadialN)),
    JsonField("radialStdDevN", Number(s.radialStdDevN)),
    JsonField("perPassRadialMaxStepN", Number(s.perPassRadialMaxStepN)),
    JsonField("perPassRadialRmsStepN", Number(s.perPassRadialRmsStepN)),
    JsonField("volumeMm3", Number(s.volumeMm3)),
    JsonField("toleranceMm", Number(s.toleranceMm)),
    JsonField("pathToleranceMm", Number(s.pathToleranceMm)),
    JsonField("threads", Integer(Int64.ofInt(s.threads))),
    JsonField("windows", Integer(Int64.ofInt(s.windows))),
    JsonField("wallSeconds", Number(s.wallSeconds))
  ]));

  public static function run(threadsOnly:Bool = false):Void {
    final spec = GearSpec(0.3, 200, 8, Involute(20 * Math.PI / 180));
    final hob = HobDesign(ConjugateRack.of(spec.profile()),
      1,
      32,
      12);
    final motion = IdealHobbingJob(spec, hob, 3000, 1.05, 0.5, 4);
    final warm = RingStock.fromGearBlank(spec, 0.6, 0.05, 1);
    warm.setThreads(4);
    final schedule = motion.schedule(warm.grid);
    var split = 0;
    final seedTolerance = 0.001;
    final warmSweep = HobbingSweep(hob, -10, 10, seedTolerance);
    final seedSeconds = 200 * 60 / 3000.0;
    final started = std.time.Clock.unixTime();
    while (split < schedule.length && schedule[split].start < seedSeconds) {
      final p = schedule[split];
      warmSweep.cutPass(warm, motion.axesAt, p, seedTolerance / 16);
      split++;
      if (split % 400 == 0) {
        println('FORCE_SEED $split windows');
        _ = std.io.Stdio.stdout().flush();
      }
    }
    final seed = warm.snapshot();
    warmSweep.dispose();
    warm.dispose();
    println('FORCE_SEED_SECONDS ${std.time.Clock.unixTime()-started}');
    _ = std.io.Stdio.stdout().flush();
    final virgin = IdealHobbingJob(spec, hob, 3000, 0.05, 0.5, 4);
    final grid = RingStock.fromGearBlank(spec, 0.6, 0.05, 1);
    final virginPasses = virgin.schedule(grid.grid);
    grid.dispose();
    final candidates = [0.0002, 0.0005, 0.001, 0.002];
    final valid = [for (_ in candidates) true];
    try {
      for (fixture in ["virgin-midface", "common-precut-midface"]) {
        final passes = fixture == "virgin-midface" ? virginPasses : schedule.slice(split);
        final at = fixture == "virgin-midface" ? virgin : motion;
        final snapshot = fixture == "virgin-midface" ? null : seed;
        final one = cut(spec, hob, at, passes, fine, 1, snapshot);
        final many = cut(spec, hob, at, passes, fine, 4, snapshot);
        if (one.stockHash != many.stockHash || one.loadHash != many.loadHash || !sameFloats(one.stockValues,
          many.stockValues) || !sameInts(one.stockSources,
          many.stockSources) || !sameFloats(one.loadValues,
          many.loadValues)) {
          throw 'thread count changes stock or per-pass loads: $fixture';
        }
        println('FORCE_THREADS ' + Json.print(Object(JsonObject.of([
          JsonField("fixture", Text(fixture)),
          JsonField("one", summaryJson(one.summary)),
          JsonField("many", summaryJson(many.summary)),
          JsonField("stockHash", Text(one.stockHash)),
          JsonField("loadHash", Text(one.loadHash)),
          JsonField("identical", Bool(true)),
          JsonField("exactScalarComparison", Bool(true))
        ]))));
        _ = std.io.Stdio.stdout().flush();
        if (threadsOnly) continue;
        for (i in 0...candidates.length) {
          final trial = cut(spec, hob, at, passes, candidates[i], 4, snapshot);
          final peak = Math.abs(trial.summary.peakTangentialN / one.summary.peakTangentialN - 1);
          final mean = Math.abs(trial.summary.meanRadialN / one.summary.meanRadialN - 1);
          final stddev = Math.abs(trial.summary.radialStdDevN / one.summary.radialStdDevN - 1);
          final maxStep = Math.abs(trial.summary.perPassRadialMaxStepN / one.summary.perPassRadialMaxStepN - 1);
          final rmsStep = Math.abs(trial.summary.perPassRadialRmsStepN / one.summary.perPassRadialRmsStepN - 1);
          final ok = peak < 0.01
            && mean < 0.01 && stddev < 0.01 && maxStep < 0.01 && rmsStep < 0.01 && Math.isFinite(peak)
            && Math.isFinite(mean) && Math.isFinite(stddev) && Math.isFinite(maxStep) && Math.isFinite(rmsStep);
          valid[i] = valid[i] && ok;
          final row = Object(JsonObject.of([
            JsonField("fixture", Text(fixture)),
            JsonField("reference", summaryJson(one.summary)),
            JsonField("candidate", summaryJson(trial.summary)),
            JsonField("peakRelativeChange", Number(peak)),
            JsonField("meanRelativeChange", Number(mean)),
            JsonField("radialStdDevRelativeChange", Number(stddev)),
            JsonField("perPassMaxStepRelativeChange", Number(maxStep)),
            JsonField("perPassRmsStepRelativeChange", Number(rmsStep)),
            JsonField("passesOnePercent", Bool(ok))
          ]));
          println('FORCE_TOLERANCE ' + Json.print(row));
          _ = std.io.Stdio.stdout().flush();
        }
      }
      if (threadsOnly) {
        seed.dispose();
        println("FORCE_THREAD_ACCEPTANCE exact endpoints, provenance and every load/energy scalar at 1 and 4 threads");
        return;
      }
      var selected = fine;
      for (i in 0...candidates.length) {
        if (valid[i]) selected = candidates[i];
      }
      if (selected == fine) throw "no coarser force tolerance passed the 1 percent peak/mean criterion";
      println('FORCE_SPEED_ACCEPTANCE ' + Json.print(Object(JsonObject.of([
        JsonField("recommendedToleranceMm", Number(selected)),
        JsonField("threads", Integer(Int64.ofInt(4))),
        JsonField("fineToleranceMm", Number(fine)),
        JsonField("relativeForceCriterion", Number(0.01)),
        JsonField("threadStockAndPerPassLoadsIdentical", Bool(true)),
        JsonField("seedToleranceMm", Number(seedTolerance)),
        JsonField("scope",
          Text("short reference-geometry virgin engagement plus common-precut midface; full-stroke peak/mean validation still required; metrology tolerance unchanged"))
      ]))));
    } catch (e:Exception) {
      seed.dispose();
      throw e;
    }
    seed.dispose();
  }
}
