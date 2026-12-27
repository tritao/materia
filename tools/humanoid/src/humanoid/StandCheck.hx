package humanoid;

import materia.project.FileAccess;
import robotkit.core.JointTarget;
import robotkit.model.RobotModelCodec;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulationHarness;
import robotkit.simulation.SimulationSpace;
import std.Int64;

/**
 * Starts an imported humanoid in a pose on a floor and holds that pose with
 * each actuator's default servo gains, as the MJCF position actuators do.
 * Passes when the base keeps its height and stays upright.
 *
 * Usage: stand <robot.json> <poses.json> <pose> <seconds> <control-period-s> <substeps> <integrator>
 *          <solver-iterations> <line-search-iterations>
 */
class StandCheck {
  public static function run(args:Array<String>):Void {
    if (args.length != 9) {
      println("usage: stand <robot.json> <poses.json> <pose> <seconds> <control-period-s> <substeps> "
        + "<integrator> <solver-iterations> <line-search-iterations>");
      std.process.Environment.exit(2);
    }
    var model = RobotModelCodec.decode(FileAccess.read(args[0]));
    var pose = Pose.load(args[1], args[2]);
    var seconds = Float.parse(args[3].trim()).unwrapOr(Float.NaN),
      period = Float.parse(args[4].trim()).unwrapOr(Float.NaN);
    var harness = new SimulationHarness(period,
      Arguments.int(args[5], "substeps"),
      SimulationSpace.MUJOCO,
      {
        integrator: Arguments.int(args[6], "integrator"),
        solverIterations: Arguments.int(args[7], "solver-iterations"),
        lineSearchIterations: Arguments.int(args[8], "line-search-iterations")
      });
    var simulation = harness.simulation;
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    blueprint.observedLimitTolerance = 0.05;
    var runtime = simulation.addRobotAtPose(blueprint, pose.rootPosition, pose.rootRotation);
    harness.spawnPlane();
    simulation.setJointPositions(0, pose.jointPositions(model));

    var actuators = new ActuatorMap(model);
    var hold:Array<JointTarget> = [];
    for (i in 0...model.actuators.length) {
      var actuator = model.actuators[i];
      var gear = actuators.gears[i];
      if (actuator.servoStiffness <= 0.0) continue;
      hold.push(JointTarget.servo(actuators.joints[i],
        pose.actuatorTarget(actuator.id) / gear,
        0.0,
        gear * gear * actuator.servoStiffness,
        gear * gear * actuator.servoDamping,
        0.0));
    }
    if (hold.length == 0) throw "the model has no actuators with servo gains";
    runtime.submitTargets(hold, 1);

    var startHeight = pose.rootPosition[2], lowest = startHeight, worstTilt = 0.0;
    var ticks = Math.round(seconds / period);
    for (tick in 0...ticks) {
      harness.step(Int64.ofInt(tick));
      var base = simulation.robotPose(0);
      lowest = Math.min(lowest, base.position[2]);
      // Tilt: angle between the base's up axis and world up.
      var q = base.rotation;
      var upZ = 1.0 - 2.0 * (q[0] * q[0] + q[1] * q[1]);
      worstTilt = Math.max(worstTilt, Math.acos(Math.max(-1.0, Math.min(1.0, upZ))));
      if ((tick + 1) % Math.round(1.0 / period)
        == 0) {
        println('t=${(tick + 1) * period}: base height ${base.position[2]}, tilt so far $worstTilt rad');
      }
    }
    var finalHeight = simulation.robotPose(0).position[2];
    harness.dispose();
    println('${model.name} holding "${pose.name}" for $seconds s: base height $startHeight -> $finalHeight '
      + '(lowest $lowest), worst tilt $worstTilt rad');
    if (finalHeight < 0.9 * startHeight || worstTilt > 0.3) {
      println("FAIL: did not stay standing");
      std.process.Environment.exit(1);
    }
    println("PASS: stood");
  }
}
