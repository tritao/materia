import haxeon.animation.rig.HumanBone;

/**
 * Pressing a wall panel with either hand, at three heights and three turns of the wall, through the same
 * gates as the carrying jobs. The job must finish without a failure, keep both arms inside the
 * motion-quality limits, and really bring the wrist to the panel: a press that stops short is a press that
 * does nothing.
 */
class PressSweepTests {
  static var hands:Array<String> = ["right", "left"];
  static var heights:Array<Float> = [1.05, 1.2, 1.35];
  static var yaws:Array<Float> = [0.0, 1.0, -1.4];
  /** How close the wrist must come to the point on the panel, in metres. */
  static inline final CONTACT = 0.03;

  public static function run():Void {
    final failures:Array<String> = [];
    final report:Array<String> = [];
    var runs = 0;
    for (hand in hands) {
      for (height in heights) {
        for (yaw in yaws) {
          final label = 'press hand=$hand height=$height yaw=$yaw';
          final scenario = PressScenario.build(hand, height, yaw);
          final worker = scenario.worker;
          final body = worker.body;
          final gate = JobGate(worker, scenario.session, [scenario.hand], []);
          var closest = Math.POSITIVE_INFINITY;
          var ticks = 0;
          while (!worker.currentJobDone() && ticks++ < 900) {
            scenario.tick();
            gate.sample();
            final handPos = body.character.pose.bonePosition(scenario.hand
              == materia.human.HumanLimb.ArmL ? HumanBone.HandL : HumanBone.HandR);
            if (handPos == null) throw "Missing hand bone position";
            final wrist = body.toWorld(handPos);
            closest = Math.min(closest,
              Math.sqrt(Math.pow(wrist[0] - scenario.pressPoint[0],
              2) + Math.pow(wrist[1] - scenario.pressPoint[1], 2) + Math.pow(wrist[2] - scenario.pressPoint[2],
              2)));
          }
          if (!worker.currentJobDone()) {
            failures.push('$label: the job did not finish');
            continue;
          }
          if (worker.currentJobFailure() != null) {
            failures.push('$label: the job failed: ${worker.currentJobFailure()}');
            continue;
          }
          if (closest
            > CONTACT) {
            failures.push('$label: the wrist came only ${closest.roundTo(3)} m from the panel');
          }
          gate.check(label, failures);
          final worst = gate.worst();
          report.push('$label contact ${closest.roundTo(3)} turn ${worst.turn.roundTo(2)} speed ${worst.speed.roundTo(2)}');
          runs++;
        }
      }
    }
    if (failures.length > 0) throw "Press sweep failures:\n" + failures.join("\n") + "\n" + report.join("\n");
    println('press sweep: $runs presses within the gates');
  }
}
