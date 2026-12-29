import RobotKitRuntime;
import materia.cnc.CncCompiler;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.path.OrientationPolicy;
import materia.motion.program.MotionProgram;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.MotionSystem;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.testing.MotionKitTestSupport;
import materia.robot.device.DeviceBinding;
import materia.robot.device.DeviceLayout;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.Actuator;
import materia.robot.model.JointType;
import materia.robot.model.Transmission;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.VirtualDeviceOptions;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationHarness;
import materia.toolpath.motion.ToolpathMotion;
import materia.toolpath.motion.ToolpathMotionBinding;
import std.Int64;

class ToolpathTestSupport extends MotionKitTestSupport {
  /** Explicit synthetic drive data for these execution fixtures, never machine ratings. */
  public static function statedDrives(blueprint:MotionSystemBlueprint):MotionSystemBlueprint {
    for (joint in blueprint.model.joints) {
      if (joint.type == materia.robot.model.JointType.Fixed) continue;
      final cap = joint.type == materia.robot.model.JointType.Prismatic ? 20.0 : 20000.0;
      final source = joint.type
        == materia.robot.model.JointType.Prismatic ? "Toolpath execution fixture: stated synthetic linear jerk 20 m/s^3"
        : "Toolpath execution fixture: stated synthetic rotary jerk 20000 rad/s^3";
      joint.limits.setJerk(cap, source);
      joint.mechanicalLimits?.setJerk(cap, source);
    }
    return blueprint;
  }

  /** Compile runtime limits after declaring this fixture's synthetic drives. */
  public static function deployedDrives(blueprint:MotionSystemBlueprint):MotionSystemBlueprint {
    statedDrives(blueprint);
    final deployed = RobotRuntimeCompiler.compile(blueprint.model,
      materia.robot.profile.RobotProfile(),
      blueprint.runtime.revision,
      blueprint.runtime.calibrationRevision);
    deployed.ownerPeriodNs = blueprint.runtime.ownerPeriodNs;
    return MotionSystemBlueprint(blueprint.model, deployed, blueprint.axes, blueprint.fixedTimestepSeconds);
  }

  public static function cncBinding(cnc:MotionCncRig, blueprint:MotionSystemBlueprint):ToolpathMotionBinding {
    return ToolpathMotionBinding(cnc.binding, ToolpathTestSupport.statedDrives(blueprint));
  }

  public static function cncProgram(cnc:MotionCncRig, source:String):MotionProgram {
    final parsed = CncCompiler.compileDetailed(source, cnc.controller, cnc.start, cnc.binding.travel);
    for (diagnostic in parsed.diagnostics) {
      if (diagnostic.severity
        == materia.cnc.CncDiagnostic.CncSeverity.Error) {
        throw diagnostic.toString();
      }
    }
    final lowered = ToolpathMotion.lower(parsed.program, cnc.binding);
    if (lowered.program == null) throw "G-code contains no executable motion or barrier";
    return lowered.program;
  }

  public static function compileCnc(binding:ToolpathMotionBinding,
      cnc:MotionCncRig,
      source:String,
      joints:Array<Float>,
      planId:Int64):materia.motion.robot.CompiledProgram {
    final parsed = CncCompiler.compileDetailed(source, cnc.controller, cnc.start, cnc.binding.travel);
    for (diagnostic in parsed.diagnostics) {
      if (diagnostic.severity
        == materia.cnc.CncDiagnostic.CncSeverity.Error) {
        throw diagnostic.toString();
      }
    }
    return binding.compile(parsed.program, joints, planId);
  }
  public function cncTrial(virtualDevice:Bool, linkLoss:Bool = false):Array<Float> {
    var blueprint =
      MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(200, 200,
      200)),
      0.01,
      0.04);
    blueprint = deployedDrives(blueprint);
    for (channel in ["spindle.speed",
      "spindle.direction"]) {
      blueprint.runtime.channels.push(ProcessChannelDeclaration(channel,
        ProcessEventValue.Analog(0.0)));
    }
    var options:Null<VirtualDeviceOptions> = null;
    var wired:Null<DeviceBinding> = null;
    if (virtualDevice) {
      options = VirtualDeviceOptions();
      final inputs:Array<materia.robot.device.DeviceInput> = [];
      for (contact in blueprint.model.switches) {
        final drives:Array<Actuator> = [];
        for (actuator in blueprint.model.actuators) {
          switch actuator.transmission {
            case SimpleTransmission(shaft, _, _) if (shaft == contact.driveJoint):
              drives.push(actuator);
            case _:
          }
        }
        if (drives.length != 1) throw "CNC switch needs one physical drive side: " + contact.id;
        inputs.push(materia.robot.device.DeviceInput(inputs.length, contact.id, drives[0].id, false));
      }
      wired = DeviceBinding.bind(blueprint.model,
        DeviceLayout(DeviceLayout.forActuators(blueprint.model, 2).channels, inputs),
        options.stepTickHz);
      options.actuators = wired.virtualActuators();
      options.inputs = wired.virtualInputs();
    }
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime, null, options);
    if (virtualDevice) {
      for (tick in 1...21) simulationHarness.step(Int64.ofInt(tick));
    }
    final robot = SimulatedRobot("cnc-gantry",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    if (virtualDevice) {
      final sides = materia.robot.device.DeviceHomingSides.install(runtime, blueprint.runtime,
        wired ?? throw Exception("Missing wired device"), 0.01);
      final homing = MotionSystem(robot, blueprint);
      homing.configureRuntimeHoming(runtime, () -> {}, sides);
      homing.home();
      var ticks = 0;
      while (homing.homingStatus() != "Complete" && ticks++ < 60000) {
        simulationHarness.step();
        homing.update(0.01);
      }
      check(homing.homingStatus() == "Complete", "CNC device establishes switch references");
      final homed = robot.snapshot().positions.toArray();
      for (axis in blueprint.axes) {
        var index = -1;
        for (jointIndex in 0...blueprint.model.joints.length) {
          if (blueprint.model.joints[jointIndex].id
            == axis.id) {
            index = jointIndex;
          }
        }
        check(index >= 0 && homed[index] >= axis.lowerLimit && homed[index] <= axis.upperLimit,
          'CNC home on ${axis.id} stays within its soft travel: ${index < 0 ? "missing axis" : homed[index]}');
      }
    } else {
      homeGantryFixture(blueprint, runtime, simulationHarness, robot);
    }
    final cnc = MotionCncRig("work", "x", "y", "z", 0.01, null, 0.001);
    final state = runtime.snapshot();
    final binding = ToolpathMotionBinding(cnc.binding, blueprint, state.modelRevision, state.calibrationRevision);
    final program = cncProgram(cnc, "G21 G90 G17\nS12000 M3\nG0 X10 Y10\nF600 G3 X20 Y20 I0 J10\nM5\nM2\n");
    final motion = ManipulatorMotion(robot,
      binding.compiler,
      channel -> channel == "spindle.at_speed" ? EventValue.Digital(true) : null,
      () -> runtime.pollEvents(),
      null,
      {pathClock: materia.motion.robot.PublishedPathClockSettings(blueprint.ownerPeriodSeconds(), 60, 0.001)});
    motion.run(program);
    final afterHome = robot.snapshot();
    check(motion.running,
      'CNC program starts: ${motion.failure}; observed=${afterHome.positions.toArray()}, '
      + 'setpoints=${afterHome.setpointPositions.toArray()}');
    final trace:Array<Float> = [];
    var holdIssued = false;
    var holdTicks = 0;
    var linkCut = false;
    var elapsedTicks = 0;
    for (tick in 0...3000) {
      elapsedTicks = tick + 1;
      if (!linkCut) motion.update(0.01);
      simulationHarness.step();
      final q = robot.snapshot().positions.toArray();
      trace.push(q[0]);
      trace.push(q[1]);
      final projection = Math.max(0.0, Math.min(1.0, (q[0] + q[1]) / 0.02));
      final lineError = Math.sqrt((q[0]
        - projection * 0.01) * (q[0] - projection * 0.01) + (q[1] - projection * 0.01) * (q[1] - projection * 0.01));
      final radius = Math.sqrt((q[0] - 0.01) * (q[0] - 0.01) + (q[1] - 0.02) * (q[1] - 0.02));
      final arcError = q[0] >= 0.01 && q[1] <= 0.02
        ? Math.abs(radius - 0.01) : Math.min(Math.sqrt((q[0] - 0.01) * (q[0] - 0.01) + (q[1] - 0.01) * (q[1] - 0.01)),
        Math.sqrt((q[0] - 0.02) * (q[0] - 0.02) + (q[1] - 0.02) * (q[1] - 0.02)));
      check(Math.min(lineError, arcError) <= cnc.binding.positionTolerance + 1e-5,
        "CNC recorded position stays on the authored rapid or arc");
      if (!holdIssued && !linkCut && q[0] > 0.0105 && q[1] > 0.0101) {
        if (linkLoss) {
          simulation.cutVirtualDeviceLink(0, true);
          linkCut = true;
        } else {
          motion.hold();
          holdIssued = true;
        }
      }
      if (holdIssued && holdTicks++ == 35) motion.resume();
      if ((holdIssued || linkCut) && q[0] > 0.0105 && q[1] > 0.0101) {
        final radial = Math.sqrt((q[0] - 0.01) * (q[0] - 0.01) + (q[1] - 0.02) * (q[1] - 0.02));
        check(Math.abs(radial - 0.01) <= 0.001, "CNC feed hold and resume stay on the programmed arc");
      }
      if (linkCut && robot.fault() != null) break;
      if (!motion.running) break;
    }
    if (linkLoss) {
      check(linkCut, "CNC link was cut during the programmed arc");
      check(robot.fault() != null, "CNC device latches link-loss fault");
      var previous = robot.snapshot().positions.toArray();
      var quiet = 0;
      for (_ in 0...300) {
        simulationHarness.step();
        final current = robot.snapshot().positions.toArray();
        if (Math.abs(current[0] - previous[0]) < 1e-6 && Math.abs(current[1] - previous[1]) < 1e-6) quiet++;
        else quiet = 0;
        previous = current;
        if (quiet >= 20) break;
      }
      check(quiet >= 20, "CNC link loss reaches a controlled stop");
      check(previous[0] <= 0.02 + cnc.binding.positionTolerance && previous[1] <= 0.02 + cnc.binding.positionTolerance,
        "CNC link-loss stop stays within the programmed axis bounds");
      simulationHarness.dispose();
      return trace;
    }
    final finalSnapshot = robot.snapshot();
    final finalProgress = motion.progress();
    println("CNC_PUBLISHED_FIXTURE " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
      std.json.JsonField("virtualDevice", std.json.JsonValue.Bool(virtualDevice)),
      std.json.JsonField("elapsedSeconds", std.json.JsonValue.Number(elapsedTicks * 0.01)),
      std.json.JsonField("completed", std.json.JsonValue.Bool(motion.completed)),
      std.json.JsonField("running", std.json.JsonValue.Bool(motion.running)),
      std.json.JsonField("failure",
        motion.failure == null ? std.json.JsonValue.Null : std.json.JsonValue.Text(motion.failure)),
      std.json.JsonField("held", std.json.JsonValue.Bool(holdIssued)),
      std.json.JsonField("holdTicks", std.json.JsonValue.Integer(Int64.ofInt(holdTicks))),
      std.json.JsonField("state", std.json.JsonValue.Text('${motion.sessionState()}')),
      std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(finalProgress.op))),
      std.json.JsonField("pathDistance", std.json.JsonValue.Number(finalProgress.pathDistance)),
      std.json.JsonField("positions",
        std.json.JsonValue.List([for (p in finalSnapshot.positions.toArray()) std.json.JsonValue.Number(p)])),
      std.json.JsonField("active", std.json.JsonValue.Bool(finalSnapshot.trajectoryActive)),
      std.json.JsonField("queue", std.json.JsonValue.Integer(Int64.ofInt(finalSnapshot.trajectoryQueueDepth))),
      std.json.JsonField("safety", std.json.JsonValue.Integer(Int64.ofInt(finalSnapshot.safety)))
    ]))));
    check(motion.completed,
      'CNC program completes: ${motion.failure}; state=${motion.sessionState()}, '
      + 'op=${finalProgress.op}, distance=${finalProgress.pathDistance}, held=$holdIssued, holdTicks=$holdTicks');
    check(holdIssued, "CNC feed hold was issued during the arc");
    near(robot.snapshot().positions.get(0), 0.02, "CNC finishes X", 2e-4);
    near(robot.snapshot().positions.get(1), 0.02, "CNC finishes Y", 2e-4);
    if (virtualDevice) {
      for (_ in 0...20) simulationHarness.step();
    }
    final events = motion.firedEvents();
    check(events.any(event -> event.channel == "spindle.speed" && switch event.value {
      case ProcessEventValue.Analog(value):
        value == 12000.0;
      case _:
        false;
    }), "CNC spindle start fires");
    check(events.any(event -> event.channel == "spindle.speed" && switch event.value {
      case ProcessEventValue.Analog(value):
        value == 0.0;
      case _:
        false;
    }), "CNC spindle stop fires");
    simulationHarness.dispose();
    return trace;
  }

}
