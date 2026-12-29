package humanoid;

import materia.project.FileAccess;
import materia.robot.core.JointTarget;
import materia.robot.model.RobotModelCodec;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationSpace;
import std.Int64;

/**
 * Sim-to-sim conformance (robotics/robot/plans/HUMANOID.md, HU-D5). Replays the
 * torque sequence that robotkit_mjcf_reference applied in plain MuJoCo, on the
 * same model imported into RobotKit, and compares the trajectories.
 *
 * Usage: conformance <robot.json> <reference.csv> <control-period-s> <substeps>
 *          <amplitude> <integrator> <solver-iterations> <line-search-iterations>
 *          <position-tolerance-m> <angle-tolerance-rad> [<poses.json> <pose>]
 * integrator is a SimulationSolver value (2 is implicit-fast); the solver
 * settings must match the MJCF file's, which robotkit_mjcf_import reports. With a pose, the
 * run starts from it and each actuator's control is the pose's control plus
 * the sequence, as robotkit_mjcf_reference does with that keyframe. An
 * actuator with servo gains is a position servo (a MuJoCo position actuator);
 * others apply effort. Exits nonzero when any tick exceeds a tolerance.
 */
class Conformance {
  public static function run(args:Array<String>):Void {
    if (args.length != 10 && args.length != 12) {
      println("usage: conformance <robot.json> <reference.csv> <control-period-s> <substeps> "
        + "<amplitude> <integrator> <solver-iterations> <line-search-iterations> "
        + "<position-tolerance-m> <angle-tolerance-rad> [<poses.json> <pose>]");
      std.process.Environment.exit(2);
    }
    final model = RobotModelCodec.decode(FileAccess.read(args[0]));
    final rows =
      [for (line in FileAccess.readText(args[1]).split("\n")) if (line.trim() != "") line];
    final headerLine = rows.shift();
    if (headerLine == null) throw 'reference CSV ${args[1]} is empty';
    final header = headerLine.split(",");
    final reference = [for (row in rows) [for (value in row.split(",")) Float.parse(value.trim()).unwrapOr(Float.NaN)]];
    final period = Float.parse(args[2].trim()).unwrapOr(Float.NaN);
    final substeps = Arguments.int(args[3], "substeps");
    final amplitude = Float.parse(args[4].trim()).unwrapOr(Float.NaN);
    final integrator = Arguments.int(args[5], "integrator");
    final solverIterations = Arguments.int(args[6], "solver-iterations");
    final lineSearchIterations = Arguments.int(args[7], "line-search-iterations");
    final positionTolerance = Float.parse(args[8].trim()).unwrapOr(Float.NaN);
    final angleTolerance = Float.parse(args[9].trim()).unwrapOr(Float.NaN);

    // Reference columns 8.. are joints in actuator order.
    final jointColumns:Array<Int> = [];
    for (column in 8...header.length) {
      var index = -1;
      for (joint in 0...model.joints.length) {
        if (model.joints[joint].name == header[column]) index = joint;
      }
      if (index < 0) throw 'reference joint ${header[column]} is not in the model';
      jointColumns.push(index);
    }
    final actuators = ActuatorMap(model);
    final pose = args.length == 12 ? Pose.load(args[10], args[11]) : null;

    final start = reference[0];
    final harness = SimulationHarness(period,
      substeps,
      SimulationSpace.MUJOCO,
      {integrator: integrator, solverIterations: solverIterations, lineSearchIterations: lineSearchIterations});
    final simulation = harness.simulation;
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    // A leg pressed onto its compliant knee stop passes it slightly.
    blueprint.observedLimitTolerance = 0.05;
    final runtime = simulation.addRobotAtPose(blueprint,
      [start[1], start[2], start[3]],
      [start[4], start[5], start[6], start[7]]);
    harness.spawnPlane();
    if (pose != null) simulation.setJointPositions(0, pose.jointPositions(model));

    var worstPosition = 0.0;
    var worstAngle = 0.0;
    var worstJoint = 0.0;
    var firstFailure = -1;
    var sequence = 1;
    for (tick in 0...reference.length - 1) {
      final t = tick * period;
      // The same sequence robotkit_mjcf_reference applies; a motor's gear
      // turns its control into joint effort.
      final targets:Array<JointTarget> = [];
      for (i in 0...model.actuators.length) {
        final actuator = model.actuators[i];
        final joint = actuators.joints[i];
        final gear = actuators.gears[i];
        final control = (pose?.actuatorTarget(actuator.id)
          ?? 0.0) + amplitude * Math.sin(2.0 * Math.PI * (0.7 + 0.3 * i) * t + 0.5 * i);
        if (actuator.servoStiffness > 0.0) {
          // A position actuator: force = kp (ctrl - gear q) - kv gear qdot on
          // an actuator length of gear q, with ctrl clamped to the joint range.
          final limits = model.joints[joint].limits;
          final position = Math.min(limits.upper, Math.max(limits.lower, control / gear));
          targets.push(JointTarget.servo(joint,
            position,
            0.0,
            gear * gear * actuator.servoStiffness,
            gear * gear * actuator.servoDamping,
            0.0));
        } else {
          targets.push(JointTarget.effort(joint, gear * control));
        }
      }
      runtime.submitTargets(targets, sequence++);
      harness.step(Int64.ofInt(tick));
      final expected = reference[tick + 1];
      final robotPose = simulation.robotPose(0);
      var positionError = 0.0;
      for (axis in 0...3) {
        positionError = Math.max(positionError,
          Math.abs(robotPose.position[axis] - expected[axis + 1]));
      }
      var dot = 0.0;
      for (axis in 0...4) dot += robotPose.rotation[axis] * expected[axis + 4];
      final angleError = 2.0 * Math.acos(Math.min(1.0, Math.abs(dot)));
      final snapshot = runtime.snapshot();
      var jointError = 0.0;
      var worstColumn = 0;
      for (column in 0...jointColumns.length) {
        final error = Math.abs(snapshot.q.get(jointColumns[column]) - expected[8 + column]);
        if (error > jointError) {
          jointError = error;
          worstColumn = column;
        }
      }
      worstPosition = Math.max(worstPosition, positionError);
      worstAngle = Math.max(worstAngle, Math.max(angleError, jointError));
      worstJoint = Math.max(worstJoint, jointError);
      if (firstFailure < 0 && (positionError > positionTolerance || Math.max(angleError,
        jointError) > angleTolerance)) {
        firstFailure = tick + 1;
        println('first over tolerance, t=${expected[0]}: base ${positionError} m, ${angleError} rad; '
          + 'joints ${jointError} rad (worst ${header[8 + worstColumn]} at '
          + '${snapshot.q.get(jointColumns[worstColumn])}, reference ${expected[8 + worstColumn]})');
      }
      if (tick < 3 || (tick + 1) % Math.max(1, Math.round(0.25 / period)).toInt()
        == 0) {
        println('t=${expected[0]}: base ${positionError} m, ${angleError} rad; joints ${jointError} rad'
          + ' (worst ${header[8 + worstColumn]})');
      }
    }
    harness.dispose();
    println('${model.name}: ${reference.length - 1} ticks, worst base position $worstPosition m, '
      + 'worst angle $worstAngle rad (joints $worstJoint rad)');
    if (firstFailure >= 0) {
      println('FAIL: first exceeds tolerance at t=${reference[firstFailure][0]} s');
      std.process.Environment.exit(1);
    }
    println("PASS: RobotKit matches plain MuJoCo within tolerance");
  }
}
