package app;

import BenchMill;
import BenchMillPreview;
import RobotArm;
import RobotKitRuntime;
import TendingCell.TendingMissionChecks;
import TendingControllers;
import TendingReachCertificate;
import TendingReachLayout;
import app.ApplicationSimulation;
import app.Main.ReferenceEditorApp;
import app.MateriaProjectRunner;
import app.ProjectDocumentSession;
import app.ProjectSourceTestSupport.check;
import app.ProjectSourceTestSupport.checkJawOccurrencePoses;
import app.ProjectSourceTestSupport.heldSnapshot;
import app.ProjectSourceTestSupport.requiredAssemblyDefinition;
import app.ProjectSourceTestSupport.singleHandlingChannel;
import cadkit.modeling.AssemblyState;
import cnckit.controller.RobotCellAlarm;
import cnckit.controller.RobotInterfaceAlarm;
import cnckit.controller.RobotInterfaceChannels;
import cnckit.controller.RobotInterfaceClient;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.Path;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.pneumatic.AirSupply;
import machinekit.robot.RobotScene;
import machinekit.robotics.ArmGripperTool;
import machinekit.robotics.DualArmGripperTool;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import processkit.session.AssemblyRobot;
import processkit.session.CellSignals;
import processkit.session.MissionAlarmClassifier;
import processkit.session.MissionHandling;
import processkit.session.MissionPlayer;
import robotkit.core.Robot;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.ProcessEventValue;
import robotkit.execution.ProcessTimedEvent;
import robotkit.execution.TrajectorySegment;
import robotkit.model.Joint;
import robotkit.simulation.Simulation;
import robotkit.world.RobotWorld;
import std.Int64;
import toolpathkit.motion.CncProgramPlayer;

@:access(processkit.session.MissionPlayer)
@:access(processkit.session.MissionHandling)
@:access(processkit.session.MissionWelding)
@:access(motionkit.robot.ManipulatorMotion)
@:access(motionkit.robot.PlanExecutor)
@:access(processkit.WeldingPlanRunner)
@:access(app.ApplicationSimulation)
@:access(robotkit.control.CellSignalBus)
@:access(app.Main.ReferenceEditorApp)
@:access(processkit.session.CellSignals)
@:access(robotkit.runtime.RuntimeRobotAdapter)
@:access(toolpathkit.motion.ToolpathPlayer)
@:access(toolpathkit.motion.CncProgramPlayer)
class MachineTendingProjectTests {
  static function checkTendingAlarmClassification():Void {
    function timeoutAlarm(alarm:Null<RobotCellAlarm>):RobotCellAlarm {
      var condition:materia.project.SceneArtifact.SceneArtifactMissionWait = {
        name: "cnc.door_open",
        value: true,
        timeout: 0.1
      };
      if (alarm != null) condition.alarm = alarm;
      return MissionAlarmClassifier.classify({kind: "waitFor", waitFor: condition}, false, false);
    }
    var pick:SceneArtifactMissionStep = {kind: "pick"};
    var place:SceneArtifactMissionStep = {kind: "place"};
    check(MissionAlarmClassifier.classify(pick, false, false) == RobotCellAlarm.MotionFailure
      && MissionAlarmClassifier.classify(place, false, false) == RobotCellAlarm.MotionFailure,
      "planning failures are motion alarms even during a pick or a loaded carry");
    check(MissionAlarmClassifier.classify(pick, true, false) == RobotCellAlarm.MissedGrasp,
      "an unconfirmed grasp is a missed grasp");
    check(MissionAlarmClassifier.classify(pick, true, true) == RobotCellAlarm.EmergencyStop,
      "a stopped robot is an emergency stop whatever step it was in");
    check(timeoutAlarm(RobotCellAlarm.DoorJam) == RobotCellAlarm.DoorJam
      && timeoutAlarm(RobotCellAlarm.ClampWithoutPart) == RobotCellAlarm.ClampWithoutPart,
      "a timed-out wait raises the alarm its author named");
    check(timeoutAlarm(null) == RobotCellAlarm.WaitTimeout, "a wait naming no alarm raises the generic wait timeout");
    var clamp = RobotInterfaceClient.clamp();
    check(clamp.confirms.length == 2 && clamp.confirms[0].alarm == RobotCellAlarm.ViseFailure
      && clamp.confirms[1].alarm == RobotCellAlarm.ClampWithoutPart,
      "the clamp request tells a failed vise from a missing part by its confirming input");
    check(RobotInterfaceClient.alarmFor(RobotInterfaceAlarm.DoorOpenTimeout, true) == RobotCellAlarm.DoorJam
      && RobotInterfaceClient.alarmFor(RobotInterfaceAlarm.DoorCloseTimeout, true) == RobotCellAlarm.DoorJam
      && RobotInterfaceClient.alarmFor(RobotInterfaceAlarm.DoorOpenedDuringCycle, true) == RobotCellAlarm.DoorJam,
      "physical door interlock alarm codes map to the stable door-jam alarm");
    check(RobotInterfaceClient.alarmFor(RobotInterfaceAlarm.ClampInterlock, false) == RobotCellAlarm.ClampWithoutPart
      && RobotInterfaceClient.alarmFor(RobotInterfaceAlarm.ClampTimeout, false) == RobotCellAlarm.ClampWithoutPart
      && RobotInterfaceClient.alarmFor(RobotInterfaceAlarm.ClampTimeout, true) == RobotCellAlarm.ViseFailure
      && RobotInterfaceClient.alarmFor(RobotInterfaceAlarm.UnclampTimeout, true) == RobotCellAlarm.ViseFailure,
      "physical vise alarm codes distinguish missing stock from actuator faults");
    check(RobotInterfaceClient.alarmFor(RobotInterfaceAlarm.CycleInterlock, false) == RobotCellAlarm.CncAlarm
      && RobotInterfaceClient.alarmFor(RobotInterfaceAlarm.DoorOpenInterlock, false) == RobotCellAlarm.CncAlarm
      && RobotInterfaceClient.alarmFor(RobotInterfaceAlarm.ToolChangeRequired, false) == RobotCellAlarm.CncAlarm,
      "cycle and tool-change alarms map to the stable CNC alarm");
  }

  /** One cell assembly produces independent CNC and cobot runtimes. */
  public static function checkTendingControllers(root:String):Void {
    var manifest = std.fs.Files.canonical(root
      + "/manufacturing/machinekit/examples/machine-tending/materia.controllers.project.hxd").unwrap().toString();
    var generated = MateriaProjectRunner.loadProject(manifest);
    check(generated.controllers != null
      && generated.controllers.length == 2 && generated.signals != null && generated.signals.length
      == RobotInterfaceChannels.cncOutputs().length + RobotInterfaceChannels.robotRequests().length,
      "tending cell exports two wired controllers and all robot-interface signals");
    var wires = generated.signals;
    if (wires == null) throw "Tending cell lost its signal wires";
    var robotSignals = [for (wire in wires) if (wire.from.controller == "robotController") wire];
    check(robotSignals.length == RobotInterfaceChannels.robotRequests().length,
      "the robot cabinet owns every robot request output");
    var first = robotSignals[0], output = false, published = false, now = 0.0;
    var publishedSequence = Int64.ofInt(0);
    var bus = new CellSignals(wires, () -> now,
      (controller, channel) -> motionkit.event.EventValue.Digital(channel == first.name && output),
      (controller, channel, on, sequence, stamp) -> {
        if (channel == first.name) {
          check(Int64.compare(sequence, publishedSequence) > 0, "Cell signal samples remain monotonic across Reset");
          publishedSequence = sequence;
          published = switch on {
            case Digital(value): value;
            case _: false;
          };
        }
      });
    bus.feed();
    var initial = bus.input(first.to.controller, first.name);
    check(initial != null && switch initial {
      case Digital(on):
        !on;
      case _:
        false;
    }, "the receiving controller starts with the output low");
    output = true;
    var sameTick = bus.input(first.to.controller, first.name);
    check(sameTick != null && switch sameTick {
      case Digital(on):
        !on;
      case _:
        false;
    }, "an output change is not visible in its own controller tick");
    now = 0.01;
    bus.feed();
    var nextTick = bus.input(first.to.controller, first.name);
    check(nextTick != null && switch nextTick {
      case Digital(on):
        on;
      case _:
        false;
    }
      && published, "the wired digital output reaches the next controller tick and its sensor");
    bus.reset();
    var resetInput = bus.input(first.to.controller, first.name);
    check(resetInput == null, "Reset clears the wired input before the next sample");
    bus.feed();
    var alarmBit = RobotInterfaceChannels.alarmCodeBits()[0];
    var alarmWire = [for (wire in wires) if (wire.name == alarmBit) wire];
    check(alarmWire.length == 1, "the CNC alarm code has a declared cell output");
    var alarmOutput = false;
    var alarmBus = new CellSignals(wires,
      () -> now,
      (controller, channel) -> motionkit.event.EventValue.Digital(channel == alarmBit && alarmOutput),
      (_controller, _channel, _on, _sequence, _stamp) -> {});
    alarmBus.feed();
    alarmOutput = true;
    var alarmSameTick = alarmBus.input(alarmWire[0].to.controller, alarmBit);
    check(alarmSameTick != null && switch alarmSameTick {
      case Digital(on):
        !on;
      case _:
        false;
    }, "the PLC alarm code remains behind the same controller tick boundary");
    now += 0.01;
    alarmBus.feed();
    var alarmNextTick = alarmBus.input(alarmWire[0].to.controller, alarmBit);
    check(alarmNextTick != null && switch alarmNextTick {
      case Digital(on):
        on;
      case _:
        false;
    }, "the declared alarm-code wire publishes its digital input on the next signal image");
    var writtenController:Null<String> = null, writtenName:Null<String> = null, writtenValue = false;
    var writerBus = new CellSignals(wires, () -> now,
      (_controller, _channel) -> motionkit.event.EventValue.Digital(false),
      (_controller, _channel, _on, _sequence, _stamp) -> {}, (controller, channel, on) -> {
        writtenController = controller;
        writtenName = channel;
        writtenValue = switch on {
          case Digital(value): value;
          case _: false;
        };
      });
    var writeRobotOutput = writerBus.outputFor(first.from.controller);
    writeRobotOutput(first.name, true);
    check(writtenController == first.from.controller && writtenName == first.name && writtenValue,
      "a mission's typed output callback writes through its owning controller");
    var crossControllerWriteRejected = false;
    try writerBus.writeControllerSignal(first.to.controller, first.name,
      true) catch (_:Exception) crossControllerWriteRejected = true;
    check(crossControllerWriteRejected, "a robot mission cannot write an output owned by the CNC cabinet");
    // This scenario isolates cabinet outputs, physical valves and belt refresh when no CNC player
    // owns the spindle; the full physical cut is covered by checkTendingRobotInterface.
    generated.cncJob = null;
    var session = new ProjectDocumentSession(null, false);
    session.openGeneratedProject(generated, manifest);
    var simulation = new ApplicationSimulation(new RobotWorld());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    try {
      check(simulation.rebuild(session.sensors, session.scene, session),
        "tending cell builds two runtimes: " + simulation.error);
      var ids = simulation.simulatedRobotIds();
      check(ids.length == 2, "tending cell has two simulated robots");
      var joints = new Map<String, String>();
      for (id in ids) {
        var robot = simulation.world.robot(id);
        if (robot == null) throw 'Missing simulated robot "$id"';
        for (jointId in robot.description().joints) {
          check(!joints.exists(jointId), 'Joint "$jointId" belongs to two runtimes');
          joints.set(jointId, id);
        }
      }
      check(joints.get("mill/mill/x") == "assembly:tending-controllers:mill/cncController"
        && joints.get("arm/j1") == "assembly:tending-controllers:robotController",
        "CNC and arm joints follow their wired controllers");
      simulation.step();
      check(simulation.simulatedRobotIds().length == 2, "both robots advance one shared MuJoCo world");
      var arm = simulation.world.robot("assembly:tending-controllers:robotController");
      if (arm == null) throw "Tending cell has no robot controller runtime";
      var physical = @:privateAccess simulation.simulation;
      if (physical == null) throw "Tending cell has no physical simulation";
      var runtimes = @:privateAccess physical.robots;
      var armRuntime = runtimes[ids.indexOf(arm.id())];
      function sensed(snapshot:robotkit.runtime.RobotSnapshot, id:String):Float {
        for (frame in snapshot.sensors.toArray()) if (frame.sensorId == id
          && frame.values.length > 0) return frame.values.get(0);
        return -1.0;
      }
      var grippers:Array<{name:String, channel:String, jawIndex:Int, sensor:String, valve:String}> = [
        {
          name: "A",
          channel: DualArmGripperTool.TOOL_CHANNEL_A,
          jawIndex: arm.description().joints.indexOf("arm/tool/gripperA/jaw-left-slide"),
          sensor: "arm/tool/gripperA/",
          valve: "arm/tool/valveA/"
        },
        {
          name: "B",
          channel: DualArmGripperTool.TOOL_CHANNEL_B,
          jawIndex: arm.description().joints.indexOf("arm/tool/gripperB/jaw-left-slide"),
          sensor: "arm/tool/gripperB/",
          valve: "arm/tool/valveB/"
        }
      ];
      for (gripper in grippers) if (gripper.jawIndex
        < 0) throw 'Tending arm has no physical gripper ${gripper.name} jaw joint';
      var initialJawPositions = [for (gripper in grippers) armRuntime.snapshot().q.get(gripper.jawIndex)];
      for (index in 0...grippers.length) {
        var gripper = grippers[index], other = grippers[1 - index];
        var jawStart = initialJawPositions[index], otherStart = initialJawPositions[1 - index];
        armRuntime.writeDigitalOutput(gripper.channel, true);
        var closedEmpty = false, closeCoilOff = false, otherStayedOpen = false;
        for (_ in 0...100) {
          simulation.step();
          var snapshot = armRuntime.snapshot();
          closedEmpty = snapshot.q.get(gripper.jawIndex) > jawStart + 0.01 && sensed(snapshot,
            gripper.sensor + "jaw-closed-empty") > 0.5;
          closeCoilOff = switch armRuntime.channelValue(gripper.valve + "coilA") {
            case Digital(on):
              !on;
            case _:
              false;
          };
          otherStayedOpen = Math.abs(snapshot.q.get(other.jawIndex) - otherStart) < 0.001;
          if (closedEmpty && closeCoilOff && otherStayedOpen) break;
        }
        check(closedEmpty, 'gripper ${gripper.name} closes its real jaws to the closed-empty switch');
        check(closeCoilOff, 'gripper ${gripper.name} close coil de-energizes after its pulse');
        check(otherStayedOpen, 'gripper ${gripper.name} command leaves the other physical gripper open');

        armRuntime.writeDigitalOutput(gripper.channel, false);
        var reopened = false, openCoilOff = false;
        for (_ in 0...100) {
          simulation.step();
          var snapshot = armRuntime.snapshot();
          reopened = snapshot.q.get(gripper.jawIndex) < jawStart + 0.001 && sensed(snapshot,
            gripper.sensor + "jaw-open") > 0.5;
          openCoilOff = switch armRuntime.channelValue(gripper.valve + "coilB") {
            case Digital(on):
              !on;
            case _:
              false;
          };
          if (reopened && openCoilOff) break;
        }
        check(reopened, 'gripper ${gripper.name} open command returns its jaws to the reed switch');
        check(openCoilOff, 'gripper ${gripper.name} open coil de-energizes after its pulse');
      }
      check(simulation.environmentObject("project:robotController") != null
        && simulation.environmentObject("project:mill/mill/base") == null
        && simulation.environmentObject("project:arm/baseFlange") == null,
        "uncontrolled parts are environment while both machine roots remain with their robots");
      var target = simulation.world.robot("assembly:tending-controllers:" + first.to.controller);
      if (target == null) throw "Tending signal has no target runtime";
      var frames = target.snapshot().sensors;
      var received = false;
      for (index in 0...frames.length) {
        var frame = frames.get(index);
        if (frame.sensorId == first.name && frame.values.length == 1 && frame.values.get(0) == 0.0) received = true;
      }
      check(received, "the other controller receives a digital sensor frame on the shared tick");
      var source = simulation.world.robot("assembly:tending-controllers:" + first.from.controller);
      var signals = simulation.signalBus();
      if (source == null || signals == null) throw "Tending signal has no source runtime or bus";
      // Plans anchor to commanded state; servo tracking samples are observations.
      var pose = source.snapshot().setpointPositions.toArray();
      var zero = [for (_ in pose) 0.0];
      var hold = new TrajectorySegment(Int64.ofInt(0), Int64.ofInt(200000000), [for (position in pose)[position, 0.0]]);
      var outputEvent = new ProcessTimedEvent(Int64.ofInt(10000000), first.name, ProcessEventValue.Digital(true));
      source.submit(robotkit.core.RobotCommand.ExecutionPlan(new ExecutionPlanSubmission(Int64.ofInt(1801),
        Int64.ofInt(simulation.appliedRevision),
        Int64.ofInt(0),
        RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE
        | RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_EVENTS,
        pose,
        zero,
        zero,
        [hold],
        null,
        null,
        null,
        null,
        null,
        true,
        [outputEvent])));
      var fired = false;
      for (_ in 0...100) {
        simulation.step();
        if (switch signals.readOutput(first.from.controller, first.name) {
          case Digital(on): on;
          case _: false;
        }) {
          fired = true;
          var input = signals.input(first.to.controller, first.name);
          check(input != null && switch input {
            case Digital(on):
              !on;
            case _:
              false;
          }, "a real runtime output stays invisible to the receiver in its firing tick");
          break;
        }
      }
      check(fired, "the source runtime fires its authored digital output");
      simulation.step();
      var nextInput = signals.input(first.to.controller, first.name);
      check(nextInput != null && switch nextInput {
        case Digital(on):
          on;
        case _:
          false;
      }, "the real runtime output crosses the cabinet bus on the following tick");
      var high = false;
      var nextFrames = target.snapshot().sensors;
      for (index in 0...nextFrames.length) {
        var frame = nextFrames.get(index);
        if (frame.sensorId == first.name && frame.values.length == 1 && frame.values.get(0) == 1.0) high = true;
      }
      check(high, "the receiving runtime publishes the real high digital input");
      check(CncSessionProvider.player(simulation) == null, "the controller-only cell has no CNC job player");
      simulation.capturePresentationSnapshot();
      var beltUpdates = simulation.beltDisplayUpdates();
      var spindleChannels = new toolpathkit.motion.ToolpathChannels("mill/mill");
      for (name in [spindleChannels.spindleDirection, spindleChannels.spindleSpeed])
        check([for (channel in target.description().channels) if (channel.id == name) channel].length == 1,
          "the mill controller owns spindle output " + name);
      // Spindle speed is a cabinet process output, independently owned from
      // joint motion. Exercise it without inventing a full-axis hold plan.
      var spindleRuntime = runtimes[ids.indexOf(target.id())];
      spindleRuntime.writeOutput(spindleChannels.spindleDirection, ProcessEventValue.Analog(1.0));
      spindleRuntime.writeOutput(spindleChannels.spindleSpeed, ProcessEventValue.Analog(1000.0));
      var spindleIndex = target.description().joints.indexOf("mill/mill/spindle-motor-turn");
      if (spindleIndex < 0) throw "Cell has no spindle motor joint";
      var spindleStart = target.snapshot().positions.get(spindleIndex);
      for (_ in 0...100) simulation.step();
      simulation.capturePresentationSnapshot();
      check(Math.abs(target.snapshot().positions.get(spindleIndex) - spindleStart) > 0.1,
        "cell spindle outputs rotate its physical motor without a CNC player");
      check(simulation.beltDisplayUpdates() > beltUpdates,
        "cell spindle belt animates on its owning controller without a CNC job");
      var spindleSpeed = Math.abs(target.snapshot().velocities.get(spindleIndex));
      check(spindleSpeed > 1.0, "the spindle is rotating before emergency stop");
      target.stop(robotkit.core.StopMode.Emergency);
      simulation.step();
      check(Math.abs(target.snapshot().velocities.get(spindleIndex)) > 0.9 * spindleSpeed,
        "an emergency-stopped spindle coasts instead of applying full braking torque");
      println('tending controllers: ${ids.length} robots, ${[for (_ in joints.keys()) _].length} disjoint joints');
    } catch (error:Exception) {
      simulation.dispose();
      session.dispose();
      throw error;
    }
    simulation.dispose();
    session.dispose();
  }

  /** A physical pneumatic gripper carries a dynamic blank between the robot-arm cell's pads. */
  public static function checkParallelGripperMission(root:String):Void {
    var arm = new RobotArm(true, new ArmGripperTool(32, 60, 60, 16));
    if (arm.tool == null) throw "Physical-gripper fixture has no end effector";
    var cell = new MachineAssembly();
    cell.include("arm", arm);
    cell.addComponent("airSupply", new AirSupply(), AssemblyFrames.translation(3000, 3000, 0));
    cell.connectPorts("gripper-air", "airSupply", "air", "arm", "compressedAir");
    var artifact = AssemblyPreview.scene(cell, "mt8-parallel-gripper");
    artifact.robotTools = RobotScene.robotTools(arm.tool, "arm/tool");
    artifact.missions = [{
      loop: true,
      steps: [
        {kind: "pick", at: {occurrence: "arm/workpiece", connector: "top"}},
        {kind: "place", at: {occurrence: "arm/padPlace", connector: "top"}},
        {kind: "pick", at: {occurrence: "arm/workpiece", connector: "top"}},
        {kind: "place", at: {occurrence: "arm/padPick", connector: "top"}}
      ]
    }];
    var generated = new ProjectArtifactLoader().load(SceneArtifact.encode(artifact));
    var blanks = [for (object in generated.objects) if (object.id == "project:arm/workpiece") object];
    if (blanks.length != 1) throw "Physical-gripper fixture needs one generated blank";
    blanks[0].dynamicBody = true;
    var manifest =
      std.fs.Files.canonical(root
      + "/manufacturing/machinekit/examples/robot-arm/materia.project.hxd").unwrap().toString();
    var session = new ProjectDocumentSession(null, false);
    session.openGeneratedProject(generated, manifest);
    var simulation = new ApplicationSimulation(new RobotWorld());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    try {
      check(simulation.rebuild(session.sensors, session.scene, session),
        "physical-gripper fixture builds: " + simulation.error);
      var mission = processkit.session.MissionSessionProvider.player(simulation);
      var blank = simulation.environmentObject("project:arm/workpiece");
      if (mission == null || blank == null) throw "Physical-gripper mission lost its player or dynamic blank";
      var handlingChannel = singleHandlingChannel(mission);
      var toolKinematics = mission.handling.kinematics.get(handlingChannel);
      if (toolKinematics == null) throw "Physical-gripper mission has no tool kinematics";
      var jawIndex = -1;
      for (index in 0...mission.robot.model.joints.length) if (mission.robot.model.joints[index].id
        == "arm/tool/gripper/jaw-left-slide") jawIndex = index;
      if (jawIndex < 0) throw "Physical-gripper mission has no driven jaw joint";
      var armJointIndices = [for (index in 0...mission.robot.model.joints.length)
        if (mission.robot.model.joints[index].id.startsWith("arm/j")) index];
      if (armJointIndices.length != 6) throw "Physical-gripper fixture needs all six arm joints";
      check(blank.motion == nativekit.sim.MotionType.Dynamic,
        "the workpiece remains a dynamic body throughout physical handling");
      var workpiece = blank;
      var gripStart:Null<spatialkit.Transform3> = null;
      var carryStart:Null<spatialkit.Transform3> = null;
      var fingerLinks = [
        mission.robot.part("project:arm/tool/gripper/fingerLeft").linkIndex,
        mission.robot.part("project:arm/tool/gripper/fingerRight").linkIndex
      ];
      var blankCorners = [for (x in [-0.03,
        0.03]) for (y in [-0.03, 0.03]) for (z in [-0.025, 0.025]) new spatialkit.Vec3(x,
        y,
        z)];
      // Bound seating while the support toes take the blank's load off the table. Start the
      // transport measurement at the stopped end of the planned pickup lift, before the arm
      // accelerates into its carry motion.
      var freeCarryCenterZ = (RobotArm.TABLE_TOP + RobotArm.PAD_HEIGHT + RobotArm.WORKPIECE_HEIGHT) / 1000.0;
      var worstSlip = 0.0, carrySlip = 0.0, carryTranslationSlip = 0.0, carryRotationSlip = 0.0;
      var worstPickupSeatSlip = 0.0, carryPickupSeatSlip = 0.0;
      var peakArmTorque = 0.0;
      var carryPeakTime = 0.0, carryPeakZ = 0.0;
      var carryLeftContacts = 0, carryRightContacts = 0;
      var carryContactGapSteps = 0;
      var carryOtherContacts:Array<String> = [];
      var carryStartTool:Null<spatialkit.Transform3> = null;
      var carryActive = false;
      var stableGripSeconds = 0.0;
      var carryMotionObserved = false, measuredCarryMotionObserved = false;
      var lastSimulationTime = Present.of(simulation.activeSession()).simulationTime();
      var observedFingerContact = false, remainedFreeDynamicBody = true;
      var requiredSteps = 50 * 4;
      while (mission.completed < requiredSteps && Present.of(simulation.activeSession()).simulationTime() < 1500) {
        simulation.step();
        var simulationTime = Present.of(simulation.activeSession()).simulationTime();
        var elapsed = simulationTime - lastSimulationTime;
        lastSimulationTime = simulationTime;
        var runtimeSnapshot = mission.robot.runtime.snapshot();
        if (mission.failure != null) {
          var state = runtimeSnapshot;
          var gripSignal = -1.0, emptySignal = -1.0;
          for (frame in state.sensors.toArray()) {
            if (frame.values.length == 0) continue;
            if (frame.sensorId == "arm/tool/gripper/gripped") gripSignal = frame.values.get(0);
            if (frame.sensorId == "arm/tool/gripper/jaw-closed-empty") emptySignal = frame.values.get(0);
          }
          var failedPartPose = mission.simulation.objectPose(workpiece);
          throw 'Parallel-gripper mission failed after ${mission.completed} of $requiredSteps steps: ${mission.failure}; '
            + 't=${Present.of(simulation.activeSession()).simulationTime()} q=${state.q.toArray()} '
            + 'gripped=$gripSignal empty=$emptySignal slip=$worstSlip '
            + 'fingerContact=$observedFingerContact peakArmTorque=$peakArmTorque N m '
            + 'part=(${failedPartPose.x},${failedPartPose.y},${failedPartPose.z})';
        }
        var grippedSignal = -1.0;
        for (frame in runtimeSnapshot.sensors.toArray()) if (frame.sensorId == "arm/tool/gripper/gripped"
          && frame.values.length > 0) grippedSignal = frame.values.get(0);
        var closeCoil = mission.robot.runtime.channelValue("arm/tool/gripper/body.close");
        var closeCommand = switch closeCoil {
          case Digital(value):
            value;
          case _:
            false;
        };
        var settledJaw = Math.abs(runtimeSnapshot.dq.get(jawIndex)) < 0.005;
        if (grippedSignal > 0.5 && closeCommand && settledJaw) stableGripSeconds += elapsed;
        else stableGripSeconds = 0.0;
        if (grippedSignal > 0.5 && closeCommand && stableGripSeconds >= 0.05) {
          carryActive = true;
          remainedFreeDynamicBody = remainedFreeDynamicBody
            && mission.simulation.objectCarrier(workpiece).rawValue == 0;
          var link = mission.simulation.linkPose(mission.robotIndex, toolKinematics.link);
          var toolTip = toolKinematics.tip;
          var world_T_link = spatialkit.Transform3.from(spatialkit.Vec3.fromArray(link.position),
            spatialkit.Quat.fromArray(link.rotation));
          var link_T_tcp = spatialkit.Transform3.from(new spatialkit.Vec3(toolTip.x, toolTip.y, toolTip.z),
            new spatialkit.Quat(toolTip.qx, toolTip.qy, toolTip.qz, toolTip.qw));
          var tcp = world_T_link.compose(link_T_tcp);
          var objectPose = mission.simulation.objectPose(workpiece);
          var world_T_object = spatialkit.Transform3.from(new spatialkit.Vec3(objectPose.x, objectPose.y,
            objectPose.z),
            new spatialkit.Quat(objectPose.qx, objectPose.qy, objectPose.qz, objectPose.qw));
          var relative = tcp.inverse().compose(world_T_object);
          if (gripStart == null) gripStart = relative;
          if (objectPose.z > freeCarryCenterZ && carryStart == null) {
            var initial = gripStart;
            if (initial != null) for (corner in blankCorners) {
              var seatSlip = relative.transformPointVec(corner).sub(initial.transformPointVec(corner)).norm();
              carryPickupSeatSlip = Math.max(carryPickupSeatSlip, seatSlip);
            }
            worstPickupSeatSlip = Math.max(worstPickupSeatSlip, carryPickupSeatSlip);
          }
          // This fixture alternates pick/place. A successful pick certifies the
          // stopped lift; a height threshold can fire during its deceleration
          // and mix pickup seating into the tighter transport-slip bound.
          if (carryStart == null && mission.completed % 2 == 1) {
            check(!runtimeSnapshot.trajectoryActive, "carry slip begins at the stopped pickup handoff");
            carryStart = relative;
            carryStartTool = tcp;
            carrySlip = 0.0;
            carryTranslationSlip = 0.0;
            carryRotationSlip = 0.0;
            carryPeakTime = 0.0;
            carryPeakZ = 0.0;
            carryLeftContacts = 0;
            carryRightContacts = 0;
            carryContactGapSteps = 0;
            carryOtherContacts = [];
            carryMotionObserved = false;
          } else if (carryStart != null && objectPose.z > freeCarryCenterZ) {
            var start = carryStart;
            var toolStart = carryStartTool;
            if (toolStart != null && (tcp.translation().sub(toolStart.translation()).norm() > 0.001
              || tcp.rotation().angularDistance(toolStart.rotation()) > 0.001)) carryMotionObserved = true;
            measuredCarryMotionObserved = measuredCarryMotionObserved || carryMotionObserved;
            var translationDelta = relative.translation().sub(start.translation());
            var translationSlip = translationDelta.norm();
            var rotationSlip = relative.rotation().angularDistance(start.rotation());
            carryTranslationSlip = Math.max(carryTranslationSlip, translationSlip);
            carryRotationSlip = Math.max(carryRotationSlip, rotationSlip);
            if (start != null) for (corner in blankCorners) {
              var slip = relative.transformPointVec(corner).sub(start.transformPointVec(corner)).norm();
              if (slip > carrySlip) {
                carryPeakTime = simulationTime;
                carryPeakZ = objectPose.z;
              }
              carrySlip = Math.max(carrySlip, slip);
              worstSlip = Math.max(worstSlip, slip);
            }
          }
          for (jointIndex in armJointIndices) peakArmTorque = Math.max(peakArmTorque,
            Math.abs(runtimeSnapshot.effort.get(jointIndex)));
          var leftContactThisStep = false, rightContactThisStep = false;
          for (contact in mission.simulation.robotContacts(mission.robot.runtime)) {
            var fingerIndex = fingerLinks.indexOf(contact.linkIndex);
            if (contact.active && contact.otherKind == robotkit.runtime.RobotContactOtherKind.Object
              && contact.otherObject == workpiece.handle.rawValue && fingerIndex >= 0) {
              observedFingerContact = true;
              if (fingerIndex == 0) {
                carryLeftContacts++;
                leftContactThisStep = true;
              } else {
                carryRightContacts++;
                rightContactThisStep = true;
              }
            } else if (contact.active && fingerIndex >= 0) {
              var otherLink = contact.otherLink >= 0 && contact.otherLink < mission.robot.model.links.length
                ? mission.robot.model.links[contact.otherLink].id : 'link-${contact.otherLink}';
              var extra = '${contact.otherKind}:${contact.otherObject}/$otherLink@${contact.distance}';
              if (carryOtherContacts.length < 8
                && carryOtherContacts.indexOf(extra) < 0) carryOtherContacts.push(extra);
            }
          }
          if (objectPose.z > freeCarryCenterZ
            && (!leftContactThisStep || !rightContactThisStep)) carryContactGapSteps++;
        } else if (carryActive) {
          check(carryLeftContacts > 0 && carryRightContacts > 0,
            'each physical carry contacts both pads (left=$carryLeftContacts right=$carryRightContacts)');
          check(carryContactGapSteps == 0,
            'both pads maintain contact throughout free carry (gap steps=$carryContactGapSteps)');
          check(carryMotionObserved, "the gripper slip measurement includes arm motion after the stopped pickup lift");
          check(carryPickupSeatSlip < 0.001,
            'the blank seats on the support toes within 1 mm during pickup (${carryPickupSeatSlip * 1000} mm)');
          check(carrySlip < 0.0005,
            'the dynamic blank slips ${carrySlip * 1000} mm relative to the TCP while both pads hold; '
            + 'translation=${carryTranslationSlip * 1000} mm rotation=${carryRotationSlip * 1000} mrad '
            + 'peakAt=${carryPeakTime}s z=${carryPeakZ}m '
            + 'contactGapSteps=$carryContactGapSteps otherContacts=${carryOtherContacts.join(",")} '
            + 'peakArmTorque=$peakArmTorque N m');
          carryActive = false;
          gripStart = null;
          carryStart = null;
          carryStartTool = null;
        }
      }
      check(mission.completed >= requiredSteps,
        'physical gripper completes 50 pick/carry/place round trips (${mission.completed} steps)');
      check(observedFingerContact, "the workpiece load reaches the arm through real jaw contact");
      check(remainedFreeDynamicBody, "the workpiece remains a free body instead of being kinematically attached");
      check(worstSlip < 0.0005,
        'the dynamic blank slips ${worstSlip * 1000} mm relative to the gripper TCP over 50 round trips');
      check(worstPickupSeatSlip < 0.001,
        'the support toes seat the blank within 1 mm during pickup (${worstPickupSeatSlip * 1000} mm worst)');
      check(measuredCarryMotionObserved, "the dynamic grip was measured during actual transport");
      check(peakArmTorque > 0.01 && Math.isFinite(peakArmTorque),
        'the arm servos produce a finite torque while carrying the dynamic blank (${peakArmTorque} N m peak)');

      // Let the next pick plan against the blank, then remove it from the target at the next
      // physics step. The real jaws should close empty and the handling skill should report failure.
      simulation.step();
      workpiece.setPoseForNextTick(new spatialkit.Transform3(3.0, 3.0, 1.0));
      var missDeadline = Present.of(simulation.activeSession()).simulationTime() + 120;
      while (mission.failure == null
        && Present.of(simulation.activeSession()).simulationTime() < missDeadline) simulation.step();
      check(mission.failure != null && mission.failure.indexOf("did not confirm a grasp") >= 0,
        'a blank removed during the pick is reported as a missed grasp: ${mission.failure}');
      var emptyClosed = false;
      for (frame in mission.robot.runtime.snapshot().sensors.toArray()) if (frame.sensorId
        == "arm/tool/gripper/jaw-closed-empty" && frame.values.length > 0) emptyClosed = frame.values.get(0) > 0.5;
      check(emptyClosed, "a missing blank drives the physical jaws to the closed-empty switch");
      println('parallel gripper: 50 physical round trips, ${Math.round(worstSlip * 1000000) / 1000} mm peak slip, '
        + '${Math.round(worstPickupSeatSlip * 1000000) / 1000} mm pickup seating, '
        + '${Math.round(peakArmTorque * 100) / 100} N m peak arm torque, empty grasp reported');
    } catch (error:Exception) {
      simulation.dispose();
      session.dispose();
      throw error;
    }
    simulation.dispose();
    session.dispose();
  }

  /** Stop a physically cutting mill; its unbraked spindle coasts with zero drive torque. */
  static function checkCncMidCutStop(simulation:ApplicationSimulation, cnc:CncProgramPlayer):Int {
    var owner = @:privateAccess cnc.robot;
    var spindle = @:privateAccess cnc.spindleVelocityJoint;
    var before = owner.robot.snapshot();
    check(spindle >= 0, "the cutting mill has a spindle velocity joint");
    var speedBefore = Math.abs(before.velocities.get(spindle)), line = cnc.currentLine;
    var completed = cnc.completedStocks.length;
    check(speedBefore > 1.0, "the mid-cut stop interrupts a physically turning spindle");
    check(simulation.emergencyStopRobot(cnc.robotId()), "the mill accepts an emergency stop mid-cut");
    for (_ in 0...100) simulation.step();
    var stopped = owner.robot.snapshot(), fastest = 0.0;
    for (joint in (@:privateAccess cnc.axisJoints)) fastest = Math.max(fastest,
      Math.abs(stopped.velocities.get(joint)));
    check(fastest < 0.01 && stopped.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP,
      'the mill axes hold still with emergency stop latched ($fastest m/s, safety ${stopped.safety})');
    var speedAfter = Math.abs(stopped.velocities.get(spindle));
    check(Math.abs(stopped.efforts.get(spindle)) < 1e-6 && speedAfter <= speedBefore * 1.01,
      'the unpowered spindle supplies no drive torque and does not accelerate ($speedBefore to $speedAfter rad/s)');
    var bridge = @:privateAccess cnc.interfaceBridge;
    if (bridge == null) throw "The tended mill lost its physical interlock sensor definitions";
    var sensors = @:privateAccess bridge.sensorIds;
    for (id in [sensors.doorClosed, sensors.viseClamped]) {
      var sensor = owner.blueprint.sensorById(id);
      if (sensor == null || sensor.kind != "joint_switch" || sensor.joint < 0)
        throw 'The tended mill has no joint-switch interlock "$id"';
      var position = stopped.positions.get(sensor.joint);
      check(position >= sensor.windowLower && position <= sensor.windowUpper,
        'the stopped mill physically retains $id ($position in ${sensor.windowLower}...${sensor.windowUpper})');
    }
    check(cnc.completedStocks.length == completed, "the emergency-stopped cut cannot complete itself");
    println('tending mid-cut emergency stop: axes $fastest m/s, spindle coasting $speedAfter rad/s, '
      + 'drive torque ${stopped.efforts.get(spindle)} Nm');
    _ = std.io.Stdio.stdout().flush();
    return line;
  }

  /** Scripted robot outputs exercise the cabinet bus, interlocks, real valves and one CNC pass. */
  public static function checkTendingRobotInterface(root:String, stopMidCut:Bool = false):Void {
    var tendingCell = new TendingControllers();
    var cell = SceneArtifact.decode(tendingCell.previewArtifact());
    var cellAssembly = cell.assemblyDefinition, cellAssemblyState = cell.assemblyState;
    if (cellAssembly == null || cellAssemblyState == null) throw "Tending CNC preview has no assembly state";
    var loadCell = new AssemblyState(cellAssembly, cellAssemblyState);
    var infeedBlanks = [for (item in cellAssembly.occurrences) if (item.id.startsWith("infeed/blank-")) item];
    if (infeedBlanks.length != 6) throw "Tending cell has no six free infeed blank occurrences";
    for (index in 0...3) {
      var axis = ["x", "y", "z"][index];
      loadCell.setJoint('mill/mill/$axis', tendingCell.mill.loadPosition[index]);
    }
    loadCell.setJoint("mill/door", 0.0);
    var trayBlankPose = loadCell.worldPose(infeedBlanks[0].id);
    // Keep the scripted probe outside the machine's collision envelope until the door opens.
    var blankStagePose = {
      x: trayBlankPose.x - 2000,
      y: trayBlankPose.y,
      z: trayBlankPose.z,
      qx: trayBlankPose.qx,
      qy: trayBlankPose.qy,
      qz: trayBlankPose.qz,
      qw: trayBlankPose.qw
    };
    // Reuse the real infeed blank definition as the free probe that the scripted robot loads.
    cellAssembly.occurrences.push({
      id: "interface-test-blank",
      definition: infeedBlanks[0].definition,
      initialPose: blankStagePose
    });
    var cellState = new AssemblyState(cellAssembly, cellAssemblyState);
    for (axis in ["x", "y", "z"]) {
      var jointId = 'mill/mill/$axis';
      var joint = [for (item in cellState.definition.joints) if (item.id == jointId) item];
      var lower = joint.length == 1 ? joint[0].limits.lower : null;
      var upper = joint.length == 1 ? joint[0].limits.upper : null;
      if (lower == null || upper == null) throw 'Tending cell has no bounded CNC axis "$jointId"';
      cellState.setJoint(jointId, (lower + upper) / 2.0);
    }
    cellState.setJoint("mill/door", 0.0);
    cell.assemblyState = cellState.record();
    var enclosed = SceneArtifact.decode(BenchMillPreview.enclosed());
    var job = enclosed.machining;
    if (job == null) throw "Enclosed mill has no bearing-block job";
    job.axes = [for (axis in job.axes) "mill/" + axis];
    job.spindle = "mill/" + job.spindle;
    // The static vise blank is the source geometry, but this run must machine the
    // free scripted blank so presence selection, contacts, and mass all use its body.
    job.stocks = ["interface-test-blank"];
    if (job.toolPart != null) job.toolPart = "mill/" + job.toolPart;
    job.channelScope = "mill/" + job.channelScope;
    job.controllerId = "mill/cncController";
    var targetId = job.target;
    if (targetId == null) throw "Enclosed job has no target part";
    var targetParts = [for (part in enclosed.parts) if (part.id == targetId) part];
    if (targetParts.length != 1) throw "Enclosed job target geometry is missing";
    var cellTargets = [for (part in cell.parts) if (part.id == targetId) part];
    if (cellTargets.length == 0) cell.parts.push(targetParts[0]);
    else if (cellTargets.length != 1) throw "Generated tending project has duplicate machining target geometry";
    cell.machining = job;
    var generated = new ProjectArtifactLoader().load(SceneArtifact.encode(cell));
    if (generated.assemblyDefinition == null
      || generated.assemblyState == null) throw "Generated tending CNC project has no assembly state";
    var testBlank:Null<SceneObjectData> = null;
    for (object in generated.objects) {
      if (object.id == "project:interface-test-blank") testBlank = object;
    }
    if (testBlank == null) throw "Generated tending CNC project lost its scripted blank";
    testBlank.dynamicBody = true;
    testBlank.collisionEnabled = true;
    var generatedDefinition = generated.assemblyDefinition;
    if (generatedDefinition == null) throw "Generated tending cell lost its assembly definition";
    var generatedState = new cadkit.modeling.AssemblyState(generatedDefinition, generated.assemblyState);
    var generatedSensors = generatedDefinition.sensors;
    if (generatedSensors == null) throw "Generated tending cell lost its field sensors";
    var stockSensor = [for (sensor in generatedSensors) if (sensor.id == "mill/stock-present") sensor];
    var sensorOccurrence = stockSensor.length == 1 ? stockSensor[0].occurrence : null;
    var sensorConnector = stockSensor.length == 1 ? stockSensor[0].connector : null;
    if (sensorOccurrence == null
      || sensorConnector == null) throw "Generated tending cell lost its vise presence-sensor connector";
    var sensorPose = generatedState.worldConnector(sensorOccurrence, sensorConnector);
    if (Math.abs(generatedState.joint("mill/mill/y") - (cellState.joint("mill/mill/y")))
      > 1e-9)
      throw 'Generated tending CNC project changed Y from ${cellState.joint("mill/mill/y")} to ${generatedState.joint("mill/mill/y")}';
    var manifest = std.fs.Files.canonical(root
      + "/manufacturing/machinekit/examples/machine-tending/materia.controllers.project.hxd").unwrap().toString();
    var session = new ProjectDocumentSession(null, false);
    session.openGeneratedProject(generated, manifest);
    var simulation = new ApplicationSimulation(new RobotWorld());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    try {
      check(simulation.rebuild(session.sensors,
        session.scene, session), "tending CNC cell builds: " + simulation.error);
      var player = CncSessionProvider.player(simulation);
      var signals = simulation.signalBus();
      if (player == null || signals == null) throw "Tending CNC cell lost its interface runtime";
      var physicalSimulation:Simulation = Present.of(@:privateAccess simulation.simulation);
      var machineRuntime = (@:privateAccess player.robot).runtime;
      function signal(name:String):Bool {
        var value = Present.of(signals).input("robotController", name);
        return value != null && switch value {
          case Digital(on):
            on;
          case _:
            false;
        };
      }
      function sensorImage():String {
        var owner = simulation.world.robot("assembly:tending-controllers:mill/cncController");
        if (owner == null) return "missing CNC runtime";
        var snapshot = owner.snapshot();
        var doorIndex = owner.description().joints.indexOf("mill/door");
        var door = doorIndex < 0 ? "missing door joint" : 'doorQ=${snapshot.positions.get(doorIndex)}';
        var jawIndex = owner.description().joints.indexOf("mill/mill/vise/jaw");
        var jaw = jawIndex < 0 ? "missing vise jaw" : 'jawQ=${snapshot.positions.get(jawIndex)}';
        var values:Array<String> = [];
        for (frame in snapshot.sensors.toArray()) values.push(frame.sensorId + "=" + (frame.values.length
          == 0 ? "empty" : '${frame.values.get(0)}'));
        return '$door, $jaw; ${values.join(",")}';
      }
      function livePresenceFrame():Null<materia.assembly.AssemblyRecord.AssemblyFrame> {
        var sensorRuntime = simulation.world.robot("assembly:tending-controllers:mill/cncController");
        if (sensorRuntime == null) return null;
        var presence:Null<robotkit.core.SensorFrame> = null;
        for (sample in sensorRuntime.snapshot().sensors.toArray()) if (sample.sensorId
          == "mill/stock-present") presence = sample;
        if (presence == null) return null;
        var presentation = simulation.capturePresentationSnapshot();
        var robotVisual = [for (robot in presentation.robots) if (robot.id
          == "assembly:tending-controllers:mill/cncController") robot];
        if (robotVisual.length != 1) return null;
        var link = [for (item in robotVisual[0].links) if (item.id == presence.linkId) item];
        if (link.length != 1) return null;
        var mount:materia.assembly.AssemblyRecord.AssemblyFrame = {
          x: presence.mountPosition.get(0),
          y: presence.mountPosition.get(1),
          z: presence.mountPosition.get(2),
          qx: presence.mountRotation.get(0),
          qy: presence.mountRotation.get(1),
          qz: presence.mountRotation.get(2),
          qw: presence.mountRotation.get(3)
        };
        var actualSensor = AssemblyRobot.compose({position: link[0].position, rotation: link[0].rotation}, mount);
        return {
          x: actualSensor.position[0],
          y: actualSensor.position[1],
          z: actualSensor.position[2],
          qx: actualSensor.rotation[0],
          qy: actualSensor.rotation[1],
          qz: actualSensor.rotation[2],
          qw: actualSensor.rotation[3]
        };
      }
      function looseBlankImage():String {
        var object = simulation.environmentObject("project:interface-test-blank");
        var active = simulation.activeSession();
        if (object == null || active == null) return "missing loose blank";
        var frame = active.capture();
        var pose = frame.objectPose(object);
        frame.dispose();
        var liveSensor = "missing live sensor mount";
        var sensorFrame = livePresenceFrame();
        if (sensorFrame != null) {
          var blankLocal =
            materia.assembly.AssemblyFrames.transformPoint(materia.assembly.AssemblyFrames.inverse(sensorFrame),
            pose.x,
            pose.y,
            pose.z);
          var presentation = simulation.capturePresentationSnapshot();
          var stockVisual = [for (item in presentation.environment) if (item.id == "project:mill/mill/stock") item];
          var stockImage = "missing";
          if (stockVisual.length == 1) {
            var stockPosition = stockVisual[0].position;
            stockImage = '(${stockPosition[0]},${stockPosition[1]},${stockPosition[2]})';
          }
          liveSensor = 'live=(${sensorFrame.x},${sensorFrame.y},${sensorFrame.z}); '
            + 'live-local=(${blankLocal.x},${blankLocal.y},${blankLocal.z}); stock=$stockImage';
        }
        return 'blank=(${pose.x},${pose.y},${pose.z}); ' + 'stock-sensor=(${sensorPose.x * generated.metresPerUnit},'
          + '${sensorPose.y * generated.metresPerUnit},${sensorPose.z * generated.metresPerUnit}); $liveSensor';
      }
      var resumingAfterAirLoss = false;
      function awaitSignal(name:String, expected:Bool, maxTicks:Int):Void {
        for (tick in 0...maxTicks) {
          simulation.step();
          if (stopMidCut && name == RobotInterfaceChannels.CYCLE_COMPLETE && tick % 1000 == 0) {
            var execution = @:privateAccess Present.of(player).motion;
            var state = (@:privateAccess Present.of(player).robot).robot.snapshot();
            var requested = (@:privateAccess Present.of(player).restartRequest) != null;
            var pending = (@:privateAccess Present.of(player).pendingContinuation) != null;
            println('CNC restart trace: host=${execution.sessionState()}, running=${execution.running}, '
              + 'motionFailure=${execution.failure}, safety=${state.safety}, fault=${state.faultCode}, '
              + 'nativeActive=${state.trajectoryActive}, queue=${state.trajectoryQueueDepth}, '
              + 'requested=$requested, pending=$pending, line=${Present.of(player).currentLine}');
            _ = std.io.Stdio.stdout().flush();
          }
          if (signal(name) == expected) return;
          if (Present.of(player).interfaceAlarm != RobotInterfaceAlarm.None
            && !(resumingAfterAirLoss && Present.of(player).interfaceAlarm == RobotInterfaceAlarm.AirPressureLow)) {
            var spindleStopped = @:privateAccess Present.of(player).spindleStopped();
            var axesAtLoad = @:privateAccess Present.of(player).axesAtLoad();
            var runtime = (@:privateAccess Present.of(player).robot).runtime;
            var channels = @:privateAccess Present.of(player).channels;
            var commandedSpeed = switch runtime.channelValue(channels.spindleSpeed) {
              case Analog(value):
                '$value';
              case _:
                "<none>";
            };
            var commandedDirection = switch runtime.channelValue(channels.spindleDirection) {
              case Analog(value):
                '$value';
              case _:
                "<none>";
            };
            var diagnosticRobot = simulation.world.robot("assembly:tending-controllers:mill/cncController");
            var spindleIndex = diagnosticRobot
              == null ? -1 : diagnosticRobot.description().joints.indexOf("mill/mill/spindle-turn");
            var actualSpindleVelocity = spindleIndex
              < 0 ? "<missing>" : '${Present.of(diagnosticRobot).snapshot().velocities.get(spindleIndex)}';
            throw 'Robot interface alarm ${Present.of(player).interfaceAlarm} while waiting for $name=$expected '
              + '(ready=${signal(RobotInterfaceChannels.CNC_READY)}, doorClosed=${signal(RobotInterfaceChannels.DOOR_CLOSED)}, '
              + 'doorOpen=${signal(RobotInterfaceChannels.DOOR_OPEN)}, clamped=${signal(RobotInterfaceChannels.CLAMPED)}, '
              + 'unclamped=${signal(RobotInterfaceChannels.UNCLAMPED)}, partPresent=${signal(RobotInterfaceChannels.PART_PRESENT)}, '
              + 'spindleStopped=$spindleStopped (v=$actualSpindleVelocity, command=$commandedSpeed, direction=$commandedDirection), '
              + 'axesAtLoad=$axesAtLoad, ' + 'sensors=${sensorImage()})';
          }
          var failure = CncSessionProvider.failure(simulation);
          if (failure != null) throw 'CNC failed while waiting for $name: $failure';
        }
        var detail = name
          == RobotInterfaceChannels.PART_PRESENT ? looseBlankImage() : name == RobotInterfaceChannels.CYCLE_COMPLETE ? {
            var lines = (@:privateAccess Present.of(player).source).split("\n");
            var line = Present.of(player).currentLine > 0
              && Present.of(player).currentLine <= lines.length
              ? lines[Present.of(player).currentLine - 1].trim() : "<between lines>";
            var progress = (@:privateAccess Present.of(player).motion).progress();
            var playerRobot = @:privateAccess Present.of(player).robot;
            var playerChannels = @:privateAccess Present.of(player).channels;
            var spindleCommand = switch playerRobot.runtime.channelValue(playerChannels.spindleSpeed) {
              case Analog(value):
                '$value';
              case _:
                "<no analog command>";
            };
            var spindleDirection = switch playerRobot.runtime.channelValue(playerChannels.spindleDirection) {
              case Analog(value):
                '$value';
              case _:
                "<no analog command>";
            };
            var spindleDrive = [for (drive in playerRobot.blueprint.velocityDrives) if (drive.speedChannel
              == playerChannels.spindleSpeed)
              'joint=${drive.joint}, scale=${drive.radiansPerSpeedUnit}, maxRate=${drive.maxRate}, maxEffort=${drive.maxEffort}'];
            var owner = simulation.world.robot("assembly:tending-controllers:mill/cncController");
            var state = owner == null ? null : owner.snapshot();
            var joints = owner == null ? [] : owner.description().joints;
            var links = owner == null ? [] : owner.description().links;
            var robotIds = simulation.simulatedRobotIds();
            var watchedLinks = [for (name in [
              "mill/mill/spindle",
              "mill/mill/spindleMotorPulley",
              "mill/mill/holder",
              "mill/mill/tool"
            ]) links.indexOf(name)];
            var watchedContacts = [for (contact in physicalSimulation.robotContacts(machineRuntime)) if (contact.active
              && watchedLinks.indexOf(contact.linkIndex) >= 0) {
                var otherRobotId = contact.otherRobot >= 0
                  && contact.otherRobot < robotIds.length ? robotIds[contact.otherRobot] : "<unmapped robot>";
                var otherRobot = simulation.world.robot(otherRobotId);
                var otherLinks = otherRobot == null ? [] : otherRobot.description().links;
                var otherLink = contact.otherLink >= 0
                  && contact.otherLink < otherLinks.length
                  ? otherLinks[contact.otherLink] : 'link-${contact.otherLink}';
                '${links[contact.linkIndex]} -> ${contact.otherKind}/$otherRobotId/$otherLink d=${contact.distance}';
              }];
            var motionState:Array<String> = [];
            if (state != null) for (name in [
              "mill/mill/x",
              "mill/mill/y",
              "mill/mill/z",
              "mill/mill/spindle-turn",
              "mill/mill/spindle-motor-turn"
            ]) {
              var joint = joints.indexOf(name);
              if (joint >= 0) motionState.push('$name q=${state.positions.get(joint)}, '
                + 'target=${state.setpointPositions.get(joint)}, v=${state.velocities.get(joint)}, e=${state.efforts.get(joint)}');
            }
            'line=${Present.of(player).currentLine} "$line", progress=${progress.op}/${progress.pathDistance}, '
              + 'passes=${Present.of(player).passes}, CNC failure=${Present.of(player).failure}, simulation failure=${CncSessionProvider.failure(simulation)}, '
              + 'spindle-command-rpm=$spindleCommand, direction=$spindleDirection, drive=${spindleDrive.join("; ")}, '
              + 'signals=${sensorImage()}, spindle-contacts=${watchedContacts.join("; ")}, '
              + 'joints=${motionState.join("; ")}';
          }
            : "";
        throw 'Timed out waiting for $name=$expected at ${Present.of(simulation.activeSession()).simulationTime()} s $detail';
      }
      function request(name:String, response:String, maxTicks:Int):Void {
        Present.of(signals).writeControllerSignal("robotController", name, true);
        awaitSignal(response, true, maxTicks);
        Present.of(signals).writeControllerSignal("robotController", name, false);
        simulation.step();
      }

      // Readiness is delayed until the derived G53 load position has been reached.
      awaitSignal(RobotInterfaceChannels.CNC_READY, true, 10000);
      var machineRobot = simulation.world.robot("assembly:tending-controllers:mill/cncController");
      if (machineRobot == null) throw "Tending CNC controller disappeared after reaching its load position";
      var armContacts = [for (contact in physicalSimulation.robotContacts(machineRuntime)) if (contact.otherKind
        == robotkit.runtime.RobotContactOtherKind.RobotLink && contact.active) contact];
      var machineLinks = machineRobot.description().links;
      check(armContacts.length == 0,
        'the checked ready pose leaves the CNC machine physically clear at its load position; '
        + 'contacts=' + [for (contact in armContacts) {
          var a = contact.linkIndex >= 0 && contact.linkIndex < machineLinks.length
            ? machineLinks[contact.linkIndex] : '${contact.linkIndex}';
          var b = contact.otherRobot == 0 && contact.otherLink >= 0 && contact.otherLink < machineLinks.length
            ? machineLinks[contact.otherLink] : '${contact.otherRobot}/${contact.otherLink}';
          '$b on $a d=${contact.distance}';
        }].join("; "));
      simulation.step();
      request(RobotInterfaceChannels.REQUEST_DOOR_OPEN, RobotInterfaceChannels.DOOR_OPEN, 800);
      var blankObject = simulation.environmentObject("project:interface-test-blank");
      if (blankObject == null) throw "The scripted loose blank has no simulation body";
      var presenceFrame = livePresenceFrame();
      if (presenceFrame == null) throw "The vise presence sensor has no live simulation frame";
      // Place the free physics blank at the geometry-derived vise seat. Its environmental contact
      // with the moving jaw is what should stop the clamp at the preset blank width.
      var blankCentre = materia.assembly.AssemblyFrames.transformPoint(presenceFrame,
        BenchMill.STOCK_WIDTH * generated.metresPerUnit / 2,
        BenchMill.STOCK_DEPTH * generated.metresPerUnit / 2,
        BenchMill.STOCK_HEIGHT * generated.metresPerUnit / 2);
      blankObject.setPoseForNextTick(new spatialkit.Transform3(blankCentre.x,
        blankCentre.y,
        blankCentre.z,
        presenceFrame.qx,
        presenceFrame.qy,
        presenceFrame.qz,
        presenceFrame.qw));
      awaitSignal(RobotInterfaceChannels.PART_PRESENT, true, 20);
      request(RobotInterfaceChannels.REQUEST_UNCLAMP, RobotInterfaceChannels.UNCLAMPED, 800);
      request(RobotInterfaceChannels.REQUEST_CLAMP, RobotInterfaceChannels.CLAMPED, 800);
      if (!signal(RobotInterfaceChannels.CLAMPED))
        throw 'Vise lost its clamped switch before door close (${sensorImage()}; ${looseBlankImage()})';
      request(RobotInterfaceChannels.REQUEST_DOOR_CLOSE, RobotInterfaceChannels.DOOR_CLOSED, 800);
      if (!signal(RobotInterfaceChannels.CLAMPED))
        throw 'Vise lost its clamped switch during door close (${sensorImage()}; ${looseBlankImage()})';
      if (!signal(RobotInterfaceChannels.PART_PRESENT))
        throw 'The seated blank left the vise before machining (${sensorImage()}; ${looseBlankImage()})';
      function blankPosition():Array<Float> {
        var active = Present.of(simulation.activeSession());
        var body = simulation.environmentObject("project:interface-test-blank");
        if (body == null) throw "The seated CNC blank lost its physics body";
        var frame = active.capture();
        var pose = frame.objectPose(body);
        frame.dispose();
        return [pose.x, pose.y, pose.z];
      }
      var seatedBeforeCut = blankPosition();
      if (stopMidCut) {
        request(RobotInterfaceChannels.CYCLE_START, RobotInterfaceChannels.IN_CYCLE, 100);
        for (_ in 0...2000) simulation.step();
        var interrupted = checkCncMidCutStop(simulation, player);
        simulation.setFluidSupplyPressure("mill/airSupply", 0.0);
        for (_ in 0...5) simulation.step();
        check(!simulation.restartToolpath(interrupted), "an operator restart cannot bypass lost clamp air");
        check(!player.restartFromLine(interrupted), "direct CNC restart also checks the physical interlocks");
        for (_ in 0...10) simulation.step();
        var rejected = (@:privateAccess player.robot).robot.snapshot();
        check(rejected.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
          && !rejected.trajectoryActive && rejected.trajectoryQueueDepth == 0,
          "rejecting an unsafe restart does not acknowledge the stop or queue motion");
        function restoreAir():Void {
          simulation.setFluidSupplyPressure("mill/airSupply", 600000.0);
          for (_ in 0...5) simulation.step();
          Present.of(signals).writeControllerSignal("robotController", RobotInterfaceChannels.FAULT_RESET, true);
          for (_ in 0...5) simulation.step();
          Present.of(signals).writeControllerSignal("robotController", RobotInterfaceChannels.FAULT_RESET, false);
          simulation.step();
        }
        restoreAir();
        check(simulation.restartToolpath(interrupted),
          "a safe operator restart is accepted before an interlock changes");
        simulation.setFluidSupplyPressure("mill/airSupply", 0.0);
        for (_ in 0...10) simulation.step();
        var cancelled = (@:privateAccess player.robot).robot.snapshot();
        check(!cancelled.trajectoryActive && cancelled.trajectoryQueueDepth == 0
          && (@:privateAccess player.restartRequest) == null && (@:privateAccess player.pendingContinuation) == null,
          "a pending restart is cancelled when its clamp-air interlock changes");
        restoreAir();
        for (_ in 0...10) simulation.step();
        check(!(@:privateAccess player.motion).running,
          "restoring an interlock does not automatically resume a cancelled restart");
        check(simulation.restartToolpath(interrupted), "the operator restarts the emergency-stopped interface cut");
        // A held-cycle alarm stays latched until the finished tool is stopped at load.
        resumingAfterAirLoss = true;
        awaitSignal(RobotInterfaceChannels.CYCLE_COMPLETE, true, 15000);
      } else request(RobotInterfaceChannels.CYCLE_START, RobotInterfaceChannels.CYCLE_COMPLETE, 11000);
      check(player.passes == 1, "the CNC controller runs one pass after cycle_start");
      check(player.interfaceAlarm == RobotInterfaceAlarm.None
        || (resumingAfterAirLoss && player.interfaceAlarm == RobotInterfaceAlarm.AirPressureLow),
        "the scripted cycle completes with only the expected held-cycle alarm");
      var seatedAfterCut = blankPosition();
      var blankTravelSquared = 0.0;
      for (axis in 0...3) {
        var difference = seatedAfterCut[axis] - seatedBeforeCut[axis];
        blankTravelSquared += difference * difference;
      }
      var blankTravel = Math.sqrt(blankTravelSquared);
      check(blankTravel < 0.00005,
        'the vise holds the free blank within 0.05 mm through real CNC accelerations, moved ${blankTravel * 1000} mm');
      check(player.completedStocks.length == 1 && player.completedStocks[0].occurrence == "interface-test-blank",
        "the presence input selects and finishes the loose blank occurrence");
      var finished = player.completedStocks[0];
      StockCutEvidence.finished(player, 0);
      var expectedRemoval = expectedBearingBlockRemoval();
      check(Math.abs(finished.removedVolume - expectedRemoval) < expectedRemoval * 0.02,
        'the free blank removes the bearing-block volume within 2%, got ${finished.removedVolume * 1e9} mm³');
      check(finished.targetMass > 0 && finished.massError < 0.02,
        'the machined blank mass matches the CAD target within 2%, got ${finished.finishedMass} kg vs ${finished.targetMass} kg');
      check(finished.rapidContacts == 0 && finished.collisions == 0,
        'the free-blank cutting path has no rapid contacts or holder collisions '
        + '(rapid=${finished.rapidContacts}, holder=${finished.collisions})');
      check(signal(RobotInterfaceChannels.DOOR_CLOSED), "the enclosure remains closed immediately after the CNC cycle");
      check(!signal(RobotInterfaceChannels.CNC_READY),
        "the CNC interface stays not-ready while the spindle coasts down");
      var coastTicks = 0;
      while (!signal(RobotInterfaceChannels.CNC_READY) && coastTicks < 11000) {
        simulation.step();
        coastTicks++;
        if (!signal(RobotInterfaceChannels.DOOR_CLOSED))
          throw "The enclosure unlocked before the spindle reached standstill";
        if (resumingAfterAirLoss && (@:privateAccess player.spindleStopped())
          && (@:privateAccess player.axesAtLoad())) {
          signals.writeControllerSignal("robotController", RobotInterfaceChannels.FAULT_RESET, true);
          for (_ in 0...5) simulation.step();
          signals.writeControllerSignal("robotController", RobotInterfaceChannels.FAULT_RESET, false);
          simulation.step();
          check(player.interfaceAlarm == RobotInterfaceAlarm.None,
            "the held-cycle alarm resets only after spindle standstill at load");
          resumingAfterAirLoss = false;
        }
        if (player.interfaceAlarm != RobotInterfaceAlarm.None
          && !(resumingAfterAirLoss && player.interfaceAlarm == RobotInterfaceAlarm.AirPressureLow))
          throw 'Robot interface alarm ${player.interfaceAlarm} while waiting for spindle coast-down';
      }
      if (!signal(RobotInterfaceChannels.CNC_READY)) {
        var spindleIndex = machineRobot.description().joints.indexOf("mill/mill/spindle-turn");
        var spindleVelocity = spindleIndex < 0 ? Math.NaN : machineRobot.snapshot().velocities.get(spindleIndex);
        throw 'CNC did not become ready after spindle coast-down in ${coastTicks * 0.01} s; '
          + 'spindle velocity=$spindleVelocity rad/s, signals=${sensorImage()}';
      }
      check(player.interfaceAlarm == RobotInterfaceAlarm.None, "the recovered cycle clears all interlock alarms");
      request(RobotInterfaceChannels.REQUEST_DOOR_OPEN, RobotInterfaceChannels.DOOR_OPEN, 800);
      request(RobotInterfaceChannels.REQUEST_UNCLAMP, RobotInterfaceChannels.UNCLAMPED, 800);
      check(Present.of(simulation.activeSession()).simulationTime() < 120,
        "the scripted load/cut/unload sequence stays within two minutes");
      println('tending MT9 stock: ${finished.occurrence}, ${finished.removedVolume * 1e9} mm³ removed, '
        + '${finished.finishedMass} kg / ${finished.targetMass} kg, held ${blankTravel * 1000} mm');
      println('tending robot interface: one physical CNC pass, ${coastTicks * 0.01} s spindle coast-down, '
        + '${Present.of(simulation.activeSession()).simulationTime()} s total');
    } catch (error:Exception) {
      simulation.dispose();
      session.dispose();
      throw error;
    }
    simulation.dispose();
    session.dispose();
  }

  /** A confirmed grasp carries every CAD piece even when stock has a separate cutter contact policy. */
  static function checkTendingPayloadCarriers(mission:MissionPlayer):Int {
    var checked = 0;
    for (channel in mission.handling.carrying.keys()) if (mission.handling.carrying.get(channel) == true) {
      var held = mission.handling.heldParts.get(channel), kinematics = mission.handling.kinematics.get(channel);
      if (held == null || kinematics == null) throw "The loaded route lost its grasp carrier";
      var tool = mission.handling.tools.get(channel);
      if (tool == null) throw "The loaded route lost its handling tool";
      var captured = heldSnapshot(mission.cellCollisionSnapshot([]));
      var payload = [for (body in captured.hulls) if (body.member == held.occurrence) body];
      check(payload.length > 0, "Confirmed machining stock has CAD clearance geometry");
      for (piece in payload) {
        var carrier = switch piece.owner {
          case Held(controller, link):
            controller == mission.robotId() && link == mission.robot.model.links[kinematics.link].id;
          case _:
            false;
        };
        check(carrier,
          "Machining stock keeps its typed controller and gripper carrier despite its editor collision flag");
      }
      checked++;
    }
    return checked;
  }

  /** A contact-held free blank must itself occupy a zone, independent of arm links. */
  static function checkContactHeldZone(simulation:ApplicationSimulation,
      mission:MissionPlayer,
      cnc:CncProgramPlayer,
      blank:nativekit.sim.SimObject):Void {
    var physics = simulation.simulation, tools = processkit.session.SimulatedToolsSessionProvider.tools(simulation);
    if (physics == null || tools == null) throw "Zone probe needs live physics and grippers";
    check(physics.objectCarrier(blank).rawValue == 0, "The zone probe's stock is a free body held by contact");
    var machineIndex = cnc.robot.parts[0].robotIndex;
    var root = physics.linkPose(machineIndex, 0), pose = physics.objectPose(blank);
    var local = spatialkit.Transform3.fromArrays(root.position, root.rotation).inverse()
      .transformPoint(pose.x, pose.y, pose.z);
    var sensors = [for (sensor in cnc.robot.blueprint.externalSensorLayout()) if (sensor.kind == "zone_input") sensor];
    if (sensors.length != 1) throw "Zone probe needs the mill's declared input";
    var blueprint = new robotkit.runtime.RobotRuntimeBlueprint(1, 0, 1);
    blueprint.sensors.push(new robotkit.runtime.RobotRuntimeSensorBlueprint(sensors[0].id,
      "zone_input",
      "probe",
      "base",
      0,
      [0, 0, 0],
      [0, 0, 0, 1],
      0,
      8,
      10,
      0,
      1,
      0,
      Math.PI * 2,
      -1,
      0,
      0,
      0,
      [local.x, local.y, local.z, 0.002, 0.002, 0.002]));
    var probeRuntime = robotkit.runtime.RobotRuntime.create(blueprint);
    var probe = new robotkit.simulation.SimulatedRobotZoneAdapter(physics,
      probeRuntime,
      blueprint,
      machineIndex,
      [{robotIndex: mission.robotIndex, shapes: mission.robot.blueprint.linkCollisionShapes}],
      [blank],
      0,
      () -> new collisionkit.native.NativeCollisionWorld(),
      tools.grippers);
    try {
      probe.afterSimulationStep(physics.sourceTimestampNs());
      check(probe.intruders.length == 1 && probe.intruders[0].indexOf("object 0") >= 0,
        "A small zone inside the free blank detects its confirmed two-pad contact grasp");
    } catch (error:Exception) {
      probe.dispose();
      probeRuntime.dispose();
      throw error;
    }
    probe.dispose();
    probeRuntime.dispose();
  }

  /** Exported joint approaches keep their certified heading; vision corrects tray insertion at runtime. */
  public static function checkTendingHandlingOrientations(mission:MissionPlayer):Void {
    var placement = mission.placement;
    if (placement == null) throw "Tending reach needs its authored joint coordinates";
    var steps = mission.mission.steps;
    for (index in 0...steps.length) {
      var step = steps[index];
      if (step.kind != "place") continue;
      var channel = step.tool, at = step.at, yaw = step.toolYaw;
      if (channel == null
        || at == null || yaw == null || index == 0) throw "Tending placement needs a selected tool, seat and approach";
      var previous = steps[index - 1], poses = previous.poses;
      if (previous.kind != "moveVia"
        || poses == null || poses.length == 0) throw "Tending placement needs its reach-certified joint approach";
      var targets = poses[poses.length - 1].joints;
      if (targets == null) throw "Tending approach lost its mechanical joint targets";
      var tool = mission.handling.tools.get(channel);
      if (tool == null) throw "Tending placement selects an unknown tool";
      var group = mission.toolArm(tool);
      var q:Array<Float> = [for (_ in 0...group.group.count()) 0.0];
      var indices = [for (target in group.toJointTargets(q)) target.joint];
      for (joint in 0...indices.length) {
        var name = mission.robot.model.joints[indices[joint]].name;
        var matches = [for (target in targets) if (target.joint == name) target];
        if (matches.length != 1) throw 'Tending approach has no unique target for "$name"';
        q[joint] = matches[0].position - placement.joint(name);
      }
      var picks = [for (pick in steps) if (pick.kind == "pick" && pick.tool == channel) pick];
      if (picks.length == 0) throw "Tending placement has no preceding grasp";
      var pickAt = picks[0].at;
      if (pickAt == null) throw "Tending grasp lost its part frame";
      var grasp = mission.handling.findGrasp(pickAt, channel);
      var carrierRotation = mission.handling.placementRotation(at);
      var trays = TendingReachLayout.decode(TendingReachCertificate.JSON).result.trays;
      for (tray in trays) if (at.occurrence.startsWith(tray.id + "/")) {
        var measured = [for (earlier in steps.slice(0, index)) if (earlier.kind == "look" && earlier.look != null
          && earlier.look.purpose == "measure" && earlier.look.sites != null)
          for (site in earlier.look.sites) if (site.at.occurrence == at.occurrence
          && site.at.connector == at.connector) site];
        check(measured.length > 0, "A nominal tray approach must have a camera measurement before insertion");
        var base = mission.handling.designFrame(tray.id + "/base");
        var target = mission.handling.designFrame(at.occurrence);
        var local = new spatialkit.Quat(base.qx, base.qy, base.qz, base.qw).conjugate()
          .multiply(new spatialkit.Quat(target.qx, target.qy, target.qz, target.qw));
        var frame = tray.frame;
        carrierRotation = new spatialkit.Quat(frame.qx, frame.qy, frame.qz, frame.qw).multiply(local);
      }
      var rotation = MissionHandling.yawRotation(yaw).multiply(carrierRotation.multiply(grasp.toolRotation));
      var pose = new motionkit.robot.ManipulatorKinematics(group, 1e-8).forward(q);
      var desired = new spatialkit.Transform3(pose.x,
        pose.y,
        pose.z,
        rotation.x,
        rotation.y,
        rotation.z,
        rotation.w);
      var error = motionkit.path.PoseMath.angle(pose, desired);
      check(error <= 0.0002, 'Tending placement $index approach disagrees with its insertion heading by $error rad');
    }
  }

  /**
   * MT14 C5: physical faults during the four-part job. Each raises its typed alarm; fixing the fault and retrying
   * resumes the mission, and the job still delivers all four parts.
   */
  static inline var BEHIND_JAW:Int = 0;

  static inline var RAIL_DEBRIS:Int = 1;

  static inline var IN_JAW_GAP:Int = 2;

  public static function checkTendingFaults(root:String):Void {
    // The scanner-intrusion reversal path is covered separately by TendingZonePlanningTests.
    var cell = openTendingCell(root);
    var session = cell.session, simulation = cell.simulation;
    var scenario = "setup";
    try {
      var mission = processkit.session.MissionSessionProvider.player(simulation),
        cnc = CncSessionProvider.player(simulation),
        physics = simulation.activeSession();
      if (mission == null || cnc == null
        || physics == null) throw "Tending fault cell lost its mission, CNC or physics";
      CameraEvidence.attach(simulation, mission);
      // C5d/C5e obstructions: a stop behind the moving jaw, one in its closing gap and debris on the door rail, parked
      // well below the cell until a scenario keyframes one into place. Made before any tick: adding bodies rebuilds
      // the physics model, which a moving robot does not survive.
      var parked = [for (index in 0...3) new spatialkit.Transform3(10.0 + index, 10.0, -10.0)];
      var obstaclePoses = parked.copy();
      physics.stop();
      var obstacles = physics.createActor([
        nativekit.sim.SimShape.box(0.004, 0.0005, 0.004),
        nativekit.sim.SimShape.box(0.005, 0.008, 0.005),
        nativekit.sim.SimShape.box(0.004, 0.0005, 0.004)
      ], parked);
      function now():Float return Present.of(physics).simulationTime();
      function runUntil(label:String, done:Void->Bool, seconds:Float, ?expectedAlarm:RobotCellAlarm):Void {
        scenario = label;
        var deadline = now() + seconds;
        while (!done()) {
          if (Present.of(mission).failure != null
            && (expectedAlarm == null || Present.of(mission).alarmCode != expectedAlarm))
            throw '$label: the mission failed at step ${Present.of(mission).stepIndex}: ${Present.of(mission).failure}';
          if (now() > deadline) throw '$label: not reached within $seconds s (step ${Present.of(mission).stepIndex})';
          simulation.step();
        }
      }
      var cncState = (@:privateAccess cnc.robot);
      var jawJoint = cncState.robot.description().joints.indexOf("mill/mill/vise/jaw");
      var doorJoint = cncState.robot.description().joints.indexOf("mill/door");
      var viseLoadDrives = [for (drive in cncState.blueprint.cylinderDrives) if (drive.joint == jawJoint) drive];
      check(viseLoadDrives.length == 1 && viseLoadDrives[0].control == robotkit.runtime.CylinderControl.PressureHeld,
        "The tending vise is plumbed through the declared load-holding checks");
      /** A machine output as the robot's cabinet reads it. */
      function machineSays(channel:String):Bool {
        var bus = simulation.signalBus();
        var value = bus == null ? null : bus.input("robotController", channel);
        return value != null && switch value {
          case Digital(on): on;
          case _: false;
        };
      }
      function machineJoints():String {
        var positions = cncState.robot.snapshot().positions;
        return 'jaw ${jawJoint < 0 ? Math.NaN : positions.get(jawJoint) * 1000} mm, door ${doorJoint < 0 ? Math.NaN : positions.get(doorJoint) * 1000} mm';
      }
      function faultState():String {
        var rawDoor = "unavailable";
        try rawDoor = ("" + (Present.of(mission).simulation.jointSample(cncState.parts[0].robotIndex,
          doorJoint).get_position() * 1000)) catch (_:Exception) {}
        return 'step ${Present.of(mission).stepIndex}, ${machineJoints()}, raw door $rawDoor mm, '
          + 'open ${cncState.runtime.channelValue(RobotInterfaceChannels.DOOR_OPEN)}, '
          + 'closed ${cncState.runtime.channelValue(RobotInterfaceChannels.DOOR_CLOSED)}, '
          + 'cutting ${cncState.runtime.channelValue(RobotInterfaceChannels.IN_CYCLE)}, '
          + 'arm ${Present.of(mission).robot.robot.snapshot().positions.toArray()}';
      }
      function reportFault(label:String):Void {
        println('tending fault $label: ${faultState()}');
        _ = std.io.Stdio.stdout().flush();
      }
      var placedObstruction = "no obstruction";
      function expectAlarm(label:String, code:RobotCellAlarm, seconds:Float):Void {
        scenario = label;
        var deadline = now() + seconds, before = machineJoints();
        // On failure, the machine's joints and its contacts by the other side's kind every 0.1 s show what moved.
        var trace:Array<String> = [], ticks = 0;
        while (Present.of(mission).failure == null && now() < deadline) {
          simulation.step();
          if (ticks++ % 100 == 0 && trace.length < 40) {
            var kinds = [0, 0, 0];
            for (contact in cncState.runtime.contacts()) if (contact.active) kinds[contact.otherKind]++;
            trace.push('${Math.round(now() * 100) / 100} s ${machineJoints()}, contacts world/object/link $kinds');
          }
        }
        check(Present.of(mission).failure != null && Present.of(mission).alarmCode == code,
          '$label raises alarm $code (got ${Present.of(mission).alarmCode}: ${Present.of(mission).failure}; $before before, ${machineJoints()} after, '
          + 'step ${Present.of(mission).stepIndex} ${Present.of(mission).mission.steps[Present.of(mission).stepIndex].kind}, PLC ${Present.of(cnc).interfaceAlarm}, $placedObstruction):\n  '
          + trace.join("\n  "));
        reportFault('$label alarm confirmed');
      }
      function retry(label:String):Void {
        scenario = label;
        reportFault('$label before retry');
        check(simulation.retryFailedStep(), '$label: the corrected fault is retried');
        var deadline = now() + 1.0;
        while (Present.of(mission).failure != null && now() < deadline) simulation.step();
        check(Present.of(mission).failure == null,
          '$label: the retried mission runs again (${Present.of(mission).failure})');
        reportFault('$label resumed');
      }
      function stepWhere(match:SceneArtifactMissionStep->Bool):Int {
        for (index in Present.of(mission).stepIndex...Present.of(mission).mission.steps.length)
          if (match(Present.of(mission).mission.steps[index]))
            return index;
        throw "The tending mission has no step for this fault";
      }
      function object(id:String):nativekit.sim.SimObject {
        var found = simulation.environmentObject("project:" + id);
        if (found == null) throw 'Tending fault cell has no part $id';
        return found;
      }
      var gripperA = DualArmGripperTool.TOOL_CHANNEL_A;

      // C5a: an emergency stop while gripper A carries its blank. The latched valve keeps the grip.
      runUntil("first carry", () -> Present.of(mission).handling.carrying.get(gripperA) == true
        && Present.of(mission).mission.steps[Present.of(mission).stepIndex].kind == "moveVia", 60);
      for (_ in 0...15) simulation.step();
      var heldPart = mission.handling.heldParts.get(gripperA);
      if (heldPart == null) throw "Gripper A carries no named blank";
      var carried = object(heldPart.occurrence);
      var gripped = GripperCarryEvidence.partInTool(mission, gripperA, carried);
      check(simulation.emergencyStopRobot(mission.robotId()), "the tending robot accepts an emergency stop mid-carry");
      expectAlarm("an emergency stop mid-carry", RobotCellAlarm.EmergencyStop, 1.0);
      for (_ in 0...100) simulation.step();
      var held = GripperCarryEvidence.partInTool(mission, gripperA, carried);
      var drift = held.translation().sub(gripped.translation()).norm();
      var forces = GripperCarryEvidence.padForces(mission, gripperA, carried);
      check(drift < 0.001 && forces[0] > 0 && forces[1] > 0,
        'the stopped gripper keeps its blank for a second (${drift * 1000} mm, pad forces $forces N)');
      println('tending stopped carry: ${drift * 1000} mm drift, pad forces $forces N after one second');
      retry("emergency stop mid-carry");
      runUntil("carry after the emergency stop", () -> Present.of(mission).handling.carrying.get(gripperA) != true, 90);

      // C5f: the next infeed blank goes missing before the camera checks its pocket.
      var pocket = stepWhere(step -> step.kind == "look" && step.look != null && step.look.sites != null
        && [for (site in step.look.sites) if (site.part == "infeed/blank-0-1") site].length == 1);
      runUntil("the second collect", () -> Present.of(mission).stepIndex >= pocket - 1, 120);
      var missing = object("infeed/blank-0-1"), missingPose = mission.simulation.objectPose(missing);
      missing.setPoseForNextTick(new spatialkit.Transform3(3.0, 3.0, 3.0));
      expectAlarm("a part missing mid-run", RobotCellAlarm.EmptyInfeed, 15);
      missing.setPoseForNextTick(missingPose);
      for (_ in 0...12) simulation.step();
      retry("missing part");
      runUntil("the restocked collect", () -> Present.of(mission).stepIndex > pocket, 30);

      // C5g: a part already sits in the outfeed pocket the first finished blank is going to.
      var outfeed = stepWhere(step -> step.kind == "look" && step.look != null && step.look.purpose == "measure"
        && step.look.target.startsWith("outfeedTray/"));
      var outfeedPlace = stepWhere(step -> step.kind == "place" && step.at != null
        && step.at.occurrence.startsWith("outfeedTray/"));
      runUntil("the first delivery", () -> Present.of(mission).stepIndex >= outfeed - 1, 300);
      var stray = object("infeed/blank-1-2"), strayPose = mission.simulation.objectPose(stray);
      var outfeedTarget = mission.mission.steps[outfeedPlace].at;
      if (outfeedTarget == null) throw "The outfeed place has no target";
      var seat = mission.handling.liveConnectorFrame(outfeedTarget);
      var center = mission.assemblyParts.get("project:infeed/blank-1-2").center;
      var strayAt = AssemblyFrames.transformPoint(seat, center[0], center[1], center[2]);
      stray.setPoseForNextTick(new spatialkit.Transform3(strayAt.x, strayAt.y, strayAt.z + 0.001,
        seat.qx, seat.qy, seat.qz, seat.qw));
      expectAlarm("an occupied outfeed pocket", RobotCellAlarm.OutfeedOccupied, 15);
      stray.setPoseForNextTick(strayPose);
      for (_ in 0...12) simulation.step();
      retry("occupied outfeed");
      runUntil("the cleared delivery", () -> Present.of(mission).stepIndex > outfeedPlace, 60);

      // C5d/C5e obstructions are kinematic bodies placed in a mechanism's path, then removed again.
      function signalStep(name:String):Int
        return stepWhere(step -> step.kind == "signal" && step.signal != null && step.signal.name == name
          && step.signal.value);
      function confirmAfter(request:Int, name:String):Int {
        for (index in request + 1...Present.of(mission).mission.steps.length) {
          var wait = Present.of(mission).mission.steps[index].waitFor;
          if (Present.of(mission).mission.steps[index].kind == "waitFor" && wait != null && wait.name == name
            && wait.value)
            return index;
        }
        throw 'The tending mission never confirms $name after step $request';
      }
      function partFrame(id:String):AssemblyFrame {
        var live = Present.of(mission).assemblyParts.get("project:" + id).pose();
        return {
          x: live.position[0],
          y: live.position[1],
          z: live.position[2],
          qx: live.rotation[0],
          qy: live.rotation[1],
          qz: live.rotation[2],
          qw: live.rotation[3]
        };
      }
      /** Bounds of an occurrence's collision pieces in `frame` (world, metres): [min, max]. */
      function boundsIn(id:String, frame:AssemblyFrame):Array<Array<Float>> {
        var part = Present.of(mission).assemblyParts.get("project:" + id);
        var local = AssemblyFrames.compose(AssemblyFrames.inverse(frame), partFrame(id));
        var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
        var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
        for (piece in part.pieces) for (vertex in 0...(piece.length / 3).toInt()) {
          var point = AssemblyFrames.transformPoint(local, piece[3 * vertex], piece[3 * vertex + 1],
            piece[3 * vertex + 2]);
          var values = [point.x, point.y, point.z];
          for (axis in 0...3) {
            low[axis] = Math.min(low[axis], values[axis]);
            high[axis] = Math.max(high[axis], values[axis]);
          }
        }
        return [low, high];
      }
      // Each obstruction is a part of the kinematic actor made before the run, keyframed in and back to its park.
      function obstruction(part:Int, frame:AssemblyFrame, centre:Array<Float>):Int {
        var at = AssemblyFrames.transformPoint(frame, centre[0], centre[1], centre[2]);
        obstaclePoses[part] = new spatialkit.Transform3(at.x, at.y, at.z, frame.qx, frame.qy, frame.qz, frame.qw);
        var moving = partFrame("mill/mill/vise/movingJaw"), fixed = partFrame("mill/mill/vise/fixedJaw");
        placedObstruction =
          'obstruction $part at ${[at.x, at.y, at.z]} m (local $centre in a frame at ${[frame.x, frame.y, frame.z]}; '
          + 'moving jaw at ${[moving.x, moving.y, moving.z]}, fixed jaw at ${[fixed.x, fixed.y, fixed.z]})';
        obstacles.pushKeyframe(now(), obstaclePoses.copy());
        return part;
      }
      function clearedAfter(label:String, part:Int, confirm:Int):Void {
        scenario = label;
        // Withdraw across the rail/jaw, rather than imparting a cell-sized kinematic
        // velocity to debris still in contact with the stopped mechanism.
        obstacles.pushKeyframe(now(), obstaclePoses.copy());
        var at = obstaclePoses[part];
        obstaclePoses[part] = new spatialkit.Transform3(at.x, at.y, at.z + 0.05, at.qx, at.qy, at.qz, at.qw);
        var withdrawn = now() + 0.5;
        obstacles.pushKeyframe(withdrawn, obstaclePoses.copy());
        while (now() < withdrawn) simulation.step();
        obstaclePoses[part] = parked[part];
        obstacles.pushKeyframe(now(), obstaclePoses.copy());
        simulation.step();
        retry(label);
        runUntil('$label cleared', () -> Present.of(mission).stepIndex > confirm, 30);
      }
      // Obstructions in the vise are placed from its design, in its seat's frame, where the clamped blank's centre sits:
      // the moving jaw closes along -Y onto the blank's +Y face and is wider than the blank, so its ends overhang.
      // The CNC moves the vise between fault scenarios; read its frame only when placing an obstruction.
      function viseSeat():AssemblyFrame
        return Present.of(mission).handling.liveConnectorFrame({occurrence: "mill/mill/vise/body", connector: "seat"});
      var blankSize = mission.handling.partBounds("infeed/blank-0-0"),
        jawSize = mission.handling.partBounds("mill/mill/vise/movingJaw");
      var blankHalfY = (blankSize.maximum[1] - blankSize.minimum[1]) / 2;
      var jawDepth = jawSize.maximum[1] - jawSize.minimum[1];
      // Halfway between the blank's end and the jaw's.
      var jawEndX = ((blankSize.maximum[0] - blankSize.minimum[0]) / 2
        + (jawSize.maximum[0] - jawSize.minimum[0]) / 2) / 2;
      var jawMidZ = Math.min((blankSize.maximum[2] - blankSize.minimum[2]) / 2, 0.01);

      // C5e: something behind the moving jaw stops it short of the unclamped switch.
      var unclampRequest = signalStep(RobotInterfaceChannels.REQUEST_UNCLAMP);
      var unclampConfirm = confirmAfter(unclampRequest, RobotInterfaceChannels.UNCLAMPED);
      // Placed at the request: the robot already holds still at the vise, and the PLC starts the jaw a tick later.
      // Placed earlier, the box would stand in the robot's approach path and its clearance monitor would stop it.
      runUntil("the next unclamp", () -> Present.of(mission).stepIndex >= unclampRequest, 300);
      check(machineSays(RobotInterfaceChannels.CLAMPED),
        'the vise is still clamped before the unclamp (${machineJoints()})');
      // A millimetre behind the clamped jaw's back face.
      var behindJaw = obstruction(BEHIND_JAW, viseSeat(), [jawEndX, blankHalfY + jawDepth + 0.0015, jawMidZ]);
      expectAlarm("a jaw stuck on unclamp", RobotCellAlarm.ViseFailure, 15);
      clearedAfter("stuck jaw on unclamp", behindJaw, unclampConfirm);

      // C5e: something in the jaw's closing gap, past the blank's end, stops it short of the clamped switch.
      var clampRequest = signalStep(RobotInterfaceChannels.REQUEST_CLAMP);
      var clampConfirm = confirmAfter(clampRequest, RobotInterfaceChannels.CLAMPED);
      // The place step before the request still moves the fingers in the vise; the PLC starts the jaw a tick later.
      runUntil("the next clamp", () -> Present.of(mission).stepIndex >= clampRequest, 300);
      check(machineSays(RobotInterfaceChannels.UNCLAMPED),
        'the vise is still open before the clamp (${machineJoints()})');
      // In the open jaw's 3 mm gap, a millimetre from the blank's face: the jaw closes onto it first.
      var inGap = obstruction(IN_JAW_GAP, viseSeat(), [jawEndX, blankHalfY + 0.0015, jawMidZ]);
      expectAlarm("a jaw stuck on clamp", RobotCellAlarm.ViseFailure, 15);
      clearedAfter("stuck jaw on clamp", inGap, clampConfirm);

      // Keep both jaw faults and the door jam in this exchange, leaving the
      // third cut for E-stop and the fourth for loss of air.
      // C5d: debris on the door rail stops the closing door short of its closed switch.
      var closeRequest = signalStep(RobotInterfaceChannels.REQUEST_DOOR_CLOSE);
      var closeConfirm = confirmAfter(closeRequest, RobotInterfaceChannels.DOOR_CLOSED);
      runUntil("the step before the next door close", () -> Present.of(mission).stepIndex >= closeRequest - 1, 120);
      check(machineSays(RobotInterfaceChannels.DOOR_OPEN),
        'the door is still open before the close (${machineJoints()})');
      var sliderFrame = partFrame("mill/doorSlider");
      var slider = boundsIn("mill/doorSlider", sliderFrame);
      // The door closes toward the slider's -X; the debris sits on the rail 50 mm ahead of it.
      var debris = obstruction(RAIL_DEBRIS, sliderFrame, [
        slider[0][0] - 0.05,
        (slider[0][1] + slider[1][1]) / 2,
        (slider[0][2] + slider[1][2]) / 2
      ]);
      expectAlarm("a jammed door", RobotCellAlarm.DoorJam, 15);
      clearedAfter("door jam", debris, closeConfirm);

      // C5b: an emergency stop of the mill mid-cut. The axes stop and the spindle loses drive torque.
      // This spindle has no brake, so it may coast behind the closed enclosure until the operator restarts.
      var cycleRequest = signalStep(RobotInterfaceChannels.CYCLE_START);
      check(cnc.completedStocks.length == 2, "the jaw and door faults leave the third cut for the mid-cut E-stop");
      var cycleComplete = confirmAfter(cycleRequest, RobotInterfaceChannels.CYCLE_COMPLETE);
      runUntil("the next cut", () -> Present.of(mission).stepIndex > cycleRequest && Present.of(cnc).currentLine > 0,
        120);
      var cutStart = now();
      runUntil("mid-cut", () -> now() > cutStart + 20, 30);
      var completedBefore = cnc.completedStocks.length;
      var cutPhases:Array<Dynamic> = [];
      var restartedDepth = Math.POSITIVE_INFINITY;
      function cutEvidence(label:String, saveTrace:Bool = false):Void {
        var cut = Present.of(cnc).stock;
        if (cut == null || cut.target == null) throw "Cut evidence lost the active stock or target";
        var captured = cut.stock.snapshot();
        var grids:Array<Dynamic> = [];
        for (comparison in cut.stock.compareAll(cut.target)) {
          var deepest = 0, size = comparison.largestGouge.length;
          for (i in 1...size) if (comparison.largestGouge[i] > comparison.largestGouge[deepest]) deepest = i;
          var source = size == 0 ? -1 : comparison.gougeSource[deepest];
          var from:Array<Float> = [], to:Array<Float> = [];
          if (source >= 0 && source < captured.history.length) switch captured.history[source].motion {
            case Path(Line(a, b)):
              from = [a.x, a.y, a.z];
              to = [b.x, b.y, b.z];
            default:
          }
          grids.push({
            axis: '${comparison.grid.axis}',
            volume: comparison.gougeVolume(),
            deepestRayGap: comparison.deepestGouge(),
            source: source,
            from: from,
            to: to
          });
        }
        var actual:{position:Array<Float>, rotation:Array<Float>} = @:privateAccess cut.stockPart.pose();
        var seat = Present.of(mission).handling.liveConnectorFrame({
          occurrence: "mill/mill/vise/body",
          connector: "seat"
        });
        var relative = AssemblyFrames.compose(AssemblyFrames.inverse(seat), {
          x: actual.position[0],
          y: actual.position[1],
          z: actual.position[2],
          qx: actual.rotation[0],
          qy: actual.rotation[1],
          qz: actual.rotation[2],
          qw: actual.rotation[3]
        });
        var depth:Dynamic = null;
        if (label == "finished-restarted-cut") {
          GougeDepthEvidence.controls();
          depth = StockCutEvidence.physicalDepth(Present.of(cnc), cut);
          restartedDepth = depth.maximumDepth;
        }
        var evidence = {
          phase: label,
          time: now(),
          line: Present.of(cnc).currentLine,
          moves: captured.history.length,
          deviation: cut.deviation(),
          stockAtSeat: relative,
          grids: grids,
          physicalGouge: depth
        };
        cutPhases.push(evidence);
        println("tending cut evidence: " + materia.project.CanonicalJson.write(evidence));
        var folder = std.process.Environment.variable("MATERIA_TEST_STOCK_TRACE");
        if (saveTrace && folder != null)
          StockCutEvidence.write(Present.of(cnc), cut,
            Present.of(cnc).completedStocks[Present.of(cnc).completedStocks.length - 1].occurrence,
            captured.history, cutPhases, folder + "/restarted-cut.json");
        captured.dispose();
      }
      cutEvidence("before-estop");
      var interruptedLine = checkCncMidCutStop(simulation, cnc);
      cutEvidence("stopped-before-restart");
      check(mission.failure == null && mission.stepIndex <= cycleComplete,
        'the robot waits for cycle completion during the mill emergency stop (step ${mission.stepIndex}, '
        + 'completion $cycleComplete, failure ${mission.failure})');
      check(simulation.restartToolpath(interruptedLine), 'the operator restarts the cut at line $interruptedLine');
      cutEvidence("restart-queued");
      runUntil("the restarted cut", () -> Present.of(mission).stepIndex > cycleComplete, 240);
      cutEvidence("finished-restarted-cut", true);
      check(cnc.completedStocks.length == completedBefore + 1, "the restarted cut finishes its part");
      var restarted = cnc.completedStocks[cnc.completedStocks.length - 1];
      check(restarted.collisions == 0, 'the restarted cut has no collisions (${restarted.collisions})');
      // A literal zero rejects finite CAM/stock round-off. Acceptance is 0.01 mm
      // physical depth against the CAD target; raw removed target volume is still reported.
      var restartedGouge = restarted.gouge;
      println('tending C5b gouge: maximum depth ${restartedDepth * 1000} mm, volume ${restartedGouge * 1e9} mm³ (depth bound 0.01 mm)');

      // C5c: the mill loses its air. Idle, the machine alarms and refuses the robot's request until the air is back;
      // mid-cut, it also holds the cut, which the operator restarts once the air is back.
      var millAir = "mill/airSupply";
      check(simulation.fluidSupplyIds().indexOf(millAir) >= 0,
        'the mill\'s air supply is simulated (${simulation.fluidSupplyIds()})');
      var airUnclamp = signalStep(RobotInterfaceChannels.REQUEST_UNCLAMP);
      var airUnclampConfirm = confirmAfter(airUnclamp, RobotInterfaceChannels.UNCLAMPED);
      runUntil("the next unclamp", () -> Present.of(mission).stepIndex >= airUnclamp - 1, 300);
      simulation.setFluidSupplyPressure(millAir, 0.0);
      expectAlarm("air lost at the machine", RobotCellAlarm.AirPressureLow, 15);
      simulation.setFluidSupplyPressure(millAir, 600000.0);
      for (_ in 0...5) simulation.step();
      retry("air restored");
      runUntil("the unclamp after the air returned", () -> Present.of(mission).stepIndex > airUnclampConfirm, 30);

      var airCycle = signalStep(RobotInterfaceChannels.CYCLE_START);
      check(cnc.completedStocks.length == 3, "the fourth cut remains available for mid-cut loss of air");
      var airCycleComplete = confirmAfter(airCycle, RobotInterfaceChannels.CYCLE_COMPLETE);
      runUntil("the last cut", () -> Present.of(mission).stepIndex > airCycle && Present.of(cnc).currentLine > 0, 120);
      var lastCutStart = now();
      runUntil("mid-cut", () -> now() > lastCutStart + 20, 30);
      var airCompleted = cnc.completedStocks.length;
      simulation.setFluidSupplyPressure(millAir, 0.0);
      for (_ in 0...20) simulation.step();
      check(cnc.held() && cnc.interfaceAlarm == RobotInterfaceAlarm.AirPressureLow,
        'losing air mid-cut holds the cut and alarms (held ${cnc.held()}, alarm ${cnc.interfaceAlarm})');
      reportFault("mid-cut air loss holds and alarms");
      // Supply pressure is genuinely zero; the declared pilot checks must retain real jaw force.
      var airHeldStock = cnc.stock;
      if (airHeldStock == null) throw "Air-loss clamp proof lost its actual stock";
      var airHeldPart:processkit.session.SimulationAssemblyParts.SimulationAssemblyPart =
        cast @:privateAccess airHeldStock.stockPart;
      var airHeldHandle = airHeldPart.freeBody().handle.rawValue;
      var airJawLink = cncState.model.links.indexOf(cncState.model.joints[jawJoint].child);
      var retainedJawForce = 0.0;
      for (contact in cncState.runtime.contacts()) if (contact.active && contact.wrenchValid
        && contact.linkIndex == airJawLink
        && contact.otherKind == robotkit.runtime.RobotContactOtherKind.Object && contact.otherObject == airHeldHandle)
        retainedJawForce += Math.max(0.0, -contact.force.dot(contact.normal));
      check(Math.abs(retainedJawForce - viseLoadDrives[0].extensionForce) <= 0.1 * viseLoadDrives[0].extensionForce,
        'Loss of upstream air retains p*A on the real blank (${retainedJawForce} N vs ${viseLoadDrives[0].extensionForce} N)');
      println('tending air-loss retained jaw force: $retainedJawForce N');
      var heldLine = cnc.currentLine;
      simulation.setFluidSupplyPressure(millAir, 600000.0);
      // The robot keeps the typed air-loss alarm latched while the operator recovers the CNC.
      // Any different mission failure still aborts immediately; the recovery deadlines stay unchanged.
      runUntil("restart interlocks after the air returned", () -> Present.of(cnc).canRestart(), 5,
        RobotCellAlarm.AirPressureLow);
      check(simulation.restartToolpath(heldLine),
        'the operator restarts the held cut at line $heldLine once the air is back');
      // Fault reset is an edge, not a pending request: wait for the machine to accept it before retrying the robot.
      runUntil("the restarted last cut at safe reset interlocks",
        () -> Present.of(cnc).completedStocks.length > airCompleted
        && (@:privateAccess Present.of(cnc).spindleStopped())
        && (@:privateAccess Present.of(cnc).axesAtLoad()),
        240,
        RobotCellAlarm.AirPressureLow);
      if (mission.failure != null) retry("air restored after the cut");
      runUntil("the robot after the restarted cut", () -> Present.of(mission).stepIndex > airCycleComplete, 60);

      runUntil("the rest of the job", () -> Present.of(mission).finished, 600);
      check(cnc.completedStocks.length == 4,
        'the faulted job still machines all four parts (${cnc.completedStocks.length})');
      var faultDepths:Array<Float> = [];
      for (index in 0...cnc.completedStocks.length) {
        StockCutEvidence.finished(cnc, index);
        var depth = StockCutEvidence.finishedDepth(cnc, index);
        faultDepths.push(depth.maximumDepth);
        println('fault cut ${index + 1}: maximum gouge depth ${depth.maximumDepth * 1000} mm, '
          + 'volume ${cnc.completedStocks[index].gouge * 1e9} mm³');
      }
      for (index in 0...faultDepths.length) check(faultDepths[index] <= GougeDepthEvidence.MAXIMUM_DEPTH,
        'fault cut ${index + 1} maximum gouge depth ${faultDepths[index] * 1000} mm <= 0.01 mm against CAD');
      println('tending fault job completed: ${cnc.completedStocks.length} cuts, air loss idle and mid-cut recovered; checking C5b machining acceptance');
      check(restartedDepth <= GougeDepthEvidence.MAXIMUM_DEPTH,
        'C5b machining acceptance: maximum gouge depth ${restartedDepth * 1000} mm <= 0.01 mm against CAD; volume ${restartedGouge * 1e9} mm³');
      println('tending faults: emergency stop mid-carry and mid-cut, missing part, occupied outfeed, stuck jaw '
        + 'on unclamp and clamp, door jam and air loss idle and mid-cut recovered; job finished at ${now()} s');
    } catch (error:Exception) {
      try simulation.dispose() catch (_:Exception) {}
      try session.dispose() catch (_:Exception) {}
      throw 'Tending fault scenario "$scenario": $error';
    }
    simulation.dispose();
    session.dispose();
  }

  /** MT14 C6: measured first clamp to fourth outfeed of the four-part job, seconds (machine-tending PLAN). */
  static inline var TENDING_FOURTH_OUTFEED_SECONDS:Float = 284.06;

  /** Play prepares on a worker; UI frames, cancellation and transport remain usable. */
  public static function checkTendingInteractive(root:String):Void {
    var manifest =
      std.fs.Files.canonical(root
      + "/manufacturing/machinekit/examples/machine-tending/materia.project.hxd").unwrap().toString();
    var generated = MateriaProjectRunner.loadProject(manifest);
    var work = "/tmp/materia-tending-interactive-" + std.process.Environment.id();
    std.fs.Files.createDirectory(work).unwrap();
    var fonts = FontCollection.create();
    fonts.add(tests.TestPaths.font());
    var editor = new ReferenceEditorApp(fonts, work + "/workspace.json");
    editor.simulation.backgroundPacing = true;
    var stopGate:Null<std.thread.Semaphore> = null;
    try {
      editor.session.openGeneratedProject(generated, manifest);
      editor.documentChanged();
      var queued = std.time.Clock.unixTime();
      editor.commands.execute("sim.play");
      var playMilliseconds = (std.time.Clock.unixTime() - queued) * 1000;
      check(editor.simulationBuild != null, "Play queues preparation without building on the UI thread");
      editor.cancelSimulationBuild();
      var deadline = std.time.Clock.unixTime() + 60.0;
      while (editor.simulationBuild != null && std.time.Clock.unixTime() < deadline) {
        editor.tick();
        std.time.Clock.sleep(0.001);
      }
      check(editor.simulationBuild == null && !editor.simulation.isActive(),
        "Cancelled preparation installs no partial simulation");
      editor.commands.execute("sim.play");
      var frames = 0, slowestFrame = 0.0;
      deadline = std.time.Clock.unixTime() + 60.0;
      while (editor.simulationBuild != null && std.time.Clock.unixTime() < deadline) {
        var started = std.time.Clock.unixTime();
        editor.tick();
        editor.submit(new LayoutFrame(1320.0, 900.0));
        slowestFrame = Math.max(slowestFrame, std.time.Clock.unixTime() - started);
        frames++;
        std.time.Clock.sleep(0.005);
      }
      check(editor.simulationBuild == null && editor.simulation.isRunning(),
        "Completed preparation starts background playback: "
        + editor.logLines.join(" | ") + "; simulation error=" + editor.simulation.error);
      check(frames > 0, "The editor renders while simulation preparation is pending");
      var simulation = editor.simulation;
      var installedCameras:SimulatedCameras = cast simulation.cameras;
      check(installedCameras != null, "Background installation transfers the live cameras");
      check(@:privateAccess installedCameras.application == simulation,
        "Installed cameras read live poses from the receiving application");
      check(@:privateAccess installedCameras.scene == editor.scene,
        "Installed cameras render the receiving editor scene");
      check(simulation.fluidSupplyIds().length > 0, "Background installation transfers the physical fluid supplies");
      deadline = std.time.Clock.unixTime() + 15.0;
      while (simulation.capturePresentationSnapshot().simulationTime < 0.2 && std.time.Clock.unixTime() < deadline) {
        editor.tick();
        editor.submit(new LayoutFrame(1320.0, 900.0));
        std.time.Clock.sleep(0.005);
      }
      check(simulation.capturePresentationSnapshot().simulationTime >= 0.2 && simulation.error == null,
        "Background playback advances and publishes complete presentation snapshots");
      editor.commands.execute("sim.pause");
      var paused = Present.of(simulation.activeSession()).simulationTime();
      std.time.Clock.sleep(0.02);
      check(Present.of(simulation.activeSession()).simulationTime() == paused, "Pause joins playback before returning");
      editor.commands.execute("sim.step");
      check(Present.of(simulation.activeSession()).simulationTime() > paused,
        "Paused playback can step on the UI owner");
      editor.commands.execute("sim.reset");
      check(Present.of(simulation.activeSession()).simulationTime() == 0, "Reset restores the fixed simulation clock");
      // Queue the controlled delay while playback is paused, before its first tick can
      // start motion planning. Otherwise waiting for that plan races the Stop test setup.
      var entered = new std.thread.Semaphore();
      stopGate = new std.thread.Semaphore();
      var gate = stopGate;
      simulation.playbackMutex.acquire();
      simulation.playbackCommands.push(() -> {
        entered.release();
        gate.tryAcquire(10.0);
      });
      simulation.playbackMutex.release();
      editor.commands.execute("sim.play");
      deadline = std.time.Clock.unixTime() + 60.0;
      while (editor.simulationBuild != null && std.time.Clock.unixTime() < deadline) {
        editor.tick();
        std.time.Clock.sleep(0.001);
      }
      check(simulation.isRunning(), "Playback starts before the delayed Stop check: " + editor.logLines.join(" | "));
      check(entered.tryAcquire(5.0),
        "The controlled playback delay starts: "
        + editor.logLines.join(" | ") + "; error=" + simulation.error + "; playback="
        + simulation.playbackFailure + "; active=" + @:privateAccess simulation.playbackActive + "; queued="
        + @:privateAccess simulation.playbackCommands.length + "; time="
        + Present.of(simulation.activeSession()).simulationTime());
      var stopStarted = std.time.Clock.unixTime();
      editor.commands.execute("sim.stop");
      var stopMilliseconds = (std.time.Clock.unixTime() - stopStarted) * 1000;
      check(editor.simulationStop != null, "Stop queues shutdown without joining playback");
      check(stopMilliseconds < 100, "Stop returns promptly while playback is still busy");
      var shutdown = editor.simulationStop;
      editor.commands.execute("sim.play");
      editor.commands.execute("sim.reset");
      editor.commands.execute("sim.step");
      editor.commands.execute("sim.stop");
      check(editor.simulationStop == shutdown && editor.simulationBuild == null,
        "Transport commands cannot replace or restart an in-flight shutdown");
      var stopFrames = 0, slowestStopFrame = 0.0;
      for (_ in 0...5) {
        var frameStarted = std.time.Clock.unixTime();
        editor.tick();
        editor.submit(new LayoutFrame(1320.0, 900.0));
        slowestStopFrame = Math.max(slowestStopFrame, std.time.Clock.unixTime() - frameStarted);
        stopFrames++;
      }
      check(editor.simulationStop != null, "UI frames continue while shutdown waits for playback");
      gate.release();
      stopGate = null;
      deadline = std.time.Clock.unixTime() + 30.0;
      while (editor.simulationStop != null && std.time.Clock.unixTime() < deadline) {
        var frameStarted = std.time.Clock.unixTime();
        editor.tick();
        editor.submit(new LayoutFrame(1320.0, 900.0));
        slowestStopFrame = Math.max(slowestStopFrame, std.time.Clock.unixTime() - frameStarted);
        stopFrames++;
        std.time.Clock.sleep(0.001);
      }
      check(editor.simulationStop == null && !simulation.isActive() && !simulation.isRunning(),
        "Async Stop retires playback and native worlds: " + editor.logLines.join(" | "));
      check(editor.logLines.indexOf("Returned to design mode") >= 0,
        "Stop returns to design after all retirement workers finish");
      // A second build must not overlap the process-wide planner shutdown, and app close drains retirement.
      editor.commands.execute("sim.play");
      deadline = std.time.Clock.unixTime() + 60.0;
      while (editor.simulationBuild != null && std.time.Clock.unixTime() < deadline) {
        editor.tick();
        std.time.Clock.sleep(0.001);
      }
      check(simulation.isRunning(), "Play can build and restart after asynchronous retirement");
      editor.commands.execute("sim.stop");
      println(materia.project.CanonicalJson.write({
        tendingInteractive: true,
        playMilliseconds: playMilliseconds,
        preparationFrames: frames,
        slowestPreparationFrameMilliseconds: slowestFrame * 1000,
        stopMilliseconds: stopMilliseconds,
        stopFrames: stopFrames,
        slowestStopFrameMilliseconds: slowestStopFrame * 1000
      }));
    } catch (error:Exception) {
      if (stopGate != null) stopGate.release();
      editor.dispose();
      fonts.dispose();
      throw error;
    }
    editor.dispose();
    fonts.dispose();
  }

  /** The playable tending cell on MuJoCo, built from its project with its saved mission checked. */
  public static function openTendingCell(root:String,
      ?variant:String,
      performance:Bool = false):{
        session:ProjectDocumentSession,
        simulation:ApplicationSimulation,
        loadSeconds:Float,
        buildSeconds:Float,
        loadControl:Null<ProjectLoadControl>
      } {
    var manifest =
      std.fs.Files.canonical(root
      + "/manufacturing/machinekit/examples/machine-tending/materia.project.hxd").unwrap().toString();
    var loadStarted = std.time.Clock.unixTime();
    var loadControl = performance ? new ProjectLoadControl() : null;
    var generated = MateriaProjectRunner.loadProject(manifest, null, loadControl, variant);
    var loadSeconds = std.time.Clock.unixTime() - loadStarted;
    var savedMission = Present.of(generated.missions)[0];
    if (savedMission == null
      || savedMission.steps.length == 0) throw "The playable tending project does not save its robot mission";
    TendingMissionChecks.check(savedMission);
    for (step in savedMission.steps) if (step.kind == "pick" || step.kind == "place") check(step.yaw == null
      && step.toolYaw != null && Math.isFinite(step.toolYaw),
      "each reach-certified tending grasp saves its tool roll separately from part heading");
    var session = new ProjectDocumentSession(null, false);
    session.openGeneratedProject(generated, manifest);
    var simulation = new ApplicationSimulation(new RobotWorld());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    var buildStarted = std.time.Clock.unixTime();
    if (!simulation.rebuild(session.sensors, session.scene, session)) {
      var error = simulation.error;
      session.dispose();
      throw 'The playable tending cell does not build: $error';
    }
    return {
      session: session,
      simulation: simulation,
      loadSeconds: loadSeconds,
      buildSeconds: std.time.Clock.unixTime() - buildStarted,
      loadControl: loadControl
    };
  }

  /** Four real blank-to-outfeed cycles through the saved robot mission and wired CNC interface. */
  public static function checkMachineTending(root:String, scope:TendingCheck):Void {
    TendingCyclePlan.TendingCyclePlanChecks.run();
    var cell = openTendingCell(root,
      scope == TendingCheck.OffsetTrays ? "offset-trays" : null,
      scope == TendingCheck.Performance);
    var session = cell.session, simulation = cell.simulation;
    try {
      var mission = processkit.session.MissionSessionProvider.player(simulation),
        cnc = CncSessionProvider.player(simulation);
      if (mission == null || cnc == null) throw "Playable tending project lost its mission or CNC player";
      var jawDefinition = requiredAssemblyDefinition(session.projectAssemblyDefinition);
      checkJawOccurrencePoses(session,
        simulation,
        jawDefinition,
        new AssemblyState(jawDefinition, session.projectAssemblyState),
        "mill/mill/vise");
      if (scope == TendingCheck.Performance) {
        var feedSeconds = 0.0, physicsSeconds = 0.0, presentationSeconds = 0.0;
        simulation.start();
        for (_ in 0...200) {
          var started = std.time.Clock.unixTime();
          simulation.feedMembers();
          feedSeconds += std.time.Clock.unixTime() - started;
          started = std.time.Clock.unixTime();
          Present.of(simulation.activeSession()).stepPaced();
          physicsSeconds += std.time.Clock.unixTime() - started;
        }
        for (_ in 0...20) {
          var started = std.time.Clock.unixTime();
          simulation.capturePresentationSnapshot();
          presentationSeconds += std.time.Clock.unixTime() - started;
        }
        println(materia.project.CanonicalJson.write({
          tendingPerformance: true,
          loadSeconds: cell.loadSeconds,
          buildSeconds: cell.buildSeconds,
          feedMilliseconds: feedSeconds * 5,
          physicsMilliseconds: physicsSeconds * 5,
          presentationMilliseconds: presentationSeconds * 50,
          loading: Present.of(cell.loadControl).profile(),
          records: session.scene.records().length
        }));
        simulation.dispose();
        session.dispose();
        return;
      }
      checkTendingHandlingOrientations(mission);
      // MT14 C4: each gripper channel carries its parts by contact physics, observed on every tick from here.
      var carryEvidence = GripperCarryEvidence.attach(simulation, mission);
      // MT13: the wrist camera's calibration and each blank it measures, against the CAD mount and the parts' truth.
      var cameraEvidence = CameraEvidence.attach(simulation, mission);
      if (scope == TendingCheck.Reach) {
        simulation.clear();
        return;
      }
      if (scope == TendingCheck.Vise) {
        var nativeSession = simulation.activeSession();
        var freeBlank = simulation.environmentObject("project:infeed/blank-0-0");
        var station:Null<materia.project.SceneArtifact.SceneArtifactPlace> = null;
        for (step in mission.mission.steps) if (station == null && step.kind == "place") station = step.at;
        if (nativeSession == null || freeBlank == null || station == null) throw "Vise seating fixture is incomplete";
        var drives = [for (drive in cnc.robot.blueprint.cylinderDrives) if (cnc.robot.model.joints[drive.joint].id
          == "mill/mill/vise/jaw") drive];
        if (drives.length != 1) throw "Vise seating fixture needs one real cylinder";
        var drive = drives[0], retract = drive.channelB;
        if (retract == null) throw "Vise seating fixture needs two valve coils";
        cnc.robot.runtime.writeDigitalOutput(drive.channelA, false);
        cnc.robot.runtime.writeDigitalOutput(retract, true);
        for (_ in 0...100) nativeSession.step();
        var openJaw = cnc.robot.runtime.snapshot().q.get(drive.joint);
        var seat = mission.handling.liveConnectorFrame(station);
        var blankPart = mission.assemblyParts.get("project:infeed/blank-0-0");
        var center = blankPart.center;
        var at = AssemblyFrames.transformPoint(seat, center[0], center[1], center[2]);
        freeBlank.setPoseForNextTick(new spatialkit.Transform3(at.x,
          at.y,
          at.z + 0.001,
          seat.qx,
          seat.qy,
          seat.qz,
          seat.qw));
        for (_ in 0...100) nativeSession.step();
        var before = mission.handling.partFrame("infeed/blank-0-0");
        cnc.robot.runtime.writeDigitalOutput(retract, false);
        cnc.robot.runtime.writeDigitalOutput(drive.channelA, true);
        for (_ in 0...100) nativeSession.step();
        var after = mission.handling.partFrame("infeed/blank-0-0");
        var jawTravel = cnc.robot.runtime.snapshot().q.get(drive.joint) - openJaw;
        var normal = new spatialkit.Quat(after.qx,
          after.qy, after.qz, after.qw).conjugate().rotate(new spatialkit.Vec3(0,
          0,
          1));
        println('vise contact seating: before=${[before.x,before.y,before.z,before.qx,before.qy,before.qz,before.qw]} '
          + 'after=${[after.x,after.y,after.z,after.qx,after.qy,after.qz,after.qw]} normal=${normal.toArray()}');
        check(normal.z >= 1 - 1e-6, "The real pneumatic vise keeps a seated free blank aligned for machining");
        check(jawTravel > 0.0025 && jawTravel < 0.0035,
          'The real clamp closes onto the preset blank rather than an empty stroke ($jawTravel m)');
        // MT14 C2: the real blank, not a joint limit, takes p·A through the moving jaw, and the clamp holds it
        // under the cut's peak tooth force pushed along each horizontal axis in turn.
        var jawJoints = [for (joint in cnc.robot.model.joints) if (joint.id == "mill/mill/vise/jaw") joint];
        if (jawJoints.length != 1) throw "Vise seating fixture lost its jaw joint";
        var jawLink = cnc.robot.model.links.indexOf(jawJoints[0].child);
        var blankHandle = freeBlank.handle.rawValue;
        function jawContacts():Array<robotkit.runtime.RobotContact> return [
          for (contact in Present.of(cnc).robot.runtime.contacts())
            if (contact.active && contact.otherKind == robotkit.runtime.RobotContactOtherKind.Object
            && contact.otherObject == blankHandle) contact
        ];
        var clampForce = 0.0;
        for (_ in 0...20) {
          nativeSession.step();
          for (contact in jawContacts()) if (contact.linkIndex == jawLink && contact.wrenchValid)
            clampForce += Math.max(0.0, -contact.force.dot(contact.normal)) / 20;
        }
        check(Math.abs(clampForce - drive.extensionForce) <= drive.extensionForce * 0.1,
          'the moving jaw presses the real blank with p·A within 10% (${clampForce} N against ${drive.extensionForce} N)');
        var cut = BearingBlockJob.peakToothForce(new BenchMill(true, false)),
          held = mission.handling.partFrame("infeed/blank-0-0"),
          worst = 0.0;
        var stillGripped = true;
        for (direction in [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [-1.0, 0.0, 0.0], [0.0, -1.0, 0.0]]) {
          for (_ in 0...20) {
            freeBlank.pushForNextTick([for (axis in direction) axis * cut], [0.0, 0.0, 0.0]);
            nativeSession.step();
          }
          var pushed = mission.handling.partFrame("infeed/blank-0-0");
          var moved = Math.sqrt(Math.pow(pushed.x - held.x, 2) + Math.pow(pushed.y - held.y, 2)
            + Math.pow(pushed.z - held.z, 2));
          worst = Math.max(worst, moved);
          if ([for (contact in jawContacts()) if (contact.linkIndex == jawLink) contact].length == 0)
            stillGripped = false;
          for (_ in 0...10) nativeSession.step();
        }
        check(worst <= 2e-5 && stillGripped,
          'the clamped blank holds under the ${cut} N peak tooth force along each axis (moved ${worst * 1000} mm)');
        println('vise clamp on the real blank: ${clampForce} N against p·A ${drive.extensionForce} N; '
          + '${cut} N cutting load moves it ${worst * 1000} mm');
        simulation.dispose();
        session.dispose();
        return;
      }
      // Startup includes confirmed door and vise opening, insertion and clamping; use one bounded route
      // budget for nominal startup and for resuming after injected faults.
      var routeTickBudget = Math.ceil(120.0 / simulation.timestep);
      checkTendingAlarmClassification();
      var blank = simulation.environmentObject("project:infeed/blank-0-0");
      if (blank == null) throw "Tending cell has no free first infeed blank";
      var blankVisuals = simulation.capturePresentationSnapshot().environment;
      var blankPose = [for (entry in blankVisuals) if (entry.id == "project:infeed/blank-0-0") entry];
      if (blankPose.length != 1) throw "Tending cell could not capture its initial blank pose";
      var originalBlank = new spatialkit.Transform3(blankPose[0].position[0],
        blankPose[0].position[1],
        blankPose[0].position[2],
        blankPose[0].rotation[0],
        blankPose[0].rotation[1],
        blankPose[0].rotation[2],
        blankPose[0].rotation[3]);
      if (scope == TendingCheck.Route || scope == TendingCheck.RealtimeRoute) {
        var realtime = scope == TendingCheck.RealtimeRoute;
        if (realtime) simulation.start();
        function advanceRoute():Void {
          if (realtime) {
            var current = Present.of(mission).mission.steps[Present.of(mission).stepIndex];
            // Slow frames during the door handshake must not age CNC brake
            // feedback faster than the simulated door and controller advance.
            if (current.kind == "waitFor"
              && current.waitFor != null
              && current.waitFor.name == RobotInterfaceChannels.DOOR_OPEN) std.time.Clock.sleep(0.04);
            simulation.runTicks(1);
          } else simulation.step();
        }
        var clampCommand = -1;
        for (index in 0...mission.mission.steps.length) {
          var step = mission.mission.steps[index];
          if (step.kind == "signal"
            && step.signal != null && step.signal.name == RobotInterfaceChannels.REQUEST_CLAMP && step.signal.value) {
            clampCommand = index;
            break;
          }
        }
        if (clampCommand < 0) throw "Tending route has no seated-clamp command";
        var clampConfirmed = -1;
        for (index in clampCommand...mission.mission.steps.length) {
          var step = mission.mission.steps[index];
          if (step.kind == "waitFor" && step.waitFor != null && step.waitFor.name == RobotInterfaceChannels.CLAMPED) {
            clampConfirmed = index;
            break;
          }
        }
        if (clampConfirmed < 0) throw "Tending route has no physical clamp confirmation";
        var routeTicks = 0, checkedPayloadCarrier = false;
        while (mission.stepIndex <= clampConfirmed && mission.failure == null && routeTicks < routeTickBudget) {
          advanceRoute();
          routeTicks++;
          if (!checkedPayloadCarrier && checkTendingPayloadCarriers(mission) > 0) checkedPayloadCarrier = true;
        }
        var signals = simulation.signalBus();
        var doorOpen = false;
        if (signals != null) doorOpen = switch signals.input("robotController", RobotInterfaceChannels.DOOR_OPEN) {
          case Digital(value):
            value;
          case _:
            false;
        };
        var clamped = signals != null && switch signals.input("robotController", RobotInterfaceChannels.CLAMPED) {
          case Digital(value):
            value;
          case _:
            false;
        };
        check(mission.stepIndex > clampConfirmed && mission.failure == null && doorOpen && clamped,
          'the robot stages outside, enters after confirmed opening, seats the blank and confirms physical clamping '
          + '(failure=${mission.failure}, step=${mission.stepIndex}/$clampCommand, ticks=$routeTicks/$routeTickBudget, '
          + 'time=${Present.of(simulation.activeSession()).simulationTime()} s, '
          + 'doorOpen=$doorOpen, cncAlarm=${cnc.interfaceAlarm}, cncFailure=${cnc.failure}, '
          + 'runner=${mission.runner.status()})');
        check(checkedPayloadCarrier, "The startup route checks its confirmed payload carrier before placement");
        var cycleCommand = -1;
        for (index in clampConfirmed...mission.mission.steps.length) {
          var step = mission.mission.steps[index];
          if (step.kind == "signal"
            && step.signal != null && step.signal.name == RobotInterfaceChannels.CYCLE_START && step.signal.value) {
            cycleCommand = index;
            break;
          }
        }
        if (cycleCommand < 0) throw "Tending route has no first machining request";
        // Clamp feedback reports jaw contact, not the end of its contact transient.
        // Check machining alignment at the authored start boundary, after the arm
        // retreats and the door closes; do not add a test-only settling delay.
        while (mission.stepIndex < cycleCommand && mission.failure == null && routeTicks < routeTickBudget) {
          advanceRoute();
          routeTicks++;
        }
        var doorClosed = signals != null && switch signals.input("robotController",
          RobotInterfaceChannels.DOOR_CLOSED) {
            case Digital(value):
              value;
            case _:
              false;
          };
        check(mission.stepIndex == cycleCommand && mission.failure == null
          && doorClosed && processkit.session.SimulatedToolsSessionProvider.heldIds(simulation).length == 0
          && cnc.completedStocks.length == 0,
          "The startup route reaches machining readiness with the door closed and the gripper empty");
        var placed = mission.handling.partFrame("infeed/blank-0-0");
        var stockAxis = new spatialkit.Quat(placed.qx,
          placed.qy, placed.qz, placed.qw).conjugate().rotate(new spatialkit.Vec3(0,
          0,
          1));
        check(stockAxis.z >= 1 - 1e-6,
          'The robot seats and clamps its blank within the machining alignment bound (${stockAxis.toArray()})');
        println('tending startup route: blank seated and clamped at ${Present.of(simulation.activeSession()).simulationTime()} s');
        simulation.dispose();
        session.dispose();
        return;
      }
      blank.setPoseForNextTick(new spatialkit.Transform3(3.0, 3.0, 3.0));
      check(simulation.emergencyStopRobot(mission.robotId()),
        "the tending cell accepts a targeted emergency stop for its robot");
      for (_ in 0...5) {
        if (mission.failure != null) break;
        simulation.step();
      }
      check(mission.failure != null && mission.alarmCode == RobotCellAlarm.EmergencyStop,
        'an emergency stop fails the active mission with the stable emergency alarm code '
        + '(failure=${mission.failure}, alarm=${mission.alarmCode}, step=${mission.stepIndex}, status=${mission.statusLabel(true)})');
      var completedBeforeRecovery = mission.completed;
      check(simulation.retryFailedStep(),
        "after the stop is acknowledged, the mission can request safety reset and retry");
      for (_ in 0...5) {
        if (mission.failure == null) break;
        simulation.step();
      }
      check(mission.failure == null && mission.completed == completedBeforeRecovery,
        "emergency-stop recovery resumes the failed mission step and preserves its completed-step count");
      for (_ in 0...routeTickBudget) {
        if (mission.failure != null) break;
        simulation.step();
      }
      var failedLook = mission.mission.steps[mission.stepIndex].look;
      check(mission.failure != null && mission.alarmCode == RobotCellAlarm.EmptyInfeed
        && mission.mission.steps[mission.stepIndex].kind == "look"
        && failedLook != null && failedLook.purpose == "measure",
        'an empty infeed pocket stops at measurement before grasp with the stable empty-infeed alarm '
        + '(failure=${mission.failure}, alarm=${mission.alarmCode}, step=${mission.stepIndex})');
      var completedBeforeRestock = mission.completed;
      blank.setPoseForNextTick(originalBlank);
      check(simulation.retryFailedStep(), "restocking the empty pocket makes its failed look recoverable");
      for (_ in 0...5) {
        if (mission.failure == null) break;
        simulation.step();
      }
      // Restocking reaches physics at the next step; the retried look triggers a fresh frame of it.
      for (_ in 0...200) {
        if (mission.completed > completedBeforeRestock || mission.failure != null) break;
        simulation.step();
      }
      check(mission.failure == null && mission.completed > completedBeforeRestock,
        'restocking clears the fault and resumes at the infeed look '
        + '(failure=${mission.failure}, alarm=${mission.alarmCode}, completed=${mission.completed}, '
        + 'before=$completedBeforeRestock, step=${mission.stepIndex}, runner=${mission.runner.status()})');
      for (line in cameraEvidence.log) println('tending startup camera: $line');
      var firstPick = -1;
      for (index in 0...mission.mission.steps.length) {
        var step = mission.mission.steps[index];
        if (step.kind == "pick" && step.at != null && step.at.occurrence == "infeed/blank-0-0") {
          firstPick = index;
          break;
        }
      }
      if (firstPick < 0) throw "Tending mission has no first infeed pick to fault-inject";
      var approachTicks = 0;
      var approachTimeout = mission.stepIndex >= 0 && mission.stepIndex
        < mission.mission.steps.length ? mission.mission.steps[mission.stepIndex].timeoutSeconds : null;
      var approachLimit = approachTimeout == null ? 2000 : (approachTimeout / 0.01).toInt() + 1;
      while (mission.stepIndex < firstPick && mission.failure == null && approachTicks < approachLimit) {
        simulation.step();
        approachTicks++;
      }
      check(mission.stepIndex == firstPick && mission.failure == null,
        'the mission confirms infeed presence and reaches its first pick after empty-slot recovery '
        + '(failure=${mission.failure}, step=${mission.stepIndex}, completed=${mission.completed}, '
        + 'ticks=$approachTicks/$approachLimit, runner=${mission.runner.status()})');
      var firstPickStep = mission.mission.steps[firstPick];
      var originalPickTimeout = firstPickStep.timeoutSeconds;
      var retryLimit = originalPickTimeout == null ? 2000 : (originalPickTimeout / simulation.timestep).toInt() + 1;
      var closeTicks = 0, closeRequested = false;
      while (mission.failure == null && !closeRequested && closeTicks < retryLimit) {
        simulation.step();
        closeTicks++;
        var closeCoil = mission.robot.runtime.channelValue(DualArmGripperTool.TOOL_CHANNEL_A);
        closeRequested = switch closeCoil {
          case Digital(value):
            value;
          case _:
            throw "The first gripper coil is not a digital output";
        };
      }
      check(closeRequested && mission.stepIndex == firstPick && mission.failure == null,
        'the missing-grasp injection waits for the real close command after planning '
        + '(failure=${mission.failure}, ticks=$closeTicks/$retryLimit)');
      blank.setPoseForNextTick(new spatialkit.Transform3(3.0, 3.0, 3.0));
      for (_ in 0...retryLimit) {
        if (mission.failure != null) break;
        simulation.step();
      }
      check(mission.failure != null && mission.alarmCode == RobotCellAlarm.MissedGrasp,
        'a blank lost at physical closure faults the pick with the stable missed-grasp alarm '
        + '(failure=${mission.failure}, alarm=${mission.alarmCode})');
      blank.setPoseForNextTick(originalBlank);
      check(simulation.retryFailedStep(),
        "restoring the missing workpiece makes the failed pick recoverable without clearing other controllers");
      var retryTicks = 0, retryOpened = false;
      while ((mission.failure != null || mission.stepIndex <= firstPick) && retryTicks < retryLimit) {
        simulation.step();
        retryTicks++;
        for (frame in mission.robot.runtime.snapshot().sensors.toArray()) if (frame.sensorId
          == "arm/tool/gripperA/jaw-open" && frame.values.length > 0 && frame.values.get(0) >= 0.5) retryOpened = true;
        if (mission.failure != null && !mission.recoveryPending) break;
      }
      check(mission.failure == null && mission.stepIndex > firstPick,
        'the restored blank is physically grasped after retrying the failed pick '
        + '(failure=${mission.failure}, step=${mission.stepIndex}, completed=${mission.completed}, '
        + 'ticks=$retryTicks/$retryLimit, runner=${mission.runner.status()})');
      check(retryOpened, "Retry opens the empty latched gripper before its new physical grasp");
      checkContactHeldZone(simulation, mission, cnc, blank);
      println('tending recovery: emergency stop, empty infeed and missed grasp passed at ${Present.of(simulation.activeSession()).simulationTime()} s');
      var carriedVisuals = simulation.capturePresentationSnapshot().environment;
      var carriedPose = [for (entry in carriedVisuals) if (entry.id == "project:infeed/blank-0-0") entry];
      if (carriedPose.length != 1) throw "The first blank disappeared before the part-drop fault check";
      var beforeDrop = new spatialkit.Transform3(carriedPose[0].position[0],
        carriedPose[0].position[1],
        carriedPose[0].position[2],
        carriedPose[0].rotation[0],
        carriedPose[0].rotation[1],
        carriedPose[0].rotation[2],
        carriedPose[0].rotation[3]);
      var gripperOccurrence = "arm/" + DualArmGripperTool.GRIPPER_A_BODY;
      var gripperPart = mission.robot.part("project:" + gripperOccurrence);
      var gripperFrame = mission.robot.toolFrames.get(gripperOccurrence);
      if (gripperFrame == null) throw "The first gripper has no TCP for part-drop recovery";
      var recoveredPhysics = simulation.simulation;
      if (recoveredPhysics == null) throw "Part-drop recovery has no physical simulation";
      function gripperTcpPose():spatialkit.Transform3 {
        var link = Present.of(recoveredPhysics).linkPose(gripperPart.robotIndex, gripperPart.linkIndex);
        return spatialkit.Transform3.fromArrays(link.position,
          link.rotation).compose(spatialkit.Transform3.fromArrays(Present.of(gripperFrame).position,
          Present.of(gripperFrame).rotation));
      }
      var blankBeforeDrop = spatialkit.Transform3.fromArrays([beforeDrop.x, beforeDrop.y, beforeDrop.z],
        [beforeDrop.qx, beforeDrop.qy, beforeDrop.qz, beforeDrop.qw]);
      var gripperToBlank = gripperTcpPose().inverse().compose(blankBeforeDrop);
      mission.robot.runtime.writeDigitalOutput(DualArmGripperTool.TOOL_CHANNEL_A, false);
      for (_ in 0...150) {
        if (mission.failure != null) break;
        simulation.step();
      }
      check(mission.failure != null && mission.alarmCode == RobotCellAlarm.PartDropped,
        "a physical jaw opening while carrying latches the stable part-dropped alarm");
      check(processkit.session.SimulatedToolsSessionProvider.heldIds(simulation).indexOf("project:infeed/blank-0-0")
        < 0,
        "open jaws do not report the dropped blank as physically held");
      check('${mission.runner.status()}' != "Running",
        "a mission fault cancels the active arm plan instead of leaving motion running");
      var stopTicks = 0;
      while (mission.robot.runtime.snapshot().safety != RobotKitRuntimeConstants.RK_SAFETY_READY && stopTicks < 1000) {
        simulation.step();
        stopTicks++;
      }
      check(mission.robot.runtime.snapshot().safety == RobotKitRuntimeConstants.RK_SAFETY_READY,
        'the arm completes its controlled stop before the operator closes the gripper (ticks=$stopTicks)');
      // A stopped arm has moved during its controlled stop. Reseat the operator-
      // recovered blank at the current TCP using its measured grasp transform.
      var restoredBlank = gripperTcpPose().compose(gripperToBlank);
      blank.setPoseForNextTick(new spatialkit.Transform3(restoredBlank.translation().x,
        restoredBlank.translation().y,
        restoredBlank.translation().z,
        restoredBlank.rotation().x,
        restoredBlank.rotation().y,
        restoredBlank.rotation().z,
        restoredBlank.rotation().w));
      mission.robot.runtime.writeDigitalOutput(DualArmGripperTool.TOOL_CHANNEL_A, true);
      var gripRestored = false;
      var settledGripSeconds = 0.0;
      var recoveredJaw = -1;
      for (index in 0...mission.robot.model.joints.length) if (mission.robot.model.joints[index].id
        == "arm/tool/gripperA/jaw-left-slide") recoveredJaw = index;
      if (recoveredJaw < 0) throw "Part-drop recovery has no physical jaw joint";
      var recoveredFingers = [
        mission.robot.part("project:arm/tool/gripperA/fingerLeft").linkIndex,
        mission.robot.part("project:arm/tool/gripperA/fingerRight").linkIndex
      ];
      for (_ in 0...150) {
        // The operator supports the recovered blank while closing the jaws.
        // Entering the width switch's band alone does not establish a grasp.
        if (settledGripSeconds == 0.0) blank.setPoseForNextTick(new spatialkit.Transform3(restoredBlank.translation().x,
          restoredBlank.translation().y,
          restoredBlank.translation().z,
          restoredBlank.rotation().x,
          restoredBlank.rotation().y,
          restoredBlank.rotation().z,
          restoredBlank.rotation().w));
        simulation.step();
        var recoverySnapshot = mission.robot.runtime.snapshot();
        var widthConfirmed = false;
        for (frame in recoverySnapshot.sensors.toArray()) if (frame.sensorId == "arm/tool/gripperA/gripped"
          && frame.values.length > 0 && frame.values.get(0) >= 0.5) widthConfirmed = true;
        var fingerContact = [false, false];
        for (contact in recoveredPhysics.robotContacts(mission.robot.runtime)) {
          var finger = recoveredFingers.indexOf(contact.linkIndex);
          if (contact.active && contact.otherKind == robotkit.runtime.RobotContactOtherKind.Object
            && contact.otherObject == blank.handle.rawValue && finger >= 0) fingerContact[finger] = true;
        }
        if (widthConfirmed && fingerContact[0] && fingerContact[1]
          && Math.abs(recoverySnapshot.dq.get(recoveredJaw)) < 0.005) settledGripSeconds += simulation.timestep;
        else settledGripSeconds = 0.0;
        gripRestored = settledGripSeconds >= 0.05;
        if (gripRestored) break;
      }
      check(gripRestored, "the recovered blank is supported by both settled physical jaws after operator support ends");
      check(processkit.session.SimulatedToolsSessionProvider.heldIds(simulation).indexOf("project:infeed/blank-0-0")
        >= 0,
        "both jaw contacts report the recovered dynamic blank as physically held");
      check(simulation.retryFailedStep(), "the recovered jaw and blank allow the failed carry to resume");
      for (_ in 0...8) {
        simulation.step();
        if (mission.failure == null) break;
      }
      check(mission.failure == null && mission.stepIndex > firstPick,
        "part-drop recovery preserves the held part and resumes the interrupted carry step");
      println('tending recovery: dropped-part regrasp passed at ${Present.of(simulation.activeSession()).simulationTime()} s');
      function cellSignal(name:String):Bool {
        var bus = simulation.signalBus();
        if (bus == null) return false;
        return switch bus.input("robotController", name) {
          case Digital(value):
            value;
          case _:
            false;
        };
      }
      function cncRequest(name:String):Bool {
        var bus = simulation.signalBus();
        if (bus == null) return false;
        return switch bus.input("mill/cncController", name) {
          case Digital(value):
            value;
          case _:
            false;
        };
      }
      var doorCommand = -1, doorWait = -1;
      for (index in 0...mission.mission.steps.length) {
        var step = mission.mission.steps[index];
        if (step.kind == "signal" && step.signal != null && step.signal.name == RobotInterfaceChannels.REQUEST_DOOR_OPEN
          && step.signal.value && doorCommand < 0) doorCommand = index;
        if (step.kind == "waitFor" && step.waitFor != null
          && step.waitFor.name == RobotInterfaceChannels.DOOR_OPEN && doorWait < 0) doorWait = index;
      }
      if (doorCommand < 0 || doorWait < 0) throw "Tending mission has no door-open handshake to fault-inject";
      var doorApproachTicks = 0;
      while (mission.stepIndex < doorCommand && mission.failure == null && doorApproachTicks < routeTickBudget) {
        simulation.step();
        doorApproachTicks++;
      }
      check(mission.stepIndex == doorCommand && mission.failure == null,
        'the first door-open command is ready for a blocked-switch fault '
        + '(failure=${mission.failure}, step=${mission.stepIndex}/$doorCommand, completed=${mission.completed}, '
        + 'ticks=$doorApproachTicks/$routeTickBudget, runner=${mission.runner.status()})');
      var cncRobotIndex = -1;
      var robotIds = simulation.simulatedRobotIds();
      for (index in 0...robotIds.length) if (robotIds[index].endsWith(":mill/cncController")) cncRobotIndex = index;
      var doorJoint = cnc.robot.robot.description().joints.indexOf("mill/door");
      if (cncRobotIndex < 0
        || doorJoint < 0) throw "Tending cell has no CNC door joint to hold against the open request";
      var physics = simulation.simulation;
      if (physics == null) throw "Tending door fault has no physical simulation to jam";
      var doorPart = cnc.robot.part("project:mill/doorRight");
      var doorFrame = AssemblyRobot.partPose(physics, doorPart);
      var doorCenterOffset = AssemblyRobot.rotate(doorFrame.rotation, doorPart.center);
      var stopHalf:Array<Float> = [0.003, 0.006, 0.025];
      var stopOffset = AssemblyRobot.rotate(doorFrame.rotation, [0.0125 + stopHalf[0] + 0.0002, 0.0, 0.0]);
      var stopCenter = [for (axis in 0...3) doorFrame.position[axis] + doorCenterOffset[axis] + stopOffset[axis]];
      var jammedSession = simulation.activeSession();
      if (jammedSession == null) throw "Tending door fault lost its simulation session";
      jammedSession.stop();
      // A fixed stop sits 0.2 mm beyond the closed door's right edge. The powered
      // cylinder must meet real contact and fail to reach the open limit switch.
      var doorStop = jammedSession.createObject(nativekit.sim.MotionType.Static,
        nativekit.sim.SimShape.box(stopHalf[0], stopHalf[1], stopHalf[2]),
        new spatialkit.Transform3(stopCenter[0],
        stopCenter[1],
        stopCenter[2],
        doorFrame.rotation[0],
        doorFrame.rotation[1],
        doorFrame.rotation[2],
        doorFrame.rotation[3]));
      for (_ in 0...800) {
        if (mission.failure != null) break;
        simulation.step();
      }
      check(mission.failure != null && mission.alarmCode == RobotCellAlarm.DoorJam,
        "a door that cannot reach its physical switch raises the stable door-jam alarm");
      jammedSession.stop();
      doorStop.dispose();
      var beforeDoorRetry = mission.completed;
      check(simulation.retryFailedStep(), "removing the door jam makes its timed-out request recoverable");
      simulation.step();
      simulation.step();
      check(cncRequest(RobotInterfaceChannels.FAULT_RESET),
        "the CNC receives one complete sampled image with the mission fault-reset pulse high");
      simulation.step();
      check(!cncRequest(RobotInterfaceChannels.FAULT_RESET),
        "the mission lowers fault reset after that controller image, independent of render frames");
      var doorRetryTicks = 0;
      while ((mission.failure != null || mission.stepIndex <= doorWait) && doorRetryTicks < 1000) {
        simulation.step();
        doorRetryTicks++;
      }
      var doorContacts:Array<String> = [];
      if (mission.failure != null
        || !cellSignal(RobotInterfaceChannels.DOOR_OPEN)) for (contact in physics.robotContacts(cnc.robot.runtime)) {
        if (!contact.active || contact.linkIndex != doorPart.linkIndex) continue;
        var other = "world";
        switch contact.otherKind {
          case robotkit.runtime.RobotContactOtherKind.Object:
            other = 'object ${contact.otherObject}';
            for (entry in simulation.simulatedObjects) if (entry.object.handle.rawValue
              == contact.otherObject) other = entry.id;
          case robotkit.runtime.RobotContactOtherKind.RobotLink:
            other = 'robot ${contact.otherRobot}/link ${contact.otherLink}';
            if (contact.otherRobot >= 0 && contact.otherRobot < simulation.simulatedLinks.length) {
              var links = simulation.simulatedLinks[contact.otherRobot];
              if (contact.otherLink >= 0 && contact.otherLink
                < links.length) other = simulation.simulatedIds[contact.otherRobot] + "/" + links[contact.otherLink];
            }
          case _:
            {}
        }
        doorContacts.push('$other (${contact.distance * 1000} mm)');
      }
      check(mission.failure == null && mission.stepIndex > doorWait
        && mission.completed > beforeDoorRetry && cellSignal(RobotInterfaceChannels.DOOR_OPEN),
        'door-jam recovery resets the PLC, opens the door and resumes its failed wait '
        + '(failure=${mission.failure}, alarm=${mission.alarmCode}, step=${mission.stepIndex}/$doorWait, '
        + 'completed=${mission.completed}/$beforeDoorRetry, open=${cellSignal(RobotInterfaceChannels.DOOR_OPEN)}, '
        + 'request=${cncRequest(RobotInterfaceChannels.REQUEST_DOOR_OPEN)}, '
        + 'faultReset=${cncRequest(RobotInterfaceChannels.FAULT_RESET)}, cncAlarm=${cnc.interfaceAlarm}, '
        + 'door=${cnc.robot.robot.snapshot().positions.get(doorJoint)}, '
        + 'doorContacts=${doorContacts.join("; ")}, '
        + 'runner=${mission.runner.status()}, ticks=$doorRetryTicks/1000)');
      check(cellSignal(RobotInterfaceChannels.DOOR_OPEN) && mission.failure == null,
        "the first physical door request reaches its open switch before injected cycle interlock");
      // Request a cycle with the door open. This exercises the CNC alarm-code outputs and
      // robot-side classification through the same one-tick cell wiring as a physical PLC.
      mission.robot.runtime.writeDigitalOutput(RobotInterfaceChannels.CYCLE_START, true);
      simulation.step();
      mission.robot.runtime.writeDigitalOutput(RobotInterfaceChannels.CYCLE_START, false);
      for (_ in 0...5) {
        if (mission.failure != null) break;
        simulation.step();
      }
      check(mission.failure != null && mission.alarmCode == RobotCellAlarm.CncAlarm,
        "a physical cycle interlock arrives as a coded CNC alarm at the robot mission");
      var beforeCycleRetry = mission.completed;
      check(simulation.retryFailedStep(), "clearing the invalid cycle request makes the failed step recoverable");
      for (_ in 0...20) {
        simulation.step();
        if (mission.failure == null) break;
      }
      check(mission.failure == null && mission.completed == beforeCycleRetry,
        "cycle-interlock recovery clears the PLC alarm and resumes the same mission step");
      println('tending recovery: physical door jam and CNC interlock passed at ${Present.of(simulation.activeSession()).simulationTime()} s');

      var clampCommand = -1, clampWait = -1;
      for (index in 0...mission.mission.steps.length) {
        var step = mission.mission.steps[index];
        if (step.kind == "signal" && step.signal != null && step.signal.name == RobotInterfaceChannels.REQUEST_CLAMP
          && step.signal.value && clampCommand < 0) clampCommand = index;
        if (step.kind == "waitFor" && step.waitFor != null && step.waitFor.name == RobotInterfaceChannels.CLAMPED) {
          clampWait = index;
          break;
        }
      }
      if (clampCommand < 0 || clampWait < 0) throw "Tending mission has no clamp handshake to fault-inject";
      var clampTicks = 0;
      while (mission.stepIndex < clampCommand && mission.failure == null && clampTicks < routeTickBudget) {
        simulation.step();
        clampTicks++;
      }
      var placementDiagnostic = "";
      var failedStep = mission.mission.steps[mission.stepIndex];
      if (mission.failure != null && failedStep.kind == "place") {
        var destination = failedStep.at;
        if (destination == null) throw "Failed placement has no destination";
        var channel = mission.handling.channelFor(failedStep);
        var liveSeat = mission.handling.liveConnectorFrame(destination);
        var authored = Present.of(mission.placement).worldPose(destination.occurrence);
        var goal = mission.handling.placeContact(destination, failedStep.yaw, channel);
        var tcp = mission.toolContact(channel);
        var relativeRotation = mission.handling.heldToolRotations.get(channel);
        var rotationImage:Array<Float> = relativeRotation == null ? [] : relativeRotation.toArray();
        placementDiagnostic = 'seat=${[liveSeat.x, liveSeat.y, liveSeat.z]}, '
          + 'authored=${[authored.x, authored.y, authored.z]}, goal=${goal.toArray()}, tcp=${tcp.toArray()}, '
          + 'graspRotation=$rotationImage, ' + 'q=${mission.robot.runtime.snapshot().q.toArray()}';
      }
      check(mission.stepIndex == clampCommand && mission.failure == null,
        'the physical blank reaches the first seated-clamp command '
        + '(failure=${mission.failure}, alarm=${mission.alarmCode}, step=${mission.stepIndex}/$clampCommand, '
        + 'completed=${mission.completed}, cncAlarm=${cnc.interfaceAlarm}, '
        + 'doorOpen=${cellSignal(RobotInterfaceChannels.DOOR_OPEN)}, '
        + 'doorClosed=${cellSignal(RobotInterfaceChannels.DOOR_CLOSED)}, '
        + 'requestCycle=${cncRequest(RobotInterfaceChannels.CYCLE_START)}, '
        + 'runner=${mission.runner.status()}, ticks=$clampTicks/$routeTickBudget, $placementDiagnostic)');
      check(cellSignal(RobotInterfaceChannels.PART_PRESENT),
        "the placed blank reaches the live vise's physical presence volume before fault removal");
      var seatedImages = [for (entry in simulation.capturePresentationSnapshot().environment) if (entry.id
        == "project:infeed/blank-0-0") entry];
      if (seatedImages.length != 1) throw "The first blank has no physical vise pose for clamp recovery";
      var seatedPose = new spatialkit.Transform3(seatedImages[0].position[0],
        seatedImages[0].position[1],
        seatedImages[0].position[2],
        seatedImages[0].rotation[0],
        seatedImages[0].rotation[1],
        seatedImages[0].rotation[2],
        seatedImages[0].rotation[3]);
      blank.setPoseForNextTick(new spatialkit.Transform3(3.0, 3.0, 3.0));
      for (_ in 0...30) {
        if (mission.failure != null) break;
        simulation.step();
      }
      check(mission.failure != null && mission.alarmCode == RobotCellAlarm.ClampWithoutPart,
        "a physical clamp request without a sensed blank raises the stable clamp alarm");
      blank.setPoseForNextTick(seatedPose);
      var beforeClampRetry = mission.completed;
      check(simulation.retryFailedStep(), "reseating the missing blank makes the clamp alarm recoverable");
      var clampRetryTicks = 0;
      while ((mission.failure != null || mission.stepIndex <= clampWait) && clampRetryTicks < 500) {
        simulation.step();
        clampRetryTicks++;
      }
      var retrySeat = mission.handling.partFrame("infeed/blank-0-0");
      var seatPlace = mission.mission.steps[clampCommand - 1].at;
      if (seatPlace == null) throw "Clamp recovery has no preceding placement station";
      var retryVise = mission.handling.liveConnectorFrame(seatPlace);
      check(mission.failure == null && mission.stepIndex > clampWait && mission.completed > beforeClampRetry,
        'clamp-alarm recovery reseats the same blank, clamps it and resumes the mission '
        + '(failure=${mission.failure}, alarm=${mission.alarmCode}, step=${mission.stepIndex}/$clampWait, '
        + 'completed=${mission.completed}/$beforeClampRetry, present=${cellSignal(RobotInterfaceChannels.PART_PRESENT)}, '
        + 'clamped=${cellSignal(RobotInterfaceChannels.CLAMPED)}, open=${cellSignal(RobotInterfaceChannels.UNCLAMPED)}, '
        + 'request=${cncRequest(RobotInterfaceChannels.REQUEST_CLAMP)}, cncAlarm=${cnc.interfaceAlarm}, '
        + 'q=${cnc.robot.runtime.snapshot().q.toArray()}, ticks=$clampRetryTicks/500, '
        + 'blank=${[retrySeat.x,retrySeat.y,retrySeat.z,retrySeat.qx,retrySeat.qy,retrySeat.qz,retrySeat.qw]}, '
        + 'seat=${[retryVise.x,retryVise.y,retryVise.z]}, original=${[seatedPose.x,seatedPose.y,seatedPose.z]})');
      // Start at the first seated-and-clamped blank; exclude earlier recovery fault injections.
      println('tending recovery: missing-part clamp passed at ${Present.of(simulation.activeSession()).simulationTime()} s');
      var productionStart = Present.of(simulation.activeSession()).simulationTime();
      for (evidence in carryEvidence) evidence.restart();
      var ticks = 0, spindleTicks = 0, observedStocks = 0, maxSimultaneousHeld = 0;
      var cellTicks = 0, cellSpindleTicks = 0;
      var fourthOutfeedTime = 0.0;
      // MT13 removed the presence heads. Measure physical occupancy independently of camera registration,
      // using the real pocket frames and the free workpiece collision bodies.
      var outfeedVolumes:Array<{pose:spatialkit.Transform3, half:Array<Float>}> = [];
      for (step in mission.mission.steps) {
        var at = step.at;
        if (step.kind != "place" || at == null || !at.occurrence.startsWith("outfeedTray/")) continue;
        var connector = mission.handling.connectorFrame(at), scale = mission.handling.metres;
        var seat = AssemblyFrames.compose(mission.handling.designFrame(at.occurrence), {
          x: connector.x * scale,
          y: connector.y * scale,
          z: connector.z * scale,
          qx: connector.qx,
          qy: connector.qy,
          qz: connector.qz,
          qw: connector.qw
        });
        var centre = AssemblyFrames.compose(seat, AssemblyFrames.translation(0, 0, BenchMill.STOCK_HEIGHT * scale / 2));
        outfeedVolumes.push({
          pose: new spatialkit.Transform3(centre.x, centre.y, centre.z, centre.qx, centre.qy, centre.qz, centre.qw),
          half: [
            BenchMill.STOCK_WIDTH * scale * 0.45,
            BenchMill.STOCK_DEPTH * scale * 0.45,
            BenchMill.STOCK_HEIGHT * scale * 0.45
          ]
        });
      }
      var workpieces = [
        for (row in 0...2) for (column in 0...3)
          mission.assemblyParts.get(ProjectSceneId.of('infeed/blank-$row-$column'))
      ];
      function physicalOutfeeds():Int {
        var count = 0;
        for (volume in outfeedVolumes) for (part in workpieces) if (part.overlapsVolume(volume.pose, volume.half)) {
          count++;
          break;
        }
        return count;
      }
      check(outfeedVolumes.length == 4 && physicalOutfeeds() == 0,
        "four independent physical outfeed regions start empty");
      // MT14 C1: at every cycle start the blank sits on the vise seat within 0.1 mm / 2 mrad, and both
      // jaws touch it: the moving jaw, and an opposing contact along the same normal on the fixed side.
      var seatChecks = 0;
      var jawJoints = [for (joint in cnc.robot.model.joints) if (joint.id == "mill/mill/vise/jaw") joint];
      if (jawJoints.length != 1) throw "Tending cell lost its vise jaw joint";
      var movingJaw = cnc.robot.model.links.indexOf(jawJoints[0].child);
      if (movingJaw < 0) throw "Tending cell lost its moving vise jaw link";
      var blankNames = [for (row in 0...2) for (column in 0...3) 'infeed/blank-$row-$column'];
      function checkSeatedAtCycleStart():Void {
        var seat = Present.of(mission).handling.liveConnectorFrame({
          occurrence: "mill/mill/vise/body",
          connector: "seat"
        });
        var nearest = "", offset = Math.POSITIVE_INFINITY;
        for (name in blankNames) {
          var frame = Present.of(mission).handling.partFrame(name);
          var distance = Math.sqrt(Math.pow(frame.x - seat.x, 2) + Math.pow(frame.y - seat.y,
            2) + Math.pow(frame.z - seat.z,
            2));
          if (distance < offset) {
            offset = distance;
            nearest = name;
          }
        }
        var placed = Present.of(mission).handling.partFrame(nearest);
        var dot = Math.abs(placed.qx * seat.qx + placed.qy * seat.qy + placed.qz * seat.qz + placed.qw * seat.qw);
        var tilt = 2 * Math.acos(Math.min(1.0, dot));
        var object = simulation.environmentObject("project:" + nearest);
        if (object == null) throw 'Seated blank $nearest has no physics object';
        var handle = object.handle.rawValue;
        var touching =
          [for (contact in Present.of(cnc).robot.runtime.contacts()) if (contact.active && contact.otherKind
          == robotkit.runtime.RobotContactOtherKind.Object && contact.otherObject == handle) contact];
        var moving = [for (contact in touching) if (contact.linkIndex == movingJaw) contact];
        var opposed = moving.length > 0 && [for (contact in touching) if (contact.linkIndex != movingJaw
          && Math.abs(contact.normal.dot(moving[0].normal)) > 0.9) contact].length > 0;
        seatChecks++;
        if (!(offset <= 1e-4 && tilt <= 2e-3)) for (evidence in carryEvidence) for (carry in evidence.carryLog)
          println('tending carry trace ${evidence.channel} ${carry.part}:\n  ' + carry.trace.join("\n  "));
        check(offset <= 1e-4 && tilt <= 2e-3,
          'cycle start $seatChecks: $nearest sits on the vise seat within 0.1 mm / 2 mrad (${offset * 1000} mm, ${tilt * 1000} mrad)');
        check(moving.length > 0 && opposed,
          'cycle start $seatChecks: both vise jaws touch $nearest (${moving.length} moving-jaw contacts, opposed=$opposed)');
        println('tending seat at cycle start $seatChecks: $nearest ${offset * 1000} mm, ${tilt * 1000} mrad, '
          + '${moving.length} moving-jaw / ${touching.length} vise contacts');
        if (std.process.Environment.variable("MATERIA_TEST_STOCK_TRACE") != null)
          println("tending seat frame: " + materia.project.CanonicalJson.write({
            occurrence: nearest,
            relative: AssemblyFrames.compose(AssemblyFrames.inverse(seat), placed)
          }));
      }
      var phaseStep = mission.stepIndex, phaseStart = productionStart;
      var exchangeOnly = scope == TendingCheck.Exchange;
      var lastCycleStart = 0.0, lastCycleTime = 0.0, wasCycleActive = false;
      var cycleTimes:Array<Float> = [];
      var normalDoorClosing = false, normalDoorCloses = 0, normalDoorCloseTicks = 0;
      var expectedRemoval = expectedBearingBlockRemoval();
      // Conservative collision paths can take longer than the former exchange
      // prototype. Bound this replay by its remaining authored step budgets.
      var productionDeadline = productionStart;
      for (index in mission.stepIndex...mission.mission.steps.length) {
        var step = mission.mission.steps[index];
        var timeout = step.timeoutSeconds;
        var condition = step.waitFor;
        productionDeadline += timeout != null ? timeout : condition != null ? condition.timeout : 1.0;
      }
      while (!mission.finished && Present.of(simulation.activeSession()).simulationTime() < productionDeadline) {
        try simulation.step() catch (error:Exception)
          throw 'Tending production step ${mission.stepIndex}/${mission.mission.steps.length}: $error';
        // Fail at the first observed C4 miss instead of machining the remaining
        // blanks before reporting the same unchanged carry bound.
        for (evidence in carryEvidence) {
          var slipFailure = evidence.slipFailure();
          if (slipFailure != null) {
            for (carry in evidence.carryLog) if (carry.slip >= GripperCarryEvidence.SLIP_LIMIT_METRES)
              println('tending carry trace ${carry.part}:\n  ' + carry.trace.join("\n  "));
            throw 'Tending production step ${mission.stepIndex}: $slipFailure';
          }
        }
        var heldNow = processkit.session.SimulatedToolsSessionProvider.heldIds(simulation).length;
        if (heldNow > maxSimultaneousHeld) maxSimultaneousHeld = heldNow;
        var signalBus = simulation.signalBus();
        // Keep observing after an interrupted close drops its coil: a PLC stop
        // must not hide a robot entry during an otherwise normal production close.
        var bridge = @:privateAccess cnc.interfaceBridge;
        var cabinet = bridge == null ? null : @:privateAccess bridge.lastOutputs;
        if (!normalDoorClosing && cabinet != null && cabinet.doorCoilB && !cabinet.doorClosed) {
          normalDoorClosing = true;
          normalDoorCloses++;
        }
        if (normalDoorClosing) {
          normalDoorCloseTicks++;
          check(!cnc.robotInZone,
            'normal door close $normalDoorCloses never admits the robot into the machine zone '
            + 'at step ${mission.stepIndex}, time ${Present.of(simulation.activeSession()).simulationTime()} s');
          if (cabinet != null && cabinet.doorClosed) normalDoorClosing = false;
        }
        if (mission.failure
          != null) throw 'Tending mission failed at step ${mission.stepIndex}/${mission.mission.steps.length} after '
          + '${Present.of(simulation.activeSession()).simulationTime()} s: ${mission.failure} '
          + '(CNC interface alarm ${cnc.interfaceAlarm}, robot zone ${cnc.robotInZone ? "occupied" : "clear"}, '
          + 'CNC failure ${cnc.failure})';
        if (mission.stepIndex != phaseStep) {
          var phase = mission.mission.steps[phaseStep];
          var seconds = Present.of(simulation.activeSession()).simulationTime() - phaseStart;
          if (seconds >= 1.0) println('tending phase $phaseStep: ${phase.kind}, '
            + '${phase.at == null ? "signals" : phase.at.occurrence}, $seconds s');
          phaseStep = mission.stepIndex;
          phaseStart = Present.of(simulation.activeSession()).simulationTime();
          var next = mission.mission.steps[mission.stepIndex];
          if (next.kind == "signal" && next.signal != null
            && next.signal.name == RobotInterfaceChannels.CYCLE_START && next.signal.value) checkSeatedAtCycleStart();
        }
        var machine:Null<Robot> = null;
        for (id in simulation.simulatedRobotIds()) if (id.endsWith(":mill/cncController")) machine =
          simulation.world.robot(id);
        if (machine == null) throw "Playable tending cell lost its CNC controller runtime";
        var spindle = machine.description().joints.indexOf("mill/mill/spindle-turn");
        if (spindle < 0) throw "Playable tending cell has no spindle encoder";
        var spindleRunning = Math.abs(machine.snapshot().velocities.get(spindle)) > 5.0 * 2 * Math.PI / 60.0;
        if (fourthOutfeedTime == 0.0) {
          cellTicks++;
          if (spindleRunning) cellSpindleTicks++;
          if (cnc.completedStocks.length == 4
            && heldNow == 0
            && physicalOutfeeds() == 4) fourthOutfeedTime = Present.of(simulation.activeSession()).simulationTime();
        }
        var cycleState = signalBus == null ? null : signalBus.input("robotController", RobotInterfaceChannels.IN_CYCLE);
        var cycleActive = cycleState != null && switch cycleState {
          case Digital(value):
            value;
          case _:
            false;
        };
        if (cycleActive && !wasCycleActive) lastCycleStart = Present.of(simulation.activeSession()).simulationTime();
        wasCycleActive = cycleActive;
        if (cycleActive) ticks++;
        if (cycleActive && spindleRunning) spindleTicks++;
        if (cnc.interfaceAlarm != RobotInterfaceAlarm.None) {
          var zones = [for (zone in @:privateAccess simulation.zoneMonitors) zone.intruders];
          var links = mission.robot.model.links;
          throw 'Tending CNC interface alarm ${cnc.interfaceAlarm} after ${Present.of(simulation.activeSession()).simulationTime()} s '
            + '(step ${mission.stepIndex} ${mission.mission.steps[mission.stepIndex].kind}, zone intruders $zones; '
            + 'robot links ${[for (index in 0...links.length) '$index=${links[index].id}'].join(" ")})';
        }
        var finished = cnc.completedStocks;
        while (observedStocks < finished.length) {
          var stock = finished[observedStocks++];
          check(Math.abs(stock.removedVolume - expectedRemoval) < expectedRemoval * 0.02,
            'tending blank ${stock.occurrence} removes the bearing-block volume within 2%, got ${stock.removedVolume * 1e9} mm³');
          check(stock.targetMass > 0 && stock.massError <= 0.02,
            'finished blank mass is within 2% of its CAD target (${stock.massError * 100}%)');
          check(stock.leftover + stock.gouge < expectedRemoval * 0.02,
            'finished blank agrees with the CAD cut shape: leftover ${stock.leftover * 1e9} mm³, gouge ${stock.gouge * 1e9} mm³');
          check(stock.rapidContacts == 0 && stock.collisions == 0,
            'finished blank ${stock.occurrence} has no cutter rapid contacts or collisions');
          var now = Present.of(simulation.activeSession()).simulationTime();
          if (lastCycleStart <= 0) throw 'CNC cycle start was not observed before finishing ${stock.occurrence}';
          lastCycleTime = now - lastCycleStart;
          cycleTimes.push(lastCycleTime);
          println('tending cut: blank $observedStocks, $lastCycleTime s, ${stock.removedVolume * 1e9} mm³ removed, '
            + '${stock.leftover * 1e9} mm³ leftover, ${stock.gouge * 1e9} mm³ gouge');
          StockCutEvidence.finished(cnc, observedStocks - 1);
          var depth = StockCutEvidence.finishedDepth(cnc, observedStocks - 1);
          println('tending physical gouge: blank $observedStocks, ${depth.maximumDepth * 1000} mm maximum depth');
          check(depth.maximumDepth <= GougeDepthEvidence.MAXIMUM_DEPTH,
            'tending blank ${stock.occurrence} maximum gouge depth ${depth.maximumDepth * 1000} mm <= 0.01 mm against CAD');
        }
        if (exchangeOnly && observedStocks == 2) {
          check(maxSimultaneousHeld == 2, "The focused exchange physically retains both workpieces");
          println('tending exchange: two cuts, ${Present.of(simulation.activeSession()).simulationTime() - productionStart} s, '
            + 'whole-cell spindle use ${100.0 * cellSpindleTicks / cellTicks}%');
          simulation.dispose();
          session.dispose();
          return;
        }
      }
      // Successful replayed requests also increment the cumulative counter.
      check(mission.finished
        && mission.stepIndex == mission.mission.steps.length - 1 && mission.completed >= mission.mission.steps.length,
        'the unattended tending mission finishes every declared step (${mission.completed}/${mission.mission.steps.length}, '
        + '${mission.statusLabel(true)}, time=${Present.of(simulation.activeSession()).simulationTime()}, deadline=$productionDeadline)');
      check(cnc.completedStocks.length == 4,
        'four loose infeed blanks are machined and reported, got ${cnc.completedStocks.length}');
      check(cnc.interfaceAlarm == RobotInterfaceAlarm.None && CncSessionProvider.failure(simulation) == null,
        'four tending cycles finish without an interlock or CNC alarm');
      var outfeedCount = physicalOutfeeds();
      check(outfeedCount == 4, 'four finished blanks occupy their physical outfeed seats, got $outfeedCount');
      check(maxSimultaneousHeld == 2,
        'the MT12 exchange retains both independently gripped workpieces, max $maxSimultaneousHeld');
      check(cycleTimes.length == 4 && lastCycleTime > 0 && ticks > 0 && spindleTicks > 0,
        'the tending run reports all four CNC cycle intervals and spindle time');
      check(fourthOutfeedTime > productionStart
        && fourthOutfeedTime <= Present.of(simulation.activeSession()).simulationTime(),
        "whole-cell measurement ends at the fourth physical outfeed with every physical gripper empty");
      var productionSeconds = fourthOutfeedTime - productionStart;
      println('tending door closes: $normalDoorCloses closes, $normalDoorCloseTicks ticks with no robot-zone entry');
      var spindleUse = spindleTicks / ticks;
      var cellSpindleUse = cellSpindleTicks / cellTicks;
      check(Math.abs(cnc.spindleUtilization - spindleUse) < 0.01,
        'CNC-panel spindle utilization agrees with encoder sampling, got ${cnc.spindleUtilization * 100}% vs ${spindleUse * 100}%');
      var measuredUse = cnc.spindleUtilization;
      for (_ in 0...20) simulation.step();
      check(Math.abs(cnc.spindleUtilization - measuredUse) < 1e-12,
        "spindle utilization holds its completed-cycle measurement while the cell is idle");
      // MT14 C6: the 75% target is cutting utilisation, the CNC's in-cycle time over the whole cell window.
      // Spindle-on use also counts run-up and coast-down, so it is reported but not the target.
      var cuttingSeconds = 0.0;
      for (seconds in cycleTimes) cuttingSeconds += seconds;
      var cuttingUse = cuttingSeconds / productionSeconds;
      println('tending production: ${cnc.completedStocks.length} blanks, first clamp to fourth outfeed '
        + '${productionSeconds} s, cutting utilisation ${Math.round(cuttingUse * 1000) / 10}%, '
        + 'spindle-on use ${Math.round(cellSpindleUse * 1000) / 10}%, '
        + 'spindle active within cuts ${Math.round(cnc.spindleUtilization * 1000) / 10}%, cycle intervals ${cycleTimes.join(", ")} s');
      for (line in cameraEvidence.log) println('tending camera: $line');
      for (evidence in carryEvidence) {
        check(evidence.carries >= 2 && evidence.transportTicks > 0,
          'gripper ${evidence.channel} carries parts during production (${evidence.carries} carries)');
        check(!evidence.attached, 'gripper ${evidence.channel} holds its parts as free bodies, never attached');
        check(evidence.padGapTicks == 0 && evidence.minPadForce > 0,
          'both pads of ${evidence.channel} press every carried part throughout transport '
          + '(${evidence.padGapTicks} gap ticks, least pad force ${evidence.minPadForce} N)');
        println('tending gripper ${evidence.channel} carries: ' + [
          for (carry in evidence.carryLog)
            '${carry.part} ${carry.slip * 1000} mm (${carry.translation * 1000} mm, ${carry.rotation * 1000} mrad) at step ${carry.step} ${mission.mission.steps[carry.step < 0 ? 0 : carry.step].kind}'
        ].join("; "));
        for (carry in evidence.carryLog) if (carry.slip >= GripperCarryEvidence.SLIP_LIMIT_METRES)
          println('tending carry trace ${carry.part}:\n  ' + carry.trace.join("\n  "));
        check(evidence.slipFailure() == null,
          'parts carried by ${evidence.channel} slip ${evidence.worstSlip * 1000} mm against the tool during transport');
        println('tending gripper ${evidence.channel}: ${evidence.carries} carries, ${evidence.transportTicks} transport ticks, '
          + 'least pad force ${evidence.minPadForce} N, slip ${evidence.worstSlip * 1000} mm');
      }
      check(cameraEvidence.calibrations == 1 && cameraEvidence.extrinsicOffset < 0.0005
        && cameraEvidence.extrinsicTurn < 0.0035,
        'the wrist camera calibrates within 0.5 mm and 0.2 degrees of its CAD mount '
        + '(${cameraEvidence.extrinsicOffset * 1000} mm, ${cameraEvidence.extrinsicTurn} rad)');
      check(cameraEvidence.registrations >= 8 && cameraEvidence.worstTargetPosition < 0.001
        && cameraEvidence.worstTargetTurn < 0.0087,
        'every tray the camera registers is within 1 mm and 0.5 degrees of where it is '
        + '(${cameraEvidence.registrations} registered, worst ${cameraEvidence.worstTargetPosition * 1000} mm, '
        + '${cameraEvidence.worstTargetTurn} rad)');
      check(cameraEvidence.measurements >= 4 && cameraEvidence.worstPosition < 0.0005
        && cameraEvidence.worstTurn < 0.0175,
        'every blank the camera measures is within 0.5 mm and 1 degree of where it is '
        + '(${cameraEvidence.measurements} measured, worst ${cameraEvidence.worstPosition * 1000} mm, '
        + '${cameraEvidence.worstTurn} rad)');
      check(cuttingUse >= 0.75, 'MT12 needs at least 75% cutting utilisation, got ${cuttingUse * 100}%');
      check(productionSeconds <= TENDING_FOURTH_OUTFEED_SECONDS * 1.05,
        'four parts reach the outfeed within 5% of the measured ${TENDING_FOURTH_OUTFEED_SECONDS} s, took $productionSeconds s');
      check(normalDoorCloses == 5 && normalDoorCloseTicks > 0 && !normalDoorClosing,
        'all five normal door closes, including the final empty-machine close, keep the robot outside the zone '
        + '($normalDoorCloses closes, $normalDoorCloseTicks ticks)');
    } catch (error:Exception) {
      var cleanupError:Null<String> = null;
      try simulation.dispose() catch (disposeError:Exception) cleanupError = '$disposeError';
      try session.dispose() catch (disposeError:Exception) {
        var sessionError = '$disposeError';
        cleanupError = cleanupError == null ? sessionError : cleanupError + "; " + sessionError;
      }
      if (cleanupError != null) throw '$error (cleanup also failed: $cleanupError)';
      throw error;
    }
    simulation.dispose();
    session.dispose();
  }

  /** Nominal material removed by the checked bearing-block toolpath, in cubic metres. */
  static function expectedBearingBlockRemoval():Float return (Math.PI
    * (121 * 7 + 2 * 25 * 5) + (144 - (4 - Math.PI) * 12.25) * 3) / 1e9;
}

/** How much of the physical tending check runs: the whole production, or a focused part of it. */
enum TendingCheck {
  /** Startup, fault recovery and the four-part production with its acceptance numbers. */
  Production;
  /** The certified routes only, without physics. */
  Route;
  /** The same physical startup route using the editor's paced simulation ticks. */
  RealtimeRoute;
  /** Separately measure generator loading, physics construction, ticks and presentation. */
  Performance;
  /** The playable cell builds and its handling orientations hold. */
  Reach;
  /** Seating a blank in the vise. */
  Vise;
  /** Production up to the first two-part exchange. */
  Exchange;
  /** The full production with both trays set down off the certified layout, found by the wrist camera. */
  OffsetTrays;
}
