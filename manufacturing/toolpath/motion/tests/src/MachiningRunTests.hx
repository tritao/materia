import materia.cam.CamContour;
import materia.cam.CamJob;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.motion.event.EventValue;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.PublishedPathClockSettings;
import materia.motion.robot.SessionState;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.MachiningRecipe;
import materia.toolpath.motion.MachiningRun;
import materia.toolpath.motion.ToolpathMotion;
import materia.toolpath.motion.ToolpathMotionBinding;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.tool.Tool;
import materia.toolpath.tool.ToolLibrary;
import std.Int64;

class MachiningRunTests {
  public static function run():Void {
    var blueprint =
      MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(200, 200,
      200)),
      0.02,
      0.08);
    blueprint = ToolpathTestSupport.deployedDrives(blueprint);
    for (channel in ["spindle.speed",
      "spindle.direction"]) {
      blueprint.runtime.channels.push(ProcessChannelDeclaration(channel,
        ProcessEventValue.Analog(0.0)));
    }
    for (channel in ["coolant.mist", "coolant.flood"]) {
      blueprint.runtime.channels.push(ProcessChannelDeclaration(channel,
        ProcessEventValue.Digital(false)));
    }
    final simulationHarness = SimulationHarness(0.01);

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("cam-pocket",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    homeFixture(robot, blueprint, runtime, simulationHarness);
    final binding = MachineBinding("work", "x", "y", "z", 0.02, materia.toolpath.motion.ToolpathChannels(""));
    final revisions = runtime.snapshot();
    final robotBinding = ToolpathMotionBinding(binding,
      blueprint,
      revisions.modelRevision,
      revisions.calibrationRevision);
    final contour = CamContour([
      Vec3(0.004, 0.004, 0.01),
      Vec3(0.012, 0.004, 0.01),
      Vec3(0.012, 0.012, 0.01),
      Vec3(0.004, 0.012, 0.01)
    ]);
    final setup = Setup("1", Vec3(0, 0, 0), SetupStock({
      minX: 0.0,
      maxX: 0.02,
      minY: 0.0,
      maxY: 0.02,
      top: 0.01,
      bottom: 0.008,
      safeZ: 0.014
    }));
    final cam = CamJob(0.014, 12000).pocket(contour, Tool(3, 0.0, 0.002), 0.009, 0.01, 0.001).finish(setup);
    final baseline = ToolpathMotion.lower(cam, binding);
    final controlledOps = cam.ops.copy();
    var firstMove = -1;
    for (index in 0...controlledOps.length) {
      if (firstMove < 0) {
        if (controlledOps[index] is ToolpathOp.Move(_, _, _, _,
          _)) {
          firstMove = index;
        }
      }
    }
    if (firstMove < 0) throw "CAM pocket has no motion";
    controlledOps.insert(firstMove + 1, ToolpathOp.Coolant(true, false, Provenance.cam(90)));
    controlledOps.insert(controlledOps.length - 2, ToolpathOp.Coolant(false, false, Provenance.cam(90)));
    final lowered = ToolpathMotion.lower(ToolpathProgram(controlledOps, cam.tools, cam.setups), binding);
    final program:MotionProgram = lowered.program ?? throw Exception("Missing program");
    if (program == null) throw "CAM pocket did not lower";
    final baselineProgram:MotionProgram = baseline.program ?? throw Exception("Missing baseline program");
    if (program.ops.length != baselineProgram.ops.length) throw "coolant changes added exact stops to the CAM pocket";
    var hasCoolantEvent = false;
    for (op in program.ops) {
      if (op is MotionOp.FollowPath(_, _, _, events)) {
        for (event in events) {
          if (event.channel == "coolant.mist") hasCoolantEvent = true;
        }
      }
    }
    if (!hasCoolantEvent) throw "CAM pocket lost coolant path events";
    var target = -1;
    var targetLength = 0.0;
    for (index in 0...program.ops.length) {
      if (program.ops[index] is MotionOp.FollowPath(path, _, _, _)) {
        if (path.length() > targetLength && path.length() > 0.003) {
          target = index;
          targetLength = path.length();
        }
      }
    }
    if (target < 0) throw "CAM pocket needs a restartable cutting path";
    final motion = ManipulatorMotion(robot,
      robotBinding.compiler,
      channel -> (channel == "spindle.at_speed"
      || channel.startsWith("cnc.tool_change.")) ? EventValue.Digital(true) : null,
      () -> runtime.pollEvents(),
      null,
      {pathClock: PublishedPathClockSettings(blueprint.ownerPeriodSeconds(), 60, 0.001)});
    final run = MachiningRun(MachiningRecipe(0.01, 0.0, 0.014), program, motion, binding.channels);
    run.start();
    var tick = 0;
    var heldAt = -1.0;
    for (_ in 0...5000) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      final progress = motion.progress();
      if (progress.op == target && progress.pathDistance > targetLength * 0.25) {
        heldAt = progress.pathDistance;
        run.feedHold();
        break;
      }
      if (!motion.running) break;
    }
    if (heldAt < 0.0) throw 'CAM pocket never reached restart path: ${motion.failure}';
    for (_ in 0...1000) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      if ((switch (motion.sessionState()) {
        case SessionState.Held: true;
        default: false;
      })) {
        break;
      }
    }
    if (!(switch (motion.sessionState()) {
      case SessionState.Held: true;
      default: false;
    })) {
      throw "machining feed hold did not reach rest";
    }
    final continuation = run.prepareRestart(target, heldAt);
    // A held stop can be beyond the restart point. Clear the work and allow a
    // traverse at clearance before reloading the tool and restoring process outputs.
    var toolIndex = 0;
    while (toolIndex < continuation.program.ops.length) {
      var toolFound = false;
      switch continuation.program.ops[toolIndex] {
        case MotionOp.MoveL(clear, _, _, _):
          if (Math.abs(clear.z - 0.014) > 1e-12) throw "restart approach stays at the recipe's clearance height";
        case MotionOp.WaitInput("cnc.tool_change.3", _, _):
          toolFound = true;
        case _:
          throw "restart must clear the work before reloading the tool or restoring process outputs";
      }
      if (toolFound) break;
      toolIndex++;
    }
    if (toolIndex >= continuation.program.ops.length || toolIndex < 1
      || toolIndex > 2) {
      throw "restart needs a clearance lift, at most one clearance traverse, then the tool";
    }
    var slicedLength = 0.0;
    for (op in continuation.program.ops) {
      if (op is MotionOp.FollowPath(path, _, _, _)) {
        slicedLength = path.length();
        break;
      }
    }
    if (slicedLength <= 0.0 || slicedLength >= targetLength) throw "mid-path restart did not slice the pocket path";
    var settled = false;
    for (_ in 0...1000) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      final snapshot = robot.snapshot();
      if ((switch (motion.sessionState()) {
        case SessionState.Idle: true;
        default: false;
      })
        && !snapshot.trajectoryActive && snapshot.trajectoryQueueDepth == 0 && snapshot.safety == 0) {
        settled = true;
        break;
      }
    }
    if (!settled) throw "held pocket did not finish controlled stop";
    run.resumePrepared(continuation);
    for (_ in 0...10000) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      if (!motion.running) break;
    }
    if (!motion.completed || motion.failure != null) throw 'restarted CAM pocket failed: ${motion.failure}';
    final position = robot.snapshot().positions;
    final start = Vec3(position.get(0), position.get(1), position.get(2));
    final finish = Vec3(start.x + 0.01, start.y, start.z);
    final faultPath = ToolpathMotion.lower(ToolpathProgram([
      ToolpathOp.Spindle(Clockwise, 12000, Provenance.cam(91)),
      ToolpathOp.Coolant(true, false, Provenance.cam(91)),
      ToolpathOp.Move(Cut, PathGeometry.Line(start, finish), 0.01, 0.0, Provenance.cam(91))
    ],
      ToolLibrary(),
      [setup]),
      binding);
    final faultRun = MachiningRun(MachiningRecipe(0.01),
      faultPath.program ?? throw Exception("Missing program"), motion, binding.channels);
    faultRun.start();
    var active = false;
    for (_ in 0...500) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      if (motion.progress().pathDistance > 0.002) {
        active = true;
        break;
      }
      if (!motion.running) break;
    }
    if (!active) throw 'fault trial did not start cutting: ${motion.failure}';
    faultRun.spindleFault();
    if (!motion.session.isStopping()) throw "spindle fault did not request a controlled stop";
    settled = false;
    for (_ in 0...1000) {
      motion.update(0.01);
      simulationHarness.step(Int64.ofInt(tick++));
      final snapshot = robot.snapshot();
      if ((switch (motion.sessionState()) {
        case SessionState.Idle: true;
        default: false;
      })
        && !snapshot.trajectoryActive && snapshot.trajectoryQueueDepth == 0 && snapshot.safety == 0) {
        settled = true;
        break;
      }
    }
    if (!settled) throw "spindle fault did not reach safe rest";
    final shutdown = faultRun.safeShutdown();
    if (shutdown.ops.length != 4) throw "spindle fault shutdown needs spindle and coolant off";
    simulationHarness.dispose();
    final full = pocketTicks(1.0);
    final slowed = pocketTicks(0.5);
    println("MACHINING_OVERRIDE " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
      std.json.JsonField("fullSeconds", std.json.JsonValue.Number(full * 0.01)),
      std.json.JsonField("halfOverrideSeconds", std.json.JsonValue.Number(slowed * 0.01)),
      std.json.JsonField("simulationPeriodSeconds", std.json.JsonValue.Number(0.01))
    ]))));
    if (!(slowed > full * 1.3)) throw 'a 50% speed override set mid-run slows the pocket: $slowed ticks against $full';
    println("Machining run tests passed (12 assertions)");
  }

  static function homeFixture(robot:SimulatedRobot,
      blueprint:materia.motion.robot.MotionSystemBlueprint,
      runtime:materia.robot.runtime.RobotRuntime,
      harness:SimulationHarness):Void {
    final homing = materia.motion.robot.MotionSystem(robot, blueprint);
    homing.configureRuntimeHoming(runtime, () -> {}, harness.simulation.homingSides(0));
    harness.step();
    homing.home();
    var homeTicks = 0;
    while (homing.homingStatus() != "Complete" && homeTicks++ < 60000) {
      harness.step();
      homing.update(0.01);
    }
    if (homing.homingStatus() != "Complete") throw "CAM gantry homing failed: " + homing.homingStatus();
  }

  /**
    Ticks a small CAM pocket takes on a fresh gantry when the speed override
    is set to `override` a little way in through the published executor clock.
   **/
  static function pocketTicks(override:Float):Int {
    var blueprint =
      MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(200, 200,
      200)),
      0.02,
      0.08);
    blueprint = ToolpathTestSupport.deployedDrives(blueprint);
    for (channel in ["spindle.speed",
      "spindle.direction"]) {
      blueprint.runtime.channels.push(ProcessChannelDeclaration(channel,
        ProcessEventValue.Analog(0.0)));
    }
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("override-pocket",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    homeFixture(robot, blueprint, runtime, harness);
    final binding = MachineBinding("work", "x", "y", "z", 0.02, materia.toolpath.motion.ToolpathChannels(""));
    final contour = CamContour([
      Vec3(0.004, 0.004, 0.01),
      Vec3(0.012, 0.004, 0.01),
      Vec3(0.012, 0.012, 0.01),
      Vec3(0.004, 0.012, 0.01)
    ]);
    final cam = CamJob(0.014, 12000).pocket(contour, Tool(3, 0.0, 0.002), 0.009, 0.01,
      0.001).finish(Setup("1",
      Vec3(0, 0, 0)));
    final program:MotionProgram = ToolpathMotion.lower(cam, binding).program ?? throw Exception("Missing program");
    final motion = ManipulatorMotion(robot,
      ToolpathMotionBinding(binding,
      blueprint,
      runtime.snapshot().modelRevision,
      runtime.snapshot().calibrationRevision).compiler,
      channel -> (channel == "spindle.at_speed"
      || channel.startsWith("cnc.tool_change.")) ? EventValue.Digital(true) : null,
      () -> runtime.pollEvents(),
      null,
      {pathClock: PublishedPathClockSettings(blueprint.ownerPeriodSeconds(), 60, 0.001)});
    motion.run(program);
    var tick = 0;
    var lastOp = -1;
    while (tick < 20000 && (motion.running || tick == 0)) {
      if (tick == 50) motion.setSpeedOverride(override);
      motion.update(0.01);
      harness.step(Int64.ofInt(tick++));
      final op = motion.progress().op;
      if (op >= 0) {
        if (op < lastOp) throw "progress runs backwards after a speed override";
        lastOp = op;
      }
    }
    if (!motion.completed
      || motion.failure != null) {
      throw 'a pocket under a speed override completes: ${motion.failure}';
    }
    harness.dispose();
    return tick;
  }
}
