import processkit.screwdriving.ScrewdriverReading;
import processkit.screwdriving.ScrewdriverSensor;
import processkit.screwdriving.TighteningModel;
import processkit.screwdriving.TighteningProgram;
import processkit.screwdriving.TighteningModel.TighteningInput;
import processkit.screwdriving.TighteningModel.TighteningJoint;
import robotkit.tool.ScrewdriverContract;
import machinekit.standard.SocketHeadCapScrew;

/** Explicit test qualification, never a production program inferred from the torque catalog. */
class ScrewdriverProcessTests {
  static var count = 0;
  static function check(value:Bool, message:String):Void {
    count++;
    if (!value) throw message;
  }
  static function rejects(run:() -> Void):Void {
    var refused = false;
    try run() catch (_:Exception) refused = true;
    check(refused, "Invalid screwdriver input must be refused");
  }
  public static function program():TighteningProgram return TighteningProgram({
    runDownSpeed: 20,
    finalSpeed: 2,
    targetTorque: SocketHeadCapScrew.metric("M6", 20, Steel88).tightening().torqueNm,
    minimumAngle: 0.4,
    maximumAngle: 0.6,
    runDownTorqueLimit: 1,
    finalTorqueLimit: 12,
    maximumRunDownAngle: 30,
    minimumStroke: 1,
    maximumStroke: 15
  });
  public static function joint():TighteningJoint return {
    leadMm: 1,
    runDownMm: 2,
    leadInMm: 0.5,
    maximumAxisAngle: 0.1,
    springRate: 2,
    prevailingTorque: 0.2,
    stiffnessNmPerRad: 19.4,
    stripTorque: 20
  };
  static function input(angle:Float):TighteningInput return TighteningInput(screwPresent: true,
    vacuum: true,
    start: true,
    angle:,
    strokeMm: 5,
    radialErrorMm: 0,
    axialErrorMm: 0,
    axisAngle: 0,
    damagedLeadIn: false);
  static function withInput(s:TighteningInput, ?screwPresent:Bool, ?vacuum:Bool, ?start:Bool, ?angle:Float,
      ?strokeMm:Float, ?radialErrorMm:Float, ?axialErrorMm:Float, ?axisAngle:Float,
      ?damagedLeadIn:Bool):TighteningInput return TighteningInput(screwPresent: screwPresent ?? s.screwPresent,
    vacuum: vacuum ?? s.vacuum,
    start: start ?? s.start,
    angle: angle ?? s.angle,
    strokeMm: strokeMm ?? s.strokeMm,
    radialErrorMm: radialErrorMm ?? s.radialErrorMm,
    axialErrorMm: axialErrorMm ?? s.axialErrorMm,
    axisAngle: axisAngle ?? s.axisAngle,
    damagedLeadIn: damagedLeadIn ?? s.damagedLeadIn);
  static function withJoint(j:TighteningJoint, ?prevailingTorque:Float, ?stiffnessNmPerRad:Float,
      ?stripTorque:Float, ?runDownMm:Float):TighteningJoint return {
        leadMm: j.leadMm,
        runDownMm: runDownMm ?? j.runDownMm,
        leadInMm: j.leadInMm,
        maximumAxisAngle: j.maximumAxisAngle,
        springRate: j.springRate,
        prevailingTorque: prevailingTorque ?? j.prevailingTorque,
        stiffnessNmPerRad: stiffnessNmPerRad ?? j.stiffnessNmPerRad,
        stripTorque: stripTorque ?? j.stripTorque
      };
  static function runToEnd(model:TighteningModel, sample:TighteningInput):ScrewdriverReading {
    var result = ScrewdriverSensor.idle();
    for (i in 0...4000) {
      if (result.result == 0) {
        sample = withInput(sample, null, null, null, i * 0.01);
        result = model.step(sample);
      }
    }
    return result;
  }
  public static function run():Void {
    ScrewControllerTests.run();
    ScrewFeederTests.run();
    BlowFeedTests.run();
    count = 0;
    final good = TighteningModel(program(), joint());
    final ok = runToEnd(good, input(0));
    check(ok.result == ScrewdriverContract.OK && Math.abs(ok.torqueNm - 9.9) < 1e-9 && good.advanceMm == 2,
      "M6 steel reaches its published torque in the explicitly qualified half-radian window");
    check(Math.abs(ok.angle - 4 * Math.PI - 0.5) < 1e-9 && ok.speed == 0,
      "Final angle is measured from snug and the spindle stops at target");
    var sample = withInput(input(0), false);
    check(TighteningModel(program(), joint()).step(sample).result == ScrewdriverContract.NO_SCREW, "No screw");
    sample = withInput(input(0), null, null, null, null, null, 1);
    final misaligned = TighteningModel(program(), joint());
    check(runToEnd(misaligned, sample).result == ScrewdriverContract.NO_START && misaligned.advanceMm == 0,
      "Misaligned screw slips without advance");
    sample = withInput(input(0), null, null, null, null, null, null, 10);
    check(runToEnd(TighteningModel(program(), joint()), sample).result == ScrewdriverContract.NO_START,
      "A tip outside the thread's axial lead-in cannot start");
    sample = withInput(input(0), null, null, null, null, null, null, null, 0.2);
    check(runToEnd(TighteningModel(program(), joint()), sample).result == ScrewdriverContract.NO_START,
      "Tilted start");
    sample = withInput(input(0), null, null, null, null, 0.5);
    check(runToEnd(TighteningModel(program(), joint()), sample).result == ScrewdriverContract.NO_START,
      "Insufficient spring force");
    sample = withInput(input(0), null, null, null, null, 16);
    check(runToEnd(TighteningModel(program(), joint()), sample).result == ScrewdriverContract.NO_START,
      "Excess spring force");
    sample = withInput(input(0), null, null, null, null, null, null, null, null, true);
    final crossed = TighteningModel(program(), joint());
    check(runToEnd(crossed, sample).result == ScrewdriverContract.CROSS_THREAD && crossed.advanceMm == 0,
      "Damaged lead-in raises torque before run-down");
    final strippedJoint = withJoint(joint(), null, null, 5);
    final stripped = runToEnd(TighteningModel(program(), strippedJoint), input(0));
    check(stripped.result == ScrewdriverContract.STRIPPED && stripped.torqueNm == 0, "Stripping drops torque");
    final obstructed = withJoint(joint(), 2);
    check(runToEnd(TighteningModel(program(), obstructed), input(0)).result
      == ScrewdriverContract.EARLY_HIGH_TORQUE,
      "Early high torque");
    final soft = withJoint(joint(), null, 5);
    check(runToEnd(TighteningModel(program(), soft), input(0)).result == ScrewdriverContract.ANGLE_OUT_OF_WINDOW,
      "Soft joint exceeds angle window");
    final hard = withJoint(joint(), null, 50);
    check(runToEnd(TighteningModel(program(), hard), input(0)).result == ScrewdriverContract.ANGLE_OUT_OF_WINDOW,
      "Hard joint reaches torque too early");
    final long = withJoint(joint(), null, null, null, 10);
    check(runToEnd(TighteningModel(program(), long), input(0)).result == ScrewdriverContract.RUN_DOWN_TOO_LONG,
      "Run-down watchdog");
    final lost = TighteningModel(program(), joint());
    lost.step(input(0));
    sample = withInput(input(1), null, false);
    final lostReading = lost.step(sample);
    check(lostReading.result == ScrewdriverContract.SCREW_LOST && lostReading.angle == 1 && lostReading.speed == 0,
      "Lost vacuum stops at the current measured spindle angle");
    for (offset in [-0.2, 0.2]) {
      final actualStart = TighteningModel(program(), joint());
      final measured = withInput(input(0), null, null, null, null, null, null, offset);
      final seated = runToEnd(actualStart, measured);
      check(seated.result == ScrewdriverContract.OK && Math.abs(actualStart.advanceMm + offset - 2) < 1e-9,
        "Measured lead-in contact offset changes travel while retaining the CAD seat");
    }

    // Parts settled 0.05 mm proud stop the head early; the seat is where it bears, and the final angle counts from there.
    final proud = TighteningModel(program(), joint());
    proud.step(input(0));
    final bearing = 2 * Math.PI * 1.95;
    proud.step(input(bearing));
    proud.bearAt(bearing);
    check(proud.step(input(bearing)).phase == ScrewdriverContract.SNUG && Math.abs(proud.advanceMm - 1.95) < 1e-9,
      "A head that bears within the lead-in of its nominal seat is snug where it bears");
    final proudResult = proud.step(input(bearing + 0.6));
    check(proudResult.result == ScrewdriverContract.OK && Math.abs(proudResult.angle - bearing - 0.5) < 1e-9
      && proudResult.torqueNm == 9.9,
      "The final angle and torque are measured from the seat the head found");
    final jammed = TighteningModel(program(), joint());
    jammed.step(input(0));
    jammed.step(input(2 * Math.PI));
    jammed.bearAt(2 * Math.PI);
    check(jammed.reading.result == ScrewdriverContract.EARLY_HIGH_TORQUE && jammed.reading.torqueNm == 1
      && Math.abs(jammed.advanceMm - 1) < 1e-9,
      "A run-down stopped away from its seat is jammed, not seated");
    final unstarted = TighteningModel(program(), joint());
    unstarted.bearAt(0);
    check(unstarted.reading.result == ScrewdriverContract.NONE && unstarted.advanceMm == 0,
      "A screw that has not engaged its thread cannot bear");

    final a = TighteningModel(program(), joint());
    final b = TighteningModel(program(), joint());
    var same = true;
    for (i in 0...1500) {
      if (materia.project.CanonicalJson.write(a.step(input(i * 0.01)))
        != materia.project.CanonicalJson.write(b.step(input(i * 0.01)))) {
        same = false;
      }
    }
    check(same, "Identical samples give identical traces");
    final boundary = TighteningModel(program(), joint());
    boundary.step(input(0));
    final snug = boundary.step(input(4 * Math.PI));
    check(snug.phase == ScrewdriverContract.SNUG, "The head reaches its seat at the exact lead-derived angle");
    final coarse = TighteningModel(program(), joint());
    coarse.step(input(0));
    check(coarse.step(input(20)).result == ScrewdriverContract.OK,
      "A coarse sample stops at target before a later strip threshold");
    final coarseLong = TighteningModel(program(), long);
    coarseLong.step(input(0));
    final longResult = coarseLong.step(input(100));
    check(longResult.result == ScrewdriverContract.RUN_DOWN_TOO_LONG && longResult.angle == 30
      && coarseLong.advanceMm < 10,
      "A coarse sample cannot seat the screw beyond the run-down watchdog");
    final slipping = withInput(input(100), null, null, null, null, null, 1);
    check(TighteningModel(program(), joint()).step(slipping).angle == 30,
      "Slipping stops at the programmed angle watchdog");
    final damaged = withInput(input(100), null, null, null, null, null, null, null, null, true);
    final crossResult = TighteningModel(program(), joint()).step(damaged);
    check(crossResult.result == ScrewdriverContract.CROSS_THREAD && crossResult.torqueNm == 1 && crossResult.angle < 30,
      "A coarse damaged-lead sample stops at its first phase torque limit");
    final weakLead = withJoint(joint(), null, 0.0001);
    check(runToEnd(TighteningModel(program(), weakLead), damaged).result == ScrewdriverContract.NO_START,
      "A blocked lead-in with little torque rise still has a bounded start watchdog");
    check(ScrewdriverSensor.valid(ScrewdriverSensor.values(ok)), "Valid sensor frame");
    var invalid = ScrewdriverSensor.values(ok);
    invalid[4] = 0.5;
    check(!ScrewdriverSensor.valid(invalid), "Fractional phase refused");
    invalid = ScrewdriverSensor.values(ok);
    invalid[0] = Math.NaN;
    check(!ScrewdriverSensor.valid(invalid), "Nonfinite sensor frame refused");
    rejects(() -> {
      final s = program().settings;
      TighteningProgram({
        runDownSpeed: s.runDownSpeed,
        finalSpeed: s.finalSpeed,
        targetTorque: s.targetTorque,
        minimumAngle: s.minimumAngle,
        maximumAngle: s.maximumAngle,
        runDownTorqueLimit: s.runDownTorqueLimit,
        finalTorqueLimit: s.finalTorqueLimit,
        maximumRunDownAngle: s.maximumRunDownAngle,
        minimumStroke: s.minimumStroke,
        maximumStroke: 0,
        targetTorqueSource: s.targetTorqueSource
      });
    });
    final cell = machinekit.testing.ScrewdrivingCellFixture();
    rejects(() -> {
      machinekit.process.screwdriving.TighteningPrograms.fromFastening(cell.work.fastenings().require()[0],
        {
          runDownSpeed: 20,
          finalSpeed: 2,
          runDownTorqueLimit: 1,
          finalTorqueLimit: 20,
          maximumRunDownAngle: 30,
          minimumStroke: 1,
          maximumStroke: 15
        });
    });
    final fastening = cell.work.fastenings().require()[0];
    final qualified = machinekit.screwdriving.Fastening(fastening.screw,
      fastening.clamped,
      fastening.threaded,
      fastening.frame,
      fastening.tip,
      fastening.engagementLength,
      fastening.minimumEngagement,
      fastening.thread,
      fastening.tightening,
      {minimum: 0.4, maximum: 0.6},
      {torqueNm: 2.5, source: "test:joint-target"});
    final noAngle = machinekit.screwdriving.Fastening(fastening.screw,
      fastening.clamped,
      fastening.threaded,
      fastening.frame,
      fastening.tip,
      fastening.engagementLength,
      fastening.minimumEngagement,
      fastening.thread,
      fastening.tightening,
      null,
      {torqueNm: 2.5, source: "test:joint-target"});
    rejects(() -> {
      machinekit.process.screwdriving.TighteningPrograms.fromFastening(noAngle,
        {
          runDownSpeed: 20,
          finalSpeed: 2,
          runDownTorqueLimit: 1,
          finalTorqueLimit: 20,
          maximumRunDownAngle: 30,
          minimumStroke: 1,
          maximumStroke: 15
        });
    });
    final noTarget = machinekit.screwdriving.Fastening(fastening.screw,
      fastening.clamped,
      fastening.threaded,
      fastening.frame,
      fastening.tip,
      fastening.engagementLength,
      fastening.minimumEngagement,
      fastening.thread,
      fastening.tightening,
      {minimum: 0.4, maximum: 0.6});
    rejects(() -> {
      machinekit.process.screwdriving.TighteningPrograms.fromFastening(noTarget,
        {
          runDownSpeed: 20,
          finalSpeed: 2,
          runDownTorqueLimit: 1,
          finalTorqueLimit: 20,
          maximumRunDownAngle: 30,
          minimumStroke: 1,
          maximumStroke: 15
        });
    });
    for (torque in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      rejects(() -> {
        machinekit.screwdriving.Fastening.copyTorqueTarget({
          torqueNm: torque,
          source: "test:invalid-target"
        });
      });
    }
    rejects(() -> {
      machinekit.screwdriving.Fastening.copyTorqueTarget({torqueNm: 2.5, source: "  "});
    });
    final derived = machinekit.process.screwdriving.TighteningPrograms.fromFastening(qualified,
      {
        runDownSpeed: 20,
        finalSpeed: 2,
        runDownTorqueLimit: 1,
        finalTorqueLimit: 20,
        maximumRunDownAngle: 30,
        minimumStroke: 1,
        maximumStroke: 15
      });
    check(derived.settings.targetTorque == 2.5 && derived.settings.targetTorqueSource == "test:joint-target"
      && derived.settings.targetTorque != fastening.tightening.torqueNm && derived.settings.minimumAngle == 0.4,
      "Program uses the authored joint target and its source, independently of catalog torque");
    check(good.advanceAtAngle(4 * Math.PI + 0.25) == 2 && Math.abs(good.advanceAtAngle(2 * Math.PI) - 1) < 1e-9,
      "Reverse unloads the elastic angle before backing the screw out by its lead");
    println('Screwdriver process: $count checks passed');
    ScrewRetighteningTests.run();
    ScrewFinalPassTests.run();
  }
}
