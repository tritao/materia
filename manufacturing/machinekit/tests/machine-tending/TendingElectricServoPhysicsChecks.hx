import RobotKitRuntime;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationSpace;
import std.Int64;
import std.json.Json;

/** Analytic runtime trajectories with model gravity bias, using real MuJoCo observations. */
class TendingElectricServoPhysicsChecks {
  public static function main():Void {
    final harness = SimulationHarness(0.005, 10, SimulationSpace.MUJOCO);
    defer harness.dispose();
    final model = RobotModel("gravity-compensated CSP");
    final base = model.addLink(Link("base"));
    final load = model.addLink(Link("load"));
    load.mass = 1;
    final joint = model.addJoint(Joint("lift", JointType.Prismatic, base, load));
    joint.axis = [0, 0, 1];
    joint.limits = JointLimits(0, 1, 0.2, 50, 1);
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    blueprint.joints[0].servoStiffness = 1000;
    blueprint.joints[0].servoDamping = 63.245553;
    final runtime = harness.simulation.addRobot(blueprint);
    harness.simulation.setJointPositions(0, [0.1]);
    runtime.submitTargets([materia.robot.core.JointTarget.servo(0, 0.1, 0, 1000, 63.245553, 9.81)], 1);
    for (_ in 0...10) harness.step();
    harness.simulation.setServoFeedforward(0, 0, 9.81);
    var refused = false;
    try harness.simulation.setServoFeedforward(0, 0, 51) catch (_:Exception) refused = true;
    if (!refused) throw "Servo feedforward exceeded the model effort rating";
    final start = harness.simulation.jointSample(0, 0).get_position();
    final delta = 0.2 - start;
    final T = 3.0;
    final segment = TrajectorySegment(Int64.ofInt(0),
      Int64.fromFloat(3000000000.0),
      [[start, 0, 0, 10 * delta / Math.pow(T, 3), -15 * delta / Math.pow(T, 4), 6 * delta / Math.pow(T, 5)]]);
    runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(2), Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: [start],
        velocity: [0],
        acceleration: [0]
      }, [segment], {
        positionTolerances: [0.00001],
        velocityTolerances: [0.0001],
        accelerationTolerances: [0.01],
        endsAtRest: true,
        events: [],
        jerkUnchecked: true
      }),
      2);
    for (_ in 0...650) harness.step();
    final measured = harness.simulation.jointSample(0, 0).get_position();
    if (Math.abs(measured - 0.2) > 0.00001 || runtime.snapshot().safety
      != RobotKitRuntimeConstants.RK_SAFETY_READY) {
      throw "Analytic gravity-compensated trajectory did not settle";
    }
    harness.reset();
    harness.simulation.setJointPositions(0, [0.1]);
    runtime.submitTargets([materia.robot.core.JointTarget.servo(0, 0.1, 0, 1000, 63.245553, 9.81)], 3);
    for (_ in 0...10) harness.step();
    final resetStart = harness.simulation.jointSample(0, 0).get_position();
    runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(4), Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: [resetStart],
        velocity: [0],
        acceleration: [0]
      }, [TrajectorySegment(Int64.ofInt(0), Int64.ofInt(1000000000), [[resetStart]])], {
        positionTolerances: [0.00001],
        velocityTolerances: [0.0001],
        accelerationTolerances: [0.01],
        endsAtRest: true,
        events: [],
        jerkUnchecked: true
      }),
      4);
    for (_ in 0...250) harness.step();
    if (harness.simulation.jointSample(0,
      0).get_position() > 0.095) {
      throw "Simulation reset retained a stale gravity bias";
    }
    harness.reset();
    harness.simulation.setJointPositions(0, [0.1]);
    runtime.submitTargets([materia.robot.core.JointTarget.servo(0, 0.1, 0, 1000, 63.245553, 9.81)], 5);
    for (_ in 0...10) harness.step();
    harness.simulation.setServoFeedforward(0, 0, 9.81);
    runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(6), Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: [0.1],
        velocity: [0],
        acceleration: [0]
      }, [TrajectorySegment(Int64.ofInt(0), Int64.ofInt(2000000000), [[
        0.1,
        0,
        0,
        0.125,
        -0.09375,
        0.01875
      ]])], {
        positionTolerances: [0.00001],
        velocityTolerances: [0.0001],
        accelerationTolerances: [0.01],
        endsAtRest: true,
        events: [],
        jerkUnchecked: true
      }),
      6);
    for (_ in 0...100) harness.step();
    final beforeHold = harness.simulation.jointSample(0, 0).get_position();
    runtime.submitHold(7);
    for (_ in 0...400) harness.step();
    final stopped = harness.simulation.jointSample(0, 0);
    if (stopped.get_position() >= 0.19 || stopped.get_position() < beforeHold - 0.00001
      || Math.abs(stopped.get_velocity()) > 0.0001) {
      throw "Analytic motion did not hold before its goal";
    }
    // Contact search must discard its unused tail, not resume it on release.
    runtime.submitAbort(8);
    for (_ in 0...20) harness.step();
    final cleared = runtime.snapshot();
    if (cleared.trajectoryActive || cleared.trajectoryQueueDepth != 0 || cleared.safety
      != RobotKitRuntimeConstants.RK_SAFETY_READY) {
      throw "Aborted contact search retained its future trajectory";
    }
    final anchor = cleared.setpoint.get(0);
    final move = 0.01;
    runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(9), Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: [anchor],
        velocity: [0],
        acceleration: [0]
      }, [TrajectorySegment(Int64.ofInt(0),
      Int64.ofInt(1000000000),
      [[anchor, 0, 0, 10 * move, -15 * move, 6 * move]])], {
        positionTolerances: [0.00001],
        velocityTolerances: [0.0001],
        accelerationTolerances: [0.01],
        endsAtRest: true,
        events: [],
        jerkUnchecked: true
      }),
      9);
    for (_ in 0...250) harness.step();
    if (Math.abs(harness.simulation.jointSample(0, 0).get_position() - anchor - move)
      > 0.00001) {
      throw "Withdrawal plan after contact-stop cancellation did not execute";
    }
    final result = {
      passed: true,
      contactStopDiscardsTailAndAcceptsNewPlan: true,
      controlledHoldStopsBeforeGoal: true,
      resetClearsBias: true,
      backend: "MuJoCo",
      measured: measured,
      effortLimitEnforced: true,
      analyticTrajectory: true,
      longDurationNanoseconds: true
    };
    std.fs.Files.writeText("build/electric-servo-physics-checks.json",
      Json.print(materia.project.CanonicalJson.toJsonValue(result), "  ")).unwrap();
    println(materia.project.CanonicalJson.write(result));
  }
}
