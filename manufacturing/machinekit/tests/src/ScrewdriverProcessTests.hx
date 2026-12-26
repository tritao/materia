import processkit.screwdriving.*;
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
  static function rejects(run:Void->Void):Void {
    var refused = false;
    try run() catch (_:Exception) refused = true;
    check(refused, "Invalid screwdriver input must be refused");
  }
  public static function program():TighteningProgram return new TighteningProgram({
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
  static function input(angle:Float):TighteningInput return new TighteningInput(screwPresent: true,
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
      ?damagedLeadIn:Bool):TighteningInput return new TighteningInput(screwPresent: screwPresent != null
    ? screwPresent : s.screwPresent,
    vacuum: vacuum != null ? vacuum : s.vacuum,
    start: start != null ? start : s.start,
    angle: angle != null ? angle : s.angle,
    strokeMm: strokeMm != null ? strokeMm : s.strokeMm,
    radialErrorMm: radialErrorMm != null ? radialErrorMm : s.radialErrorMm,
    axialErrorMm: axialErrorMm != null ? axialErrorMm : s.axialErrorMm,
    axisAngle: axisAngle != null ? axisAngle : s.axisAngle,
    damagedLeadIn: damagedLeadIn != null ? damagedLeadIn : s.damagedLeadIn);
  static function withJoint(j:TighteningJoint, ?prevailingTorque:Float, ?stiffnessNmPerRad:Float,
      ?stripTorque:Float, ?runDownMm:Float):TighteningJoint return {
        leadMm: j.leadMm,
        runDownMm: runDownMm != null ? runDownMm : j.runDownMm,
        leadInMm: j.leadInMm,
        maximumAxisAngle: j.maximumAxisAngle,
        springRate: j.springRate,
        prevailingTorque: prevailingTorque != null ? prevailingTorque : j.prevailingTorque,
        stiffnessNmPerRad: stiffnessNmPerRad != null ? stiffnessNmPerRad : j.stiffnessNmPerRad,
        stripTorque: stripTorque != null ? stripTorque : j.stripTorque
      };
  static function runToEnd(model:TighteningModel, sample:TighteningInput):ScrewdriverReading {
    var result = ScrewdriverSensor.idle();
    for (i in 0...4000) if (result.result == 0) {
      sample = withInput(sample, null, null, null, i * 0.01);
      result = model.step(sample);
    }
    return result;
  }
  public static function run():Void {
    ScrewControllerTests.run();
    ScrewFeederTests.run();
    BlowFeedTests.run();
    count = 0;
    var good = new TighteningModel(program(), joint());
    var ok = runToEnd(good, input(0));
    check(ok.result == ScrewdriverContract.OK && Math.abs(ok.torqueNm - 9.9) < 1e-9 && good.advanceMm == 2,
      "M6 steel reaches its published torque in the explicitly qualified half-radian window");
    check(Math.abs(ok.angle - 4 * Math.PI - 0.5) < 1e-9 && ok.speed == 0,
      "Final angle is measured from snug and the spindle stops at target");
    var sample = withInput(input(0), false);
    check(new TighteningModel(program(), joint()).step(sample).result == ScrewdriverContract.NO_SCREW, "No screw");
    sample = withInput(input(0), null, null, null, null, null, 1);
    var misaligned = new TighteningModel(program(), joint());
    check(runToEnd(misaligned, sample).result == ScrewdriverContract.NO_START && misaligned.advanceMm == 0,
      "Misaligned screw slips without advance");
    sample = withInput(input(0), null, null, null, null, null, null, 10);
    check(runToEnd(new TighteningModel(program(), joint()), sample).result == ScrewdriverContract.NO_START,
      "A tip outside the thread's axial lead-in cannot start");
    sample = withInput(input(0), null, null, null, null, null, null, null, 0.2);
    check(runToEnd(new TighteningModel(program(), joint()), sample).result == ScrewdriverContract.NO_START,
      "Tilted start");
    sample = withInput(input(0), null, null, null, null, 0.5);
    check(runToEnd(new TighteningModel(program(), joint()), sample).result == ScrewdriverContract.NO_START,
      "Insufficient spring force");
    sample = withInput(input(0), null, null, null, null, 16);
    check(runToEnd(new TighteningModel(program(), joint()), sample).result == ScrewdriverContract.NO_START,
      "Excess spring force");
    sample = withInput(input(0), null, null, null, null, null, null, null, null, true);
    var crossed = new TighteningModel(program(), joint());
    check(runToEnd(crossed, sample).result == ScrewdriverContract.CROSS_THREAD && crossed.advanceMm == 0,
      "Damaged lead-in raises torque before run-down");
    var strippedJoint = withJoint(joint(), null, null, 5);
    var stripped = runToEnd(new TighteningModel(program(), strippedJoint), input(0));
    check(stripped.result == ScrewdriverContract.STRIPPED && stripped.torqueNm == 0, "Stripping drops torque");
    var obstructed = withJoint(joint(), 2);
    check(runToEnd(new TighteningModel(program(), obstructed), input(0)).result
      == ScrewdriverContract.EARLY_HIGH_TORQUE,
      "Early high torque");
    var soft = withJoint(joint(), null, 5);
    check(runToEnd(new TighteningModel(program(), soft), input(0)).result == ScrewdriverContract.ANGLE_OUT_OF_WINDOW,
      "Soft joint exceeds angle window");
    var hard = withJoint(joint(), null, 50);
    check(runToEnd(new TighteningModel(program(), hard), input(0)).result == ScrewdriverContract.ANGLE_OUT_OF_WINDOW,
      "Hard joint reaches torque too early");
    var long = withJoint(joint(), null, null, null, 10);
    check(runToEnd(new TighteningModel(program(), long), input(0)).result == ScrewdriverContract.RUN_DOWN_TOO_LONG,
      "Run-down watchdog");
    var lost = new TighteningModel(program(), joint());
    lost.step(input(0));
    sample = withInput(input(1), null, false);
    var lostReading = lost.step(sample);
    check(lostReading.result == ScrewdriverContract.SCREW_LOST && lostReading.angle == 1 && lostReading.speed == 0,
      "Lost vacuum stops at the current measured spindle angle");
    for (offset in [-0.2, 0.2]) {
      var actualStart = new TighteningModel(program(), joint());
      var measured = withInput(input(0), null, null, null, null, null, null, offset);
      var seated = runToEnd(actualStart, measured);
      check(seated.result == ScrewdriverContract.OK && Math.abs(actualStart.advanceMm + offset - 2) < 1e-9,
        "Measured lead-in contact offset changes travel while retaining the CAD seat");
    }

    // Parts settled 0.05 mm proud stop the head early; the seat is where it bears, and the final angle counts from there.
    var proud = new TighteningModel(program(), joint());
    proud.step(input(0));
    var bearing = 2 * Math.PI * 1.95;
    proud.step(input(bearing));
    proud.bearAt(bearing);
    check(proud.step(input(bearing)).phase == ScrewdriverContract.SNUG && Math.abs(proud.advanceMm - 1.95) < 1e-9,
      "A head that bears within the lead-in of its nominal seat is snug where it bears");
    var proudResult = proud.step(input(bearing + 0.6));
    check(proudResult.result == ScrewdriverContract.OK && Math.abs(proudResult.angle - bearing - 0.5) < 1e-9
      && proudResult.torqueNm == 9.9,
      "The final angle and torque are measured from the seat the head found");
    var jammed = new TighteningModel(program(), joint());
    jammed.step(input(0));
    jammed.step(input(2 * Math.PI));
    jammed.bearAt(2 * Math.PI);
    check(jammed.reading.result == ScrewdriverContract.EARLY_HIGH_TORQUE && jammed.reading.torqueNm == 1
      && Math.abs(jammed.advanceMm - 1) < 1e-9,
      "A run-down stopped away from its seat is jammed, not seated");
    var unstarted = new TighteningModel(program(), joint());
    unstarted.bearAt(0);
    check(unstarted.reading.result == ScrewdriverContract.NONE && unstarted.advanceMm == 0,
      "A screw that has not engaged its thread cannot bear");

    var a = new TighteningModel(program(), joint()), b = new TighteningModel(program(), joint());
    var same = true;
    for (i in 0...1500) if (materia.project.CanonicalJson.write(a.step(input(i * 0.01)))
      != materia.project.CanonicalJson.write(b.step(input(i * 0.01)))) same = false;
    check(same, "Identical samples give identical traces");
    var boundary = new TighteningModel(program(), joint());
    boundary.step(input(0));
    var snug = boundary.step(input(4 * Math.PI));
    check(snug.phase == ScrewdriverContract.SNUG, "The head reaches its seat at the exact lead-derived angle");
    var coarse = new TighteningModel(program(), joint());
    coarse.step(input(0));
    check(coarse.step(input(20)).result == ScrewdriverContract.OK,
      "A coarse sample stops at target before a later strip threshold");
    var coarseLong = new TighteningModel(program(), long);
    coarseLong.step(input(0));
    var longResult = coarseLong.step(input(100));
    check(longResult.result == ScrewdriverContract.RUN_DOWN_TOO_LONG && longResult.angle == 30
      && coarseLong.advanceMm < 10,
      "A coarse sample cannot seat the screw beyond the run-down watchdog");
    var slipping = withInput(input(100), null, null, null, null, null, 1);
    check(new TighteningModel(program(), joint()).step(slipping).angle == 30,
      "Slipping stops at the programmed angle watchdog");
    var damaged = withInput(input(100), null, null, null, null, null, null, null, null, true);
    var crossResult = new TighteningModel(program(), joint()).step(damaged);
    check(crossResult.result == ScrewdriverContract.CROSS_THREAD && crossResult.torqueNm == 1 && crossResult.angle < 30,
      "A coarse damaged-lead sample stops at its first phase torque limit");
    var weakLead = withJoint(joint(), null, 0.0001);
    check(runToEnd(new TighteningModel(program(), weakLead), damaged).result == ScrewdriverContract.NO_START,
      "A blocked lead-in with little torque rise still has a bounded start watchdog");
    check(ScrewdriverSensor.valid(ScrewdriverSensor.values(ok)), "Valid sensor frame");
    var invalid = ScrewdriverSensor.values(ok);
    invalid[4] = 0.5;
    check(!ScrewdriverSensor.valid(invalid), "Fractional phase refused");
    invalid = ScrewdriverSensor.values(ok);
    invalid[0] = Math.NaN;
    check(!ScrewdriverSensor.valid(invalid), "Nonfinite sensor frame refused");
    rejects(() -> {
      var s = program().settings;
      new TighteningProgram({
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
    var cell = new ScrewdrivingCell();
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
    var fastening = cell.work.fastenings().require()[0];
    var qualified = new machinekit.screwdriving.Fastening(fastening.screw,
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
    var noAngle = new machinekit.screwdriving.Fastening(fastening.screw,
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
    var noTarget = new machinekit.screwdriving.Fastening(fastening.screw,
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
    for (torque in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) rejects(() -> {
      machinekit.screwdriving.Fastening.copyTorqueTarget({
        torqueNm: torque,
        source: "test:invalid-target"
      });
    });
    rejects(() -> {
      machinekit.screwdriving.Fastening.copyTorqueTarget({torqueNm: 2.5, source: "  "});
    });
    var derived = machinekit.process.screwdriving.TighteningPrograms.fromFastening(qualified,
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
