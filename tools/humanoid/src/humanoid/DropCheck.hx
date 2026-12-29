package humanoid;

import RobotKitRuntime;
import materia.project.FileAccess;
import materia.robot.model.RobotModelCodec;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationSpace;
import std.Int64;

/**
 * Drops an imported floating-base robot onto a floor in MuJoCo and reports
 * which links touch the floor first, the base height, and whether it came to
 * rest above the floor, while every joint holds its zero pose. For a humanoid
 * such as G1 the first contacts should be its feet.
 *
 * Usage: haxeon run --project tools/humanoid/haxeon.toml -- drop <robot.json> [drop-height]
 * Exits nonzero when the robot passes through the floor or a foot is not
 * among the first links to touch it. A joint-limit fault after touchdown (the
 * robot's own fault state; the shared step still succeeds) ends
 * the run early and is reported, not failed: without a balance controller the
 * robot is not expected to stay up (see `stand`).
 */
class DropCheck {
  static inline final TIMESTEP = 0.002;

  public static function run(args:Array<String>):Void {
    if (args.length < 1) {
      println("usage: drop <robot.json> [drop-height]");
      std.process.Environment.exit(2);
    }
    final model = RobotModelCodec.decode(FileAccess.read(args[0]));
    if (!model.floatingBase) throw "DropCheck needs a floating-base robot";
    final height = args.length > 1 ? Float.parse(args[1].trim()).unwrapOr(Float.NaN) : 0.8;
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    // A leg pressed onto its compliant knee stop passes it slightly.
    blueprint.observedLimitTolerance = 0.05;
    final harness = SimulationHarness(TIMESTEP, 2, SimulationSpace.MUJOCO);
    final simulation = harness.simulation;
    final runtime = simulation.addRobotAtPose(blueprint, [0.0, 0.0, height], [0.0, 0.0, 0.0, 1.0]);
    final floor = harness.spawnPlane().handle.rawValue;
    // A humanoid is never unpowered: hold every joint at its zero pose, within
    // its effort limit, as a standing controller would. An unpowered fall
    // presses joints onto their stops, which the runtime treats as a fault.
    runtime.submitPositions([for (_ in model.joints) 0.0], 1);
    final first:Array<String> = [];
    var firstStep = -1;
    var lowest = height;
    var fault:Null<String> = null;
    for (step in 0...1500) {
      harness.step(Int64.ofInt(step));
      final snapshot = runtime.snapshot();
      if (snapshot.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT) {
        // A hard landing can still press a joint beyond the limit tolerance,
        // which the runtime latches as this robot's fault (the step itself
        // succeeds). Touchdown has been observed by then.
        final stops = [for (index in 0...model.joints.length) {
          final joint = model.joints[index];
          final position = snapshot.q.get(index);
          if (joint.type == materia.robot.model.JointType.Revolute
            && (position < joint.limits.lower + 0.01 || position > joint.limits.upper - 0.01)) {
            joint.name;
          }
        }];
        fault = '${step * TIMESTEP} s: robot fault ${snapshot.faultCode}; joints at their stops: ${stops.join(", ")}';
        break;
      }
      final z = simulation.robotPose(0).position[2];
      if (z < lowest) lowest = z;
      if (firstStep < 0) {
        for (contact in simulation.robotContacts(runtime)) {
          if (contact.active && contact.otherObject == floor) {
            final name = model.links[contact.linkIndex].name;
            if (!first.contains(name)) first.push(name);
          }
        }
        if (first.length > 0) firstStep = step;
      }
    }
    final finalHeight = simulation.robotPose(0).position[2];
    println('${model.name}: ${model.links.length} links, first floor contact at '
      + '${firstStep * TIMESTEP} s by ${first.join(", ")}');
    println('base height: dropped from $height, lowest $lowest, final $finalHeight');
    if (fault != null) println('stopped at $fault');
    harness.dispose();
    final feet = [for (name in first) if (name.contains("ankle") || name.contains("foot")) name];
    if (lowest <= 0.0 || firstStep < 0 || feet.length == 0) {
      println("FAIL: the robot did not land on its feet above the floor");
      std.process.Environment.exit(1);
    }
    println("PASS: landed on its feet");
  }
}
