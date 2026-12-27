import RobotKitRuntime;
import TrajectoryCore;
import motionkit.MotionOptions;
import motionkit.event.ChannelKind;
import motionkit.event.EventValue;
import motionkit.event.HoldPolicy;
import motionkit.event.PathEvent;
import motionkit.path.OrientationPolicy;
import motionkit.path.PoseLine;
import motionkit.path.PosePath;
import motionkit.path.PoseWaypoint;
import motionkit.program.Blend;
import motionkit.program.InputPredicate;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.program.MoveTarget;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.ProgramPlanner;
import motionkit.robot.SessionState;
import motionkit.robot.StartTolerances;
import motionkit.robot.StopDisposition;
import motionkit.testing.MotionKitTestSupport;
import motionkit.testing.MotionKitTestSupport.FaultingArmRobot;
import motionkit.testing.MotionKitTestSupport.SaggingArmRobot;
import motionkit.trajectory.ValidationLimits;
import processkit.ChannelProcessDevice;
import processkit.FeedChangePolicy;
import processkit.ProcessRecipe;
import processkit.ProcessRun;
import processkit.ProcessRunState;
import robotkit.core.RobotStatus;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;
import robotkit.model.JointType;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.runtime.RuntimeRobotAdapter;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import robotkit.tool.ChannelToolAdapter;
import robotkit.tool.SimulatedSprayer;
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
    var fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    var harness = new SimulationHarness(0.01);
    var blueprint = RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile());
    blueprint.channels.push(new ProcessChannelDeclaration("compiled.enabled", ProcessEventValue.Digital(false)));
    var runtime = harness.simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("compiled-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
    var compiler = new ProgramCompiler(solver,
      new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
      "work",
      [for (_ in 0...6) 2.0],
      [for (_ in 0...6) 4.0],
      [for (_ in 0...6) 20.0],
      [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var ready = false,
      motion = new ManipulatorMotion(robot,
        compiler,
        _ -> EventValue.Digital(ready),
        () -> runtime.pollEvents());
    var origin = [for (_ in 0...6) 0.0], goal = origin.copy();
    goal[0] = 0.02;
    var program = new MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget(goal), new MotionOptions(), Blend.ExactStop),
      MotionOp.SetOutput("compiled.enabled", EventValue.Digital(true)),
      MotionOp.WaitInput("ready", InputPredicate.Equals(EventValue.Digital(true)), 3.0),
      MotionOp.Dwell(0.1),
      MotionOp.MoveJ(MoveTarget.JointTarget(origin), new MotionOptions(), Blend.ExactStop),
      MotionOp.Dwell(0.1),
      MotionOp.SetOutput("compiled.enabled", EventValue.Digital(false))
    ]);
    var compiled = compiler.compile(program, origin, Int64.ofInt(700));
    var workers = ProgramPlanner.active();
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
    var tick = 0, sawWait = false, sawDwell = false;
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
    var fired = motion.firedEvents();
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
    var metrics = motion.planningMetrics();
    check(metrics.seconds == 0 && metrics.numericIkSolves == 0,
      "precompiled execution performs no additional compilation");
    var stale = compiler.compile(program, origin, Int64.ofInt(700));
    throws(() -> motion.runCompiled(stale), "precompiled execution rejects previously used plan ids");
    stale.dispose();
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal), new MotionOptions(), Blend.ExactStop)]));
    for (_ in 0...300) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null,
      "normal worker planning continues with unused ids after compiled execution");
    // A program started without waiting returns at once, runs while its first plan is made, and then goes like any other.
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin), new MotionOptions(),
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
    var shortOps:Array<MotionOp> = [];
    for (i in 0...30) {
      var target = origin.copy();
      target[0] = i % 2 == 0 ? 1e-8 : 0.0;
      shortOps.push(MotionOp.MoveJ(MoveTarget.JointTarget(target), new MotionOptions(), Blend.ExactStop));
    }
    var shortPlans = compiler.compile(new MotionProgram(shortOps), origin, motion.compilationPlanId());
    var expectedSeconds = 0.0, shortCount = 0;
    for (block in shortPlans.blocks) {
      for (plan in block.plans) {
        expectedSeconds += plan.durationSeconds;
        shortCount++;
      }
    }
    check(shortCount == 30 && expectedSeconds < shortCount * 0.01,
      "the short-plan fixture retains thirty real plans shorter than an owner update");
    var began = tick;
    motion.runCompiled(shortPlans);
    for (_ in 0...200) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      if (motion.completed || motion.failure != null) break;
    }
    check(motion.completed && motion.failure == null, 'sub-tick compiled plans complete: ${motion.failure}');
    var shortElapsed = (tick - began) * 0.01;
    println('Sub-tick compiled clock: $shortElapsed executed, $expectedSeconds planned');
    // Round completion to the owner cadence before allowing the initial and
    // final observations. Repeated seam dwells would still cost thirty ticks.
    var observedEnd = Math.ceil(expectedSeconds / 0.01) * 0.01;
    check(shortElapsed <= observedEnd + 2 * 0.01,
      'sub-tick plans add at most two owner observations: $shortElapsed vs $expectedSeconds');
    // Hold arrives deterministically before update can consume the first asynchronous plan.
    var heldStart = robot.snapshot().setpointPositions.toArray();
    var startupMove = new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal),
      new MotionOptions(),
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
    var heldPosition = robot.snapshot().setpointPositions;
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
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin), new MotionOptions(),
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
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget([for (_ in origin) 1.0e6]),
      new MotionOptions(),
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
    var fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    var simulationHarness = new SimulationHarness(0.01);
    var simulation = simulationHarness.simulation;
    var blueprint = RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile());
    blueprint.channels.push(new ProcessChannelDeclaration("sprayer.enabled", ProcessEventValue.Digital(false)));
    var runtime = simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("program-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
    var limits = new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0));
    var compiler = new ProgramCompiler(solver,
      limits,
      "work",
      [for (_ in 0...6) 2.0],
      [for (_ in 0...6) 4.0],
      [for (_ in 0...6) 20.0],
      [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var unsupported = new RuntimeRobotAdapter("unsupported-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name],
      false,
      false,
      "simulated runtime fault",
      robotkit.core.ExecutionCapabilities.unavailable());
    throws(() -> new ManipulatorMotion(unsupported,
      compiler,
      _ -> null,
      () -> runtime.pollEvents()),
      "manipulator requires plan support at construction");
    var ready = false;
    var motion = new ManipulatorMotion(robot,
      compiler,
      _ -> EventValue.Digital(ready),
      () -> runtime.pollEvents());
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget([0.1]),
      new MotionOptions(), Blend.ExactStop)]));
    check(!motion.running && motion.failure != null && motion.failure.contains("Motion program op 0"),
      "manipulator reports compiler diagnostics");
    var first = [0.02, 0.0, 0.0, 0.0, 0.0, 0.0];
    var second = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    motion.run(new MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget(first), new MotionOptions(), Blend.ExactStop),
      MotionOp.SetOutput("sprayer.enabled", EventValue.Digital(true)),
      MotionOp.WaitInput("ready", InputPredicate.Equals(EventValue.Digital(true)), 3.0),
      MotionOp.MoveJ(MoveTarget.JointTarget(second), new MotionOptions(), Blend.ExactStop),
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
    motion.run(new MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget(first), new MotionOptions(), Blend.ExactStop),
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

    var pathSimulationHarness = new SimulationHarness(0.01);
    var pathSimulation = pathSimulationHarness.simulation;
    var pathBlueprint = RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile());
    pathBlueprint.channels.push(new ProcessChannelDeclaration("sprayer.enabled", ProcessEventValue.Digital(false)));
    var pathRuntime = pathSimulation.addRobot(pathBlueprint);
    var pathRobot = new SimulatedRobot("path-arm",
      pathRuntime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    var pathMotion = new ManipulatorMotion(pathRobot,
      compiler,
      _ -> null,
      () -> pathRuntime.pollEvents());
    var origin = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
    var destination = origin.copy();
    destination[0] = 0.2;
    destination[0] += 0.2;
    var pathTick = 0;
    pathMotion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin),
      new MotionOptions(),
      Blend.ExactStop)]));
    for (_ in 0...500) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
      if (!pathMotion.running) break;
    }
    check(pathMotion.completed, 'arm reaches FollowPath start: ${pathMotion.failure}');
    var path = new PosePath("work",
      [new PoseLine(new PoseWaypoint(solver.forward(origin), 0.01, 0.04),
      new PoseWaypoint(solver.forward(destination), 0.01, 0.04),
      OrientationPolicy.Interpolated,
      0.1,
      0.05)]);
    pathMotion.run(new MotionProgram([MotionOp.FollowPath(path,
      "work",
      0.05,
      [new PathEvent(path.length() * 0.95, "sprayer.enabled", EventValue.Digital(true), 0.0,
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
    var heldDistance = pathMotion.progress().pathDistance;
    var heldPose = solver.forward(pathRobot.snapshot().positions.toArray());
    check(motionkit.path.PoseMath.distance(heldPose, path.waypointAt(heldDistance).pose) < 0.02,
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
    pathMotion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(origin),
      new MotionOptions(),
      Blend.ExactStop)]));
    for (_ in 0...5) {
      pathMotion.update(0.01);
      pathSimulationHarness.step(Int64.ofInt(pathTick++));
    }
    pathMotion.abort();
    var independent = new ProgramPlanner(compiler,
      new MotionProgram([
        MotionOp.MoveJ(MoveTarget.JointTarget(destination), new MotionOptions(), Blend.ExactStop),
        MotionOp.MoveJ(MoveTarget.JointTarget(origin), new MotionOptions(), Blend.ExactStop)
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
      var fixture = buildContractArmFixture();
      var harness = new SimulationHarness(0.01);
      var runtime = harness.simulation.addRobot(RobotRuntimeCompiler.compile(fixture.model,
        new robotkit.profile.RobotProfile()));
      var robot = new SaggingArmRobot("sagging-arm",
        runtime,
        fixture.model.name,
        [for (link in fixture.model.links) link.name],
        [for (joint in fixture.model.joints) joint.name]);
      robot.sag = sag;
      var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
      var compiler = new ProgramCompiler(solver,
        new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
        "work",
        [for (_ in 0...6) 2.0],
        [for (_ in 0...6) 4.0],
        [for (_ in 0...6) 20.0],
        [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
        StartTolerances.uniform(6, 0.02, 0.02, 0.02));
      var motion = new ManipulatorMotion(robot,
        compiler,
        _ -> null,
        () -> runtime.pollEvents(),
        null,
        [for (_ in 0...6) 1e-4]);
      var goal = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
      goal[0] += 0.05;
      var tick = 0;
      for (_ in 0...300) harness.step(Int64.ofInt(++tick));
      motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal),
        new MotionOptions(), Blend.ExactStop)]));
      while (motion.running && tick < 3000) {
        motion.update(0.01);
        harness.step(Int64.ofInt(++tick));
      }
      if (sag == 0.0) {
        check(motion.completed, 'a joint inside its band completes the stop: ${motion.failure}');
      }
      else {
        var failure = motion.failure ?? "";
        check(!motion.completed && failure.contains("in-position band"),
          'a joint held ${sag} off its end faults after the in-position timeout: $failure');
      }
      harness.dispose();
    }
  }

  public function testProcessRunVirtualArmRecovery():Void {
    var fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    var simulationHarness = new SimulationHarness(0.01);
    var simulation = simulationHarness.simulation;
    var blueprint = RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile());
    blueprint.channels.push(new ProcessChannelDeclaration("paint.flow", ProcessEventValue.Analog(0.0)));
    var runtime = simulation.addRobot(blueprint);
    var robot = new FaultingArmRobot("process-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
    var compiler = new ProgramCompiler(solver,
      new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
      "work",
      [for (_ in 0...6) 2.0],
      [for (_ in 0...6) 4.0],
      [for (_ in 0...6) 20.0],
      [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var motion = new ManipulatorMotion(robot, compiler, (_) -> null, () -> runtime.pollEvents());
    var origin = [0.2, -0.4, 0.6, 0.1, 0.4, -0.2];
    var destination = origin.copy();
    destination[0] += 0.2;
    var path = new PosePath("work",
      [new PoseLine(new PoseWaypoint(solver.forward(origin), 0.01, 0.04),
      new PoseWaypoint(solver.forward(destination), 0.01, 0.04),
      OrientationPolicy.Interpolated,
      0.1,
      0.05)]);
    var sprayer = new SimulatedSprayer();
    var adapter = new ChannelToolAdapter();
    adapter.bindSprayerFlow("paint.flow", sprayer, 1.0);
    var tick = 0;
    var device = new ChannelProcessDevice(adapter, "paint.flow", () -> Int64.ofInt(tick * 10000000));
    var recipe = new ProcessRecipe(0.05,
      0.2,
      0.05,
      0.03,
      OrientationPolicy.Interpolated,
      0.05,
      2.0,
      0.0,
      0.03,
      FeedChangePolicy.Adapt);
    var run = new ProcessRun(recipe, path, device, "paint.flow",
      processkit.ProcessMotionState.planned(motion.session));
    var approach = origin.copy();
    approach[0] -= 0.05;
    motion.run(new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(approach),
      new MotionOptions(), Blend.ExactStop)]));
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
      var records = motion.firedEvents();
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
      var snapshot = runtime.snapshot();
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
    var continuation = run.takeProgram();
    var restart = Math.max(0.0, distance - recipe.recoveryBackoff);
    near(run.lastProgramStart, restart, "recovery backs up along the authored path", 1e-6);
    check(run.lastProgramStart < run.interruptedAt, "recovery overlaps the interrupted pass");
    var approachMatches = switch continuation.ops[0] {
      case MoveL(pose, _, _, _, _):
        motionkit.path.PoseMath.distance(pose, path.waypointAt(restart).pose) < 1e-6;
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
      var records = motion.firedEvents();
      for (i in applied...records.length) {
        var record = records[i];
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
    var fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) joint.limits.maxAcceleration = 4.0;
    var simulationHarness = new SimulationHarness(0.01);
    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile()));
    var robot = new FaultingArmRobot("session-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
    var compiler = new ProgramCompiler(solver,
      new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
      "work",
      [for (_ in 0...6) 2.0],
      [for (_ in 0...6) 4.0],
      [for (_ in 0...6) 20.0],
      [for (_ in 0...6) "ProgramTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.02, 0.02, 0.02));
    var motion = new ManipulatorMotion(robot, compiler, (_) -> null, () -> runtime.pollEvents());
    var target = [0.08, 0.0, 0.0, 0.0, 0.0, 0.0];
    var home = [for (_ in 0...6) 0.0];
    var longMove = new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(target),
      new MotionOptions(),
      Blend.ExactStop)]);
    var homeMove = new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(home),
      new MotionOptions(), Blend.ExactStop)]);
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
    var commandsAtStop = robot.commands.length;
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
    var holdsBefore = robot.commandCount("hold");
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
    var commandsBeforeFault = robot.commands.length;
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
