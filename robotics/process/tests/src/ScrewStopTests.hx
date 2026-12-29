import materia.process.screwdriving.ScrewPlan;
import materia.process.screwdriving.ScrewdriverOutputs;
import materia.process.screwdriving.ScrewdriverReading;
import materia.process.screwdriving.ScrewdrivingMotion;
import materia.process.screwdriving.ScrewdrivingRunner;
import materia.process.screwdriving.TighteningProgram;
import materia.robot.tool.ScrewdriverContract;
import materia.spatial.Transform3;

private class StopMotion implements ScrewdrivingMotion {
  public var moves = 0;

  public function new() {}

  public function move(target:Transform3, contact:Bool):Void {
    moves++;
  }

  public function update(dt:Float):Void {}

  public function completed():Bool return true;

  public function failure():Null<String> return null;

  public function synchronize():Void {}

  public function stop():Void {}

  public function stopped():Bool return true;

  public function resetAfterSafety():Void {}

  public function abort():Void {}
}

private class StopOutputs implements ScrewdriverOutputs {
  public var driving = false;
  public var reversing = false;
  public var held = false;

  public function new() {}

  public function selectProgram(slot:Int):Void {}

  public function start(on:Bool):Void driving = on;

  public function reverse(on:Bool):Void reversing = on;

  public function vacuum(on:Bool):Void held = on;

  public function reading(result:Int = 0, speed:Float = 0,
      angle:Float = 1):ScrewdriverReading return ScrewdriverReading(torqueNm: 0.1,
    angle:,
    speed:,
    strokeMm: 2,
    phase: ScrewdriverContract.RUN_DOWN,
    result:,
    vacuum: held);
}

/** Owner acknowledgement supplements speed; this fixture contains no physics. */
class ScrewStopTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function plan():ScrewPlan return ScrewPlan({
    fastening: "connection",
    slot: 1,
    program: TighteningProgram({
      runDownSpeed: 2,
      finalSpeed: 1,
      targetTorque: 0.1,
      minimumAngle: 0,
      maximumAngle: 2,
      runDownTorqueLimit: 0.05,
      finalTorqueLimit: 0.2,
      maximumRunDownAngle: 20,
      minimumStroke: 1,
      maximumStroke: 3
    }),
    pickup: Transform3.identity(),
    entry: Transform3.identity(),
    leadMm: 1,
    runDownMm: 2
  });

  static function started(runner:ScrewdrivingRunner, outputs:StopOutputs):Void {
    runner.run(plan());
    for (_ in 0...20) {
      if (outputs.driving) break;
      runner.update(0.01, outputs.reading());
    }
    check(outputs.driving && outputs.held, "Stop fixture must reach actual runner driving phase");
  }

  public static function run():Void {
    for (outcome in [ScrewdriverContract.OK, ScrewdriverContract.EARLY_HIGH_TORQUE]) {
      var acknowledged = false;
      final motion = StopMotion();
      final outputs = StopOutputs();
      final runner = ScrewdrivingRunner(motion, outputs, () -> true, null, () -> acknowledged);
      started(runner, outputs);
      runner.update(0.01, outputs.reading(outcome));
      for (_ in 0...40) runner.update(0.01, outputs.reading(outcome));
      check(runner.running() && runner.failure() == null && outputs.held && !outputs.driving,
        "Measured rest cannot release a screw or finish failure before its owner's stop acknowledgement");
      acknowledged = true;
      runner.update(0.01, outputs.reading(outcome, 0.1));
      check(runner.running() && outputs.held, "Acknowledgement cannot replace measured spindle rest");
      runner.update(0.01, outputs.reading(outcome));
      if (outcome == ScrewdriverContract.OK) {
        check(!outputs.held, "Acknowledged rest permits successful socket release");
        runner.update(0.01, outputs.reading(outcome));
        runner.update(0.01, outputs.reading(outcome));
        check(runner.completed(), "Acknowledged successful drive may complete its existing retreat");
      } else {
        check(!runner.running() && runner.failure() != null && outputs.held,
          "Acknowledged NOK retains the screw and original failure");
        acknowledged = false;
        runner.recover(Transform3.identity());
        for (_ in 0...30) runner.update(0.01, outputs.reading(outcome));
        check(!outputs.driving && !outputs.reversing,
          "Recovery must wait for a renewed stop acknowledgement before reversal");
        acknowledged = true;
        runner.update(0.01, outputs.reading(outcome));
        check(outputs.driving && outputs.reversing, "Acknowledged recovery permits the existing backout owner");
        acknowledged = false;
        runner.update(0.01, outputs.reading(outcome, 0, 0));
        final moves = motion.moves;
        for (_ in 0...30) runner.update(0.01, outputs.reading(outcome, 0, 0));
        check(motion.moves == moves && !outputs.driving,
          "Reverse stop cannot withdraw while acknowledgement is absent");
        acknowledged = true;
        runner.update(0.01, outputs.reading(outcome, 0, 0));
        check(motion.moves > moves, "Acknowledged reversed rest permits recovery withdrawal");
      }
    }
    final blockedOutputs = StopOutputs();
    final blocked = ScrewdrivingRunner(StopMotion(), blockedOutputs, () -> true, null, () -> false);
    started(blocked, blockedOutputs);
    blocked.update(0.01, blockedOutputs.reading(ScrewdriverContract.OK));
    for (_ in 0...220) blocked.update(0.01, blockedOutputs.reading(ScrewdriverContract.OK));
    final timeout = blocked.failure();
    check(!blocked.completed() && timeout != null && timeout.contains("stop was not confirmed")
      && blockedOutputs.held,
      "Missing acknowledgement must reach a bounded stop-confirmation fault without releasing the screw");
    var transportAcknowledged = false;
    final transportOutputs = StopOutputs();
    final transport = ScrewdrivingRunner(StopMotion(), transportOutputs, () -> true, null,
      () -> transportAcknowledged);
    transport.run(plan());
    for (_ in 0...3) transport.update(0.01, transportOutputs.reading());
    transportOutputs.held = false;
    transport.update(0.01, transportOutputs.reading());
    for (_ in 0...30) transport.update(0.01, transportOutputs.reading());
    check(transport.running() && transport.failure() == null,
      "Transport-loss arm rest cannot replace owner drive-stop acknowledgement");
    transportAcknowledged = true;
    transport.update(0.01, transportOutputs.reading());
    check(transport.failure() != null && !transport.running(),
      "Acknowledged transport loss can finish its measured stop");
    final legacyOutputs = StopOutputs();
    final legacy = ScrewdrivingRunner(StopMotion(), legacyOutputs, () -> true);
    started(legacy, legacyOutputs);
    legacy.update(0.01, legacyOutputs.reading(ScrewdriverContract.OK));
    for (_ in 0...4) legacy.update(0.01, legacyOutputs.reading(ScrewdriverContract.OK));
    check(legacy.completed(),
      "Existing callers retain their measured-speed contract when no owner acknowledgement is supplied");
    println("Screw stop: success/NOK, recovery/reversal, bounded missing acknowledgement and legacy contract passed.");
  }
}
