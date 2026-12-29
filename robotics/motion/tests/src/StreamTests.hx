import RobotKitRuntime;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.machine.structural.LinearAxis;
import materia.motion.AxisTarget;
import materia.motion.MotionOptions;
import materia.motion.axis.MotionAxis;
import materia.motion.robot.MotionSystem;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.Trajectory;
import materia.robot.core.RobotCapabilities;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotDescription;
import materia.robot.core.RobotSnapshot;
import materia.robot.model.JointType;
import materia.robot.recording.RecordingRobot;
import materia.robot.recording.ReplayRobot;
import materia.robot.recording.RobotRecording;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.trajectory.validation.ValidationGuarantee;
import std.Int64;

class StreamTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testPlanCapableReplayRecordsMotionPlan():Void {
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(LinearAxis(23, 10, 80), "x", 0.1, 0.4);
    final source = RobotRecording();
    final initial = [for (_ in blueprint.model.joints) 0.0];
    final axisMapping = MotionAxis(blueprint.axes[0], [for (joint in blueprint.model.joints) joint.id]);
    axisMapping.writeLogicalPosition(initial, axisMapping.homePosition);
    source.recordSnapshot(RobotSnapshot("plan-replay", Int64.ofInt(0), Int64.ofInt(0), {
      positions: initial,
      velocities: [for (_ in initial) 0.0],
      efforts: [for (_ in initial) 0.0]
    }, 0, 0));
    final description = RobotDescription("plan-replay",
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final capabilities = RobotCapabilities("plan-replay",
      blueprint.model.joints.length,
      [materia.robot.core.JointTargetMode.Position],
      materia.robot.core.ExecutionCapabilities(true,
      {maximumPolynomialDegree: 5, maximumJoints: 64, maximumSegments: 4096},
      {timedEvents: true, replacementBoundaries: true, holdResume: true},
      materia.trajectory.validation.ValidationGuarantee.Unchecked),
      materia.robot.core.TimingCapabilities(false, false, materia.trajectory.validation.ValidationGuarantee.Unchecked));
    final unsupported = ReplayRobot("plan-replay", source, description);
    throws(() -> MotionSystem.fromBlueprint(unsupported, blueprint),
      "MotionSystem rejects a robot without queue and plan capabilities");
    unsupported.close();
    final replay = ReplayRobot("plan-replay", source, description, capabilities);
    final machine = MotionSystem.fromBlueprint(replay, blueprint);
    machine.moveAxes([AxisTarget("x", 0.02)]);
    check(replay.generatedCommands.commands.length == 1, "plan-capable replay records one generated command");
    switch replay.generatedCommands.commands[0] {
      case ExecutionPlan(plan):
        check(plan.segments.length > 0, "plan-capable replay records generated polynomial segments");
      case _:
        throw "plan-capable replay did not record an execution plan";
    }
    replay.close();
  }

  public function testBufferedExecution():Void {
    final blueprint =
      MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(80, 60,
      40)),
      0.1,
      0.4);
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("buffered-gantry",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final recording = RobotRecording();
    final instrumented = RecordingRobot(robot, recording);
    final machine = MotionSystem.fromBlueprint(instrumented, blueprint);
    var tick = homeGantryFixture(blueprint, runtime, simulationHarness, instrumented, machine) + 1;
    final jobStartTick = tick;
    // The assertions below count buffered job submissions after setup homing.
    recording.commands.truncate(0);
    final options = MotionOptions(0.05, 0.2);
    check(machine.robot.capabilities().execution.plans, "simulation runtime advertises trajectory queue support");

    final first = planned(machine.queueAxes([AxisTarget("x", 0.02)], options));
    final second = planned(machine.queueAxes([AxisTarget("x", 0.04)], options));
    check(machine.queueDepth() == 2, "buffer reports active and waiting trajectories");
    check(machine.queuedDurationSeconds() > first.durationSeconds(), "buffer reports the duration of waiting motion");
    near(second.evaluate(0.0).positions[0], 0.02, "queued axis motion starts at the previous trajectory endpoint");
    final positionsOnly = second.evaluatePositions(0.0);
    check(positionsOnly.length == second.evaluate(0.0).positions.length,
      "position-only plan evaluation preserves joint count");
    for (joint in 0...positionsOnly.length) {
      near(positionsOnly[joint],
        second.evaluate(0.0).positions[joint],
        "position-only plan evaluation equals complete state");
    }
    positionsOnly[0] = 999;
    check(second.evaluatePositions(0.0)[0] != 999, "position-only plan result owns its array");
    near(machine.progress(), 0.0, "buffer starts with zero progress");
    check(recording.commands.length == 1, "buffer submits the first move as one plan");
    switch recording.commands[0] {
      case JointTargets(_, _):
        throw "buffer unexpectedly fell back to sample-by-sample targets";
      case ExecutionPlan(plan):
        check(plan.segments.length > 0, "trajectory plan carries polynomial segments");
      case Hold | Resume | Abort | FeedOverride(_):
        throw "buffer submitted a lifecycle command before motion started";
    }

    for (iteration in 0...5) {
      check(machine.update(), "buffer remains active while its first move is running");
      simulationHarness.step(Int64.ofInt(tick++));
      if (iteration == 0) {
        final nativeProgress = runtime.snapshot();
        check(nativeProgress.trajectoryActive && nativeProgress.trajectoryQueueDepth > 0,
          "native runtime reports active trajectory queue progress");
        check(nativeProgress.trajectoryDurationNs > nativeProgress.trajectoryTimeNs,
          "native runtime reports trajectory duration beyond current time");
      }
    }
    // Let the runtime advance while the host-side clock is stalled. Hold must
    // resume from the runtime's authoritative trajectory time, not replay
    // source samples that are already behind the actual machine pose.
    for (_ in 0...5) simulationHarness.step(Int64.ofInt(tick++));
    final beforeHold = robot.snapshot().positions.get(0);
    machine.hold();
    check(machine.isHolding(), "buffer reports controlled hold");
    check(machine.queueDepth() == 2, "hold preserves active and waiting trajectories");
    for (_ in 0...5) {
      check(!machine.update(), "held buffer does not submit motion commands");
      simulationHarness.step(Int64.ofInt(tick++));
    }
    final heldPosition = robot.snapshot().positions.get(0);
    check(heldPosition > beforeHold && heldPosition < 0.02, "controlled hold decelerates before coming to rest");
    var holdTicks = 0;
    while (runtime.snapshot().sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD) {
      check(!machine.update(), "held buffer remains paused after deceleration");
      simulationHarness.step(Int64.ofInt(tick++));
      holdTicks += 1;
      if (holdTicks > 200) throw "controlled hold did not settle";
    }
    final stoppedPosition = robot.snapshot().positions.get(0);
    check(stoppedPosition >= heldPosition, "controlled hold follows the path while slowing down");
    for (_ in 0...2) {
      simulationHarness.step(Int64.ofInt(tick++));
    }
    near(robot.snapshot().positions.get(0),
      stoppedPosition, "controlled hold remains stopped after deceleration", 1e-5);

    machine.update();
    machine.resume();
    check(!machine.isHolding(), "buffer resumes from controlled hold");
    for (_ in 0...2) {
      machine.update();
      simulationHarness.step(Int64.ofInt(tick++));
    }
    final resumedPosition = robot.snapshot().positions.get(0);
    check(resumedPosition >= heldPosition - 1e-6, "resume does not replay a stale trajectory sample backwards");
    while (machine.isMoving()) {
      machine.update();
      simulationHarness.step(Int64.ofInt(tick++));
      if (tick - jobStartTick > 2000) throw "buffered MotionKit trajectory did not complete";
    }
    near(robot.snapshot().positions.get(0), 0.04, "buffered trajectories execute in order", 1e-5);
    check(machine.queueDepth() == 0, "buffer empties after the final trajectory");
    near(machine.progress(), 1.0, "buffer reports completed progress");

    machine.queueAxes([AxisTarget("x", 0.01)], options);
    check(machine.queueDepth() == 1, "buffer accepts a new trajectory after completion");
    machine.abort();
    check(machine.queueDepth() == 0 && !machine.isMoving(), "abort clears active and waiting trajectories");
    check(!machine.isHolding(), "abort clears controlled hold state");
    simulationHarness.dispose();
  }

  public function testLongBufferedExecution():Void {
    final axis = LinearAxis(23, 10, 80);
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.08, 0.4);
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("long-buffer",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final recording = RobotRecording();
    final instrumented = RecordingRobot(robot, recording);
    final machine = MotionSystem.fromBlueprint(instrumented, blueprint);
    final axisMapping = machine.axis("x");
    if (axisMapping == null) throw "Long buffered axis is missing";
    final samples:Array<Array<Float>> = [];
    for (index in 0...601) {
      final sample = [for (_ in blueprint.model.joints) 0.0];
      axisMapping.writeLogicalPosition(sample, 0.05 * index / 600.0);
      samples.push(sample);
    }
    final trajectory = Trajectory.fromPositionSamples([for (index in 0...601) index * 0.01], samples);
    machine.queueTrajectory(trajectory);
    function submittedSegments():Int {
      var total = 0;
      for (command in recording.commands) {
        if (command is RobotCommand.ExecutionPlan(plan)) {
          total += plan.segments.length;
        }
      }
      return total;
    }
    // A quarter second of the six-second, 600-segment trajectory to start with.
    final initialSegments = submittedSegments();
    check(initialSegments >= 25 && initialSegments <= 40,
      'long trajectory starts with a short native plan window, got $initialSegments segments');
    // Updates top the window up a tenth of a second at a time, to two seconds and no further.
    for (_ in 0...30) machine.update();
    final windowSegments = submittedSegments();
    check(windowSegments >= 200 && windowSegments <= 212,
      'the streamer fills a two-second window before the owner advances, got $windowSegments segments');
    final windowPlans = recording.commands.length;
    machine.update();
    check(recording.commands.length == windowPlans, "the streamer stops at a full window");

    var tick = 0;
    simulationHarness.step(Int64.ofInt(tick++));
    while (machine.isMoving()) {
      machine.update();
      simulationHarness.step(Int64.ofInt(tick++));
      if (tick > 1200) throw "long buffered trajectory did not complete";
    }
    for (_ in 0...4) simulationHarness.step(Int64.ofInt(tick++));
    check(recording.commands.length >= 3, "long trajectory refills native chunks before the queue drains");
    for (command in recording.commands) {
      switch command {
        case RobotCommand.JointTargets(_, _):
          throw "long trajectory unexpectedly fell back to sample-by-sample targets";
        case RobotCommand.ExecutionPlan(plan):
          check(plan.segments.length <= 27, "streamed trajectory plans hold at most a quarter second of motion each");
        case Hold | Resume | Abort | FeedOverride(_):
          throw "long trajectory unexpectedly submitted a lifecycle command";
      }
    }
    near(instrumented.snapshot().positions.get(0), 0.05, "streamed trajectory reaches its final position", 1e-5);
    near(machine.progress(), 1.0, "streamed trajectory reports completed progress");
    simulationHarness.dispose();
  }

  public function testHoldRefillsNearChunkBoundary():Void {
    final axis = LinearAxis(23, 10, 80);
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.08, 0.4);
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("hold-refill-boundary",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final machine = MotionSystem.fromBlueprint(robot, blueprint);
    final axisMapping = machine.axis("x");
    if (axisMapping == null) throw "Hold refill axis is missing";
    final samples:Array<Array<Float>> = [];
    for (index in 0...2001) {
      final sample = [for (_ in blueprint.model.joints) 0.0];
      axisMapping.writeLogicalPosition(sample, 0.06 * index / 2000.0);
      samples.push(sample);
    }
    machine.queueTrajectory(Trajectory.fromPositionSamples([for (index in 0...2001) index * 0.005], samples));

    var tick = 0;
    var previousPreHoldPosition = 0.0;
    var preHoldPosition = 0.0;
    for (_ in 0...252) {
      previousPreHoldPosition = preHoldPosition;
      machine.update();
      simulationHarness.step(Int64.ofInt(tick++));
      preHoldPosition = robot.snapshot().positions.get(0);
    }
    final beforeHoldSnapshot = robot.snapshot();
    final beforeHold = beforeHoldSnapshot.positions.get(0);
    machine.hold();
    var previousPosition = beforeHold;
    var previousVelocity = (beforeHold - previousPreHoldPosition) / 0.01;
    var peakAcceleration = 0.0;
    var stopTicks = 0;
    while (runtime.snapshot().sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD) {
      machine.update();
      simulationHarness.step(Int64.ofInt(tick++));
      final position = robot.snapshot().positions.get(0);
      final velocity = (position - previousPosition) / 0.01;
      peakAcceleration = Math.max(peakAcceleration, Math.abs(velocity - previousVelocity) / 0.01);
      previousPosition = position;
      previousVelocity = velocity;
      stopTicks += 1;
      if (stopTicks > 200) throw "near-boundary controlled hold did not settle";
    }
    check(peakAcceleration <= 0.4 * 1.05,
      'hold near a streamed refill boundary exceeds requested 0.4 m/s²: $peakAcceleration');
    check(previousPosition > beforeHold, "hold near a streamed refill boundary continues along the path to rest");
    simulationHarness.dispose();
  }

}
