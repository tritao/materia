package materia.stock.hobbing;

import StockKitNative;
import materia.gear.HobDesign;
import materia.spatial.Vec3;
import materia.stock.hobbing.HobbingSweepProgress.HobbingDomainChange;
import materia.stock.ring.RingStock;

/** Sweeps the actual planar rake regions through sampled rigid poses. A native
    convex-prism sweep supplies circle intervals; no target GearSpec or quality
    formula is passed to the cutter. The sampler must resolve motion between its
    time knots; maxTimeStep also caps sampling of nonlinear/perturbed trajectories. */
class HobbingSweep implements std.Disposable {
  public final hob:HobDesign;
  public final tolerance:Float;
  final owner:Ownedsk_rake_tool_handle;
  final probes:Array<Vec3>;
  var disposed = false;
  final batchDomains:Bool;
  public function new(hob:HobDesign, firstTooth:Int, lastTooth:Int, tolerance:Float = 0.00005, ?warp:(Vec3) -> Vec3) {
    if (firstTooth > lastTooth || lastTooth - firstTooth > 256
      || !Math.isFinite(tolerance) || tolerance <= 0) {
      throw "invalid hob sweep extent/tolerance";
    }
    this.hob = hob;
    this.tolerance = tolerance;
    batchDomains =
      (#if wasm (null:Null<String>) #else std.process.Environment.variable("STOCKKIT_RAKE_BATCH_DOMAINS") #end) == "1";
    final vertices:Array<Float> = [];
    final regions:Array<sk_rake_region> = [];
    var xmin = 0.0;
    var xmax = 0.0;
    var ymin = 0.0;
    var ymax = 0.0;
    var zmin = 0.0;
    var zmax = 0.0;
    for (gash in 0...hob.gashes) {
      for (tooth in firstTooth...lastTooth + 1) {
        var thread = tooth % hob.starts;
        if (thread < 0) thread += hob.starts;
        final turn = ((tooth - thread) / hob.starts).toInt();
        var raw = hob.rakeFaceRegion(gash, thread, turn);
        if (warp != null) {
          raw = [for (p in raw) {
            final q = warp(p);
            if (!Math.isFinite(q.x) || !Math.isFinite(q.y) || !Math.isFinite(q.z))
              throw "non-finite rake profile error";
            q;
          }];
        }
        // Keep polygon error below the swept-path convergence tolerance.
        final points = simplify(raw, tolerance / 8);
        final region = new sk_rake_region();
        region.set_struct_size(sk_rake_region.byteSize());
        region.set_first((vertices.length / 3).toInt());
        region.set_count(points.length);
        region.set_gash(gash);
        regions.push(region);
        for (p in points) {
          vertices.push(p.x);
          vertices.push(p.y);
          vertices.push(p.z);
          xmin = Math.min(xmin, p.x);
          xmax = Math.max(xmax, p.x);
          ymin = Math.min(ymin, p.y);
          ymax = Math.max(ymax, p.y);
          zmin = Math.min(zmin, p.z);
          zmax = Math.max(zmax, p.z);
        }
      }
    }
    probes = [];
    for (x in [xmin, xmax]) {
      for (y in [ymin, ymax]) {
        for (z in [zmin, zmax]) probes.push(Vec3(x, y, z));
      }
    }
    final created = StockKitNative.sk_rake_tool_create(vertices, regions, hob.gashes);
    check(created.status, "create rake tool");
    owner = created.out_tool;
  }
  /** Transactional job. Refine the whole swept path until per-circle angular
      symmetric differences, expressed as arc lengths, meet tolerance. On failure
      the incoming stock is restored. Sources identify the exact scheduled pass. */
  public function cut(stock:RingStock,
      axesAt:(Float) -> HobbingAxes,
      passes:Array<GashPass>,
      maxRefinements:Int = 3,
      maxTimeStep:Float = 0.001,
      ?motionKnots:Array<Float>):HobbingReport {
    if (disposed) throw "hob sweep has been disposed";
    if (maxRefinements < 1 || maxRefinements > 8
      || !Math.isFinite(maxTimeStep) || maxTimeStep <= 0) {
      throw "invalid sweep refinement settings";
    }
    final initial = stock.snapshot();
    final previous = RingStock.annulus(stock.grid);
    var havePrevious = false;
    try {
      var poseCount = 0;
      for (level in 0...maxRefinements + 1) {
        stock.restore(initial);
        poseCount = 0;
        final stepTolerance = tolerance / (4 * Math.pow(4, level));
        for (pass in passes) {
          if (pass.gash >= hob.gashes) throw "scheduled gash is outside tool";
          final poses = sample(axesAt, pass.start, pass.end, pass.center, stepTolerance, maxTimeStep, motionKnots);
          check(StockKitNative.sk_ring_stock_sweep_rake(stock.borrowForSweep(),
            owner.borrow(), pass.gash, pass.pass, poses),
            "rake sweep");
          poseCount += poses.length;
        }
        if (havePrevious) {
          final comparison = stock.compareStock(previous);
          var worst = 0.0;
          for (z in 0...stock.grid.axialCount) {
            for (r in 0...stock.grid.radialCount) {
              final i = z * stock.grid.radialCount + r;
              worst = Math.max(worst, (comparison.leftover[i] + comparison.gouge[i]) * stock.grid.radius(r));
            }
          }
          if (worst <= tolerance) {
            initial.dispose();
            previous.dispose();
            return HobbingReport(passes.length, poseCount, level, worst);
          }
        }
        final saved = stock.snapshot();
        previous.restore(saved);
        saved.dispose();
        havePrevious = true;
      }
      throw "hob sweep did not converge at the requested arc tolerance";
    } catch (error:Exception) {
      stock.restore(initial);
      initial.dispose();
      previous.dispose();
      throw error;
    }
  }
  /** Converged inspection domains: retain every sampled circle, share poses,
      and require the same arc-change bound on every domain at each refinement. */
  public function cutMany(stocks:Array<RingStock>,
      axesAt:(Float) -> HobbingAxes,
      passes:Array<GashPass>,
      maxRefinements:Int = 3,
      maxTimeStep:Float = 0.001,
      ?progress:(HobbingSweepProgress) -> Void):HobbingReport {
    if (disposed || stocks.length == 0 || maxRefinements < 1 || maxRefinements > 8
      || !Math.isFinite(maxTimeStep) || maxTimeStep <= 0) {
      throw "invalid converged multi-stock sweep";
    }
    final initial = [for (stock in stocks) stock.snapshot()];
    final previous = [for (stock in stocks) RingStock.annulus(stock.grid)];
    var havePrevious = false;
    try {
      var poses = 0;
      for (level in 0...maxRefinements + 1) {
        for (i in 0...stocks.length) stocks[i].restore(initial[i]);
        poses = 0;
        final step = tolerance / (4 * Math.pow(4, level));
        final began = std.time.Clock.unixTime();
        var completed = 0;
        if (progress != null) progress(Start(level, step, stocks.length, passes.length));
        for (pass in passes) {
          poses += cutPassMany(stocks, axesAt, pass, step, maxTimeStep);
          completed++;
          if (progress != null && (completed % 10000 == 0 || completed == passes.length)) {
            progress(Cut(level,
              completed, passes.length, poses, std.time.Clock.unixTime() - began));
          }
        }

        if (havePrevious) {
          var worst = 0.0;
          var worstDomain:Null<HobbingDomainChange> = null;
          final domains:Array<HobbingDomainChange> = [];
          for (i in 0...stocks.length) {
            final stock = stocks[i];
            final comparison = stock.compareStock(previous[i]);
            var domainWorst = 0.0;
            var radial = -1;
            var axial = -1;
            for (z in 0...stock.grid.axialCount) {
              for (r in 0...stock.grid.radialCount) {
                final index = z * stock.grid.radialCount + r;
                final change = (comparison.leftover[index] + comparison.gouge[index]) * stock.grid.radius(r);
                if (!Math.isFinite(change)) throw "non-finite multi-stock convergence comparison";
                if (change > domainWorst) {
                  domainWorst = change;
                  radial = r;
                  axial = z;
                }
              }
            }
            final domainChange:HobbingDomainChange = HobbingDomainChange(domain: i,
              maxArcChangeMm: domainWorst,
              radialIndex: radial,
              axialIndex: axial,
              radiusMm: radial < 0 ? null : stock.grid.radius(radial),
              zMm: axial < 0 ? null : stock.grid.z(axial));
            domains.push(domainChange);
            if (domainWorst > worst) {
              worst = domainWorst;
              worstDomain = domainChange;
            }
          }
          if (progress != null) {
            progress(Comparison(level, step, tolerance, worst, worst <= tolerance, worstDomain,
              domains, poses, std.time.Clock.unixTime() - began));
          }
          if (worst <= tolerance) {
            for (saved in initial) saved.dispose();
            for (stock in previous) stock.dispose();
            return HobbingReport(passes.length, poses, level, worst);
          }
        }
        for (i in 0...stocks.length) {
          final saved = stocks[i].snapshot();
          previous[i].restore(saved);
          saved.dispose();
        }
        havePrevious = true;
      }
      throw "multi-stock hob sweep did not converge at the requested arc tolerance";
    } catch (e:Exception) {
      for (i in 0...stocks.length) {
        stocks[i].restore(initial[i]);
        initial[i].dispose();
        previous[i].dispose();
      }
      throw e;
    }
  }
  /** One resolution, useful for convergence studies. Sampling still evaluates
      true motion, including the exact pass-centre time between control ticks. */
  public function cutPass(stock:RingStock,
      axesAt:(Float) -> HobbingAxes,
      pass:GashPass,
      pathTolerance:Float,
      maxTimeStep:Float = 0.001,
      ?motionKnots:Array<Float>):Int {
    if (disposed) throw "hob sweep has been disposed";
    if (!Math.isFinite(pathTolerance)
      || pathTolerance <= 0 || !Math.isFinite(maxTimeStep) || maxTimeStep <= 0) {
      throw "invalid sweep path sampling";
    }
    final poses = sample(axesAt, pass.start, pass.end, pass.center, pathTolerance, maxTimeStep, motionKnots);
    check(StockKitNative.sk_ring_stock_sweep_rake(stock.borrowForSweep(), owner.borrow(), pass.gash, pass.pass, poses),
      "rake sweep");
    return poses.length;
  }
  /** Identical poses for independent sampled stock domains. */
  public function cutPassMany(stocks:Array<RingStock>,
      axesAt:(Float) -> HobbingAxes,
      pass:GashPass,
      pathTolerance:Float,
      maxTimeStep:Float = 0.001,
      ?motionKnots:Array<Float>):Int {
    if (disposed || stocks.length == 0) throw "invalid multi-stock rake sweep";
    if (!Math.isFinite(pathTolerance)
      || pathTolerance <= 0 || !Math.isFinite(maxTimeStep) || maxTimeStep <= 0) {
      throw "invalid sweep path sampling";
    }
    final poses = sample(axesAt, pass.start, pass.end, pass.center, pathTolerance, maxTimeStep, motionKnots);
    if (batchDomains) {
      var i = 0;
      while (i + 1 < stocks.length) {
        check(StockKitNative.sk_ring_stock_sweep_rake_pair(stocks[i].borrowForSweep(),
          stocks[i + 1].borrowForSweep(),
          owner.borrow(),
          pass.gash,
          pass.pass,
          poses),
          "paired rake sweep");
        i += 2;
      }
      if (i < stocks.length) {
        check(StockKitNative.sk_ring_stock_sweep_rake(stocks[i].borrowForSweep(),
          owner.borrow(), pass.gash, pass.pass, poses),
          "rake sweep");
      }
    } else {
      for (stock in stocks) {
        check(StockKitNative.sk_ring_stock_sweep_rake(stock.borrowForSweep(), owner.borrow(),
          pass.gash, pass.pass, poses),
          "rake sweep");
      }
    }
    return poses.length;
  }
  function sample(at:(Float) -> HobbingAxes,
      start:Float,
      end:Float,
      center:Float,
      tol:Float,
      maxStep:Float,
      knots:Null<Array<Float>>):Array<sk_rake_pose> {
    final result:Array<sk_rake_pose> = [];
    // Slots 0..24 hold recursion-depth midpoints; 25 and 26 hold each span's initial endpoints.
    final depthPoses = [for (_ in 0...27) [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]];
    final a = at(start);
    result.push(a.pose());
    function split(t0:Float,
        s0:HobbingAxes, p0:Array<Float>, t1:Float, s1:HobbingAxes, p1:Array<Float>, depth:Int):Void {
      if (depth > 24 || result.length > 1000000) throw "sweep path refinement exceeded limit";
      final tm = (t0 + t1) / 2;
      final sm = at(tm);
      final pm = depthPoses[depth];
      sm.poseValuesInto(pm);
      var error = 0.0;
      // Endpoints are cached through recursion. Identical affine arithmetic and
      // refinement tests, without allocating pose/delta arrays per node.
      final dr0 = pm[0] - (p0[0] + p1[0]) / 2;
      final dr1 = pm[1] - (p0[1] + p1[1]) / 2;
      final dr2 = pm[2] - (p0[2] + p1[2]) / 2;
      final dr3 = pm[3] - (p0[3] + p1[3]) / 2;
      final dr4 = pm[4] - (p0[4] + p1[4]) / 2;
      final dr5 = pm[5] - (p0[5] + p1[5]) / 2;
      final dr6 = pm[6] - (p0[6] + p1[6]) / 2;
      final dr7 = pm[7] - (p0[7] + p1[7]) / 2;
      final dr8 = pm[8] - (p0[8] + p1[8]) / 2;
      final dt0 = pm[9] - (p0[9] + p1[9]) / 2;
      final dt1 = pm[10] - (p0[10] + p1[10]) / 2;
      final dt2 = pm[11] - (p0[11] + p1[11]) / 2;
      for (v in probes) {
        final dx = dt0 + dr0 * v.x + dr1 * v.y + dr2 * v.z;
        final dy = dt1 + dr3 * v.x + dr4 * v.y + dr5 * v.z;
        final dz = dt2 + dr6 * v.x + dr7 * v.y + dr8 * v.z;
        error = Math.max(error, Math.sqrt(dx * dx + dy * dy + dz * dz));
      }
      final angle = Math.max(Math.abs(s1.b - s0.b), Math.max(Math.abs(s1.c - s0.c), Math.abs(s1.a - s0.a)));
      if (t1 - t0 > maxStep || angle > 0.04 || error > tol) {
        split(t0, s0, p0, tm, sm, pm, depth + 1);
        split(tm, sm, pm, t1, s1, p1, depth + 1);
      } else {
        result.push(HobbingAxes.nativePose(p1));
      }
    }
    final times = [start, end];
    if (center > start && center < end) times.push(center);
    if (knots != null) {
      for (t in knots) {
        if (!Math.isFinite(t)) throw "motion knots must be finite";
        if (t > start && t < end) times.push(t);
      }
    }
    times.sort((left, right) -> std.Comparison.compare(left, right));
    final init0 = depthPoses[25];
    final init1 = depthPoses[26];
    for (k in 1...times.length) {
      if (times[k] > times[k - 1]) {
        final s0 = at(times[k - 1]);
        final s1 = at(times[k]);
        s0.poseValuesInto(init0);
        s1.poseValuesInto(init1);
        split(times[k - 1], s0, init0, times[k], s1, init1, 0);
      }
    }
    return result;
  }
  static function simplify(raw:Array<Vec3>, tolerance:Float):Array<Vec3> {
    final points = raw.copy();
    points.pop();
    final split = (points.length / 2).toInt();
    function reduce(a:Int, b:Int):Array<Vec3> {
      final first = points[a];
      final last = points[b];
      final dx = last.x - first.x;
      final dy = last.y - first.y;
      final dz = last.z - first.z;
      final length = dx * dx + dy * dy + dz * dz;
      var worst = 0.0;
      var index = -1;
      for (k in a + 1...b) {
        final p = points[k];
        final t = length == 0 ? 0 : Math.max(0,
          Math.min(1, ((p.x - first.x) * dx + (p.y - first.y) * dy + (p.z - first.z) * dz) / length));
        final ex = p.x - first.x - t * dx;
        final ey = p.y - first.y - t * dy;
        final ez = p.z - first.z - t * dz;
        final d = Math.sqrt(ex * ex + ey * ey + ez * ez);
        if (d > worst) {
          worst = d;
          index = k;
        }
      }
      if (worst <= tolerance || index < 0) return [first, last];
      final left = reduce(a, index);
      final right = reduce(index, b);
      left.pop();
      return left.concat(right);
    }
    final a = reduce(0, split);
    final b = reduce(split, points.length - 1);
    a.pop();
    return a.concat(b);
  }
  public function dispose():Void {
    if (!disposed) {
      disposed = true;
      owner.close();
    }
  }
  static function check(status:Int, operation:String):Void {
    if (status != 0) throw '$operation failed ($status)';
  }
}
