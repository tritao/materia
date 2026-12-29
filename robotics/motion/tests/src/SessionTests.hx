import RobotKitRuntime;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.machine.structural.LinearAxis;
import materia.motion.AxisTarget;
import materia.motion.MotionOptions;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.event.HoldPolicy;
import materia.motion.event.TimedEvent;
import materia.motion.path.ArcSegment;
import materia.motion.path.GeometricPath;
import materia.motion.path.LineSegment;
import materia.motion.path.PathPoint;
import materia.motion.path.PathTimeLaw;
import materia.motion.planner.PathPlanningOptions;
import materia.motion.robot.MotionSystem;
import materia.motion.robot.SessionState;
import materia.motion.robot.StopDisposition;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.core.RobotCommand;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.JointType;
import materia.robot.recording.RecordingRobot;
import materia.robot.recording.RobotRecording;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.RobotRuntimeError;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import std.Equality;
import std.Int64;

import TrajectoryCore;
import materia.motion.testing.MotionKitTestSupport.LaggingRobot;
import materia.motion.testing.MotionKitTestSupport.PendingRestartRuntime;
import materia.motion.testing.MotionKitTestSupport.SessionTransitionRig;

class SessionTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testNormalAbortWaitsForRest():Void {
    final axis = LinearAxis(23, 10, 80);
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.05, 0.2);
    final slower = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.01, 0.05);
    final standardLimit = blueprint.model.joints[0].mechanicalLimits;
    final slowerLimit = slower.model.joints[0].mechanicalLimits;
    if (blueprint.model.actuators[0].maxRate != slower.model.actuators[0].maxRate || standardLimit == null
      || slowerLimit == null || standardLimit.velocity != slowerLimit.velocity || !(slower.axes[0].maxVelocity
      < blueprint.axes[0].maxVelocity)) {
      throw "Requested planning limits must not rewrite motor or mechanical ceilings";
    }
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("abort-replacement",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final recording = RobotRecording();
    final instrumented = RecordingRobot(robot, recording);
    final machine = MotionSystem.fromBlueprint(instrumented, blueprint);
    final options = MotionOptions(0.05, 0.2);
    machine.moveAxes([AxisTarget("x", 0.07)], options);

    var tick = 0;
    for (_ in 0...5) {
      machine.update();
      simulationHarness.step(Int64.ofInt(tick++));
    }
    check(runtime.snapshot().trajectoryActive, "abort replacement test starts with a running native trajectory");

    function submittedPlans():Int {
      var count = 0;
      for (command in recording.commands) {
        if (command is ExecutionPlan(_)) {
          count++;
        }
      }
      return count;
    }
    machine.abort();
    final plansAtAbort = submittedPlans();
    check(machine.isMoving(), "normal abort remains moving while the runtime stops");
    final replacementTargets = [AxisTarget("x", 0.01)];
    check(machine.moveAxes(replacementTargets, options) == null,
      "move after abort is deferred until the runtime reaches rest");
    replacementTargets[0] = AxisTarget("x", 0.04);
    final queuedTargets = [AxisTarget("x", 0.025)];
    check(machine.queueAxes(queuedTargets, options) == null, "queued move waits behind the deferred replacement");
    queuedTargets[0] = AxisTarget("x", 0.05);
    check(machine.isMoving(), "deferred move remains moving while the stop settles");

    var stopTicks = 0;
    while (runtime.snapshot().trajectoryActive
      || runtime.snapshot().sessionState == RobotKitRuntimeConstants.RK_SESSION_STOPPING) {
      machine.update();
      simulationHarness.step(Int64.ofInt(tick++));
      stopTicks++;
      if (stopTicks > 500) throw "normal abort did not settle";
    }
    check(machine.isMoving(), "deferred replacement remains visible at runtime rest");
    final settledPosition = robot.snapshot().positions.get(0);
    check(submittedPlans() == plansAtAbort,
      "no plan, the replacement or more of the aborted move, is submitted before the runtime reports rest");

    machine.update();
    final replacement = machine.trajectory();
    check(replacement != null, "deferred replacement starts after the stop settles");
    if (replacement == null) throw "deferred replacement trajectory was null";
    near(replacement.evaluate(0.0).positions[0],
      settledPosition,
      "replacement starts from the position where the stop settled",
      1e-5);
    near(replacement.evaluate(replacement.durationSeconds()).positions[0],
      0.01,
      "deferred replacement uses targets captured before caller mutation",
      1e-5);
    runMotion(machine, simulationHarness);
    near(robot.snapshot().positions.get(0),
      0.025,
      "queued move uses targets captured before the caller mutates its array",
      1e-5);
    simulationHarness.dispose();
  }

  /** Exercise the MotionSession transition table through a virtual runtime. */
  public function testMotionSessionTransitions():Void {
    function expect(rig:SessionTransitionRig,
        label:String, expected:SessionState, commands:Int, action:() -> Void):Void {
      final before = rig.robot.commands.length;
      action();
      check(Equality.equals(rig.machine.sessionState(), expected), '$label transitions to ${expected}');
      check(rig.robot.commands.length - before == commands, '$label sends $commands command(s) to the runtime');
    }

    final idleRig = SessionTransitionRig("session-idle-hold");
    expect(idleRig, "idle + hold", Held, 0, () -> idleRig.machine.hold());
    expect(idleRig,
      "held + queue",
      Held,
      0,
      () -> idleRig.machine.queueAxes([AxisTarget("x", 0.02)], idleRig.options));
    expect(idleRig, "held + resume", Running, 1, () -> idleRig.machine.resume());
    idleRig.dispose();

    // Running + abort -> Stopping(Discard); a new move replaces the discard
    // request without submitting a plan until runtime rest is observed.
    final abortRig = SessionTransitionRig("session-abort");
    abortRig.start();
    expect(abortRig, "running + abort", Stopping(Discard), 1, () -> abortRig.machine.abort());
    final planCount = abortRig.robot.planCount();
    expect(abortRig, "stopping + move", Stopping(Replan), 0, () -> {
      check(abortRig.machine.moveAxes([AxisTarget("x", 0.02)], abortRig.options) == null,
        "move after abort is deferred");
    });
    check(abortRig.robot.planCount() == planCount, "deferred move sends no plan before rest");
    abortRig.settleStop();
    check((switch (abortRig.machine.sessionState()) {
      case Running: true;
      default: false;
    }) && abortRig.robot.planCount() == planCount + 1,
      "stopping + rest starts the deferred plan");
    abortRig.dispose();

    final stopRig = SessionTransitionRig("session-stop-hold");
    stopRig.start();
    stopRig.machine.abort();
    expect(stopRig, "stopping + hold", Stopping(Discard), 0, () -> stopRig.machine.hold());
    expect(stopRig, "stopping + resume", Stopping(Discard), 0, () -> stopRig.machine.resume());
    stopRig.settleStop();
    check((switch (stopRig.machine.sessionState()) {
      case Idle: true;
      default: false;
    }), "stopping + rest discards aborted motion");
    stopRig.dispose();

    final holdRig = SessionTransitionRig("session-hold-resume");
    holdRig.start();
    expect(holdRig, "running + hold", Holding, 1, () -> holdRig.machine.hold());
    expect(holdRig, "holding + resume", Holding, 0, () -> holdRig.machine.resume());
    holdRig.settleHold();
    check((switch (holdRig.machine.sessionState()) {
      case Running: true;
      default: false;
    }) && holdRig.robot.commandCount("resume") == 1,
      "holding + rest sends one deferred resume");
    holdRig.dispose();

    final heldRig = SessionTransitionRig("session-held-resume");
    heldRig.start();
    heldRig.machine.hold();
    heldRig.settleHold();
    check((switch (heldRig.machine.sessionState()) {
      case Held: true;
      default: false;
    }) && heldRig.robot.commandCount("resume") == 0,
      "holding + rest becomes held without resuming");
    expect(heldRig, "held + resume", Running, 1, () -> heldRig.machine.resume());
    heldRig.dispose();

    final jogRig = SessionTransitionRig("session-jog");
    jogRig.machine.jog("x", 0.04, 2.0);
    jogRig.advance(10);
    final beforeReplacement = jogRig.robot.planCount();
    expect(jogRig, "running + jog replacement", Running, 1, () -> {
      check(jogRig.machine.jog("x", 0.02, 1.0) != null,
        "running jog is replaced without stopping");
    });
    check(jogRig.robot.planCount() == beforeReplacement + 1, "jog replacement submits one plan");
    jogRig.advance(5);
    expect(jogRig, "running + continued jog", Running, 1, () -> {
      check(jogRig.machine.jog("x", 0.03, 1.0) != null,
        "jog continues after replacement");
    });
    check(jogRig.robot.stops == 0, "continued jog sends no stop to the runtime");
    jogRig.dispose();

    final faultRig = SessionTransitionRig("session-fault");
    faultRig.start();
    faultRig.machine.abort();
    faultRig.robot.faultOverride = 42;
    final faultCommands = faultRig.robot.commands.length;
    throws(() -> faultRig.machine.update(), "snapshot fault while stopping interrupts the update");
    check((switch (faultRig.machine.sessionState()) {
      case Faulted: true;
      default: false;
    }) && faultRig.robot.commands.length == faultCommands,
      "stopping + fault latches Faulted without another command");
    throws(() -> faultRig.machine.moveAxes([AxisTarget("x", 0.01)]), "faulted session rejects new motion");
    faultRig.robot.faultOverride = 0;
    faultRig.machine.reset();
    check((switch (faultRig.machine.sessionState()) {
      case Idle: true;
      default: false;
    }), "faulted + explicit reset returns to idle");
    faultRig.dispose();

    final rejectRig = SessionTransitionRig("session-rejection");
    rejectRig.robot.rejectNext = true;
    throws(() -> rejectRig.machine.moveAxes([AxisTarget("x", 0.07)], rejectRig.options),
      "rejected initial plan reports an error");
    check((switch (rejectRig.machine.sessionState()) {
      case Faulted: true;
      default: false;
    }), "rejected submission latches Faulted");
    rejectRig.dispose();
  }

  public function testRuntimeSynchronizedHolding():Void {
    final axis = LinearAxis(23, 10, 80);
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.08, 0.2);
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("runtime-synchronized-hold",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final machine = MotionSystem.fromBlueprint(robot, blueprint);
    final options = MotionOptions(0.05, 0.2);
    var tick = 0;

    final move = planned(machine.moveAxes([AxisTarget("x", 0.06)], options));
    var previousProgress = machine.progress();
    for (_ in 0...8) {
      machine.update();
      simulationHarness.step(Int64.ofInt(tick++));
      final progress = machine.progress();
      check(progress + 1e-9 >= previousProgress, "runtime-synchronized progress never moves backwards");
      previousProgress = progress;
      final snapshot = runtime.snapshot();
      if (Int64.compare(snapshot.trajectoryTag, Int64.ofInt(0)) != 0) {
        final runtimeTime = Int64.toFloat(snapshot.trajectoryTagTimeNs) / 1000000000.0;
        check(Math.abs(progress - Math.min(1.0, runtimeTime / move.durationSeconds())) < 1e-6,
          "progress follows the runtime trajectory tag clock");
      }
    }

    for (cycle in 0...2) {
      machine.hold();
      var stopTicks = 0;
      while (runtime.snapshot().sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD) {
        check(!machine.update(), "held motion does not submit host-clock samples");
        simulationHarness.step(Int64.ofInt(tick++));
        stopTicks += 1;
        if (stopTicks > 200) throw "runtime stop did not settle";
      }
      final heldPosition = robot.snapshot().positions.get(0);
      machine.resume();
      while (machine.isHolding()) {
        machine.update();
        simulationHarness.step(Int64.ofInt(tick++));
        stopTicks += 1;
        if (stopTicks > 400) throw "held motion did not resume";
      }
      near(robot.snapshot().positions.get(0),
        heldPosition, "resume starts at the runtime-reported stop position", 1e-4);
      check(machine.progress() + 1e-9 >= previousProgress,
        'progress never moves backwards across hold/resume cycle $cycle');
      previousProgress = machine.progress();
      for (_ in 0...4) {
        machine.update();
        simulationHarness.step(Int64.ofInt(tick++));
        final progress = machine.progress();
        check(progress + 1e-9 >= previousProgress, "progress remains monotonic after resuming");
        previousProgress = progress;
      }
    }
    while (machine.isMoving()) {
      machine.update();
      simulationHarness.step(Int64.ofInt(tick++));
      if (tick > 2000) throw "held trajectory did not complete";
    }
    check(!machine.isHolding() && machine.queueDepth() == 0, "repeated hold/resume leaves no buffered motion");
    near(robot.snapshot().positions.get(0), 0.06, "repeated hold/resume reaches the planned endpoint", 1e-5);
    simulationHarness.dispose();

    final queuedBlueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.08, 0.2);
    final queuedSimulationHarness = SimulationHarness(0.01);
    final queuedSimulation = queuedSimulationHarness.simulation;
    final queuedRuntime = queuedSimulation.addRobot(queuedBlueprint.runtime);
    final queuedRobot = SimulatedRobot("queued-hold",
      queuedRuntime,
      queuedBlueprint.model.name,
      [for (link in queuedBlueprint.model.links) link.name],
      [for (joint in queuedBlueprint.model.joints) joint.name]);
    final recording = RobotRecording();
    final queuedMachine = MotionSystem.fromBlueprint(RecordingRobot(queuedRobot, recording), queuedBlueprint);
    queuedMachine.queueAxes([AxisTarget("x", 0.02)], options);
    queuedMachine.queueAxes([AxisTarget("x", 0.05)], options);
    final firstTag = switch (recording.commands[0]) {
      case RobotCommand.ExecutionPlan(plan):
        plan.planId;
      case _:
        Int64.ofInt(0);
    };
    tick = 0;
    while (Int64.compare(queuedRuntime.snapshot().trajectoryTag, firstTag) == 0
      || Int64.compare(queuedRuntime.snapshot().trajectoryTag,
      Int64.ofInt(0)) == 0) {
      queuedMachine.update();
      queuedSimulationHarness.step(Int64.ofInt(tick++));
      if (tick > 2000) throw "queued trajectory did not reach its second move";
    }
    queuedMachine.hold();
    while (queuedRuntime.snapshot().sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD) {
      queuedMachine.update();
      queuedSimulationHarness.step(Int64.ofInt(tick++));
      if (tick > 2200) throw "second queued trajectory did not stop";
    }
    final queuedHoldPosition = queuedRobot.snapshot().positions.get(0);
    queuedMachine.resume();
    while (queuedMachine.isMoving()) {
      queuedMachine.update();
      queuedSimulationHarness.step(Int64.ofInt(tick++));
      if (tick > 3000) throw "second queued trajectory did not resume";
    }
    check(queuedRobot.snapshot().positions.get(0) >= queuedHoldPosition - 1e-4,
      "second queued trajectory resumes from its stop path");
    near(queuedRobot.snapshot().positions.get(0), 0.05, "hold during a queued trajectory preserves later motion", 1e-5);
    queuedSimulationHarness.dispose();

    final squareBlueprint =
      MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(80, 80,
      80)),
      0.08,
      0.2);
    final squareSimulationHarness = SimulationHarness(0.01);
    final squareSimulation = squareSimulationHarness.simulation;
    final squareRuntime = squareSimulation.addRobot(squareBlueprint.runtime);
    final squareRobot = SimulatedRobot("square-hold",
      squareRuntime,
      squareBlueprint.model.name,
      [for (link in squareBlueprint.model.links) link.name],
      [for (joint in squareBlueprint.model.joints) joint.name]);
    final squareMachine = MotionSystem.fromBlueprint(squareRobot, squareBlueprint);
    homeGantryFixture(squareBlueprint, squareRuntime, squareSimulationHarness, squareRobot, squareMachine);
    final squareHome = squareRobot.snapshot().positions.toArray();
    final squareX = squareMachine.axis("x");
    final squareY = squareMachine.axis("y");
    final squareZ = squareMachine.axis("z");
    if (squareX == null) throw "Square-hold gantry has no X axis";
    if (squareY == null) throw "Square-hold gantry has no Y axis";
    if (squareZ == null) throw "Square-hold gantry has no Z axis";
    final origin = PathPoint(squareX.logicalPosition(squareHome),
      squareY.logicalPosition(squareHome),
      squareZ.logicalPosition(squareHome));
    final east = PathPoint(origin.x + 0.02, origin.y, origin.z);
    final northeast = PathPoint(origin.x + 0.02, origin.y + 0.02, origin.z);
    final north = PathPoint(origin.x, origin.y + 0.02, origin.z);
    final squarePath = squareMachine.movePath(GeometricPath.lines([origin, east, northeast, north, origin]),
      PathPlanningOptions.exactStopMode(),
      MotionOptions(0.04, 0.2));
    var cornerStops = 0;
    for (segment in squarePath.segments()) {
      final state = squarePath.evaluate(Int64.toFloat(segment.timeFromStartNs) * 1e-9);
      for (corner in [east, northeast,
        north]) {
        if (Math.abs(state.positions[0] - corner.x) < 1e-8 && Math.abs(state.positions[1] - corner.y) < 1e-8
          && Math.abs(state.velocities[0]) < 1e-7 && Math.abs(state.velocities[1]) < 1e-7) {
          cornerStops++;
        }
      }
    }
    check(cornerStops >= 3, "TOPP-RA square stops at every authored corner");
    final squareReport = squareMachine.lastPathValidationReport;
    if (squareReport == null) throw "TOPP-RA path did not record validation";
    check(squareReport.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED
      && squareReport.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].method
      == TrajectoryCoreConstants.MK_CHECK_METHOD_SAMPLED,
      "TOPP-RA task-space check reports sampled path tolerance");
    check(squareReport.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
      == TrajectoryCoreConstants.MK_CHECK_UNCHECKED,
      "TOPP-RA reports jerk as unchecked");
    var invalidPathRejected = false;
    try squareMachine.queuePath(GeometricPath([
      LineSegment(PathPoint(0.0, 0.0, 0.0), PathPoint(10.0, 0.0, 0.0))
    ])) catch (_:Exception) invalidPathRejected = true;
    check(invalidPathRejected
      && squareMachine.lastPathValidationReport == null && squareMachine.lastPathPlanningDiagnostics.length == 0,
      "failed path planning clears the prior validation report and diagnostics");
    tick = 0;
    var reachedThirdLeg = false;
    while (squareMachine.isMoving()) {
      squareMachine.update();
      squareSimulationHarness.step();
      tick++;
      final position = squareRobot.snapshot().positions;
      if (position.get(1) > 0.019 && position.get(0) < 0.019) {
        reachedThirdLeg = true;
        break;
      }
      if (tick > 3000) throw "square path did not reach its third leg";
    }
    check(reachedThirdLeg, "square hold test reaches the third path leg");
    squareMachine.hold();
    while (squareRuntime.snapshot().sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD) {
      squareMachine.update();
      squareSimulationHarness.step();
      tick++;
      if (tick > 3400) throw "square third-leg stop did not settle";
    }
    final stopped = squareRobot.snapshot().positions;
    squareMachine.resume();
    var previousX = stopped.get(0);
    while (squareMachine.isMoving()) {
      squareMachine.update();
      squareSimulationHarness.step();
      tick++;
      final position = squareRobot.snapshot().positions;
      if (previousX > 0.0001 && position.get(0) > 0.0001) {
        check(Math.abs(position.get(1) - north.y) < 0.001, "square resume stays on the third path leg");
        check(position.get(0) <= previousX + 1e-5, "square resume does not jump backwards along the third leg");
      }
      previousX = position.get(0);
      if (tick > 5000) throw "square path did not complete after resume";
    }
    near(squareRobot.snapshot().positions.get(0), origin.x, "square path resumes to its final X endpoint", 1e-5);
    near(squareRobot.snapshot().positions.get(1), origin.y, "square path resumes to its final Y endpoint", 1e-5);
    squareSimulationHarness.dispose();
  }

  /**
   * Holds at every other tick of one streamed move and checks each stop. The
   * move accelerates and brakes at the requested planning limit, so holds during
   * those phases catch a stop that adds its own deceleration on top, and
   * holds around the streaming refill points catch a stop that runs out of
   * queued path.
   */
  public function testHoldDecelerationStaysWithinLimitsThroughoutMove():Void {
    final limit = 0.4;
    final target = 0.15;
    var moveTicks = 0;
    var holdTick = 2;
    var worstAcceleration = 0.0;
    var worstTick = -1;
    final blueprint =
      MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(200, 150,
      100)),
      0.1,
      limit);
    final load = materia.robot.model.DriveLoads.basicForAxis(blueprint.model, "x");
    if (load == null || !(load.stepResolution() > 0)) throw "Hold fixture needs an emitted-step resolution";
    final halfStep = 0.5 * load.stepResolution();
    while (moveTicks == 0 || holdTick < moveTicks) {
      final simulationHarness = SimulationHarness(0.01);
      final simulation = simulationHarness.simulation;
      final runtime = simulation.addRobot(blueprint.runtime);
      final robot = SimulatedRobot("hold-sweep",
        runtime,
        blueprint.model.name,
        [for (link in blueprint.model.links) link.name],
        [for (joint in blueprint.model.joints) joint.name]);
      final machine = MotionSystem.fromBlueprint(robot, blueprint);
      homeGantryFixture(blueprint, runtime, simulationHarness, robot, machine);
      final move = planned(machine.moveAxes([AxisTarget("x", target)], MotionOptions(0.05, limit)));
      if (moveTicks == 0) moveTicks = Math.ceil(move.durationSeconds() / 0.01);
      var tick = 0;
      final positions:Array<Float> = [];
      final counters:Array<Float> = [];
      function sample():Void {
        final observation = robot.snapshot();
        positions.push(observation.setpointPositions.get(0));
        counters.push(observation.positions.get(0));
      }
      for (_ in 0...holdTick) {
        try machine.update() catch (error:Exception)
          throw 'Hold sweep at hold=$holdTick tick=$tick fault=${robot.snapshot().faultCode}: $error';
        simulationHarness.step();
        tick++;
        sample();
      }
      machine.hold();
      for (_ in 0...40) {
        try machine.update() catch (error:Exception)
          throw 'Hold sweep at hold=$holdTick tick=$tick fault=${robot.snapshot().faultCode}: $error';
        simulationHarness.step();
        tick++;
        sample();
      }
      var peak = 0.0;
      var backwards = false;
      for (index in 2...positions.length) {
        peak = Math.max(peak,
          Math.abs(positions[index] - 2.0 * positions[index - 1] + positions[index - 2]) / (0.01 * 0.01));
        if (positions[index] < positions[index - 1] - 1e-9) backwards = true;
      }
      if (peak > worstAcceleration) {
        worstAcceleration = peak;
        worstTick = holdTick;
      }
      check(!backwards, 'hold at tick $holdTick never reverses along the path');
      final last = positions[positions.length - 1];
      check(last <= target + 1e-9, 'hold at tick $holdTick commands a stop within the planned move');
      final lastCounter = counters[counters.length - 1];
      check(lastCounter <= target + halfStep + 1e-9,
        'hold at tick $holdTick keeps the emitted endpoint within its half-step bound');
      near(lastCounter, last, 'held counter follows its continuous stop reference at tick $holdTick', halfStep + 1e-9);
      check(Math.abs(lastCounter - counters[counters.length - 2]) < 1e-9,
        'hold at tick $holdTick leaves the emitted counter at rest');
      for (index in 2...counters.length) {
        check(counters[index] >= counters[index - 1] - 1e-9, 'hold at tick $holdTick never reverses emitted steps');
        // Each position has at most half a step of error; weights 1,-2,1 sum to four halves.
        final sampledAcceleration = Math.abs(counters[index] - 2 * counters[index - 1] + counters[index - 2])
          / (0.01 * 0.01);
        check(sampledAcceleration <= limit * 1.05 + 4 * halfStep / (0.01 * 0.01),
          'hold at tick $holdTick respects the derived counter acceleration envelope');
      }
      check(Math.abs(last - positions[positions.length - 2]) < 1e-9, 'hold at tick $holdTick comes to rest');
      final session = runtime.snapshot().sessionState;
      check(session == RobotKitRuntimeConstants.RK_SESSION_HELD
        || (session == RobotKitRuntimeConstants.RK_SESSION_IDLE && Math.abs(last - target) < 1e-5),
        'hold at tick $holdTick pauses or completes its path');
      simulationHarness.dispose();
      holdTick += 2;
    }
    check(worstAcceleration <= limit * 1.05,
      'every hold stays within the requested acceleration limit (worst ${worstAcceleration} at tick $worstTick, cap $limit)');
  }

  public function testImmediateMotionReplacesNativeQueue():Void {
    final axis = LinearAxis(23, 10, 80);
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(axis, "x", 0.08, 0.4);
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("replace-queue",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final recording = RobotRecording();
    final instrumented = RecordingRobot(robot, recording);
    final machine = MotionSystem.fromBlueprint(instrumented, blueprint);
    final options = MotionOptions(0.05, 0.2);

    machine.moveAxes([AxisTarget("x", 0.06)], options);
    machine.moveAxes([AxisTarget("x", 0.01)], options);
    check(recording.commands.length == 2, 'immediate replacement submits the replacement plan: ${recording.commands}');
    switch recording.commands[1] {
      case ExecutionPlan(_):
        check(true, "immediate replacement submits the new plan");
      case JointTargets(_, _):
        throw "immediate replacement did not submit a plan";
      case Hold | Resume | Abort | FeedOverride(_):
        throw "immediate replacement unexpectedly submitted a lifecycle command";
    }
    runMotion(machine, simulationHarness);
    near(robot.snapshot().positions.get(0), 0.01, "immediate motion replaces stale native trajectory motion", 1e-5);
    simulationHarness.dispose();
  }

  public function testSmoothReplacementRetriesLateSubmission():Void {
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(LinearAxis(23, 10, 80), "x", 0.08, 0.4);
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final base = SimulatedRobot("retry-replacement",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final robot = LaggingRobot(base);
    final machine = MotionSystem.fromBlueprint(robot, blueprint);
    final options = MotionOptions(0.05, 0.2);
    machine.moveAxes([AxisTarget("x", 0.06)], options);
    for (tick in 0...5) {
      machine.update();
      simulationHarness.step(Int64.ofInt(tick));
    }
    // Exercise the same transaction with a certified source and a non-Trajectory
    // candidate. The callback needs the exact law clock, not an inverted joint q.
    final source = @:privateAccess machine.activeTrajectory;
    if (source == null) throw "expected active trajectory for replacement test";
    final stream = @:privateAccess machine.stream;
    final initial = source.evaluate(0.0);
    final limits = ValidationLimits(source.jointCount(), Int64.ofInt(1), Int64.ofInt(0));
    for (joint in 0...source.jointCount()) {
      // This fixture includes the geared screw in rad/s and rad/s².
      limits.velocity(joint, 200.0);
      limits.acceleration(joint, 1000.0);
    }
    final tolerance = [for (_ in initial.positions) 1e-6];
    final certified = ExecutionPlan.create(source,
      limits,
      Int64.ofInt(987),
      {positions: initial.positions, velocities: initial.velocities, accelerations: initial.accelerations},
      {position: tolerance, velocity: tolerance, acceleration: tolerance});
    var generated = 0;
    var discarded = 0;
    var submitted = 0;
    final unrelatedStream = materia.motion.robot.TrajectoryStream(robot, true);
    final wrongOwner = unrelatedStream.replaceTimedWithRetry(certified,
      () -> robot.snapshot(),
      {ownerPeriodSeconds: 0.01, marginPeriods: 2, requireOwnedPublication: true},
      (state, sourceNs) -> {
        generated++;
        return 1;
      },
        (planned, state, observation, anchorNs) -> {
      submitted++;
      return planned;
    },
      planned -> discarded++);
    check(wrongOwner == null && generated == 0 && submitted == 0 && discarded == 0,
      "an unowned runtime publication refuses before deriving a replacement source state");
    final candidate = stream.replaceTimedWithRetry(certified,
      () -> robot.snapshot(),
      {ownerPeriodSeconds: 0.01, marginPeriods: 2},
      (state, sourceNs) -> {
        final expected = certified.evaluate(Int64.toFloat(sourceNs) * 1e-9);
        for (joint in 0...state.positions.length) {
          near(state.positions[joint],
            expected.positions[joint],
            "replacement uses certified source clock",
            0);
        }
        generated++;
        return {sourceNs: sourceNs, ordinal: generated};
      },
        (planned, state, observation, anchorNs) -> {
      submitted++;
      final chunkStart = @:privateAccess stream.references.get(Int64.toStr(observation.trajectoryTag));
      check(chunkStart != null, "replacement resolves the executing publication tag");
      final origin = Int64.sub(observation.trajectoryTimeNs,
        Int64.add(Trajectory.nanoseconds(chunkStart ?? throw Exception("Missing chunk start")),
        observation.trajectoryTagTimeNs));
      check(Int64.compare(planned.sourceNs, Int64.sub(anchorNs, origin)) == 0,
        "replacement preserves integer source clock and chunk offset");
      if (submitted == 1) {
        throw RobotRuntimeError(RobotKitRuntimeConstants.RK_ERROR_INVALID_STATE,
          "fixture.replacement");
      }
      return planned;
    },
      planned -> {
      discarded++;
    });
    check(candidate != null && candidate.ordinal == 2 && generated == 2 && discarded == 1,
      "certified replacement retries once and releases only rejected candidate");
    certified.dispose();
    robot.lateRejections = 1;
    final replacement = machine.moveAxes([AxisTarget("x", 0.04)], options);
    check(replacement != null, "one late rejection is retried from a fresh snapshot");
    check(robot.replacementAttempts == 2, "late replacement submits exactly one retry");
    check(Int64.compare(robot.lastReplacementLeadNs, Int64.ofInt(20000000)) >= 0,
      "smooth replacement anchors at least two owner periods ahead");
    runMotion(machine, simulationHarness);
    near(base.snapshot().positions.get(0), 0.04, "retried replacement reaches target", 1e-5);
    robot.lateRejections = 2;
    machine.moveAxes([AxisTarget("x", 0.06)], options);
    for (tick in 0...5) {
      machine.update();
      simulationHarness.step(Int64.ofInt(tick + 500));
    }
    final fallback = machine.moveAxes([AxisTarget("x", 0.02)], options);
    check(fallback == null && machine.isMoving(), "two late rejections defer the target behind a stop");
    check(robot.lateRejections == 0, "stop-first fallback follows exactly two rejected attempts");
    runMotion(machine, simulationHarness);
    near(base.snapshot().positions.get(0), 0.02, "stop-first fallback reaches target", 1e-5);
    simulationHarness.dispose();
  }

  public function testPublishedClockSuccessorHold():Void {
    for (withSuccessor in [true, false]) {
      final blueprint = MachineKitRobotCompiler.compileLinearAxis(LinearAxis(23, 10, 80), "x", 0.08, 0.4);
      for (joint in blueprint.model.joints) {
        joint.limits.setJerk(joint.type == JointType.Prismatic ? 10.0 : 100000.0,
          "Synthetic successor-clock fixture envelope, not a hardware rating");
      }
      final deployment = RobotRuntimeCompiler.compile(blueprint.model,
        materia.robot.profile.RobotProfile(),
        blueprint.runtime.revision,
        blueprint.runtime.calibrationRevision);
      final harness = SimulationHarness(0.001);
      final runtime = harness.simulation.addRobot(deployment);
      final robot = SimulatedRobot("published-successor",
        runtime,
        blueprint.model.name,
        [for (link in blueprint.model.links) link.name],
        [for (joint in blueprint.model.joints) joint.name]);
      final origin = robot.snapshot().setpointPositions.get(0);
      final whole = Trajectory.fromSegments([{
        timeFromStartNs: Int64.ofInt(0),
        durationNs: Trajectory.nanoseconds(3.0),
        coefficients: [[origin, 0.0, 0.0, 0.1 / 27.0, -0.15 / 81.0, 0.06 / 243.0]]
      }]);
      final firstMotion = whole.sliceTicks(Int64.ofInt(0), Trajectory.nanoseconds(1.5));
      final nextMotion = whole.sliceTicks(Trajectory.nanoseconds(1.5), Trajectory.nanoseconds(3.0));
      final limits = ValidationLimits(1,
        Int64.ofInt(blueprint.runtime.revision),
        Int64.ofInt(blueprint.runtime.calibrationRevision));
      limits.velocity(0, 0.08);
      limits.acceleration(0, 0.4);
      limits.jerk(0, 1.0);
      function plan(motion:Trajectory, id:Int):ExecutionPlan {
        final state = motion.evaluate(0.0);
        return ExecutionPlan.create(motion,
          limits,
          Int64.ofInt(id),
          {positions: state.positions, velocities: state.velocities, accelerations: state.accelerations},
          {position: [1e-6], velocity: [1e-6], acceleration: [1e-6]});
      }
      final firstPlan = plan(firstMotion, 960);
      final nextPlan = plan(nextMotion, 961);
      firstPlan.markContinuing();
      final session = materia.motion.robot.MotionSession();
      final settings = materia.motion.robot.PublishedPathClockSettings(0.001, 60, 0.001);
      final first = materia.motion.robot.PlanExecutor(robot, [0], session, null, null, settings);
      final next = materia.motion.robot.PlanExecutor(robot, [0], session, null, null, settings);
      first.start(firstPlan, false);
      if (withSuccessor) next.start(nextPlan, true);
      var tick = 0;
      function step():Void {
        try {
          first.update();
          next.update();
        } catch (error:Exception) {
          final observed = robot.snapshot();
          throw 'Successor ownership withSuccessor=$withSuccessor tick=$tick fault=${observed.faultCode} '
            + 'native=${observed.sessionState} host=${session.state} active=${observed.trajectoryActive} '
            + 'tag=${Int64.toStr(observed.trajectoryTag)} tagNs=${Int64.toStr(observed.trajectoryTagTimeNs)} '
            + 'sourceNs=${Int64.toStr(observed.trajectoryTimeNs)} queue=${observed.trajectoryQueueDepth}: $error';
        }
        harness.step(Int64.ofInt(tick++));
      }
      for (_ in 0...1480) step();
      check(!first.completed, "predecessor is still executing when HOLD is requested");
      if (withSuccessor) first.hold();
      for (_ in 0...220) step();
      check(runtime.snapshot().sessionState == RobotKitRuntimeConstants.RK_SESSION_HELD,
        "boundary HOLD or ready underflow stop settles on the published source");
      if (withSuccessor) {
        check(next.elapsedSeconds > 0, "ready stop crosses into the queued successor");
        check(first.completed, "a consumed predecessor retires while the shared session is Held");
        check(!next.completed, "the physically Held successor remains owned");
        check(first.heldSource() == null, "a retired predecessor cannot claim the Held source");
        final owned = next.heldSource();
        check(owned != null && owned.plan == nextPlan,
          "the observed successor supplies its retained materialized source");
        if (owned == null) throw "Held successor lost its observed source";
        near(robot.snapshot().setpointPositions.get(0),
          nextPlan.evaluate(Int64.toFloat(owned.timeNs) * 1e-9).positions[0],
          "Held successor owns the actual source position",
          1e-9);
      } else {
        check(session.state == Held, "host adopts the automatic ready stop as Held");
        check(!first.completed, "automatic stop retains the unconsumed source");
        check(next.heldSource() == null, "an unpublished successor cannot claim physical Held");
        final owned = first.heldSource();
        check(owned != null && owned.plan == firstPlan, "ready stop retains its actual materialized source");
        if (owned == null) throw "Ready stop lost its observed source";
        near(robot.snapshot().setpointPositions.get(0),
          firstPlan.evaluate(Int64.toFloat(owned.timeNs) * 1e-9).positions[0],
          "automatic ready stop remains on its source geometry",
          1e-9);
      }
      first.clear();
      next.clear();
      firstPlan.dispose();
      nextPlan.dispose();
      firstMotion.dispose();
      nextMotion.dispose();
      whole.dispose();
      harness.dispose();
    }
  }

  public function testPublishedClockIdleHold():Void testPublishedClockCompletedHold(true);

  public function testPublishedClockCompletedHold(idleOwner:Bool = false):Void {
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(LinearAxis(23, 10, 80), "x", 0.08, 0.4);
    for (joint in blueprint.model.joints) {
      joint.limits.setJerk(joint.type == JointType.Prismatic ? 10.0 : 100000.0,
        "Synthetic completed-clock fixture envelope, not a hardware rating");
    }
    final deployment = RobotRuntimeCompiler.compile(blueprint.model,
      materia.robot.profile.RobotProfile(),
      blueprint.runtime.revision,
      blueprint.runtime.calibrationRevision);
    deployment.channels.push(ProcessChannelDeclaration("clock.completed",
      ProcessEventValue.Digital(false)));
    final harness = SimulationHarness(0.001);
    final runtime = harness.simulation.addRobot(deployment);
    final robot = SimulatedRobot("published-completed",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final origin = robot.snapshot().setpointPositions.get(0);
    final whole = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Trajectory.nanoseconds(idleOwner ? 0.01 : 3.0),
      coefficients: [idleOwner ? [origin, 0.0, 0.0, 0.0, 0.0, 0.0] : [
        origin,
        0.0,
        0.0,
        0.1 / 27.0,
        -0.15 / 81.0,
        0.06 / 243.0
      ]]
    }]);
    // Preserve the exact curve in short pieces, as production lowering does.
    // The unsplit three-second quintic's conservative Bernstein clock bound
    // exceeds this synthetic J=10 envelope; no drive limit is enlarged.
    final pieces =
      [for (i in 0...(idleOwner ? 1 : 60)) whole.sliceTicks(Trajectory.nanoseconds(i * (idleOwner ? 0.01 : 0.05)),
      Trajectory.nanoseconds((i + 1) * (idleOwner ? 0.01 : 0.05)))];
    final motion = Trajectory.concatenate(pieces);
    for (piece in pieces) piece.dispose();
    whole.dispose();
    final limits = ValidationLimits(1,
      Int64.ofInt(blueprint.runtime.revision),
      Int64.ofInt(blueprint.runtime.calibrationRevision));
    limits.velocity(0, 0.08);
    limits.acceleration(0, 0.4);
    limits.jerk(0, 1.0);
    final start = motion.evaluate(0.0);
    final plan = ExecutionPlan.create(motion,
      limits,
      Int64.ofInt(962),
      {positions: start.positions, velocities: start.velocities, accelerations: start.accelerations},
      {position: [1e-6], velocity: [1e-6], acceleration: [1e-6]},
      [TimedEvent(Int64.ofInt(0), "clock.completed", EventValue.Digital(true), HoldPolicy.RestoreOnResume)]);
    final session = materia.motion.robot.MotionSession();
    final executor = materia.motion.robot.PlanExecutor(robot,
      [0],
      session,
      null,
      null,
      materia.motion.robot.PublishedPathClockSettings(0.001, 60, 0.001));
    var tick = 0;
    function step():Void {
      executor.update();
      harness.step(Int64.ofInt(tick++));
    }
    executor.start(plan);
    for (_ in 0...(idleOwner ? 0 : 2980)) step();
    if (idleOwner) {
      // Let the owner consume the final curve before the host can retire it.
      // This also happens for output-only blocks in a real CNC program.
      for (_ in 0...40) harness.step(Int64.ofInt(tick++));
      check(runtime.snapshot().sessionState == RobotKitRuntimeConstants.RK_SESSION_IDLE,
        "owner finished the published source before the local hold");
      executor.hold();
      for (_ in 0...3) step();
      check(session.state == Held && executor.heldSource() == null,
        "idle owner has no native held-source token for the local hold");
      final position = robot.snapshot().setpointPositions.get(0);
      executor.resume();
      check(session.state == Running && !executor.completed,
        "local resume leaves completion to the ordinary feedback-settling check");
      step();
      check(executor.completed && runtime.snapshot().sessionState == RobotKitRuntimeConstants.RK_SESSION_IDLE,
        "completed local hold retires without submitting dummy motion");
      near(robot.snapshot().setpointPositions.get(0), position, "local resume leaves the endpoint stationary", 1e-12);
      executor.clear();
      plan.dispose();
      motion.dispose();
      harness.dispose();
      return;
    }
    executor.hold();
    for (_ in 0...220) step();
    final source = executor.heldSource();
    check(source != null && Int64.compare(source.timeNs, motion.durationNanoseconds()) == 0,
      "ready stop can consume the certified final rest before reaching Held");
    check(switch runtime.channelValue("clock.completed") {
      case Digital(value):
        !value;
      case _:
        false;
    }, "completed Held source retains safe process latches");
    final heldPosition = robot.snapshot().setpointPositions.get(0);
    executor.resume();
    for (_ in 0...3) {
      executor.update();
      check(session.state == Running && !executor.completed,
        "empty Resume awaits the native owner rather than counting host polls");
    }
    for (_ in 0...4) step();
    check(session.state != Held && session.state != Holding,
      "pending Resume is not readopted from an old Held observation");
    check(runtime.snapshot().sessionState == RobotKitRuntimeConstants.RK_SESSION_IDLE,
      "empty published source resumes through the owner without dummy motion");
    check(executor.completed, "consumed published source retires after empty Resume");
    check(switch runtime.channelValue("clock.completed") {
      case Digital(value):
        value;
      case _:
        false;
    }, "empty Resume restores the source's process latches");
    near(robot.snapshot().setpointPositions.get(0),
      heldPosition,
      "empty Resume leaves the certified endpoint stationary",
      1e-12);
    executor.clear();
    plan.dispose();
    motion.dispose();
    harness.dispose();
  }

  public function testPublishedClockStream():Void {
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(LinearAxis(23, 10, 80), "x", 0.08, 0.4);
    for (joint in blueprint.model.joints) {
      joint.limits.setJerk(joint.type == JointType.Prismatic ? 10.0 : 100000.0,
        "Synthetic publication-clock fixture envelope, not a hardware rating");
    }
    final deployment = RobotRuntimeCompiler.compile(blueprint.model,
      materia.robot.profile.RobotProfile(),
      blueprint.runtime.revision,
      blueprint.runtime.calibrationRevision);
    final harness = SimulationHarness(0.001);
    final runtime = PendingRestartRuntime(harness.simulation.addRobot(deployment), deployment);
    final base = SimulatedRobot("published-clock",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final recording = RobotRecording();
    final robot = RecordingRobot(base, recording);
    final origin = base.snapshot().setpointPositions.get(0);
    final whole = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Trajectory.nanoseconds(3.0),
      coefficients: [[origin, 0.0, 0.0, 0.1 / 27.0, -0.15 / 81.0, 0.06 / 243.0]]
    }]);
    final pieces = [for (i in 0...60) whole.sliceTicks(Trajectory.nanoseconds(i * 0.05),
      Trajectory.nanoseconds((i + 1) * 0.05))];
    final motion = Trajectory.concatenate(pieces);
    for (piece in pieces) piece.dispose();
    whole.dispose();
    final limits = ValidationLimits(1,
      Int64.ofInt(blueprint.runtime.revision),
      Int64.ofInt(blueprint.runtime.calibrationRevision));
    limits.velocity(0, 0.08);
    limits.acceleration(0, 0.4);
    limits.jerk(0, 1.0);
    final start = motion.evaluate(0.0);
    final initial = ExecutionPlan.create(motion,
      limits,
      Int64.ofInt(950),
      {positions: start.positions, velocities: start.velocities, accelerations: start.accelerations},
      {position: [1e-6], velocity: [1e-6], acceleration: [1e-6]});
    final settings = materia.motion.robot.PublishedPathClockSettings(0.001, 60, 0.001);
    final executor = materia.motion.robot.PlanExecutor(robot, [0], null, null, null, settings);
    var tick = 0;
    function step():Void {
      executor.update();
      harness.step(Int64.ofInt(tick++));
    }
    executor.setFeedOverride(0.5);
    executor.start(initial);
    for (_ in 0...200) step();
    final idleFeedStart = runtime.snapshot().trajectoryTimeNs;
    for (_ in 0...20) step();
    check(Int64.compare(Int64.sub(runtime.snapshot().trajectoryTimeNs, idleFeedStart), Int64.ofInt(10000000)) == 0,
      "idle feed intent reaches the published owner and settles at half feed");
    executor.setFeedOverride(1.0);
    for (_ in 0...200) step();
    executor.setFeedOverride(2.0);
    var capped = false;
    for (command in recording.commands) {
      if (command is FeedOverride(value)) {
        check(value <= 1.0, "published executor never dispatches an override above 100 percent");
        if (value == 1.0) capped = true;
      }
    }
    check(capped, "published executor caps above-100-percent intent before dispatch");
    final overrideStart = runtime.snapshot().trajectoryTimeNs;
    var overrideEffectTicks = 0;
    executor.setFeedOverride(0.5);
    for (i in 0...250) {
      step();
      if (overrideEffectTicks == 0 && Int64.compare(Int64.sub(runtime.snapshot().trajectoryTimeNs, overrideStart),
        Int64.ofInt((i + 1) * 1000000)) < 0) {
        overrideEffectTicks = i + 1;
      }
    }
    check(overrideEffectTicks > 0 && overrideEffectTicks <= 50,
      "focused published override changes the observed source clock within 50 owner ticks");
    var before = runtime.snapshot().trajectoryTimeNs;
    for (_ in 0...20) step();
    check(Int64.compare(Int64.sub(runtime.snapshot().trajectoryTimeNs, before), Int64.ofInt(10000000)) == 0,
      "published stream executes settled half feed on its native clock");
    final holdStart = runtime.snapshot().trajectoryTimeNs;
    var holdOnsetTicks = 0;
    var heldTicks = 0;
    executor.hold();
    executor.resume(); // Early intent waits for a normal-planner rest start.
    for (i in 0...210) {
      step();
      final state = runtime.snapshot();
      if (holdOnsetTicks == 0 && Int64.compare(Int64.sub(state.trajectoryTimeNs, holdStart),
        Int64.ofInt((i + 1) * 500000)) < 0) {
        holdOnsetTicks = i + 1;
      }
      if (heldTicks == 0 && state.sessionState == RobotKitRuntimeConstants.RK_SESSION_HELD) heldTicks = i + 1;
    }
    check(holdOnsetTicks > 0 && holdOnsetTicks <= 10,
      "focused published HOLD changes the observed source clock within 10 owner ticks");
    println("PUBLISHED_CLOCK_STREAM " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
      std.json.JsonField("ownerPeriodSeconds", std.json.JsonValue.Number(0.001)),
      std.json.JsonField("widthPeriods", std.json.JsonValue.Integer(Int64.ofInt(60))),
      std.json.JsonField("overrideEffectBoundSeconds", std.json.JsonValue.Number(overrideEffectTicks * 0.001)),
      std.json.JsonField("holdOnsetBoundSeconds", std.json.JsonValue.Number(holdOnsetTicks * 0.001)),
      std.json.JsonField("timeToHeldSeconds", std.json.JsonValue.Number(heldTicks * 0.001)),
      std.json.JsonField("dispatchIncluded", std.json.JsonValue.Bool(false)),
      std.json.JsonField("exhaustiveWindowPhases", std.json.JsonValue.Bool(false))
    ]))));
    check(runtime.snapshot().sessionState == RobotKitRuntimeConstants.RK_SESSION_HELD,
      "normal plan executor reaches Held using its published stop");
    final held = runtime.snapshot().trajectoryTimeNs;
    final position = base.snapshot().setpointPositions.get(0);
    near(position,
      initial.evaluate(Int64.toFloat(held) * 1e-9).positions[0],
      "published HOLD remains on the source polynomial",
      1e-9);
    for (_ in 0...20) step();
    check(Int64.compare(runtime.snapshot().trajectoryTimeNs, held) == 0, "published HOLD keeps its source clock");
    for (command in recording.commands) {
      if (command is ExecutionPlan(value)) {
        final clock = value.pathClock;
        check(clock != null, "every normal stream publication retains its clock policy");
        if (clock != null && !value.endsAtRest) {
          final last = value.segments[value.segments.length - 1];
          check(Int64.compare(Int64.sub(Int64.add(last.timeFromStartNs, last.durationNs), clock.primaryDurationNs),
            settings.guardNs) >= 0,
            "every moving stream window retains complete stop support");
        }
      }
    }
    // Resume the retained materialized polynomial itself, rather than a new
    // point-to-point approximation of its remaining geometry.
    final retainedSource = initial.copyTrajectory();
    final remaining = retainedSource.sliceTicks(held, retainedSource.durationNanoseconds());
    retainedSource.dispose();
    final clockMotion = Trajectory.generateStateToState({position: [0.0], velocity: [0.0], acceleration: [0.0]},
      [remaining.durationSeconds()],
      {velocity: [1.0], acceleration: [10.0], jerk: [100.0]},
      {phase: false, targetVelocity: [1.0]});
    final sourceClock = PathTimeLaw.fromTrajectory(clockMotion);
    final resumedMotion = remaining.retimed(sourceClock, 1e-10);
    sourceClock.dispose();
    clockMotion.dispose();
    remaining.dispose();
    final resumedStart = resumedMotion.evaluate(0.0);
    final resumed = ExecutionPlan.create(resumedMotion,
      limits,
      Int64.ofInt(951),
      {
        positions: resumedStart.positions,
        velocities: resumedStart.velocities,
        accelerations: resumedStart.accelerations
      },
      {position: [1e-6], velocity: [1e-6], acceleration: [1e-6]});
    runtime.queueFull = 2;
    check(!executor.restartHeld(resumed), "pending restart ACK is flow control");
    check(!executor.restartHeld(resumed), "pending restart retains its prepared candidate");
    check(Int64.compare(runtime.snapshot().trajectoryTimeNs, held) == 0,
      "pending restart keeps the old Held source authoritative");
    check(runtime.restartSequences.length == 2 && runtime.restartSequences[0] == runtime.restartSequences[1],
      "pending ACK retries preserve the adapter command sequence");
    executor.hold();
    check(!executor.restartHeld(resumed), "restart waits for the later HOLD owner tick");
    step();
    check(runtime.snapshot().sessionState == RobotKitRuntimeConstants.RK_SESSION_HELD,
      "later HOLD cancels a pending rest-start publication");
    check(executor.restartHeld(resumed), "same candidate can be prepared anew after later HOLD");
    check(runtime.restartSequences[2] > runtime.restartSequences[1],
      "later HOLD supersedes the pending publication identity");
    check(runtime.restartSequences[2] == runtime.restartSequences[3],
      "owner-tick flow control preserves the new publication identity");
    for (_ in 0...4) step();
    check(runtime.snapshot().sessionState == RobotKitRuntimeConstants.RK_SESSION_EXECUTING,
      "certified Ruckig rest-start publication resumes the normal executor");
    before = runtime.snapshot().trajectoryTimeNs;
    for (_ in 0...20) step();
    check(Int64.compare(Int64.sub(runtime.snapshot().trajectoryTimeNs, before), Int64.ofInt(10000000)) == 0,
      "Held restart preserves the executor feed scale exactly once");
    while (!executor.completed && tick < 20000) step();
    check(executor.completed, "resumed published stream completes");
    near(base.snapshot().setpointPositions.get(0), origin + 0.01, "resumed source reaches its original endpoint", 1e-8);
    var typed = 0;
    var oldResume = 0;
    for (command in recording.commands) {
      switch command {
        case ExecutionPlan(value):
          final clock = value.pathClock;
          if (clock != null && clock.restartFromHeld) typed++;
        case Resume:
          oldResume++;
        case _:
      }
    }
    check(typed == 1 && oldResume == 0, "resume uses one typed publication and no old moving-source command");
    executor.clear();
    resumed.dispose();
    resumedMotion.dispose();
    initial.dispose();
    motion.dispose();
    harness.dispose();
  }

  public function testFreeRunningSmoothReplacement():Void {
    final blueprint = MachineKitRobotCompiler.compileLinearAxis(LinearAxis(23, 10, 80), "x", 0.08, 0.4);
    blueprint.replacementOwnerPeriodSeconds = 0.001;
    final simulationHarness = SimulationHarness(0.001);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("free-running-replacement",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final machine = MotionSystem.fromBlueprint(robot, blueprint);
    simulationHarness.start();
    machine.jog("x", 0.03, 1.0, 0.2);
    for (index in 0...12) {
      std.time.Clock.sleep(0.004);
      machine.update();
      final result = machine.jog("x", index % 2 == 0 ? 0.02 : 0.035, 0.5, 0.2);
      check(result != null || machine.isMoving(), "free-running jog applies a replacement or defers behind a stop");
      final observation = robot.snapshot();
      check(Math.abs(observation.velocities.get(0)) <= blueprint.axes[0].maxVelocity + 1e-5,
        "free-running replacement stays within velocity limit");
      check(observation.positions.get(0) >= -1e-6 && observation.positions.get(0) <= 0.08 + 1e-6,
        "free-running replacement stays within travel limits");
    }
    simulationHarness.stop();
    simulationHarness.dispose();
  }

  /**
   * Replacing motion while moving and resuming after a hold must stay
   * within the requested joint acceleration limit on the execution path.
   */
  public function testMotionChangesStayWithinLimits():Void {
    final limit = 0.4;
    for (queueSupport in [true]) {
      final label = "buffered";
      var worstReplace = 0.0;
      var worstJog = 0.0;
      var worstResume = 0.0;
      var worstReplaceTick = -1;
      var worstJogTick = -1;
      var worstResumeTick = -1;
      var eventTick = 4;
      while (eventTick < 330) {
        final replaced = gantryReferenceTrial(queueSupport,
          eventTick,
          machine -> machine.moveAxes([AxisTarget("x", 0.02)], MotionOptions(0.05, limit)),
          false);
        final replacePeak = peakSecondDifference(replaced);
        if (replacePeak > worstReplace) {
          worstReplace = replacePeak;
          worstReplaceTick = eventTick;
        }
        near(replaced[replaced.length - 1],
          0.02,
          '$label move replaced at tick $eventTick reaches its new target',
          1e-5);
        var furthest = 0.0;
        for (position in replaced) furthest = Math.max(furthest, position);
        check(furthest <= 0.15 + 1e-9, '$label move replaced at tick $eventTick stays within the first move');

        final jogged = gantryReferenceTrial(queueSupport, eventTick, machine -> machine.jog("x", -0.04, 0.5), false);
        final jogPeak = peakSecondDifference(jogged);
        if (jogPeak > worstJog) {
          worstJog = jogPeak;
          worstJogTick = eventTick;
        }

        final resumed = gantryReferenceTrial(queueSupport, eventTick, machine -> machine.hold(), true);
        final resumePeak = peakSecondDifference(resumed);
        if (resumePeak > worstResume) {
          worstResume = resumePeak;
          worstResumeTick = eventTick;
        }
        near(resumed[resumed.length - 1],
          0.15,
          '$label move held and resumed at tick $eventTick reaches its target',
          1e-5);
        eventTick += 8;
      }
      check(worstReplace <= limit * 1.05,
        '$label move replaced while moving stays within the limit (worst $worstReplace at tick $worstReplaceTick)');
      check(worstJog <= limit * 1.05,
        '$label jog while moving stays within the limit (worst $worstJog at tick $worstJogTick)');
      check(worstResume <= limit * 1.05,
        '$label resume stays within the limit (worst $worstResume at tick $worstResumeTick)');
    }
  }

  /**
   * A jog issued while the same axis is jogging changes speed or direction
   * without stopping first, within the requested acceleration limit, on the plan path.
   */
  public function testContinuousJog():Void {
    final limit = 0.4;
    for (queueSupport in [true]) {
      final label = "buffered";
      for (secondVelocity in [0.043, 0.02, -0.04]) {
        var eventTick = 10;
        while (eventTick <= 150) {
          var continued = false;
          final positions = gantryReferenceTrial(queueSupport, eventTick, machine -> {
            continued = machine.jog("x",
              secondVelocity,
              1.0) != null;
          }, false, machine -> machine.jog("x", 0.04, 2.0));
          final context = '$label jog changed to $secondVelocity at tick $eventTick';
          check(continued, '$context continues without stopping first');
          check(peakSecondDifference(positions) <= limit * 1.05,
            '$context stays within the limit (peak ${peakSecondDifference(positions)})');
          // Count ticks at rest before the motion finally settles.
          var settled = positions.length - 1;
          while (settled > 0 && Math.abs(positions[settled] - positions[settled - 1]) < 1e-12) settled--;
          var pauses = 0;
          for (index in (eventTick + 1)...settled) {
            if (Math.abs(positions[index] - positions[index - 1])
              < 1e-12) {
              pauses++;
            }
          }
          // A reversal passes through zero speed, but never dwells there.
          check(pauses <= (secondVelocity < 0.0 ? 1 : 0), '$context never pauses ($pauses)');
          eventTick += 20;
        }
      }
    }
  }

  /**
   * A replacement that arrives after its committed point is rejected
   * explicitly; the original jog remains safe and completes normally.
   */
  public function testLateJogReplacementRejectsLateArrival():Void {
    final blueprint = gantryBlueprint();
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = LaggingRobot(SimulatedRobot("late-splice",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]));
    final machine = MotionSystem.fromBlueprint(robot, blueprint);
    homeGantryFixture(blueprint, runtime, simulationHarness, robot, machine);
    final homeX = robot.snapshot().positions.get(0);
    final originalJog = planned(machine.jog("x", 0.04, 2.5));
    final positions:Array<Float> = [];
    final counters:Array<Float> = [];
    final load = materia.robot.model.DriveLoads.basicForAxis(blueprint.model, "x");
    if (load == null || !(load.stepResolution() > 0)) throw "Delayed jog needs an emitted-step resolution";
    final halfStep = 0.5 * load.stepResolution();
    function sample():Void {
      final observation = robot.snapshot();
      positions.push(observation.setpointPositions.get(0));
      counters.push(observation.positions.get(0));
    }
    var tick = 0;
    function step():Void {
      machine.update();
      simulationHarness.step();
      tick++;
      sample();
      if (tick > 2000) throw "late jog splice did not settle";
    }
    // The slower physical axis needs a longer jog. Let the bounded stream
    // queue its final deceleration before deliberately delaying a replacement.
    for (_ in 0...80) step();
    check(Int64.compare(robot.snapshot().trajectoryDurationNs, Trajectory.nanoseconds(originalJog.durationSeconds()))
      >= 0,
      "late replacement starts after the entire original jog is queued");
    robot.lagging = true;
    check(machine.jog("x", 0.02, 1.0) != null, "jog change is planned as a continuation");
    for (_ in 0...8) step();
    throws(() -> robot.release(), "late native replacement is rejected explicitly");
    for (_ in 0...250) {
      simulationHarness.step();
      tick++;
      sample();
    }
    check(peakSecondDifference(positions) <= 0.4 * 1.05,
      'original jog stays within the limit (peak ${peakSecondDifference(positions)})');
    near(positions[positions.length - 1],
      homeX + 0.1, "rejected replacement leaves the original jog to complete", 1e-5);
    near(counters[counters.length - 1],
      positions[positions.length - 1],
      "rejected replacement preserves emitted endpoint within half a step",
      halfStep + 1e-9);
    check(peakSecondDifference(counters) <= peakSecondDifference(positions) + 4 * halfStep / (0.01 * 0.01) + 1e-9,
      "rejected replacement preserves the counter acceleration envelope");
    simulationHarness.dispose();
  }

  /**
   * Holding and resuming along a path with an arc, and along a blended
   * corner, stays on the path and within the joint limits.
   */
  public function testPathHoldsStayOnPathWithinLimits():Void {
    final limit = 0.4;
    final blueprint = gantryBlueprint();
    function home(id:String):Float {
      for (axis in blueprint.axes) {
        if (axis.id == id) return axis.homePosition;
      }
      throw 'Gantry blueprint has no "$id" axis';
    }
    final origin = PathPoint(home("x"), home("y"), home("z"));
    // A line, a quarter arc tangent to it, and a line tangent to the arc.
    function arcPath():GeometricPath return GeometricPath([
      LineSegment(origin, PathPoint(origin.x + 0.05, origin.y, origin.z)),
      ArcSegment(PathPoint(origin.x + 0.05, origin.y + 0.03, origin.z), 0.03, -Math.PI * 0.5, Math.PI * 0.5),
      LineSegment(PathPoint(origin.x + 0.08, origin.y + 0.03, origin.z),
        PathPoint(origin.x + 0.08, origin.y + 0.05, origin.z))
    ]);
    function arcDistance(x:Float, y:Float):Float {
      final angle = Math.atan2(y - origin.y - 0.03, x - origin.x - 0.05);
      final radial = Math.sqrt((x
        - origin.x - 0.05) * (x - origin.x - 0.05) + (y - origin.y - 0.03) * (y - origin.y - 0.03));
      final onArc = angle >= -Math.PI * 0.5 && angle <= 0.0 ? Math.abs(radial - 0.03) : 1.0;
      return Math.min(onArc,
        Math.min(segmentDistance(x, y, origin.x, origin.y, origin.x + 0.05, origin.y),
        segmentDistance(x, y, origin.x + 0.08, origin.y + 0.03, origin.x + 0.08, origin.y + 0.05)));
    }
    function cornerDistance(x:Float,
        y:Float):Float return Math.min(segmentDistance(x, y, origin.x, origin.y, origin.x + 0.05, origin.y),
      segmentDistance(x, y, origin.x + 0.05, origin.y, origin.x + 0.05, origin.y + 0.05));
    final cases:Array<{label:String, begin:(MotionSystem) -> Void, distance:(Float, Float) -> Float}> = [
      {
        label: "arc path",
        distance: arcDistance,
        begin: machine -> machine.movePath(arcPath(),
          PathPlanningOptions.exactStopMode(),
          MotionOptions(0.05, limit))
      },
      {
        label: "exact-stop corner",
        distance: cornerDistance,
        begin: machine -> machine.movePath(GeometricPath.lines([
          origin,
          PathPoint(origin.x + 0.05, origin.y, origin.z),
          PathPoint(origin.x + 0.05, origin.y + 0.05, origin.z)
        ]),
          PathPlanningOptions.exactStopMode(),
          MotionOptions(0.05, limit))
      }
    ];
    for (queueSupport in [true]) {
      final mode = "buffered";
      for (entry in cases) {
        // Blend mode changes velocity at a corner by design, so compare with
        // the uninterrupted move rather than the bare limit.
        final baselineTrace = rigTrialTrace(gantryRig(queueSupport), 0, _ -> {}, false, entry.begin);
        final baseline = baselineTrace.references;
        final halfSteps = [for (id in ["x", "y"]) {
          final load = materia.robot.model.DriveLoads.basicForAxis(blueprint.model, id);
          if (load == null || !(load.stepResolution() > 0)) throw "Path hold needs an emitted-step resolution";
          0.5 * load.stepResolution();
        }];
        // Time-warping changes which 10 ms sample straddles a blended corner;
        // keep a small absolute allowance on this discrete second difference.
        final allowed = [for (joint in 0...2) Math.max(0.4, jointPeak(baseline, joint)) * 1.05 + 0.01];
        final eventTicks = baseline.length;
        var eventTick = 3;
        while (eventTick < eventTicks) {
          final trace = rigTrialTrace(gantryRig(queueSupport), eventTick, machine -> machine.hold(), true, entry.begin);
          final positions = trace.references;
          final context = '$mode ${entry.label} held at tick $eventTick';
          for (joint in 0...2) {
            check(jointPeak(positions, joint) <= allowed[joint],
              '$context keeps joint $joint within its limit (peak ${jointPeak(positions, joint)})');
          }
          for (joint in 0...2) {
            check(jointPeak(trace.counters, joint) <= allowed[joint] + 4 * halfSteps[joint] / (0.01 * 0.01),
              '$context keeps counter $joint within the quantization envelope');
            near(trace.counters[trace.counters.length - 1][joint],
              positions[positions.length - 1][joint],
              '$context ends within half a step on joint $joint',
              halfSteps[joint] + 1e-9);
          }
          var furthest = 0.0;
          for (position in trace.counters) furthest = Math.max(furthest, entry.distance(position[0], position[1]));
          check(furthest <= 2e-5, '$context stays on the path (off by $furthest)');
          final end = trace.counters[trace.counters.length - 1];
          final expectedEnd = baselineTrace.counters[baselineTrace.counters.length - 1];
          check(Math.abs(end[0] - expectedEnd[0]) <= 1e-5 && Math.abs(end[1] - expectedEnd[1]) <= 1e-5,
            '$context reaches the path end');
          eventTick += 9;
        }
      }
    }
  }

  /**
   * A dual-motor axis whose motors have different gearing keeps each joint
   * within its own limits, and the motors coordinated, through holds,
   * resumes, and replacement moves.
   */
  public function testDualMotorAxisChangesStayWithinJointLimits():Void {
    final limits = [0.4, 0.8];
    final begin:(MotionSystem) -> Void = machine -> {
      machine.moveAxes([AxisTarget("x", 0.06)],
        MotionOptions(0.08, 0.4));
    };
    for (queueSupport in [true]) {
      final mode = "buffered";
      final baseline = rigTrial(dualMotorRig(queueSupport), 0, _ -> {}, false, begin);
      var eventTick = 3;
      while (eventTick < baseline.length) {
        final trials = [{label: "held", resume: true, event: (machine: MotionSystem) -> machine.hold()},
          {label: "replaced", resume: false, event: (machine: MotionSystem) -> {
            machine.moveAxes([AxisTarget("x", 0.01)],
              MotionOptions(0.08, 0.4));
          }
        }];
        for (trial in trials) {
          final rig = dualMotorRig(queueSupport);
          final positions = rigTrial(rig, eventTick, trial.event, trial.resume, begin);
          final context = '$mode dual-motor axis ${trial.label} at tick $eventTick';
          for (joint in 0...2) {
            check(jointPeak(positions, joint) <= limits[joint] * 1.05,
              '$context keeps joint $joint within its limit (peak ${jointPeak(positions, joint)})');
          }
          // The simulated motors track with different loads, so coordination
          // is checked on every commanded position rather than the measured one.
          var worstSkew = 0.0;
          final recording = rig.recording;
          if (recording != null) {
            for (command in recording.commands) {
              switch command {
                case JointTargets(_, _):
                  throw "MotionSystem submitted a non-plan motion command";
                case ExecutionPlan(plan):
                  worstSkew = Math.max(worstSkew,
                    Math.abs(plan.startPosition.get(1) + 2.0 * plan.startPosition.get(0)));
                  for (segment in plan.segments) {
                    for (degree in 0...(segment.degree + 1)) {
                      worstSkew = Math.max(worstSkew,
                        Math.abs(segment.coefficients[1][degree] + 2.0 * segment.coefficients[0][degree]));
                    }
                  }
                case Hold | Resume | Abort | FeedOverride(_):
                  continue;
              }
            }
          }
          check(worstSkew <= 1e-12, '$context commands the motors coordinated (skew $worstSkew)');
        }
        eventTick += 6;
      }
    }
  }

}
