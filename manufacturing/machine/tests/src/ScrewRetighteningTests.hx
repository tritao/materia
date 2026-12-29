import materia.process.screwdriving.TighteningModel;
import materia.process.screwdriving.TighteningModel.TighteningJoint;
import materia.process.screwdriving.TighteningProgram;
import materia.process.screwdriving.TighteningModel.TighteningInput;
import materia.robot.tool.ScrewdriverContract;

/** Final passes retain the actual engagement, rather than starting another empty thread. */
class ScrewRetighteningTests {
  static var count = 0;
  static function check(value:Bool, message:String):Void {
    count++;
    if (!value) throw message;
  }
  static function rejects(run:() -> Void):Void {
    var failed = false;
    try run() catch (_:Exception) failed = true;
    check(failed, "Invalid retained engagement must be refused");
  }
  static function input(angle:Float):TighteningInput return TighteningInput(screwPresent: true,
    vacuum: true,
    start: true,
    angle:,
    strokeMm: 5,
    radialErrorMm: 0,
    axialErrorMm: 0,
    axisAngle: 0,
    damagedLeadIn: false);
  static function withInput(s:TighteningInput, ?vacuum:Bool, ?start:Bool, ?strokeMm:Float,
      ?radialErrorMm:Float, ?axialErrorMm:Float,
      ?damagedLeadIn:Bool):TighteningInput return TighteningInput(screwPresent: s.screwPresent,
    vacuum: vacuum ?? s.vacuum,
    start: start ?? s.start,
    angle: s.angle,
    strokeMm: strokeMm ?? s.strokeMm,
    radialErrorMm: radialErrorMm ?? s.radialErrorMm,
    axialErrorMm: axialErrorMm ?? s.axialErrorMm,
    axisAngle: s.axisAngle,
    damagedLeadIn: damagedLeadIn ?? s.damagedLeadIn);
  static function withSettings(s:materia.process.screwdriving.SceneScrewDefinition.TighteningSettings,
      ?targetTorque:Float, ?minimumAngle:Float, ?maximumAngle:Float,
      ?maximumRunDownAngle:Float):materia.process.screwdriving.SceneScrewDefinition.TighteningSettings return {
        runDownSpeed: s.runDownSpeed,
        finalSpeed: s.finalSpeed,
        targetTorque: targetTorque ?? s.targetTorque,
        minimumAngle: minimumAngle ?? s.minimumAngle,
        maximumAngle: maximumAngle ?? s.maximumAngle,
        runDownTorqueLimit: s.runDownTorqueLimit,
        finalTorqueLimit: s.finalTorqueLimit,
        maximumRunDownAngle: maximumRunDownAngle ?? s.maximumRunDownAngle,
        minimumStroke: s.minimumStroke,
        maximumStroke: s.maximumStroke,
        targetTorqueSource: s.targetTorqueSource
      };
  static function withJoint(j:TighteningJoint, ?stiffnessNmPerRad:Float,
      ?stripTorque:Float):TighteningJoint return {
        leadMm: j.leadMm,
        runDownMm: j.runDownMm,
        leadInMm: j.leadInMm,
        maximumAxisAngle: j.maximumAxisAngle,
        springRate: j.springRate,
        prevailingTorque: j.prevailingTorque,
        stiffnessNmPerRad: stiffnessNmPerRad ?? j.stiffnessNmPerRad,
        stripTorque: stripTorque ?? j.stripTorque
      };
  static function snug():TighteningModel {
    // Explicit test qualification: 0.1 rad of elastic rotation, not catalog data.
    final settings = withSettings(ScrewdriverProcessTests.program().settings, 2.14, 0, 0.2);
    final model = TighteningModel(TighteningProgram(settings), ScrewdriverProcessTests.joint());
    final slipping = withInput(input(0.2), null, null, null, 1);
    model.step(slipping);
    for (i in 0...2000) {
      if (model.reading.result == ScrewdriverContract.NONE) {
        final sample = withInput(input(0.3 + i * 0.01), null, null, null, null, 0.2);
        model.step(sample);
      }
    }
    return model;
  }
  public static function run():Void {
    count = 0;
    final seated = snug();
    final original = seated.reading.angle;
    check(seated.reading.result == ScrewdriverContract.OK && Math.abs(seated.advanceMm - 1.8) < 1e-9,
      "Snug retains the measured contact travel, including slipping before engagement");
    final finalPass = seated.retighten(ScrewdriverProcessTests.program(), ScrewdriverProcessTests.joint());
    check(finalPass.reading.result == ScrewdriverContract.NONE && finalPass.reading.torqueNm == 2.14
      && finalPass.reading.angle == original && finalPass.advanceMm == seated.advanceMm,
      "Final starts with existing preload and cumulative angle, without inventing an OK");
    check(Math.abs(finalPass.advanceAtAngle(0.2 + 1.8 * Math.PI) - 0.9) < 1e-9 && finalPass.advanceAtAngle(0) == 0,
      "Full reversal preserves the original calibrated engagement and thread lead");
    seated.reset();
    check(finalPass.reading.angle == original && Math.abs(finalPass.advanceMm - 1.8) < 1e-9,
      "Resumed engagement owns independent state");
    final idle = withInput(input(original), false, false);
    final resting = finalPass.step(idle);
    check(resting.result == ScrewdriverContract.NONE && resting.torqueNm == 2.14 && resting.speed == 0,
      "Released preload remains intact until measured recontact and start");
    for (i in 0...100) {
      if (finalPass.reading.result == ScrewdriverContract.NONE) {
        finalPass.step(input(original + i * 0.01));
      }
    }
    check(finalPass.reading.result == ScrewdriverContract.OK && Math.abs(finalPass.reading.torqueNm - 9.9) < 1e-9
      && Math.abs(finalPass.reading.angle - original - 0.4) < 1e-9 && Math.abs(finalPass.advanceMm - 1.8) < 1e-9,
      "Final window stays relative to the original snug point and adds only missing elastic rotation");
    final misplaced = snug().retighten(ScrewdriverProcessTests.program(), ScrewdriverProcessTests.joint());
    var sample = withInput(input(misplaced.reading.angle), null, null, null, 1);
    check(misplaced.step(sample).result == ScrewdriverContract.NO_START, "Final requires actual aligned recontact");
    final uncompressed = snug().retighten(ScrewdriverProcessTests.program(), ScrewdriverProcessTests.joint());
    sample = withInput(input(uncompressed.reading.angle), null, null, 0);
    check(uncompressed.step(sample).result == ScrewdriverContract.NO_START, "Final rechecks measured feed force");
    final lost = snug().retighten(ScrewdriverProcessTests.program(), ScrewdriverProcessTests.joint());
    final retainedAngle = lost.reading.angle;
    sample = withInput(input(retainedAngle), false);
    check(lost.step(sample).result == ScrewdriverContract.SCREW_LOST && lost.reading.angle == retainedAngle,
      "Lost final-pass vacuum preserves the full angle needed for recovery");
    final window = withSettings(ScrewdriverProcessTests.program().settings, null, 0.55);
    final outside = snug().retighten(TighteningProgram(window), ScrewdriverProcessTests.joint());
    final from = outside.reading.angle;
    for (i in 0...100) {
      if (outside.reading.result == ScrewdriverContract.NONE) {
        outside.step(input(from + i * 0.01));
      }
    }
    check(outside.reading.result == ScrewdriverContract.ANGLE_OUT_OF_WINDOW,
      "Final checks its qualified window from original snug, not from recontact");
    final empty = TighteningModel(ScrewdriverProcessTests.program(), ScrewdriverProcessTests.joint());
    rejects(() -> {
      empty.retighten(ScrewdriverProcessTests.program(), ScrewdriverProcessTests.joint());
    });
    final retained = snug();
    final baseJoint = ScrewdriverProcessTests.joint();
    final changed = withJoint(baseJoint, baseJoint.stiffnessNmPerRad + 1);
    rejects(() -> {
      retained.retighten(ScrewdriverProcessTests.program(), changed);
    });
    final lower = withSettings(ScrewdriverProcessTests.program().settings, 2, 0);
    rejects(() -> {
      retained.retighten(TighteningProgram(lower), ScrewdriverProcessTests.joint());
    });
    final shortened = withSettings(ScrewdriverProcessTests.program().settings, null, null, null, 1);
    rejects(() -> {
      retained.retighten(TighteningProgram(shortened), ScrewdriverProcessTests.joint());
    });
    println('Screw retightening: $count checks passed');
    runHeadSeat();
  }
  static function runHeadSeat():Void {
    count = 0;
    final qualification = ScrewdriverProcessTests.program();
    final first = TighteningModel(TighteningProgram(qualification.settings, true),
      ScrewdriverProcessTests.joint());
    // Cross the seat and final thresholds in one sample: snug must still stop
    // at the calibrated seat without adding a fabricated elastic preload.
    final start = withInput(input(0), null, null, null, null, 0.2);
    first.step(start);
    final stopped = first.step(input(100));
    check(stopped.result == ScrewdriverContract.OK && Math.abs(first.advanceMm - 1.8) < 1e-9
      && Math.abs(stopped.angle - 1.8 * 2 * Math.PI) < 1e-9 && stopped.torqueNm == first.joint.prevailingTorque,
      "Snug stops at the measured head seat even when one sample crosses final thresholds");
    check(first.program.settings.targetTorque == qualification.settings.targetTorque
      && first.program.settings.minimumAngle == qualification.settings.minimumAngle,
      "Snug retains the final qualification rather than inventing a lower torque target");
    final finalPass = first.retighten(qualification, ScrewdriverProcessTests.joint());
    final finished = finalPass.step(input(100));
    final elastic =
      (qualification.settings.targetTorque - first.joint.prevailingTorque) / first.joint.stiffnessNmPerRad;
    check(finished.result == ScrewdriverContract.OK && finished.torqueNm == qualification.settings.targetTorque
      && Math.abs(finished.angle - stopped.angle - elastic) < 1e-9 && finalPass.advanceMm == first.advanceMm,
      "Final resumes the original head seat and applies the qualified elastic rotation once");
    rejects(() -> {
      first.retighten(TighteningProgram(qualification.settings, true),
        ScrewdriverProcessTests.joint());
    });
    final damaged = TighteningModel(TighteningProgram(qualification.settings, true),
      ScrewdriverProcessTests.joint());
    final bad = withInput(input(100), null, null, null, null, null, true);
    check(damaged.step(bad).result == ScrewdriverContract.CROSS_THREAD,
      "Snug still rejects a damaged lead-in before the seat");
    final limited = withSettings(ScrewdriverProcessTests.program().settings, null, null, null, 1);
    final tooLong = TighteningModel(TighteningProgram(limited, true), ScrewdriverProcessTests.joint());
    check(tooLong.step(input(100)).result == ScrewdriverContract.RUN_DOWN_TOO_LONG,
      "Snug retains the qualified run-down watchdog");
    final baseWeak = ScrewdriverProcessTests.joint();
    final weakJoint = withJoint(baseWeak, null, baseWeak.prevailingTorque);
    final weak = TighteningModel(TighteningProgram(qualification.settings, true), weakJoint);
    check(weak.step(input(100)).result == ScrewdriverContract.STRIPPED && weak.reading.torqueNm == 0,
      "A joint already at its strip threshold cannot become a successful head-seat stop");
    println('Screw head-seat stop: $count checks passed');
  }
}
