import materia.process.screwdriving.TighteningModel;
import materia.process.screwdriving.TighteningProgram;
import materia.process.screwdriving.TighteningModel.TighteningInput;
import materia.process.screwdriving.simulation.ClockedTighteningProcess;
import materia.robot.tool.ScrewdriverContract;

/** Pure Track A clocked tightening process tests without physics. */
class ClockedTighteningTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function rejects(action:() -> Void, message:String):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, message);
  }

  static function sample(mode:String, start:Bool = false, radialErrorMm:Float = 0.0,
      angle:Float = 0.0):TighteningInput return TighteningInput(screwPresent: true,
    vacuum: true,
    start:,
    angle:,
    strokeMm: mode == "unseated" ? 0.0 : 2.0,
    radialErrorMm:,
    axialErrorMm: 0,
    axisAngle: 0,
    damagedLeadIn: mode == "damaged");

  public static function run():Void {
    for (mode in ["nominal", "damaged", "angle", "stripped", "unseated"]) {
      final program = TighteningProgram({
        runDownSpeed: 10,
        finalSpeed: 1,
        targetTorque: 0.1,
        minimumAngle: 0,
        maximumAngle: mode == "angle" ? 0.01 : 2,
        runDownTorqueLimit: 0.05,
        finalTorqueLimit: 0.2,
        maximumRunDownAngle: 40,
        minimumStroke: 1,
        maximumStroke: 3
      });
      final joint = {
        leadMm: 1.0,
        runDownMm: 2.0,
        leadInMm: 0.1,
        maximumAxisAngle: 0.05,
        springRate: 1.0,
        prevailingTorque: 0.01,
        stiffnessNmPerRad: 1.0,
        stripTorque: mode == "stripped" ? 0.03 : 1.0
      };
      final model = TighteningModel(program, joint);
      var attached = 0;
      final process = ClockedTighteningProcess(model, 1, sample(mode), () -> attached++);
      rejects(() -> process.selectProgram(2), "Clocked process cannot change its engaged joint program");
      process.selectProgram(1);
      rejects(() -> process.reverse(true), "Clocked process refuses direct backout");
      rejects(() -> process.vacuum(false), "Clocked process cannot release before accepted completion");
      process.start(true);
      for (_ in 0...5000) {
        process.update(0.01);
        if (process.reading().result != ScrewdriverContract.NONE) break;
      }
      final expected = switch mode {
        case "nominal": ScrewdriverContract.OK;
        case "damaged": ScrewdriverContract.CROSS_THREAD;
        case "angle": ScrewdriverContract.ANGLE_OUT_OF_WINDOW;
        case "stripped": ScrewdriverContract.STRIPPED;
        case _: ScrewdriverContract.NO_START;
      };
      check(process.reading().result == expected,
        'Mode $mode returned ${process.reading().result}, expected $expected');
      check(process.elapsedSeconds > 0, "Clocked process tracks elapsed planning time");
      if (mode == "nominal") {
        rejects(() -> process.vacuum(false), "Process attachment requires drive stop before release");
        process.start(false);
        check(process.reading().speed == 0, "Modeled stop is immediate on the planning clock");
        process.vacuum(false);
        check(attached == 1 && !process.reading().vacuum, "Release commits attachment before reporting free socket");
        rejects(() -> process.start(true), "Released process cannot restart");
        rejects(() -> process.vacuum(true), "Released engagement cannot be reacquired");
      } else {
        process.start(false);
        rejects(() -> process.vacuum(false), "Process NOK must retain its screw");
        check(attached == 0 && process.reading().vacuum, "Faulted process must not attach or release");
        process.cancel();
        rejects(() -> process.update(0.01), "Cancelled continuation must refuse further ticks");
        rejects(() -> process.reading(), "Cancelled continuation must refuse reading");
      }
    }

    final program = TighteningProgram({
      runDownSpeed: 10,
      finalSpeed: 1,
      targetTorque: 0.1,
      minimumAngle: 0,
      maximumAngle: 2,
      runDownTorqueLimit: 0.05,
      finalTorqueLimit: 0.2,
      maximumRunDownAngle: 40,
      minimumStroke: 1,
      maximumStroke: 3
    });
    final joint = {
      leadMm: 1.0,
      runDownMm: 2.0,
      leadInMm: 0.1,
      maximumAxisAngle: 0.05,
      springRate: 1.0,
      prevailingTorque: 0.01,
      stiffnessNmPerRad: 1.0,
      stripTorque: 1.0
    };
    final badSample = sample("nominal", start: true);
    rejects(() -> ClockedTighteningProcess(TighteningModel(program, joint), 1, badSample, () -> {}),
      "Handoff requires a stopped engagement sample");
    final nanSample = sample("nominal", radialErrorMm: Math.NaN);
    rejects(() -> ClockedTighteningProcess(TighteningModel(program, joint), 1, nanSample, () -> {}),
      "Handoff rejects nonfinite geometry");
    final mismatchSample = sample("nominal", angle: 0.5);
    rejects(() -> ClockedTighteningProcess(TighteningModel(program, joint), 1, mismatchSample, () -> {}),
      "Handoff rejects mismatched model angle");

    println("Clocked tightening process: nominal attachment, faults, guards and cancellation passed.");
  }
}
