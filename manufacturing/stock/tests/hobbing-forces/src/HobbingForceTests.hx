import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.stock.hobbing.GashPass;
import materia.stock.hobbing.HobbingAxes;
import materia.stock.hobbing.HobbingSweep;
import materia.stock.hobbing.IdealHobbingJob;
import materia.stock.hobbing.forces.HobbingForceHistory;
import materia.stock.hobbing.forces.HobbingForceSample;
import materia.stock.hobbing.forces.HobbingForces;
import materia.stock.hobbing.forces.KienzleMaterial;
import materia.stock.ring.RingCut;
import materia.stock.ring.RingGrid;
import materia.stock.ring.RingStock;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
class HobbingForceTests {
  static var checks = 0;
  static function check(ok:Bool, label:String):Void {
    checks++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) < 1e-9 * Math.max(1, Math.abs(b)),
    label);
  static function forceThreads():Int {
    final raw = std.process.Environment.variable("HOBBER_FORCE_THREADS");
    final value = raw == null ? 4 : Int.parse(raw.trim()).unwrapOr(-1);
    if (value < 1 || value > 128) throw "HOBBER_FORCE_THREADS must be 1..128";
    return value;
  }
  static function forceTolerance():Float {
    final raw = std.process.Environment.variable("HOBBER_FORCE_TOLERANCE_MM");
    final value = raw == null ? 0.00005 : Float.parse(raw.trim()).unwrapOr(Float.NaN);
    if (!Math.isFinite(value) || value <= 0) throw "invalid force sweep tolerance";
    return value;
  }
  static function referenceSweep(full:Bool = false):Void {
    final spec = GearSpec(0.3, 200, 8, Involute(20 * Math.PI / 180));
    final hob = HobDesign(ConjugateRack.of(spec.profile()), 1, 32, 12);
    final cam = materia.cam.HobbingJob(spec, hob, 40);
    final path = cam.passes[0];
    final job = IdealHobbingJob(spec, hob, cam.rpm, full ? path.revolutions : 0.01, 0.5, full ? path.zStart : 4);
    final threads = forceThreads();
    final tolerance = forceTolerance();
    final stock = RingStock.fromGearBlank(spec, 0.6, 0.05, 1);
    stock.setThreads(threads);
    final sweep = HobbingSweep(hob, -10, 10, tolerance);
    final load = HobbingForces(stock, spec.pitchRadius(), spec.form.pressureAngle(), 1);
    final initial = RingStock.annulus(stock.grid);
    final history = HobbingForceHistory();
    final started = std.time.Clock.unixTime();
    defer {
      initial.dispose();
      load.dispose();
      sweep.dispose();
      stock.dispose();
    }
    final passes = job.schedule(stock.grid);
    for (pass in passes) {
      sweep.cutPass(stock, job.axesAt, pass, sweep.tolerance / 16);
      history.add(load.afterPass(pass, job.axesAt(pass.start), job.axesAt(pass.end), 16));
      if (full && load.passes % 100 == 0) {
        println('REFERENCE_PROGRESS ${load.passes}/${passes.length} windows; Fc_peak=${load.maxTangential} N; Fr_peak=${load.maxRadial} N');
        _ = std.io.Stdio.stdout().flush();
      }
    }
    near(load.volume,
      initial.compareStock(stock).leftoverVolume(), "gash chip volumes telescope to stock difference");
    check(load.volume > 0 && load.maxTangential > 0, "physical reference rake sweep gives nonzero loads");
    final stats = history.statistics(0, job.duration);
    near(stats.radialMeanN,
      load.energy / (cam.rpm * 2 * Math.PI / 60 * 0.016 * job.duration) * Math.tan(spec.form.pressureAngle()),
      "radial time integral agrees with chip energy at constant cutting speed");
    var historyPath = full ? std.process.Environment.variable("HOBBER_FORCE_HISTORY") : null;
    if (full
      && historyPath == null) {
      historyPath =
        "manufacturing/stock/tests/hobbing-forces/build/host/reference-force-passes.csv";
    }
    final statsJson = Object(JsonObject.of([
      JsonField("radialMeanN", Number(stats.radialMeanN)),
      JsonField("radialMinN", Number(stats.radialMinN)),
      JsonField("radialPeakN", Number(stats.radialPeakN)),
      JsonField("radialRangeN", Number(stats.radialRangeN)),
      JsonField("radialStdDevN", Number(stats.radialStdDevN)),
      JsonField("radialPeakDeviationFromMeanN", Number(stats.radialPeakDeviationFromMeanN)),
      JsonField("activeSeconds", Number(stats.activeSeconds)),
      JsonField("activeMeanRadialN", Number(stats.activeMeanRadialN)),
      JsonField("perPassRadialMinN", Number(stats.perPassRadialMinN)),
      JsonField("perPassRadialMaxN", Number(stats.perPassRadialMaxN)),
      JsonField("perPassRadialMaxStepN", Number(stats.perPassRadialMaxStepN)),
      JsonField("perPassRadialRmsStepN", Number(stats.perPassRadialRmsStepN)),
      JsonField("windows", Integer(Int64.ofInt(stats.windows))),
      JsonField("startSeconds", Number(stats.startSeconds)),
      JsonField("endSeconds", Number(stats.endSeconds)),
      JsonField("basis", Text(stats.basis))
    ]));
    final report = Object(JsonObject.of([
      JsonField("seconds", Number(job.duration)),
      JsonField("wallSeconds", Number(std.time.Clock.unixTime() - started)),
      JsonField("volumeMm3", Number(load.volume)),
      JsonField("forceN", Number(load.maxTangential)),
      JsonField("radialN", Number(load.maxRadial)),
      JsonField("energyJ", Number(load.energy)),
      JsonField("meanRadialN", Number(stats.radialMeanN)),
      JsonField("radialVariation", statsJson),
      JsonField("radialRangeBoundN", Number(stats.radialRangeN)),
      JsonField("meanBasis", Text(stats.basis)),
      JsonField("radialRangeBasis",
        Text("measured range of overlapping rectangular radial window means; see per-pass history, not instantaneous tooth peaks")),
      JsonField("forceComponents",
        Text("forceN=tangential; radialN and all deflection inputs=radial=Fc*tan(pressure angle)")),
      JsonField("moduleMm", Number(spec.module)),
      JsonField("teeth", Integer(Int64.ofInt(spec.teeth))),
      JsonField("faceWidthMm", Number(spec.faceWidth)),
      JsonField("gashes", Integer(Int64.ofInt(hob.gashes))),
      JsonField("tableRpm", Number(cam.tableRpm)),
      JsonField("feedMmPerWorkRevolution", Number(0.5)),
      JsonField("zStartMm", Number(job.zStart)),
      JsonField("zEndMm", Number(job.axesAt(job.duration).z)),
      JsonField("threads", Integer(Int64.ofInt(threads))),
      JsonField("sweepToleranceMm", Number(tolerance)),
      JsonField("pathToleranceMm", Number(tolerance / 16)),
      JsonField("radialStepMm", Number(0.05)),
      JsonField("axialStepMm", Number(1)),
      JsonField("historyCsv", historyPath == null ? Null : Text(historyPath)),
      JsonField("torqueNm", Number(load.maxHobTorque)),
      JsonField("tableTorqueBoundNm", Number(load.maxTableTorqueBound)),
      JsonField("powerW", Number(load.maxPower)),
      JsonField("windows", Integer(Int64.ofInt(load.passes))),
      JsonField("scope",
        Text(full ? "complete ideal HB8 reference feed stroke, coarse ring grid"
        : "short mid-face initial engagement; not a full reference cycle"))
    ]));
    final reportJson = Json.print(report);
    if (historyPath != null) {
      history.writeCsv(historyPath);
      std.fs.Files.writeText(historyPath + ".json", reportJson).unwrap();
    }
    println('REFERENCE_FORCE ' + reportJson);
    _ = std.io.Stdio.stdout().flush();
    if (full) {
      check(load.maxTangential >= 10 && load.maxTangential < 100,
        "full reference overlapping-window loads in tens of N");
      check(load.maxPower < 1500 * 0.8 && load.maxHobTorque < (1500 / (4000 * 2 * Math.PI / 60)) * 0.8,
        "full reference spindle 20% reserve");
    } else {
      check(load.maxPower > 1500 * 0.8 || load.maxHobTorque > (1500 / (4000 * 2 * Math.PI / 60)) * 0.8,
        "mid-face plunge correctly exposes overload");
    }
    check(load.peakActiveWindows < 32, "overlap accumulator bounded");
  }
  static function quickCut():Void {
    final spec = GearSpec(0.3, 40, 1, Involute(20 * Math.PI / 180));
    final hob = HobDesign(ConjugateRack.of(spec.profile()),
      1,
      32,
      4);
    final settings = materia.cam.HobbingSettings();
    settings.feedPerRevolution = 5;
    final cam = materia.cam.HobbingJob(spec, hob, 40, settings);
    final path = cam.passes[0];
    final motion = IdealHobbingJob(spec, hob, cam.rpm, path.revolutions, 5, path.zStart);
    final threads = forceThreads();
    final stock = RingStock.fromGearBlank(spec, 0.6, 0.075, 0.5);
    stock.setThreads(threads);
    final initial = RingStock.annulus(stock.grid);
    final sweep = HobbingSweep(hob, -10, 10, 0.0001);
    final loads = HobbingForces(stock, spec.pitchRadius(), spec.form.pressureAngle(), 1);
    {
      defer {
        loads.dispose();
        sweep.dispose();
        initial.dispose();
        stock.dispose();
      }
      for (pass in motion.schedule(stock.grid)) {
        sweep.cutPass(stock, motion.axesAt, pass, sweep.tolerance / 16);
        loads.afterPass(pass, motion.axesAt(pass.start), motion.axesAt(pass.end), 16);
      }
      println("QUICK_FORCE " + Json.print(Object(JsonObject.of([
        JsonField("cycleSeconds", Number(motion.duration)),
        JsonField("windows", Integer(Int64.ofInt(loads.passes))),
        JsonField("threads", Integer(Int64.ofInt(threads))),
        JsonField("sweepToleranceMm", Number(0.0001)),
        JsonField("pathToleranceMm", Number(0.0001 / 16)),
        JsonField("volumeMm3", Number(loads.volume)),
        JsonField("forceN", Number(loads.maxTangential)),
        JsonField("radialN", Number(loads.maxRadial)),
        JsonField("powerW", Number(loads.maxPower)),
        JsonField("hobTorqueNm", Number(loads.maxHobTorque)),
        JsonField("scope", Text("m0.3 z40 width1 coarse complete ideal cut, feed5; not reference acceptance"))
      ]))));
      check(loads.volume > 0 && Math.isFinite(loads.maxPower), "complete quick cut gives finite nonzero loads");
      near(loads.volume, initial.compareStock(stock).leftoverVolume(), "quick cut chip volume conservation");
      check(loads.maxPower < 1200 && loads.maxHobTorque < 1500 / (4000 * 2 * Math.PI / 60) * 0.8,
        "quick cut 20% spindle reserve");
    }
    println('Quick hobbing force cut: $checks checks passed');
  }
  public static function main():Void {
    if (std.process.Environment.arguments().contains("threads")) {
      ForceSpeedChecks.run(true);
      return;
    }
    if (std.process.Environment.arguments().contains("speed")) {
      ForceSpeedChecks.run();
      return;
    }
    if (std.process.Environment.arguments().contains("quick")) {
      quickCut();
      return;
    }
    if (std.process.Environment.arguments().contains("reference")) {
      referenceSweep(true);
      return;
    }
    final material = KienzleMaterial.referenceSteel();
    near(material.force(0, 1), 0, "air cut is zero");
    near(material.force(0.02, 1) / material.force(0.01, 1),
      Math.pow(2, 1 - material.mc),
      "feed exponent at fixed edge width/travel");
    final p = GashPass(0, 0, 0, 0.5, 1);
    final sample = HobbingForceSample(p, {
      volume: 0.1,
      travel: 10,
      radius: 16,
      workRadius: 30,
      edgeWidth: 1,
      pressureAngle: 20 * Math.PI / 180
    }, material);
    near(sample.chipArea, 0.01, "volume / travel");
    near(sample.power, sample.hobTorque * 10 / 16, "torque times omega");
    near(sample.radialForce, sample.tangentialForce * Math.tan(20 * Math.PI / 180), "separating force assumption");
    final history = HobbingForceHistory();
    history.add(sample);
    history.add(HobbingForceSample(GashPass(1, 1, 0.5, 1, 1.5), {
      volume: 0.1,
      travel: 10,
      radius: 16,
      workRadius: 30,
      edgeWidth: 1,
      pressureAngle: 20 * Math.PI / 180
    }, material));
    history.add(HobbingForceSample(GashPass(0, 2, 1.5, 1.75, 2), {
      volume: 0,
      travel: 10,
      radius: 16,
      workRadius: 30,
      edgeWidth: 1,
      pressureAngle: 20 * Math.PI / 180
    }, material));
    final stats = history.statistics(0, 2);
    final f = sample.radialForce;
    near(stats.radialMeanN, f, "overlapping radial window time mean");
    near(stats.radialStdDevN, f / Math.sqrt(2), "radial window time variance");
    near(stats.radialRangeN, 2 * f, "radial variation range excludes mean offset");
    near(stats.perPassRadialMaxStepN, f, "successive per-pass radial variation");
    near(stats.perPassRadialRmsStepN, f / Math.sqrt(2), "successive per-pass radial RMS step");
    near(stats.activeMeanRadialN, 4 * f / 3, "mean over engaged time is separate from whole-stroke mean");
    near(history.radialAt(0.75), 2 * f, "measured radial history lookup sums overlaps");
    near(history.radialAt(3), 0, "completed load history has zero radial force after the last window");
    check(sample.fits(1500, 1500 / (4000 * 2 * Math.PI / 60), 20), "assumed reference ratings with 20% reserve");
    check(!sample.fits(1, 1, 1), "overloaded rating fails");
    // Known ring-sector removal is independent of the cutter implementation.
    final stock = RingStock.annulus(RingGrid(29, 30, 0, 1, 1, 1));
    final observer = HobbingForces(stock, 30, 20 * Math.PI / 180, 1);
    {
      defer {
        observer.dispose();
        stock.dispose();
      }
      stock.cutRegion([RingCut(0, 0, 1, 0, 0.001, 0, 0)]);
      final a = HobbingAxes(46, 0, 0, 0, 0, 0);
      final b = HobbingAxes(46, 0, 0, 0, 0.625, 0);
      final measured = observer.afterPass(p, a, b, 16);
      near(measured.removedVolume, 29.5 * 0.001, "exact sector-volume removal");
      near(measured.tangentialForce, material.force(0.0295 / 10, 1), "actual removed intervals drive load");
      final air = observer.afterPass(GashPass(1, 1, 1, 1.5, 2), a, b, 16);
      near(air.power, 0, "repeated pass removes nothing");
      near(observer.volume, 0.0295, "volume counted once");
      stock.cutRegion([RingCut(0, 0, 1, 0.001, 0.001, 0, 2)]);
      final overlap1 = observer.afterPass(GashPass(0, 2, 2, 3, 4), a, b, 16);
      stock.cutRegion([RingCut(0, 0, 1, 0.002, 0.001, 1, 3)]);
      final overlap2 = observer.afterPass(GashPass(1, 3, 3, 4, 5), a, b, 16);
      near(observer.maxTangential, overlap1.tangentialForce + overlap2.tangentialForce, "overlapping gash means add");
      check(observer.peakActiveWindows == 2, "expired windows leave bounded active set");
      near(observer.energy, measured.energy + overlap1.energy + overlap2.energy, "chip energies add once");
    }
    referenceSweep();
    println('Hobbing forces: $checks assertions passed');
  }
}
