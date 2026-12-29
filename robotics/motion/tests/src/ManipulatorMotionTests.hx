import RobotKitRuntime;
import TrajectoryCore;
import materia.motion.MotionOptions;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.event.HoldPolicy;
import materia.motion.event.PathEvent;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.program.Blend;
import materia.motion.program.InputPredicate;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.ProgramPlanner;
import materia.motion.robot.SessionState;
import materia.motion.robot.StartTolerances;
import materia.motion.robot.StopDisposition;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.testing.MotionKitTestSupport.FaultingArmRobot;
import materia.motion.testing.MotionKitTestSupport.SaggingArmRobot;
import materia.motion.trajectory.ValidationLimits;
import materia.process.ChannelProcessDevice;
import materia.process.FeedChangePolicy;
import materia.process.ProcessRecipe;
import materia.process.ProcessRun;
import materia.process.ProcessRunState;
import materia.robot.core.RobotStatus;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.JointType;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.RuntimeRobotAdapter;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.tool.ChannelToolAdapter;
import materia.robot.tool.SimulatedSprayer;
import std.Equality;
import std.Int64;
import std.crypto.Sha256;
import std.fs.Files;

/** Compiled motion on an arm: moves, sessions, settling and process recovery. */
class ManipulatorMotionTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testCompiledManipulatorMotion():Void {
    final fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    final harness = SimulationHarness(0.01);
    final blueprint = RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile());
    blueprint.channels.push(ProcessChannelDeclaration("compiled.enabled", ProcessEventValue.Digital(false)));
    final runtime = harness.simulation.addRobot(blueprint);
    final robot = SimulatedRobot("compiled-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    final solver = ManipulatorKinematics(fixture.arm, 1e-8);
    final compiler = ProgramCompiler(solver,
      ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
      "work",
      {
        maxVelocity: [for (_ in 0...6) 2.0],
        maxAcceleration: [for (_ in 0...6) 4.0],
        maxJerk: [for (_ in 0...6) 20.0],
        jerkProvenance: [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      });
    var ready = false;
    final motion = ManipulatorMotion(robot,
      compiler,
      _ -> EventValue.Digital(ready),
      () -> runtime.pollEvents());
    final origin = [for (_ in 0...6) 0.0];
    final goal = origin.copy();
    goal[0] = 0.02;
    final program = MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget(goal), MotionOptions(), Blend.ExactStop),
      MotionOp.SetOutput("compiled.enabled", EventValue.Digital(true)),
      MotionOp.WaitInput("ready", InputPredicate.Equals(EventValue.Digital(true)), 3.0),
      MotionOp.Dwell(0.1),
      MotionOp.MoveJ(MoveTarget.JointTarget(origin), MotionOptions(), Blend.ExactStop),
      MotionOp.Dwell(0.1),
      MotionOp.SetOutput("compiled.enabled", EventValue.Digital(false))
    ]);
    final compiled = compiler.compile(program, origin, Int64.ofInt(700));
    final workers = ProgramPlanner.active();
    throws(() -> motion.setSpeedOverride(0.5),
      "an executor without a published clock rejects feed override before submission");
    near(motion.speedOverride, 1.0, "rejected idle override preserves the validated execution clock", 0);
    motion.runCompiled(compiled);
    compiled.dispose(); // Ownership moved; this must not destroy queued plans.
    throws(() -> ProgramPlanner.fromCompiled(compiled,
      Int64.ofInt(700)), "compiled plan ownership transfers only once");
    check(ProgramPlanner.active() == workers, "precompiled submission starts no planning worker");
    throws(() -> motion.setSpeedOverride(0.5), "running compiled plans retain their validated process clock");
    near(motion.speedOverride, 1.0, "rejected compiled override does not change motion state", 0);
    var tick = 0;
    var sawWait = false;
    var sawDwell = false;
    for (i in 0...400) {
      switch motion.progress().barrier {
        case WaitInput(_, _, _):
          sawWait = true;
        case Dwell(_):
          sawDwell = true;
        case null:
      }
      if (i == 100) ready = true;
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null,
      'precompiled motion completes through wait/dwell barriers: ${motion.failure}');
    near(robot.snapshot().positions.get(0), 0.0, "precompiled program reaches its selected endpoint", 1e-4);
    check(sawWait && sawDwell, "runtime progress identifies the actual wait and dwell barriers");
    final fired = motion.firedEvents();
    check(fired.any(event -> event.channel == "compiled.enabled" && switch event.value {
      case ProcessEventValue.Digital(true):
        true;
      default:
        false;
    }), "precompiled runtime retains engagement on events");
    check(fired.any(event -> event.channel == "compiled.enabled" && switch event.value {
      case ProcessEventValue.Digital(false):
        true;
      default:
        false;
    }), "precompiled runtime retains engagement off events");
    final metrics = motion.planningMetrics();
    check(metrics.seconds == 0 && metrics.numericIkSolves == 0,
      "precompiled execution performs no additional compilation");
    final stale = compiler.compile(program, origin, Int64.ofInt(700));
    throws(() -> motion.runCompiled(stale), "precompiled execution rejects previously used plan ids");
    stale.dispose();
    motion.run(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal), MotionOptions(), Blend.ExactStop)]));
    for (_ in 0...300) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null,
      "normal worker planning continues with unused ids after compiled execution");
    // A program started without waiting returns at once, runs while its first plan is made, and then goes like any other.
    motion.run(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin), MotionOptions(),
      Blend.ExactStop)]),
      false);
    check(motion.running && !motion.completed && motion.failure == null,
      "a program started without waiting is running at once");
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null, 'a program started without waiting completes: ${motion.failure}');
    // Adjacent plans shorter than an owner update must share the clock too:
    // submitting one plan per tick would introduce a dwell at every seam.
    final shortOps:Array<MotionOp> = [];
    for (i in 0...30) {
      final target = origin.copy();
      target[0] = i % 2 == 0 ? 1e-8 : 0.0;
      shortOps.push(MotionOp.MoveJ(MoveTarget.JointTarget(target), MotionOptions(), Blend.ExactStop));
    }
    final shortPlans = compiler.compile(MotionProgram(shortOps), origin, motion.compilationPlanId());
    var expectedSeconds = 0.0;
    var shortCount = 0;
    for (block in shortPlans.blocks) {
      for (plan in block.plans) {
        expectedSeconds += plan.durationSeconds;
        shortCount++;
      }
    }
    check(shortCount == 30 && expectedSeconds < shortCount * 0.01,
      "the short-plan fixture retains thirty real plans shorter than an owner update");
    final began = tick;
    motion.runCompiled(shortPlans);
    for (_ in 0...200) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null, 'sub-tick compiled plans complete: ${motion.failure}');
    final shortElapsed = (tick - began) * 0.01;
    println('Sub-tick compiled clock: $shortElapsed executed, $expectedSeconds planned');
    // Round completion to the owner cadence before allowing the initial and
    // final observations. Repeated seam dwells would still cost thirty ticks.
    final observedEnd = Math.ceil(expectedSeconds / 0.01) * 0.01;
    check(shortElapsed <= observedEnd + 2 * 0.01,
      'sub-tick plans add at most two owner observations: $shortElapsed vs $expectedSeconds');
    // Hold arrives deterministically before update can consume the first asynchronous plan.
    final heldStart = robot.snapshot().setpointPositions.toArray();
    final startupMove = MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal),
      MotionOptions(),
      Blend.ExactStop)]);
    motion.run(startupMove, false);
    motion.hold();
    motion.hold();
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if ((switch (motion.sessionState()) {
        case Held: true;
        default: false;
      }) || motion.failure != null) {
        break;
      }
    }
    check((switch (motion.sessionState()) {
      case Held: true;
      default: false;
    }) && motion.failure == null && !motion.completed,
      "a hold during asynchronous startup reaches Held before executing the first plan");
    for (_ in 0...10) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
    }
    final heldPosition = robot.snapshot().setpointPositions;
    for (joint in 0...heldStart.length) {
      near(heldPosition.get(joint),
        heldStart[joint],
        "startup hold preserves the commanded pose",
        1e-9);
    }
    check(!robot.snapshot().trajectoryActive, "startup hold submits no trajectory to the owner");
    motion.resume();
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null, "resuming a startup hold executes the program");
    motion.run(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin), MotionOptions(),
      Blend.ExactStop)]),
      false);
    motion.hold();
    motion.resume();
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null, "resume before planning finishes cancels the startup hold");
    motion.run(startupMove, false);
    motion.hold();
    motion.abort();
    check(!motion.running && motion.failure != null, "abort cancels a held asynchronous startup");
    motion.run(startupMove, false);
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null, "aborted startup hold does not leak into a later program");
    // One that cannot be planned fails when its plan is not made, not at the call, and leaves the motion idle.
    motion.run(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget([for (_ in origin) 1.0e6]),
      MotionOptions(),
      Blend.ExactStop)]),
      false);
    check(motion.running && motion.failure == null,
      "an impossible program started without waiting does not fail at the call");
    for (_ in 0...600) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (!motion.running) break;
    }
    check(!motion.running && motion.failure != null,
      "an impossible program started without waiting fails once planned");
    harness.dispose();
  }

  public function testManipulatorMotion():Void {
    final fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final blueprint = RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile());
    blueprint.channels.push(ProcessChannelDeclaration("sprayer.enabled", ProcessEventValue.Digital(false)));
    final runtime = simulation.addRobot(blueprint);
    final robot = SimulatedRobot("program-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    final solver = ManipulatorKinematics(fixture.arm, 1e-8);
    final limits = ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0));
    final compiler = ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: [for (_ in 0...6) 2.0],
        maxAcceleration: [for (_ in 0...6) 4.0],
        maxJerk: [for (_ in 0...6) 20.0],
        jerkProvenance: [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      });
    final unsupported = RuntimeRobotAdapter("unsupported-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name],
      {
        ownsRuntime: false,
        startRuntime: false,
        faultMessage: "simulated runtime fault",
        executionPolicy: materia.robot.core.ExecutionCapabilities.unavailable()
      });
    throws(() -> ManipulatorMotion(unsupported,
      compiler,
      _ -> null,
      () -> runtime.pollEvents()),
      "manipulator requires plan support at construction");
    var ready = false;
    final motion = ManipulatorMotion(robot,
      compiler,
      _ -> EventValue.Digital(ready),
      () -> runtime.pollEvents());
    motion.run(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget([0.1]),
      MotionOptions(), Blend.ExactStop)]));
    check(!motion.running && motion.failure != null && motion.failure.contains("Motion program op 0"),
      "manipulator reports compiler diagnostics");
    final first = [0.02, 0.0, 0.0, 0.0, 0.0, 0.0];
    final second = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    motion.run(MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget(first), MotionOptions(), Blend.ExactStop),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(true)),
      MotionOp.WaitInput("ready", InputPredicate.Equals(EventValue.Digital(true)), 3.0),
      MotionOp.MoveJ(MoveTarget.JointTarget(second), MotionOptions(), Blend.ExactStop),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(false))
    ]));
    check(motion.progress().guarantees != null, "manipulator progress includes the active plan guarantees");
    for (tick in 0...400) {
      if (tick == 100) ready = true;
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick));
      if (!motion.running) break;
    }
    check(motion.completed && motion.failure == null,
      'manipulator executes two blocks across WaitInput: ${motion.failure}, running=${motion.running}, block=${motion.progress().block}');
    near(robot.snapshot().positions.get(0), 0.0, "manipulator returns to initial joint position", 1e-3);
    check(motion.firedEvents().length >= 2, "manipulator reports process events from both blocks");
    ready = false;
    motion.run(MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget(first), MotionOptions(), Blend.ExactStop),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(true)),
      MotionOp.WaitInput("ready", InputPredicate.Equals(EventValue.Digital(true)), 0.2)
    ]));
    for (tick in 0...400) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(500 + tick));
      if (!motion.running) break;
    }
    check(!motion.completed && motion.failure != null && motion.failure.contains("timed out"),
      "barrier timeout fails the manipulator program with a diagnostic");
    simulationHarness.step(Int64.ofInt(1000));
    check(motion.firedEvents().any(event -> switch event.value {
      case ProcessEventValue.Digital(enabled):
        !enabled;
      case _:
        false;
    }), "timeout abort produces a safe output transition");
    simulationHarness.dispose();

    final pathSimulationHarness = SimulationHarness(0.01);
    final pathSimulation = pathSimulationHarness.simulation;
    final pathBlueprint = RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile());
    pathBlueprint.channels.push(ProcessChannelDeclaration("sprayer.enabled", ProcessEventValue.Digital(false)));
    final pathRuntime = pathSimulation.addRobot(pathBlueprint);
    final pathRobot = SimulatedRobot("path-arm",
      pathRuntime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    final pathMotion = ManipulatorMotion(pathRobot,
      compiler,
      _ -> null,
      () -> pathRuntime.pollEvents());
    final origin = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
    final destination = origin.copy();
    destination[0] = 0.2;
    destination[0] += 0.2;
    var pathTick = 0;
    pathMotion.run(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin),
      MotionOptions(),
      Blend.ExactStop)]));
    for (_ in 0...500) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
      if (!pathMotion.running) break;
    }
    check(pathMotion.completed, 'arm reaches FollowPath start: ${pathMotion.failure}');
    final path = PosePath("work",
      [PoseLine(PoseWaypoint(solver.forward(origin), 0.01, 0.04),
      PoseWaypoint(solver.forward(destination), 0.01, 0.04),
      OrientationPolicy.Interpolated,
      0.1,
      0.05)]);
    pathMotion.run(MotionProgram([MotionOp.FollowPath(path,
      "work",
      0.05,
      [PathEvent(path.length() * 0.95, "sprayer.enabled", EventValue.Digital(true), 0.0,
      HoldPolicy.SafeWhileHeld)])]));
    check(pathMotion.running, 'FollowPath starts: ${pathMotion.failure}');
    for (_ in 0...10) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
    }
    pathMotion.hold();
    for (_ in 10...50) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
    }
    final heldDistance = pathMotion.progress().pathDistance;
    final heldPose = solver.forward(pathRobot.snapshot().positions.toArray());
    check(materia.motion.path.PoseMath.distance(heldPose, path.waypointAt(heldDistance).pose) < 0.02,
      "held FollowPath remains on the authored path");
    check(pathMotion.firedEvents().length == 0, "hold delays the later process event");
    pathMotion.resume();
    for (_ in 50...500) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
      if (!pathMotion.running) break;
    }
    check(pathMotion.completed && pathMotion.firedEvents().length > 0,
      'held FollowPath completes and fires its event after resume: ${pathMotion.failure}');
    pathMotion.run(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin),
      MotionOptions(),
      Blend.ExactStop)]));
    for (_ in 0...5) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
    }
    pathMotion.abort();
    final independent = ProgramPlanner(compiler,
      MotionProgram([
        MotionOp.MoveJ(MoveTarget.JointTarget(destination), MotionOptions(), Blend.ExactStop),
        MotionOp.MoveJ(MoveTarget.JointTarget(origin), MotionOptions(), Blend.ExactStop)
      ]),
      origin,
      Int64.ofInt(900),
      0,
      1e-6);
    independent.waitForMore();
    check(pathMotion.shutdownPlanning() == 0, "scoped shutdown joins the motion's already-aborted planning workers");
    check(!independent.isStopped(), "scoped shutdown leaves another motion's planner running");
    independent.dispose();
    check(ProgramPlanner.shutdown() == 0, "the independent worker is drained before fixture teardown");
    pathSimulationHarness.step(Int64.ofInt(pathTick++));
    check(pathMotion.firedEvents().any(event -> switch event.value {
      case ProcessEventValue.Digital(enabled):
        !enabled;
      case _:
        false;
    }), "manipulator abort restores the safe process value");
    pathSimulationHarness.dispose();
  }

  /** An exact stop that a joint cannot reach inside its completion band faults after the in-position timeout. */
  public function testSettleTimeout():Void {
    for (sag in [0.0, 1e-3]) {
      final fixture = buildContractArmFixture();
      final harness = SimulationHarness(0.01);
      final runtime = harness.simulation.addRobot(RobotRuntimeCompiler.compile(fixture.model,
        materia.robot.profile.RobotProfile()));
      final robot = SaggingArmRobot("sagging-arm",
        runtime,
        fixture.model.name,
        [for (link in fixture.model.links) link.name],
        [for (joint in fixture.model.joints) joint.name]);
      robot.sag = sag;
      final solver = ManipulatorKinematics(fixture.arm, 1e-8);
      final compiler = ProgramCompiler(solver,
        ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
        "work",
        {
          maxVelocity: [for (_ in 0...6) 2.0],
          maxAcceleration: [for (_ in 0...6) 4.0],
          maxJerk: [for (_ in 0...6) 20.0],
          jerkProvenance: [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
          startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
        });
      final motion = ManipulatorMotion(robot,
        compiler,
        _ -> null,
        () -> runtime.pollEvents(),
        null,
        {completionPositionTolerance: [for (_ in 0...6) 1e-4]});
      final goal = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
      goal[0] += 0.05;
      var tick = 0;
      for (_ in 0...300) harness.step(Int64.ofInt(++tick));
      motion.run(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal),
        MotionOptions(), Blend.ExactStop)]));
      while (motion.running && tick < 3000) {
        motion.update(0.01);
        harness.step(Int64.ofInt(++tick));
      }
      if (sag == 0.0) {
        check(motion.completed, 'a joint inside its band completes the stop: ${motion.failure}');
      }
      else {
        final failure = motion.failure ?? "";
        check(!motion.completed && failure.contains("in-position band"),
          'a joint held ${sag} off its end faults after the in-position timeout: $failure');
      }
      harness.dispose();
    }
  }

  public function testProcessRunVirtualArmRecovery():Void {
    final fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final blueprint = RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile());
    blueprint.channels.push(ProcessChannelDeclaration("paint.flow", ProcessEventValue.Analog(0.0)));
    final runtime = simulation.addRobot(blueprint);
    final robot = FaultingArmRobot("process-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    final solver = ManipulatorKinematics(fixture.arm, 1e-8);
    final compiler = ProgramCompiler(solver,
      ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
      "work",
      {
        maxVelocity: [for (_ in 0...6) 2.0],
        maxAcceleration: [for (_ in 0...6) 4.0],
        maxJerk: [for (_ in 0...6) 20.0],
        jerkProvenance: [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      });
    final motion = ManipulatorMotion(robot, compiler, (_) -> null, () -> runtime.pollEvents());
    final origin = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
    final destination = origin.copy();
    destination[0] += 0.2;
    final path = PosePath("work",
      [PoseLine(PoseWaypoint(solver.forward(origin), 0.01, 0.04),
      PoseWaypoint(solver.forward(destination), 0.01, 0.04),
      OrientationPolicy.Interpolated,
      0.1,
      0.05)]);
    final sprayer = SimulatedSprayer();
    final adapter = ChannelToolAdapter();
    adapter.bindSprayerFlow("paint.flow", sprayer, 1.0);
    var tick = 0;
    final device = ChannelProcessDevice(adapter, "paint.flow", () -> Int64.ofInt(tick * 10000000));
    final recipe = ProcessRecipe({
      minSpeed: 0.05,
      maxSpeed: 0.2,
      nominalSpeed: 0.05,
      standoff: 0.03,
      orientationPolicy: OrientationPolicy.Interpolated,
      passSpacing: 0.05,
      quantityPerDistance: 2.0,
      triggerLeadSeconds: 0.0,
      recoveryBackoff: 0.03,
      feedChangePolicy: FeedChangePolicy.Adapt
    });
    final run = ProcessRun(recipe, path, device, "paint.flow",
      materia.process.ProcessMotionState.planned(motion.session));
    final approach = origin.copy();
    approach[0] -= 0.05;
    motion.run(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(approach),
      MotionOptions(), Blend.ExactStop)]));
    for (_ in 0...600) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      if (!motion.running) break;
    }
    check(motion.completed, 'arm reaches process start: ${motion.failure}');
    run.start();
    run.update(0.0);
    check(run.state == Ready, "process device becomes ready on the virtual arm");
    motion.run(run.takeProgram());
    check(motion.running, 'initial process program starts: ${motion.failure}');
    var applied = 0;
    var distance = 0.0;
    for (_ in 0...1200) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      final records = motion.firedEvents();
      run.applyRecords([for (i in applied...records.length) records[i]]);
      applied = records.length;
      distance = Math.max(distance, motion.progress().pathDistance);
      run.update(Math.min(distance, path.length()));
      if (sprayer.flow() > 0.0 && distance > path.length() * 0.4) break;
    }
    check(motion.running && sprayer.flow() > 0.0 && distance > path.length() * 0.4,
      'process flow is active midpass at $distance: ${motion.failure}');
    device.setFault("blocked nozzle");
    run.update(distance);
    check(run.state == ControlledInterruption && sprayer.flow() == 0.0,
      "process fault interrupts the pass and makes the tool safe");
    motion.abort();
    check(Equality.equals(motion.sessionState(), Stopping(Discard)), "arm stops before process recovery");
    robot.faultOverride = 42;
    motion.update(0.01);
    check((switch (motion.sessionState()) {
      case Faulted: true;
      default: false;
    }), "runtime fault while stopping latches the shared session");
    device.setFault(null);
    run.update(distance);
    check(run.state == ControlledInterruption, "process recovery waits while the arm session is faulted");
    var settled = false;
    for (_ in 0...500) {
      simulationHarness.step(Int64.ofInt(tick++));
      final snapshot = runtime.snapshot();
      if (snapshot.sessionState == RobotKitRuntimeConstants.RK_SESSION_IDLE
        && !snapshot.trajectoryActive && snapshot.trajectoryQueueDepth == 0) {
        settled = true;
        break;
      }
    }
    check(settled, "virtual arm settles before reset");
    robot.faultOverride = 0;
    motion.reset();
    check((switch (motion.sessionState()) {
      case Idle: true;
      default: false;
    }), "explicit arm reset permits recovery");
    simulationHarness.step(Int64.ofInt(tick++));
    run.update(distance);
    check(run.state == Recovery, "process run enters recovery after arm reset");
    final continuation = run.takeProgram();
    final restart = Math.max(0.0, distance - recipe.recoveryBackoff);
    near(run.lastProgramStart, restart, "recovery backs up along the authored path", 1e-6);
    check(run.lastProgramStart < run.interruptedAt, "recovery overlaps the interrupted pass");
    final approachMatches = switch continuation.ops[0] {
      case MoveL(pose, _, _, _, _):
        materia.motion.path.PoseMath.distance(pose, path.waypointAt(restart).pose) < 1e-6;
      case _:
        false;
    };
    check(approachMatches, "recovery approaches the backed-off path pose");
    motion.run(continuation);
    check(motion.running, 'recovery program starts from settled arm: ${motion.failure}');
    applied = 0;
    var flowRestored = false;
    var finalOffEvent = false;
    for (_ in 0...1200) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      final records = motion.firedEvents();
      for (i in applied...records.length) {
        final record = records[i];
        if (record.channel == "paint.flow") {
          if (record.value is ProcessEventValue.Analog(value)) {
            if (value > 0.0) flowRestored = true;
            else if (flowRestored) finalOffEvent = true;
          }
        }
        run.applyRecords([record]);
      }
      applied = records.length;
      if (!motion.running) break;
    }
    check(motion.completed && motion.failure == null, 'recovery program completes: ${motion.failure}');
    check(flowRestored, "runtime restores process output on the resumed pass");
    check(finalOffEvent && sprayer.flow() == 0.0, "runtime fires the final safe output event");
    run.update(path.length());
    check(run.state == Completion, "process run completes after resumed pass");
    simulationHarness.dispose();
  }

  public function testManipulatorSessionTransitions():Void {
    final fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(RobotRuntimeCompiler.compile(fixture.model,
      materia.robot.profile.RobotProfile()));
    final robot = FaultingArmRobot("session-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    final solver = ManipulatorKinematics(fixture.arm, 1e-8);
    final compiler = ProgramCompiler(solver,
      ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
      "work",
      {
        maxVelocity: [for (_ in 0...6) 2.0],
        maxAcceleration: [for (_ in 0...6) 4.0],
        maxJerk: [for (_ in 0...6) 20.0],
        jerkProvenance: [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.02, 0.02, 0.02)
      });
    final motion = ManipulatorMotion(robot, compiler, (_) -> null, () -> runtime.pollEvents());
    final target = [0.08, 0.0, 0.0, 0.0, 0.0, 0.0];
    final home = [for (_ in 0...6) 0.0];
    final longMove = MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(target),
      MotionOptions(),
      Blend.ExactStop)]);
    final homeMove = MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(home),
      MotionOptions(), Blend.ExactStop)]);
    var tick = 0;
    motion.run(longMove);
    for (_ in 0...5) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
    }
    motion.abort();
    check(Equality.equals(motion.sessionState(), Stopping(Discard)) && motion.running
      && robot.commandCount("abort") == 1,
      "arm abort keeps the program in Stopping while runtime slows");
    final commandsAtStop = robot.commands.length;
    motion.run(homeMove);
    check(Equality.equals(motion.sessionState(), Stopping(Discard)) && motion.running
      && robot.commands.length == commandsAtStop,
      "arm accepts a replacement program during Stopping without submitting it");
    motion.hold();
    motion.resume();
    check(Equality.equals(motion.sessionState(), Stopping(Discard)) && robot.commands.length == commandsAtStop,
      "arm hold and resume during Stopping do not change state");
    for (_ in 0...800) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      if (!motion.running) break;
    }
    check(motion.completed && motion.failure == null,
      'arm replacement starts after rest and completes: ${motion.failure}');
    near(robot.snapshot().positions.get(0), 0.0, "arm replacement reaches home from settled stop", 1e-3);

    motion.run(longMove);
    for (_ in 0...5) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
    }
    motion.hold();
    check((switch (motion.sessionState()) {
      case Holding: true;
      default: false;
    }) && robot.commandCount("hold") == 1, "arm running plus hold enters Holding");
    var resumesBefore = robot.commandCount("resume");
    motion.resume();
    check((switch (motion.sessionState()) {
      case Holding: true;
      default: false;
    }) && robot.commandCount("resume") == resumesBefore,
      "arm resume during Holding waits for rest");
    for (_ in 0...800) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      if (!motion.running) break;
    }
    check(motion.completed && robot.commandCount("resume") == resumesBefore + 1,
      'arm deferred resume sends one runtime command and completes: ${motion.failure}');

    motion.run(homeMove);
    for (_ in 0...5) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
    }
    // Let the owner finish while the host still has its last active plan.
    for (_ in 0...800) {
      simulationHarness.step(Int64.ofInt(tick++));
      if (!robot.snapshot().trajectoryActive) break;
    }
    check(!robot.snapshot().trajectoryActive, "the owner finishes before the host observes completion");
    final holdsBefore = robot.commandCount("hold");
    resumesBefore = robot.commandCount("resume");
    motion.hold();
    motion.update(0.01);
    simulationHarness.step(Int64.ofInt(tick++));
    check((switch (motion.sessionState()) {
      case Held: true;
      default: false;
    }) && robot.commandCount("hold") == holdsBefore && robot.snapshot().faultCode == 0,
      "holding a finished owner plan stays local and preserves the program");
    motion.resume();
    for (_ in 0...800) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      if (!motion.running) break;
    }
    check(motion.completed && motion.failure == null && robot.commandCount("resume") == resumesBefore,
      "resuming a hold at the finished plan advances without an empty runtime resume");

    motion.run(longMove);
    for (_ in 0...5) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
    }
    motion.abort();
    final commandsBeforeFault = robot.commands.length;
    robot.faultOverride = 42;
    motion.update(0.01);
    check((switch (motion.sessionState()) {
      case Faulted: true;
      default: false;
    }) && robot.commands.length == commandsBeforeFault,
      "arm snapshot fault during Stopping latches Faulted");
    throws(() -> motion.run(longMove), "arm fault blocks new programs until reset");
    robot.faultOverride = 0;
    motion.reset();
    check((switch (motion.sessionState()) {
      case Idle: true;
      default: false;
    }), "arm explicit reset returns Faulted to Idle");
    simulationHarness.dispose();
  }
}
