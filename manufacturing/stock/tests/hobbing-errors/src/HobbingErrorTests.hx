import MetrologyTests.SyntheticGearRings;
import materia.gear.ConjugateRack;
import materia.gear.ErrorBudget;
import materia.gear.ErrorBudget.BudgetSource;
import materia.gear.GearInspection;
import materia.gear.GearMeasurement;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.spatial.Vec3;
import materia.stock.hobbing.HobbingAxes;
import materia.stock.hobbing.HobbingKeyframe;
import materia.stock.hobbing.HobbingMotion;
import materia.stock.hobbing.HobbingSweep;
import materia.stock.hobbing.IdealHobbingJob;
import materia.stock.hobbing.errors.FaceEndpointStock;
import materia.stock.hobbing.errors.HobbingErrorJob;
import materia.stock.hobbing.errors.HobbingErrorSource;
import materia.stock.hobbing.errors.InspectionRingStock;
import materia.stock.hobbing.errors.RingCompliance;
class HobbingErrorTests {
  static var checks = 0;
  static function check(ok:Bool, label:String):Void {
    checks++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, tol:Float, label:String):Void check(Math.abs(a - b) <= tol, '$label: $a / $b');
  static function physical(tolerance:Float = 0.0001, threads:Int = 4):Void {
    final spec = GearSpec(1, 20, 2, Involute(20 * Math.PI / 180));
    final hob = HobDesign(ConjugateRack.of(spec.profile()),
      1,
      32,
      4);
    final ideal = IdealHobbingJob(spec, hob, 3000, 1.1, 0, 1);
    final stock = materia.stock.ring.RingStock.fromGearBlank(spec, 0.6, 0.1, 0.2);
    final passes = ideal.schedule(stock.grid);
    stock.dispose();
    final sources = [
      HobbingErrorSource.workEccentricity("mandrel", "mandrel", 0.004),
      HobbingErrorSource.hobRadial("arbor", 0.004),
      HobbingErrorSource.hobAxial("arbor", 0.004)
    ];
    final job = HobbingErrorJob({
      spec: spec,
      hob: hob,
      at: ideal.axesAt,
      passes: passes,
      sources: sources,
      wall: 0.6,
      radialStep: 0.1,
      axialStep: 0.2,
      firstTooth: -6,
      lastTooth: 6,
      tolerance: tolerance,
      inspection: GearInspection(spec, spec.pitchRadius()),
      threads: threads
    });
    final budget = job.budget();
    println(budget.report());
    check(budget.contributions.length == 3, "physical sweep per source and all-source inspection");
    final mandrel = budget.contributions.filter(row -> row.source.id == "mandrel")[0].measurement;
    near(mandrel.value("Fr"),
      8,
      budget.baseline.value("Fr") + 2,
      "physical eccentricity Fr=2e within baseline discretization plus 2 um");
    final axial = budget.contributions.filter(row -> row.source.id == "hob-axial")[0].measurement;
    check(Math.abs(axial.value("ffalpha") - budget.baseline.value("ffalpha")) > 0.00001,
      "axial hob error changes measured profile form");
    check(budget.additive, "physical small-error traces meet 25% + 0.1 um superposition criterion");
    println("QUICK_ERRORS " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
      std.json.JsonField("threads", std.json.JsonValue.Integer(std.Int64.ofInt(threads))),
      std.json.JsonField("sweepToleranceMm", std.json.JsonValue.Number(tolerance)),
      std.json.JsonField("pathToleranceMm", std.json.JsonValue.Number(tolerance / 16)),
      std.json.JsonField("runoutUm", std.json.JsonValue.Number(budget.combined.value("Fr"))),
      std.json.JsonField("pitchUm", std.json.JsonValue.Number(budget.combined.value("Fp"))),
      std.json.JsonField("profileFormUm", std.json.JsonValue.Number(budget.combined.value("ffalpha"))),
      std.json.JsonField("additive", std.json.JsonValue.Bool(budget.additive)),
      std.json.JsonField("scope",
        std.json.JsonValue.Text("m1 z20 face2 coarse physical source budget; no ISO qualification"))
    ]))));
    println('Physical hobbing errors: $checks assertions passed');
  }
  static function knotParity():Void {
    final spec = GearSpec(1, 20, 2, Involute(20 * Math.PI / 180));
    final hob = HobDesign(ConjugateRack.of(spec.profile()),
      1,
      32,
      4);
    final ideal = IdealHobbingJob(spec, hob, 3000, 1.1, 0, 1);
    final inspection = GearInspection(spec,
      spec.pitchRadius());
    final knots = [1.0, 0.23, -1, 0.17, 0.23, 0.0, ideal.duration];
    final source = HobbingErrorSource.measuredSync("test runtime",
      t -> if (t < 0.17) t * 0.0001 else if (t < 0.23) 0.000017 - (t - 0.17) * 0.0002 else 0.000005,
      "piecewise linear measured residual with exact knots");
    final stock = materia.stock.ring.RingStock.fromGearBlank(spec, 0.6, 0.1, 0.2);
    stock.setThreads(4);
    final passes = ideal.schedule(stock.grid);
    final sweep = HobbingSweep(hob, -6, 6, 0.0001);
    var direct:GearMeasurement;
    {
      defer {
        sweep.dispose();
        stock.dispose();
      }
      for (pass in passes) sweep.cutPass(stock, t -> source.apply(t, ideal.axesAt(t)), pass, 0.0001 / 16, 0.001, knots);
      direct = GearMeasurement.fromRings(stock, spec, inspection);
    }
    final job = HobbingErrorJob({
      spec: spec,
      hob: hob,
      at: ideal.axesAt,
      passes: passes,
      sources: [source],
      wall: 0.6,
      radialStep: 0.1,
      axialStep: 0.2,
      firstTooth: -6,
      lastTooth: 6,
      tolerance: 0.0001,
      inspection: inspection,
      motionKnots: knots,
      threads: 4
    });
    final localized = job.run([source.id]);
    for (k in direct.values.keys()) {
      check(direct.value(k) == localized.value(k),
        'localized motion knots preserve $k exactly');
    }
    for (pair in [{a: direct.profiles, b: localized.profiles},
      {a: direct.helices, b: localized.helices}]) {
      for (i in 0...pair.a.length) {
        for (j in 0...pair.a[i].filtered
          .length) {
          if (pair.a[i].filtered[j] != pair.b[i].filtered[j]) throw "localized knots change a measured trace";
        }
      }
    }
    check(true, "localized unsorted/duplicate/outside knots preserve every profile and lead trace");
    println('Motion knot parity: $checks assertions passed');
  }
  static function crossParity():Void {
    final spec = GearSpec(1, 20, 2, Involute(20 * Math.PI / 180));
    final hob = HobDesign(ConjugateRack.of(spec.profile()),
      1,
      32,
      4);
    final motion = IdealHobbingJob(spec, hob, 3000, 1.1, 0, 1);
    final cfg = GearInspection(spec, spec.pitchRadius());
    final blank = materia.stock.ring.RingStock.fromGearBlank(spec, 0.6, 0.1, 0.2);
    final cross = InspectionRingStock.create(blank.grid,
      cfg);
    check(cross != null, "exact inspection cross exists for physical source fixture");
    if (cross == null) throw "Expected exact inspection cross";
    var rejected = false;
    try {
      cross.boundaries(0, 0);
    } catch (_:Exception) {
      rejected = true;
    }
    check(rejected, "uncomputed circles cannot be read as cut geometry");
    cross.dispose();
    final passes = motion.schedule(blank.grid);
    blank.dispose();
    final sources = [
      HobbingErrorSource.workEccentricity("mandrel", "mandrel", 0.004),
      HobbingErrorSource.hobRadial("arbor", 0.004),
      HobbingErrorSource.hobAxial("arbor", 0.004),
      HobbingErrorSource.profile("hob", 0.001, hob.axialPitch)
    ];
    final scenarios:Array<Array<String>> = [[], [for (source in sources) source.id]];
    for (enabled in scenarios) {
      final dense = HobbingErrorJob({
        spec: spec,
        hob: hob,
        at: motion.axesAt,
        passes: passes,
        sources: sources,
        wall: 0.6,
        radialStep: 0.1,
        axialStep: 0.2,
        firstTooth: -6,
        lastTooth: 6,
        tolerance: 0.000025,
        inspection: cfg,
        threads: 4
      }).run(enabled);
      final sparse = HobbingErrorJob({
        spec: spec,
        hob: hob,
        at: motion.axesAt,
        passes: passes,
        sources: sources,
        wall: 0.6,
        radialStep: 0.1,
        axialStep: 0.2,
        firstTooth: -6,
        lastTooth: 6,
        tolerance: 0.000025,
        inspection: cfg,
        threads: 4,
        inspectionCross: true
      }).run(enabled);
      for (k in dense.values.keys()) check(dense.value(k) == sparse.value(k), 'inspection cross preserves $k exactly');
      check(dense.overallGrade == sparse.overallGrade && dense.isoClass == sparse.isoClass,
        "same grading qualification");
      check(dense.warnings.join(";") == sparse.warnings.join(";"), "same coverage/filter warnings");
      for (pair in [{a: dense.profiles, b: sparse.profiles},
        {a: dense.helices, b: sparse.helices}]) {
        for (i in 0...pair.a.length) {
          for (j in 0...pair.a[i].filtered
            .length) {
            if (pair.a[i].filtered[j] != pair.b[i].filtered[j]) throw "inspection cross changes a measured trace";
          }
        }
      }
      for (pair in [
        {a: dense.thickness, b: sparse.thickness},
        {a: dense.radialMeasurements, b: sparse.radialMeasurements}
      ]) {
        for (i in 0...pair.a.length) {
          if (pair.a[i] != pair.b[i]) throw "inspection cross changes thickness or runout";
        }
      }
      check(true, "all profile/lead/thickness/runout traces identical, baseline and combined warped cutter");
    }
    println('Inspection cross parity: $checks assertions passed');
  }
  static function faceEnds():Void {
    final spec = GearSpec(1, 20, 2, Involute(20 * Math.PI / 180));
    final hob = HobDesign(ConjugateRack.of(spec.profile()),
      1,
      32,
      4);
    final motion = IdealHobbingJob(spec, hob, 3000, 1.1, 0, 1);
    final cfg = GearInspection(spec, spec.pitchRadius());
    final reports:Array<GearMeasurement> = [];
    final legacy:Array<GearMeasurement> = [];
    for (excess in [false, true]) {
      final interior = materia.stock.ring.RingStock.fromGearBlank(spec, 0.6, 0.1, 0.2);
      final covered = FaceEndpointStock(interior, [interior], interior.grid, spec.faceWidth);
      for (part in covered.stocks) part.setThreads(4);
      final positions = covered.axialPositions();
      check(positions[0] == 0 && positions[positions.length - 1] == 2, "face endpoints are exact measured planes");
      final sweep = HobbingSweep(hob, -6, 6, 0.000025);
      final passes = motion.schedule(interior.grid);
      function endMotion(t:Float):HobbingAxes {
        final a = motion.axesAt(t);
        return HobbingAxes(a.x + 0.02, a.y, a.z, a.a, a.b, a.c, a.offset);
      }
      defer {
        sweep.dispose();
        for (part in covered.stocks) part.dispose();
      }
      for (pass in passes) {
        if (excess) {
          sweep.cutPassMany(covered.stocks.slice(0, covered.stocks.length - 1), motion.axesAt, pass, 0.000025 / 16);
          sweep.cutPass(covered.stocks[covered.stocks.length - 1], endMotion, pass, 0.000025 / 16);
        } else {
          sweep.cutPassMany(covered.stocks, motion.axesAt, pass, 0.000025 / 16);
        }
      }
      legacy.push(GearMeasurement.fromRings(interior, spec, cfg));
      final report = GearMeasurement.fromRings(covered, spec, cfg);
      reports.push(report);
      check(!report.warnings.contains("Face endpoints not sampled; end excess material unchecked"),
        "real endpoint cuts resolve face coverage warning");
    }
    println('FACE_END_FIXTURE ' + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
      std.json.JsonField("baselineFbeta", std.json.JsonValue.Number(reports[0].value("Fbeta"))),
      std.json.JsonField("excessFbeta", std.json.JsonValue.Number(reports[1].value("Fbeta"))),
      std.json.JsonField("baselineForm", std.json.JsonValue.Number(reports[0].value("ffbeta"))),
      std.json.JsonField("excessForm", std.json.JsonValue.Number(reports[1].value("ffbeta")))
    ]))));
    _ = std.io.Stdio.stdout().flush();
    check(reports[1].value("Fbeta") > reports[0].value("Fbeta") + 0.25 * 20 * Math.sin(spec.form.pressureAngle()),
      "physical 20 um radial recession at one end exposes excess material in lead inspection");
    near(legacy[1].value("Fbeta"),
      legacy[0].value("Fbeta"),
      1e-12,
      "interior-only inspection misses the injected end-only excess");
    check(legacy[0].warnings.contains("Face endpoints not sampled; end excess material unchecked"),
      "legacy inset inspection retains its coverage warning");
    near(reports[1].value("Fp"),
      reports[0].value("Fp"),
      1e-12,
      "face-end excess leaves interior pitch measurement unchanged");
    near(reports[1].value("Falpha"),
      reports[0].value("Falpha"),
      1e-12,
      "face-end excess leaves interior profile measurement unchanged");
    final blank = materia.stock.ring.RingStock.fromGearBlank(spec, 0.6, 0.1, 0.2);
    final passes = motion.schedule(blank.grid);
    final cross = InspectionRingStock.create(blank.grid, cfg);
    if (cross == null) throw "exact radial strip for focused end check";
    final leadGrid = cross.stocks[1].grid;
    cross.dispose();
    blank.dispose();
    final focused = HobbingErrorJob({
      spec: spec,
      hob: hob,
      at: motion.axesAt,
      passes: passes,
      sources: [],
      wall: 0.6,
      radialStep: 0.1,
      axialStep: 0.2,
      firstTooth: -6,
      lastTooth: 6,
      tolerance: 0.000025,
      inspection: cfg,
      threads: 4,
      inspectionCross: false,
      faceEndpoints: true,
      stockGrid: leadGrid
    }).run([]);
    for (key in ["fp", "Fp", "Fr", "Fbeta", "ffbeta", "fHbeta"]) {
      near(focused.value(key),
        reports[0].value(key),
        1e-12,
        'focused lead/end domain preserves $key');
    }
    check(!focused.warnings.contains("Face endpoints not sampled; end excess material unchecked"),
      "focused domain has actual face-end coverage");
    final sparse = HobbingErrorJob({
      spec: spec,
      hob: hob,
      at: motion.axesAt,
      passes: passes,
      sources: [],
      wall: 0.6,
      radialStep: 0.1,
      axialStep: 0.2,
      firstTooth: -6,
      lastTooth: 6,
      tolerance: 0.000025,
      inspection: cfg,
      threads: 4,
      inspectionCross: true,
      faceEndpoints: true
    }).run([]);
    for (key in reports[0].values.keys()) {
      near(sparse.value(key),
        reports[0].value(key),
        1e-12,
        'sparse end planes preserve $key');
    }
    println('Face-end inspection: $checks assertions passed; baseline Fbeta=${reports[0].value("Fbeta")} um; end-excess Fbeta=${reports[1].value("Fbeta")} um');
  }
  static function multiConvergence():Void {
    final spec = GearSpec(1, 20, 2, Involute(20 * Math.PI / 180));
    final hob = HobDesign(ConjugateRack.of(spec.profile()),
      1,
      32,
      4);
    final a = materia.stock.ring.RingStock.annulus(materia.stock.ring.RingGrid(spec.pitchRadius() - 0.1,
      spec.pitchRadius() + 0.1,
      0.9,
      1.1,
      0.1,
      0.1));
    final b = materia.stock.ring.RingStock.annulus(a.grid);
    final dense = materia.stock.ring.RingStock.annulus(a.grid);
    a.setThreads(1);
    b.setThreads(4);
    dense.setThreads(4);
    final motion = IdealHobbingJob(spec,
      hob, 3000, 1.1, 0, 1);
    final passes = motion.schedule(a.grid);
    final sweep = HobbingSweep(hob,
      -6,
      6,
      0.00005);
    var comparisons = 0;
    var finished = 0;
    final one = sweep.cut(dense, motion.axesAt,
      passes);
    final many = sweep.cutMany([a, b], motion.axesAt, passes, 3, 0.001, event -> switch event {
      case Comparison(_, _, _, maxArcChangeMm, _, _, domains, _, _):
        comparisons++;
        check(domains.length == 2, "diagnostics cover every inspection domain");
        for (domain in domains) {
          check(domain.maxArcChangeMm <= maxArcChangeMm,
            "domain change bounded by reported maximum");
        }
      case Cut(_, completed, windows, _, _):
        if (completed == windows) finished++;
      case Start(_, _, _, _):
    });
    check(comparisons == many.refinement && finished == many.refinement + 1,
      "diagnostics cover every completed refinement");
    check(one.refinement == many.refinement && one.maxArcChange == many.maxArcChange,
      "shared-domain convergence matches existing dense sweep");
    for (part in [a, b]) {
      final comparison = part.compareStock(dense);
      for (v in comparison.leftover) {
        if (v != 0) throw "multi-domain stock differs";
      }
      for (v in comparison.gouge) {
        if (v != 0) throw "multi-domain stock differs";
      }
    }
    check(true, "one/four threads and shared poses preserve converged stock exactly");
    sweep.dispose();
    a.dispose();
    b.dispose();
    dense.dispose();
    println('Multi-domain convergence: $checks assertions passed');
  }
  public static function main():Void {
    if (std.process.Environment.arguments().contains("multi-convergence")) {
      multiConvergence();
      return;
    }
    if (std.process.Environment.arguments().contains("face-ends")) {
      faceEnds();
      return;
    }
    if (std.process.Environment.arguments().contains("cross-parity")) {
      crossParity();
      return;
    }
    if (std.process.Environment.arguments().contains("knot-parity")) {
      knotParity();
      return;
    }
    if (std.process.Environment.arguments().contains("physical-fine")) {
      physical(0.000025, 8);
      return;
    }
    if (std.process.Environment.arguments().contains("physical")) {
      physical();
      return;
    }
    final axis = HobbingAxes(46, 0, 4, 0, 0, 0);
    final e = 0.004;
    final mandrel = HobbingErrorSource.workEccentricity("mandrel", "mandrel", e);
    final p = mandrel.apply(0, axis).pose();
    near(p.get_translation(0), 46 - e, 1e-12, "work eccentricity uses work frame");
    final hob = HobbingErrorSource.hobRadial("arbor", 0.004);
    final a = hob.apply(0, axis).pose();
    final b = hob.apply(0, HobbingAxes(46, 0, 4, 0, Math.PI, 0)).pose();
    near(a.get_translation(0), 46 - 0.002, 1e-12, "radial hob offset first phase");
    near(b.get_translation(0), 46 + 0.002, 1e-12, "radial hob offset half turn");
    final c = hob.apply(0, HobbingAxes(46, 0, 4, 0, 2 * Math.PI, 0)).pose();
    near(c.get_translation(0), a.get_translation(0), 1e-12, "hob error repeats each B revolution");
    near(hob.apply(0, HobbingAxes(46, 0, 4, 0, Math.PI / 2, 0)).pose().get_translation(2),
      3.998,
      1e-12,
      "hob eccentricity rotates in its radial plane");
    final axial = HobbingErrorSource.hobAxial("arbor", 0.004);
    near(axial.apply(0, axis).pose().get_translation(1), -0.002, 1e-12, "axial hob error follows tool axis");
    final encoder = HobbingErrorSource.encoder("encoder", 0.001, 60);
    final q = HobbingAxes(46, 0, 4, 0, 0, Math.PI / 2);
    near(encoder.apply(0, q).c - q.c, -0.001 / 60, 1e-12, "encoder eccentricity first harmonic");
    final lag = HobbingErrorSource.latency("driver", 0.001, 1 / 200, t -> 100 * t, t -> 100, false);
    near(lag.apply(1, axis).c, -0.0005, 1e-12, "constant-speed latency phase offset");
    final predicted = HobbingErrorSource.latency("driver", 0.001, 1 / 200, t -> 100 * t, t -> 100, true);
    near(predicted.apply(1, axis).c, 0, 1e-12, "constant-speed latency prediction");
    final ramp = HobbingErrorSource.latency("driver", 0.001, 1 / 200, t -> 100 * t * t, t -> 200 * t, false);
    check(Math.abs(ramp.apply(1, axis).c - ramp.apply(0.5, axis).c) > 0.0004,
      "varying speed produces varying sync error");
    near(HobbingErrorSource.wall("blank", 1000, t -> 20).apply(0, axis).x - axis.x,
      0.02,
      1e-12,
      "wall recession uses supported stiffness");
    final ring = RingCompliance(30, 0.6, 8, 210000, 0, "unsupported diagnostic");
    final thick = RingCompliance(30, 1.2, 8, 210000, 0, "unsupported diagnostic");
    near(thick.stiffness / ring.stiffness, 8, 1e-12, "ring bending stiffness scales with wall cubed");
    final supported = RingCompliance(30, 0.6, 8, 210000, 1000, "explicit test support");
    check(supported.deflection(20) < ring.deflection(20), "mandrel support reduces ring deflection");
    near(supported.deflection(40), 2 * supported.deflection(20), 1e-12, "linear quasistatic force response");
    final shape = HobbingErrorSource.profile("hob", 0.001, 1);
    final warp = shape.warp;
    if (warp == null) throw "missing profile waveform";
    near(warp(Vec3(16, 0, 0.25)).x, 16.001, 1e-12, "profile warp modifies rake geometry before cutting");
    final toolSpec = GearSpec(1, 40, 4, Involute(20 * Math.PI / 180));
    final design = HobDesign(ConjugateRack.of(toolSpec.profile()),
      1,
      32,
      4);
    final nativeProfile = HobbingSweep(design, -2, 2, 0.00005, warp);
    nativeProfile.dispose();
    check(true, "profile-distorted rake regions accepted by native tool builder");
    near(HobbingErrorSource.measuredSync("driver", t -> 0.0002, "test measured samples").apply(0, axis).c,
      0.0002,
      1e-12,
      "measured runtime sync is injected without an ideal reconstruction");
    // Independent translated involutes test HB4's expected eccentricity signature.
    final spec = GearSpec(1, 40, 4, Involute(20 * Math.PI / 180));
    final profile = spec.profile();
    final control = profile.rootJoinRadius() + 0.01 * (profile.tipJoinRadius() - profile.rootJoinRadius());
    final inspection = GearInspection(spec, control, {profileCutoff: 0, helixCutoff: 0});
    final measured = GearMeasurement.fromRings(SyntheticGearRings(spec, control, e, 0, 0, 65, 65), spec, inspection);
    near(measured.value("Fr"), 2 * e * 1000, 0.1, "translated involutes Fr=2e");
    var cs = 0.0;
    var sn = 0.0;
    for (i in 0...spec.teeth) {
      final v = measured.cumulativePitch[0][i];
      cs += 2 * v * Math.cos(2 * Math.PI * i / spec.teeth) / spec.teeth;
      sn += 2 * v * Math.sin(2 * Math.PI * i / spec.teeth) / spec.teeth;
    }
    near(Math.sqrt(cs * cs + sn * sn),
      e * 1000 * spec.pitchRadius() / Involute.baseRadius(spec),
      0.02,
      "eccentric pitch first harmonic");
    final budget = ErrorBudget([
      BudgetSource(id: "mandrel", part: "mandrel", basis: "test eccentricity"),
      BudgetSource(id: "lead", part: "test support", basis: "test twist")
    ], ids -> {
      return GearMeasurement.fromRings(SyntheticGearRings(spec,
        control,
        ids.contains("mandrel") ? e : 0,
        0,
        ids.contains("lead") ? 2 : 0,
        65,
        65),
        spec,
        inspection);
    });
    check(budget.contributions.length == 2 && budget.additive, "small-error trace superposition within 25% + 0.1 um");
    check(budget.dominant.get("Fr") == "mandrel", "budget names dominant part");
    check(budget.report().contains("test eccentricity"), "report retains assumptions");
    final nonlinear = ErrorBudget([
      BudgetSource(id: "a", part: "fixture", basis: "test"),
      BudgetSource(id: "b", part: "fixture", basis: "test")
    ], ids -> {
      final twist = ids.length + (ids.length == 2 ? 3 : 0);
      return GearMeasurement.fromRings(SyntheticGearRings(spec, control, 0, 0, twist, 65, 65), spec, inspection);
    });
    check(!nonlinear.additive && nonlinear.warnings.length > 0,
      "budget flags nonlinear interaction rather than summing grades");
    final interpolated = HobbingMotion([
      HobbingKeyframe(0, axis),
      HobbingKeyframe(1, mandrel.apply(1, HobbingAxes(46, 0, 4, 0, 1, 0)))
    ]);
    near(interpolated.at(0.5).pose().get_translation(0),
      46 - e / 2,
      1e-12,
      "recorded pose offsets survive interpolation");
    println('Hobbing errors: $checks assertions passed');
  }
}
