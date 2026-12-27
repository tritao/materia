import RobotKitRuntime;
import cnckit.CncCompiler;
import machinekit.motionbridge.MachineKitRobotCompiler;
import motionkit.event.ChannelKind;
import motionkit.event.EventValue;
import motionkit.path.OrientationPolicy;
import motionkit.program.MotionProgram;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.MotionSystem;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.testing.MotionKitTestSupport;
import robotkit.device.DeviceBinding;
import robotkit.device.DeviceLayout;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;
import robotkit.model.Actuator;
import robotkit.model.JointType;
import robotkit.model.Transmission;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.runtime.VirtualDeviceOptions;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import robotkit.simulation.SimulationHarness;
import std.Int64;
import toolpathkit.motion.ToolpathMotion;
import toolpathkit.motion.ToolpathMotionBinding;

class ToolpathTestSupport extends MotionKitTestSupport {
  /** Explicit synthetic drive data for these execution fixtures, never machine ratings. */
  public static function statedDrives(blueprint:MotionSystemBlueprint):MotionSystemBlueprint {
    for (joint in blueprint.model.joints) {
      if (joint.type == robotkit.model.JointType.Fixed) continue;
      var cap = joint.type == robotkit.model.JointType.Prismatic ? 20.0 : 20000.0;
      var source = joint.type
        == robotkit.model.JointType.Prismatic ? "Toolpath execution fixture: stated synthetic linear jerk 20 m/s^3"
        : "Toolpath execution fixture: stated synthetic rotary jerk 20000 rad/s^3";
      joint.limits.setJerk(cap, source);
      joint.mechanicalLimits?.setJerk(cap, source);
    }
    return blueprint;
  }

  /** Compile runtime limits after declaring this fixture's synthetic drives. */
  public static function deployedDrives(blueprint:MotionSystemBlueprint):MotionSystemBlueprint {
    statedDrives(blueprint);
    var deployed = RobotRuntimeCompiler.compile(blueprint.model,
      new robotkit.profile.RobotProfile(),
      blueprint.runtime.revision,
      blueprint.runtime.calibrationRevision);
    deployed.ownerPeriodNs = blueprint.runtime.ownerPeriodNs;
    return new MotionSystemBlueprint(blueprint.model, deployed, blueprint.axes, blueprint.fixedTimestepSeconds);
  }

  public static function cncBinding(cnc:MotionCncRig, blueprint:MotionSystemBlueprint):ToolpathMotionBinding {
    return new ToolpathMotionBinding(cnc.binding, ToolpathTestSupport.statedDrives(blueprint));
  }

  public static function cncProgram(cnc:MotionCncRig, source:String):MotionProgram {
    var parsed = CncCompiler.compileDetailed(source, cnc.controller, cnc.start, cnc.binding.travel);
    for (diagnostic in parsed.diagnostics) {
      if (diagnostic.severity
        == cnckit.CncDiagnostic.CncSeverity.Error) {
        throw diagnostic.toString();
      }
    }
    var lowered = ToolpathMotion.lower(parsed.program, cnc.binding);
    if (lowered.program == null) throw "G-code contains no executable motion or barrier";
    return lowered.program;
  }

  public static function compileCnc(binding:ToolpathMotionBinding,
      cnc:MotionCncRig,
      source:String,
      joints:Array<Float>,
      planId:Int64):motionkit.robot.CompiledProgram {
    var parsed = CncCompiler.compileDetailed(source, cnc.controller, cnc.start, cnc.binding.travel);
    for (diagnostic in parsed.diagnostics) {
      if (diagnostic.severity
        == cnckit.CncDiagnostic.CncSeverity.Error) {
        throw diagnostic.toString();
      }
    }
    return binding.compile(parsed.program, joints, planId);
  }
  public function cncTrial(virtualDevice:Bool, linkLoss:Bool = false):Array<Float> {
    var blueprint =
      MachineKitRobotCompiler.compileGantry(new machinekit.gantry.Gantry(new machinekit.gantry.GantrySpec(200, 200,
      200)),
      0.01,
      0.04);
    blueprint = deployedDrives(blueprint);
    for (channel in ["spindle.speed",
      "spindle.direction"]) {
      blueprint.runtime.channels.push(new ProcessChannelDeclaration(channel,
        ProcessEventValue.Analog(0.0)));
    }
    var options:Null<VirtualDeviceOptions> = null;
    var wired:Null<DeviceBinding> = null;
    if (virtualDevice) {
      options = new VirtualDeviceOptions();
      var inputs:Array<robotkit.device.DeviceInput> = [];
      for (contact in blueprint.model.switches) {
        var drives:Array<Actuator> = [];
        for (actuator in blueprint.model.actuators) {
          switch actuator.transmission {
            case SimpleTransmission(shaft, _, _) if (shaft == contact.driveJoint):
              drives.push(actuator);
            case _:
          }
        }
        if (drives.length != 1) throw "CNC switch needs one physical drive side: " + contact.id;
        inputs.push(new robotkit.device.DeviceInput(inputs.length, contact.id, drives[0].id, false));
      }
      wired = DeviceBinding.bind(blueprint.model,
        new DeviceLayout(DeviceLayout.forActuators(blueprint.model, 2).channels, inputs),
        options.stepTickHz);
      options.actuators = wired.virtualActuators();
      options.inputs = wired.virtualInputs();
    }
    var simulationHarness = new SimulationHarness(0.01);
    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint.runtime, null, options);
    if (virtualDevice) {
      for (tick in 1...21) simulationHarness.step(Int64.ofInt(tick));
    }
    var robot = new SimulatedRobot("cnc-gantry",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    if (virtualDevice) {
      var sides = robotkit.device.DeviceHomingSides.install(runtime, blueprint.runtime,
        wired ?? throw new Exception("Missing wired device"), 0.01);
      var homing = new MotionSystem(robot, blueprint);
      homing.configureRuntimeHoming(runtime, () -> {}, sides);
      homing.home();
      var ticks = 0;
      while (homing.homingStatus() != "Complete" && ticks++ < 60000) {
        simulationHarness.step();
        homing.update(0.01);
      }
      check(homing.homingStatus() == "Complete", "CNC device establishes switch references");
      var homed = robot.snapshot().positions.toArray();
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
    var cnc = new MotionCncRig("work", "x", "y", "z", 0.01, null, 0.001);
    var state = runtime.snapshot();
    var binding = new ToolpathMotionBinding(cnc.binding, blueprint, state.modelRevision, state.calibrationRevision);
    var program = cncProgram(cnc, "G21 G90 G17\nS12000 M3\nG0 X10 Y10\nF600 G3 X20 Y20 I0 J10\nM5\nM2\n");
    var motion = new ManipulatorMotion(robot,
      binding.compiler,
      channel -> channel == "spindle.at_speed" ? EventValue.Digital(true) : null,
      () -> runtime.pollEvents(),
      null,
      null,
      null,
      new motionkit.robot.PublishedPathClockSettings(blueprint.ownerPeriodSeconds(), 60, 0.001));
    motion.run(program);
    var afterHome = robot.snapshot();
    check(motion.running,
      'CNC program starts: ${motion.failure}; observed=${afterHome.positions.toArray()}, '
      + 'setpoints=${afterHome.setpointPositions.toArray()}');
    var trace:Array<Float> = [];
    var holdIssued = false, holdTicks = 0, linkCut = false, elapsedTicks = 0;
    for (tick in 0...3000) {
      elapsedTicks = tick + 1;
      if (!linkCut) motion.update(0.01);
      simulationHarness.step();
      var q = robot.snapshot().positions.toArray();
      trace.push(q[0]);
      trace.push(q[1]);
      var projection = Math.max(0.0, Math.min(1.0, (q[0] + q[1]) / 0.02));
      var lineError = Math.sqrt((q[0]
        - projection * 0.01) * (q[0] - projection * 0.01) + (q[1] - projection * 0.01) * (q[1] - projection * 0.01));
      var radius = Math.sqrt((q[0] - 0.01) * (q[0] - 0.01) + (q[1] - 0.02) * (q[1] - 0.02));
      var arcError = q[0] >= 0.01 && q[1] <= 0.02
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
        var radial = Math.sqrt((q[0] - 0.01) * (q[0] - 0.01) + (q[1] - 0.02) * (q[1] - 0.02));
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
        var current = robot.snapshot().positions.toArray();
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
    var finalSnapshot = robot.snapshot(), finalProgress = motion.progress();
    println("CNC_PUBLISHED_FIXTURE " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
      new std.json.JsonField("virtualDevice", std.json.JsonValue.Bool(virtualDevice)),
      new std.json.JsonField("elapsedSeconds", std.json.JsonValue.Number(elapsedTicks * 0.01)),
      new std.json.JsonField("completed", std.json.JsonValue.Bool(motion.completed)),
      new std.json.JsonField("running", std.json.JsonValue.Bool(motion.running)),
      new std.json.JsonField("failure",
        motion.failure == null ? std.json.JsonValue.Null : std.json.JsonValue.Text(motion.failure)),
      new std.json.JsonField("held", std.json.JsonValue.Bool(holdIssued)),
      new std.json.JsonField("holdTicks", std.json.JsonValue.Integer(Int64.ofInt(holdTicks))),
      new std.json.JsonField("state", std.json.JsonValue.Text('${motion.sessionState()}')),
      new std.json.JsonField("op", std.json.JsonValue.Integer(Int64.ofInt(finalProgress.op))),
      new std.json.JsonField("pathDistance", std.json.JsonValue.Number(finalProgress.pathDistance)),
      new std.json.JsonField("positions",
        std.json.JsonValue.List([for (p in finalSnapshot.positions.toArray()) std.json.JsonValue.Number(p)])),
      new std.json.JsonField("active", std.json.JsonValue.Bool(finalSnapshot.trajectoryActive)),
      new std.json.JsonField("queue", std.json.JsonValue.Integer(Int64.ofInt(finalSnapshot.trajectoryQueueDepth))),
      new std.json.JsonField("safety", std.json.JsonValue.Integer(Int64.ofInt(finalSnapshot.safety)))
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
    var events = motion.firedEvents();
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
