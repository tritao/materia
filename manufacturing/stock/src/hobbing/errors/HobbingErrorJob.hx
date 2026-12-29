package materia.stock.hobbing.errors;

import materia.gear.ErrorBudget;
import materia.gear.ErrorBudget.BudgetSource;
import materia.gear.GearInspection;
import materia.gear.GearMeasurement;
import materia.gear.GearRings;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.spatial.Vec3;
import materia.stock.hobbing.GashPass;
import materia.stock.hobbing.HobbingAxes;
import materia.stock.hobbing.HobbingSweep;
import materia.stock.ring.RingGrid;
import materia.stock.ring.RingStock;

typedef HobbingErrorJobSpec = {
  spec:GearSpec,
  hob:HobDesign,
  at:(Float) -> HobbingAxes,
  passes:Array<GashPass>,
  sources:Array<HobbingErrorSource>,
  wall:Float,
  radialStep:Float,
  axialStep:Float,
  firstTooth:Int,
  lastTooth:Int,
  tolerance:Float,
  ?inspection:GearInspection,
  ?motionKnots:Array<Float>,
  ?threads:Int,
  ?inspectionCross:Bool,
  ?faceEndpoints:Bool,
  ?stockGrid:RingGrid
}

/** Repeats physical rake subtraction and HB4 inspection from a fresh blank for
    every budget run. at() may be ideal motion or recorded HB7 actual observations;
    measured sync must not be injected a second time. No target-boundary shortcuts. */
class HobbingErrorJob {
  public final sources:Array<HobbingErrorSource>;
  public final threads:Int;
  final spec:GearSpec;
  final hob:HobDesign;
  final at:(Float) -> HobbingAxes;
  final passes:Array<GashPass>;
  final wall:Float;
  final radialStep:Float;
  final axialStep:Float;
  final firstTooth:Int;
  final lastTooth:Int;
  final tolerance:Float;
  final inspection:Null<GearInspection>;
  final motionKnots:Null<Array<Float>>;
  final inspectionCross:Bool;
  final faceEndpoints:Bool;
  final stockGrid:Null<RingGrid>;
  public function new(job:HobbingErrorJobSpec) {
    final threads = job.threads ?? 4;
    if (threads < 1 || threads > 128) throw "hobbing error threads must be 1..128";
    this.spec = job.spec;
    this.hob = job.hob;
    this.at = job.at;
    this.wall = job.wall;
    this.radialStep = job.radialStep;
    this.axialStep = job.axialStep;
    this.firstTooth = job.firstTooth;
    this.lastTooth = job.lastTooth;
    this.tolerance = job.tolerance;
    this.threads = threads;
    this.inspectionCross = job.inspectionCross ?? false;
    this.faceEndpoints = job.faceEndpoints ?? false;
    this.stockGrid = job.stockGrid;
    this.passes = job.passes.copy();
    this.sources = job.sources.copy();
    this.motionKnots = job.motionKnots?.copy();
    if (this.motionKnots != null) {
      for (t in this.motionKnots) {
        if (!Math.isFinite(t)) throw "motion knots must be finite";
      }
      // Large measured traces must not use the SDK's insertion-sort lowering.
      var a = this.motionKnots;
      var b = a.copy();
      var width = 1;
      final n = a.length;
      while (width < n) {
        var start = 0;
        while (start < n) {
          final middle = Math.min(start + width,
            n).toInt();
          final end = Math.min(start + 2 * width, n).toInt();
          var i = start;
          var j = middle;
          var k = start;
          while (k < end) {
            if (i < middle && (j >= end || a[i] <= a[j])) b[k++] = a[i++];
            else b[k++] = a[j++];
          }
          start = end;
        }
        final swap = a;
        a = b;
        b = swap;
        width *= 2;
      }
      for (i in 0...n) this.motionKnots[i] = a[i];
    }
    this.inspection = job.inspection;
    final ids:Array<String> = [];
    for (source in job.sources) {
      if (ids.contains(source.id)) throw "duplicate hobbing error source";
      ids.push(source.id);
    }
  }
  public function run(enabled:Array<String>):GearMeasurement {
    final selected:Array<HobbingErrorSource> = [];
    final seen:Array<String> = [];
    for (id in enabled) {
      if (seen.contains(id)) throw "duplicate enabled error";
      seen.push(id);
      var found = false;
      for (source in sources) {
        if (source.id == id) {
          selected.push(source);
          found = true;
        }
      }
      if (!found) throw 'unknown hobbing error $id';
    }
    function warp(p:Vec3):Vec3 {
      var out = p;
      for (source in selected) {
        final fn = source.warp;
        if (fn != null) out = fn(out);
      }
      return out;
    }
    function motion(t:Float):HobbingAxes {
      var a = at(t);
      for (source in selected) a = source.apply(t, a);
      return a;
    }
    var blank = RingStock.fromGearBlank(spec, wall, radialStep, axialStep);
    if (stockGrid != null) {
      if (stockGrid.radiusMin < blank.grid.radiusMin
        || stockGrid.radiusMax > blank.grid.radiusMax || stockGrid.zMin < 0 || stockGrid.zMax > spec.faceWidth) {
        blank.dispose();
        throw "inspection stock domain outside physical blank";
      }
      blank.dispose();
      blank = RingStock.annulus(stockGrid);
    }
    final cross = inspectionCross && inspection != null ? InspectionRingStock.create(blank.grid, inspection) : null;
    var stocks = cross?.stocks ?? [blank];
    if (cross != null) blank.dispose();
    var rings:GearRings = blank;
    if (cross != null) rings = cross;
    if (faceEndpoints) {
      try {
        final ends = FaceEndpointStock(rings, stocks, blank.grid, spec.faceWidth);
        rings = ends;
        stocks = ends.stocks;
      } catch (e:Exception) {
        for (stock in stocks) stock.dispose();
        throw e;
      }
    }
    for (stock in stocks) stock.setThreads(threads);
    final sampling = cross == null ? "dense" : "exact inspection circles; unobserved circles omitted";
    var computedCircles = 0;
    for (stock in stocks) computedCircles += stock.grid.radialCount * stock.grid.axialCount;
    println("HOBBING_ERROR_SETTINGS " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
      std.json.JsonField("sources", std.json.JsonValue.List([for (s in enabled) std.json.JsonValue.Text(s)])),
      std.json.JsonField("threads", std.json.JsonValue.Integer(std.Int64.ofInt(threads))),
      std.json.JsonField("sweepToleranceMm", std.json.JsonValue.Number(tolerance)),
      std.json.JsonField("pathToleranceMm", std.json.JsonValue.Number(tolerance / 16)),
      std.json.JsonField("radialStepMm", std.json.JsonValue.Number(radialStep)),
      std.json.JsonField("axialStepMm", std.json.JsonValue.Number(axialStep)),
      std.json.JsonField("sampling", std.json.JsonValue.Text(sampling)),
      std.json.JsonField("computedCircles", std.json.JsonValue.Integer(std.Int64.ofInt(computedCircles))),
      std.json.JsonField("faceEndpoints", std.json.JsonValue.Bool(faceEndpoints)),
      std.json.JsonField("scope",
        std.json.JsonValue.Text("physical metrology source cut; grading tolerance unchanged"))
    ]))));
    var sweep:Null<HobbingSweep> = null;
    final started = std.time.Clock.unixTime();
    try {
      sweep = HobbingSweep(hob, firstTooth, lastTooth, tolerance, warp);
      var done = 0;
      for (pass in passes) {
        var local:Null<Array<Float>> = null;
        if (motionKnots != null) {
          var lo = 0;
          var hi = motionKnots.length;
          while (lo < hi) {
            final mid = (lo + hi) >> 1;
            if (motionKnots[mid] <= pass.start) lo = mid + 1;
            else hi = mid;
          }
          local = [];
          while (lo < motionKnots.length && motionKnots[lo] < pass.end) {
            local.push(motionKnots[lo]);
            lo++;
          }
        }
        sweep.cutPassMany(stocks, motion, pass, tolerance / 16, 0.001, local);
        done++;
        if (done % 100 == 0) {
          println("HOBBING_ERROR_PROGRESS " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
            std.json.JsonField("sources", std.json.JsonValue.List([for (s in enabled) std.json.JsonValue.Text(s)])),
            std.json.JsonField("windows", std.json.JsonValue.Integer(std.Int64.ofInt(done))),
            std.json.JsonField("total", std.json.JsonValue.Integer(std.Int64.ofInt(passes.length))),
            std.json.JsonField("wallSeconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - started))
          ]))));
          _ = std.io.Stdio.stdout().flush();
        }
      }

      cross?.assertOverlap();
      final measured = GearMeasurement.fromRings(rings, spec, inspection);
      println("HOBBING_ERROR_RESULT " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
        std.json.JsonField("sources", std.json.JsonValue.List([for (s in enabled) std.json.JsonValue.Text(s)])),
        std.json.JsonField("threads", std.json.JsonValue.Integer(std.Int64.ofInt(threads))),
        std.json.JsonField("sweepToleranceMm", std.json.JsonValue.Number(tolerance)),
        std.json.JsonField("pathToleranceMm", std.json.JsonValue.Number(tolerance / 16)),
        std.json.JsonField("windows", std.json.JsonValue.Integer(std.Int64.ofInt(passes.length))),
        std.json.JsonField("wallSeconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - started)),
        std.json.JsonField("isoClass",
          measured.isoClass == null ? std.json.JsonValue.Null
          : std.json.JsonValue.Integer(std.Int64.ofInt(measured.isoClass))),
        std.json.JsonField("sampling", std.json.JsonValue.Text(sampling)),
        std.json.JsonField("computedCircles", std.json.JsonValue.Integer(std.Int64.ofInt(computedCircles))),
        std.json.JsonField("faceEndpoints", std.json.JsonValue.Bool(faceEndpoints)),
        std.json.JsonField("scope", std.json.JsonValue.Text("physical source cut; grading tolerance unchanged"))
      ]))));
      sweep.dispose();
      for (stock in stocks) stock.dispose();
      return measured;
    } catch (e:Exception) {
      sweep?.dispose();
      for (stock in stocks) stock.dispose();
      throw 'hobbing error run [${enabled.length==0?"baseline":enabled.join(",")}] failed: ${e}';
    }
  }
  public function budget(relativeTolerance:Float = 0.25,
      absoluteTolerance:Float = 0.1):ErrorBudget return ErrorBudget([for (source in sources)
    BudgetSource(id: source.id, part: source.part, basis: source.basis)], run, relativeTolerance,
    absoluteTolerance);
}
