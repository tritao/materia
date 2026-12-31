package app;

import BenchMill;
import BenchMillPreview;
import RobotKitRuntime;
import TendingControllers;
import app.Present;
import app.ProjectSourceTestSupport.check;
import app.ProjectSourceTestSupport.checkJawOccurrencePoses;
import app.ProjectSourceTestSupport.heldSnapshot;
import app.ProjectSourceTestSupport.requiredAssemblyDefinition;
import app.ProjectSourceTestSupport.singleHandlingChannel;
import app.project.ProjectDocumentSession;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.robot.RobotScene;
import materia.cnc.controller.RobotCellAlarm;
import materia.cnc.controller.RobotInterfaceAlarm;
import materia.cnc.controller.RobotInterfaceChannels;
import materia.cnc.controller.RobotInterfaceClient;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.fluid.pneumatic.AirSupply;
import materia.machine.robotics.ArmGripperTool;
import materia.machine.robotics.DualArmGripperTool;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.machine.testing.RobotArmFixture;
import materia.machine.ui.ProcessJobDecoder;
import materia.process.session.AssemblyRobot;
import materia.process.session.CellSignals;
import materia.process.session.MissionAlarmClassifier;
import materia.process.session.MissionHandling;
import materia.process.session.MissionPlayer;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.SceneObjectData;
import materia.robot.core.Robot;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Joint;
import materia.robot.simulation.Simulation;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.motion.CncProgramPlayer;
import materia.toolpath.motion.CncSessionProvider;
import std.Int64;

@:access(materia.process.session.MissionPlayer)
@:access(materia.process.session.MissionHandling)
@:access(materia.process.session.MissionWelding)
@:access(materia.motion.robot.ManipulatorMotion)
@:access(materia.motion.robot.PlanExecutor)
@:access(materia.process.WeldingPlanRunner)
@:access(materia.machine.sim.ui.ApplicationSimulation) @:access(materia.machine.sim.runtime.SimulationRuntime)
@:access(materia.robot.control.CellSignalBus)
@:access(materia.process.session.CellSignals)
@:access(materia.robot.runtime.RuntimeRobotAdapter)
@:access(materia.toolpath.motion.ToolpathPlayer)
@:access(materia.toolpath.motion.CncProgramPlayer)
/** Controller wiring, parallel gripper, and CNC robot-interface tests for the machine-tending cell. */
class MachineTendingInterfaceTests {
  public static function checkTendingAlarmClassification():Void {
    function timeoutAlarm(alarm:Null<RobotCellAlarm>):RobotCellAlarm {
      final condition:materia.project.SceneArtifact.SceneArtifactMissionWait = {
        name: "cnc.door_open",
        value: true,
        timeout: 0.1
      };
      if (alarm != null) condition.alarm = alarm;
      return MissionAlarmClassifier.classify({kind: "waitFor", waitFor: condition}, false, false);
    }
    final pick:SceneArtifactMissionStep = {kind: "pick"};
    final place:SceneArtifactMissionStep = {kind: "place"};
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
    final clamp = RobotInterfaceClient.clamp();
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
  public static function checkTendingControllers(_root:String):Void {
    final generated = MachineTendingSceneFixture.loadControllers();
    check(generated.controllers != null
      && generated.controllers.length == 2 && generated.signals != null && generated.signals.length
      == RobotInterfaceChannels.cncOutputs().length + RobotInterfaceChannels.robotRequests().length,
      "tending cell exports two wired controllers and all robot-interface signals");
    final wires = generated.signals;
    if (wires == null) throw "Tending cell lost its signal wires";
    final robotSignals = [for (wire in wires) if (wire.from.controller == "robotController") wire];
    check(robotSignals.length == RobotInterfaceChannels.robotRequests().length,
      "the robot cabinet owns every robot request output");
    final first = robotSignals[0];
    var output = false;
    var published = false;
    var now = 0.0;
    var publishedSequence = Int64.ofInt(0);
    final bus = CellSignals(wires, () -> now,
      (controller, channel) -> materia.motion.event.EventValue.Digital(channel == first.name && output),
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
    final initial = bus.input(first.to.controller, first.name);
    check(initial != null && switch initial {
      case Digital(on):
        !on;
      case _:
        false;
    }, "the receiving controller starts with the output low");
    output = true;
    final sameTick = bus.input(first.to.controller, first.name);
    check(sameTick != null && switch sameTick {
      case Digital(on):
        !on;
      case _:
        false;
    }, "an output change is not visible in its own controller tick");
    now = 0.01;
    bus.feed();
    final nextTick = bus.input(first.to.controller, first.name);
    check(nextTick != null && switch nextTick {
      case Digital(on):
        on;
      case _:
        false;
    }
      && published, "the wired digital output reaches the next controller tick and its sensor");
    bus.reset();
    final resetInput = bus.input(first.to.controller, first.name);
    check(resetInput == null, "Reset clears the wired input before the next sample");
    bus.feed();
    final alarmBit = RobotInterfaceChannels.alarmCodeBits()[0];
    final alarmWire = [for (wire in wires) if (wire.name == alarmBit) wire];
    check(alarmWire.length == 1, "the CNC alarm code has a declared cell output");
    var alarmOutput = false;
    final alarmBus = CellSignals(wires,
      () -> now,
      (controller, channel) -> materia.motion.event.EventValue.Digital(channel == alarmBit && alarmOutput),
      (_controller, _channel, _on, _sequence, _stamp) -> {});
    alarmBus.feed();
    alarmOutput = true;
    final alarmSameTick = alarmBus.input(alarmWire[0].to.controller, alarmBit);
    check(alarmSameTick != null && switch alarmSameTick {
      case Digital(on):
        !on;
      case _:
        false;
    }, "the PLC alarm code remains behind the same controller tick boundary");
    now += 0.01;
    alarmBus.feed();
    final alarmNextTick = alarmBus.input(alarmWire[0].to.controller, alarmBit);
    check(alarmNextTick != null && switch alarmNextTick {
      case Digital(on):
        on;
      case _:
        false;
    }, "the declared alarm-code wire publishes its digital input on the next signal image");
    var writtenController:Null<String> = null;
    var writtenName:Null<String> = null;
    var writtenValue = false;
    final writerBus = CellSignals(wires, () -> now,
      (_controller, _channel) -> materia.motion.event.EventValue.Digital(false),
      (_controller, _channel, _on, _sequence, _stamp) -> {}, (controller, channel, on) -> {
        writtenController = controller;
        writtenName = channel;
        writtenValue = switch on {
          case Digital(value): value;
          case _: false;
        };
      });
    final writeRobotOutput = writerBus.outputFor(first.from.controller);
    writeRobotOutput(first.name, true);
    check(writtenController == first.from.controller && writtenName == first.name && writtenValue,
      "a mission's typed output callback writes through its owning controller");
    var crossControllerWriteRejected = false;
    try writerBus.writeControllerSignal(first.to.controller, first.name,
      true) catch (_:Exception) crossControllerWriteRejected = true;
    check(crossControllerWriteRejected, "a robot mission cannot write an output owned by the CNC cabinet");
    // This scenario isolates cabinet outputs, physical valves and belt refresh when no CNC player
    // owns the spindle; the full physical cut is covered by checkTendingRobotInterface.
    ProcessJobDecoder.setCncJob(generated, null);
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      simulation.dispose();
      session.dispose();
    }
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "tending cell builds two runtimes: " + simulation.error);
    final ids = simulation.simulatedRobotIds();
    check(ids.length == 2, "tending cell has two simulated robots");
    final joints = Map<String, String>();
    for (id in ids) {
      final robot = simulation.world.robot(id);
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
    final arm = simulation.world.robot("assembly:tending-controllers:robotController");
    if (arm == null) throw "Tending cell has no robot controller runtime";
    final physical = @:privateAccess simulation.simulation;
    if (physical == null) throw "Tending cell has no physical simulation";
    final runtimes = @:privateAccess physical.robots;
    final armRuntime = runtimes[ids.indexOf(arm.id())];
    function sensed(snapshot:materia.robot.runtime.RobotSnapshot, id:String):Float {
      for (frame in snapshot.sensors.toArray()) {
        if (frame.sensorId == id
          && frame.values.length > 0) {
          return frame.values.get(0);
        }
      }
      return -1.0;
    }
    final grippers:Array<{name:String, channel:String, jawIndex:Int, sensor:String, valve:String}> = [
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
    for (gripper in grippers) {
      if (gripper.jawIndex
        < 0) {
        throw 'Tending arm has no physical gripper ${gripper.name} jaw joint';
      }
    }
    final initialJawPositions = [for (gripper in grippers) armRuntime.snapshot().q.get(gripper.jawIndex)];
    for (index in 0...grippers.length) {
      final gripper = grippers[index];
      final other = grippers[1 - index];
      final jawStart = initialJawPositions[index];
      final otherStart = initialJawPositions[1 - index];
      armRuntime.writeDigitalOutput(gripper.channel, true);
      var closedEmpty = false;
      var closeCoilOff = false;
      var otherStayedOpen = false;
      for (_ in 0...100) {
        simulation.step();
        final snapshot = armRuntime.snapshot();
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
      var reopened = false;
      var openCoilOff = false;
      for (_ in 0...100) {
        simulation.step();
        final snapshot = armRuntime.snapshot();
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
    final target = simulation.world.robot("assembly:tending-controllers:" + first.to.controller);
    if (target == null) throw "Tending signal has no target runtime";
    final frames = target.snapshot().sensors;
    var received = false;
    for (index in 0...frames.length) {
      final frame = frames.get(index);
      if (frame.sensorId == first.name && frame.values.length == 1 && frame.values.get(0) == 0.0) received = true;
    }
    check(received, "the other controller receives a digital sensor frame on the shared tick");
    final source = simulation.world.robot("assembly:tending-controllers:" + first.from.controller);
    final signals = simulation.signalBus();
    if (source == null || signals == null) throw "Tending signal has no source runtime or bus";
    // Plans anchor to commanded state; servo tracking samples are observations.
    final pose = source.snapshot().setpointPositions.toArray();
    final zero = [for (_ in pose) 0.0];
    final hold = TrajectorySegment(Int64.ofInt(0), Int64.ofInt(200000000),
      [for (position in pose) [position, 0.0]]);
    final outputEvent = ProcessTimedEvent(Int64.ofInt(10000000), first.name, ProcessEventValue.Digital(true));
    source.submit(materia.robot.core.RobotCommand.ExecutionPlan(ExecutionPlanSubmission(Int64.ofInt(1801),
      Int64.ofInt(simulation.appliedRevision), Int64.ofInt(0),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE
      | RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_EVENTS, {position: pose, velocity: zero, acceleration: zero},
      [hold], {
        endsAtRest: true,
        events: [outputEvent]
      })));
    var fired = false;
    for (_ in 0...100) {
      simulation.step();
      if (switch signals.readOutput(first.from.controller, first.name) {
        case Digital(on): on;
        case _: false;
      }) {
        fired = true;
        final input = signals.input(first.to.controller, first.name);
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
    final nextInput = signals.input(first.to.controller, first.name);
    check(nextInput != null && switch nextInput {
      case Digital(on):
        on;
      case _:
        false;
    }, "the real runtime output crosses the cabinet bus on the following tick");
    var high = false;
    final nextFrames = target.snapshot().sensors;
    for (index in 0...nextFrames.length) {
      final frame = nextFrames.get(index);
      if (frame.sensorId == first.name && frame.values.length == 1 && frame.values.get(0) == 1.0) high = true;
    }
    check(high, "the receiving runtime publishes the real high digital input");
    check(CncSessionProvider.player(simulation) == null, "the controller-only cell has no CNC job player");
    simulation.capturePresentationSnapshot();
    final beltUpdates = simulation.beltDisplayUpdates();
    final spindleChannels = materia.toolpath.motion.ToolpathChannels("mill/mill");
    for (name in [spindleChannels.spindleDirection, spindleChannels.spindleSpeed]) {
      check([for (channel in target.description().channels) if (channel.id == name) channel].length == 1,
        "the mill controller owns spindle output " + name);
    }
    // Spindle speed is a cabinet process output, independently owned from
    // joint motion. Exercise it without inventing a full-axis hold plan.
    final spindleRuntime = runtimes[ids.indexOf(target.id())];
    spindleRuntime.writeOutput(spindleChannels.spindleDirection, ProcessEventValue.Analog(1.0));
    spindleRuntime.writeOutput(spindleChannels.spindleSpeed, ProcessEventValue.Analog(1000.0));
    final spindleIndex = target.description().joints.indexOf("mill/mill/spindle-motor-turn");
    if (spindleIndex < 0) throw "Cell has no spindle motor joint";
    final spindleStart = target.snapshot().positions.get(spindleIndex);
    for (_ in 0...100) simulation.step();
    simulation.capturePresentationSnapshot();
    check(Math.abs(target.snapshot().positions.get(spindleIndex) - spindleStart) > 0.1,
      "cell spindle outputs rotate its physical motor without a CNC player");
    check(simulation.beltDisplayUpdates() > beltUpdates,
      "cell spindle belt animates on its owning controller without a CNC job");
    final spindleSpeed = Math.abs(target.snapshot().velocities.get(spindleIndex));
    check(spindleSpeed > 1.0, "the spindle is rotating before emergency stop");
    target.stop(materia.robot.core.StopMode.Emergency);
    simulation.step();
    check(Math.abs(target.snapshot().velocities.get(spindleIndex)) > 0.9 * spindleSpeed,
      "an emergency-stopped spindle coasts instead of applying full braking torque");
    println('tending controllers: ${ids.length} robots, ${[for (_ in joints.keys()) _].length} disjoint joints');
  }

  /** A physical pneumatic gripper carries a dynamic blank between the robot-arm cell's pads. */
  public static function checkParallelGripperMission(_root:String):Void {
    final arm = RobotArmFixture(true, ArmGripperTool(32, 60, 60, 16));
    if (arm.tool == null) throw "Physical-gripper fixture has no end effector";
    final cell = MachineAssembly();
    cell.include("arm", arm);
    cell.addComponent("airSupply", AirSupply(), AssemblyFrames.translation(3000, 3000, 0));
    cell.connectPorts("gripper-air", "airSupply", "air", "arm", "compressedAir");
    final artifact = AssemblyPreview.scene(cell, "mt8-parallel-gripper");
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
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(SceneArtifact.encode(artifact));
    final blanks = [for (object in generated.objects) if (object.id == "project:arm/workpiece") object];
    if (blanks.length != 1) throw "Physical-gripper fixture needs one generated blank";
    blanks[0].dynamicBody = true;
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      simulation.dispose();
      session.dispose();
    }
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "physical-gripper fixture builds: " + simulation.error);
    final mission = materia.process.session.MissionSessionProvider.player(simulation);
    final blank = simulation.environmentObject("project:arm/workpiece");
    if (mission == null || blank == null) throw "Physical-gripper mission lost its player or dynamic blank";
    final handlingChannel = singleHandlingChannel(mission);
    final toolKinematics = mission.handling.kinematics.get(handlingChannel);
    if (toolKinematics == null) throw "Physical-gripper mission has no tool kinematics";
    var jawIndex = -1;
    for (index in 0...mission.robot.model.joints.length) {
      if (mission.robot.model.joints[index].id
        == "arm/tool/gripper/jaw-left-slide") {
        jawIndex = index;
      }
    }
    if (jawIndex < 0) throw "Physical-gripper mission has no driven jaw joint";
    final armJointIndices = [for (index in 0...mission.robot.model.joints.length)
      if (mission.robot.model.joints[index].id.startsWith("arm/j")) index];
    if (armJointIndices.length != 6) throw "Physical-gripper fixture needs all six arm joints";
    check(blank.motion == materia.sim.MotionType.Dynamic,
      "the workpiece remains a dynamic body throughout physical handling");
    final workpiece = blank;
    var gripStart:Null<materia.spatial.Transform3> = null;
    var carryStart:Null<materia.spatial.Transform3> = null;
    final fingerLinks = [
      mission.robot.part("project:arm/tool/gripper/fingerLeft").linkIndex,
      mission.robot.part("project:arm/tool/gripper/fingerRight").linkIndex
    ];
    final blankCorners = [for (x in [-0.03,
      0.03]) for (y in [-0.03, 0.03]) for (z in [-0.025, 0.025]) materia.spatial.Vec3(x,
      y,
      z)];
    // Bound seating while the support toes take the blank's load off the table. Start the
    // transport measurement at the stopped end of the planned pickup lift, before the arm
    // accelerates into its carry motion.
    final freeCarryCenterZ =
      (RobotArmFixture.TABLE_TOP + RobotArmFixture.PAD_HEIGHT + RobotArmFixture.WORKPIECE_HEIGHT) / 1000.0;
    var worstSlip = 0.0;
    var carrySlip = 0.0;
    var carryTranslationSlip = 0.0;
    var carryRotationSlip = 0.0;
    var worstPickupSeatSlip = 0.0;
    var carryPickupSeatSlip = 0.0;
    var peakArmTorque = 0.0;
    var carryPeakTime = 0.0;
    var carryPeakZ = 0.0;
    var carryLeftContacts = 0;
    var carryRightContacts = 0;
    var carryContactGapSteps = 0;
    var carryOtherContacts:Array<String> = [];
    var carryStartTool:Null<materia.spatial.Transform3> = null;
    var carryActive = false;
    var stableGripSeconds = 0.0;
    var carryMotionObserved = false;
    var measuredCarryMotionObserved = false;
    var lastSimulationTime = Present.of(simulation.activeSession()).simulationTime();
    var observedFingerContact = false;
    var remainedFreeDynamicBody = true;
    final requiredSteps = 50 * 4;
    while (mission.completed < requiredSteps && Present.of(simulation.activeSession()).simulationTime() < 1500) {
      simulation.step();
      final simulationTime = Present.of(simulation.activeSession()).simulationTime();
      final elapsed = simulationTime - lastSimulationTime;
      lastSimulationTime = simulationTime;
      final runtimeSnapshot = mission.robot.runtime.snapshot();
      if (mission.failure != null) {
        final state = runtimeSnapshot;
        var gripSignal = -1.0;
        var emptySignal = -1.0;
        for (frame in state.sensors.toArray()) {
          if (frame.values.length == 0) continue;
          if (frame.sensorId == "arm/tool/gripper/gripped") gripSignal = frame.values.get(0);
          if (frame.sensorId == "arm/tool/gripper/jaw-closed-empty") emptySignal = frame.values.get(0);
        }
        final failedPartPose = mission.simulation.objectPose(workpiece);
        throw 'Parallel-gripper mission failed after ${mission.completed} of $requiredSteps steps: ${mission.failure}; '
          + 't=${Present.of(simulation.activeSession()).simulationTime()} q=${state.q.toArray()} '
          + 'gripped=$gripSignal empty=$emptySignal slip=$worstSlip '
          + 'fingerContact=$observedFingerContact peakArmTorque=$peakArmTorque N m '
          + 'part=(${failedPartPose.x},${failedPartPose.y},${failedPartPose.z})';
      }
      var grippedSignal = -1.0;
      for (frame in runtimeSnapshot.sensors.toArray()) {
        if (frame.sensorId == "arm/tool/gripper/gripped"
          && frame.values.length > 0) {
          grippedSignal = frame.values.get(0);
        }
      }
      final closeCoil = mission.robot.runtime.channelValue("arm/tool/gripper/body.close");
      final closeCommand = switch closeCoil {
        case Digital(value):
          value;
        case _:
          false;
      };
      final settledJaw = Math.abs(runtimeSnapshot.dq.get(jawIndex)) < 0.005;
      if (grippedSignal > 0.5 && closeCommand && settledJaw) stableGripSeconds += elapsed;
      else stableGripSeconds = 0.0;
      if (grippedSignal > 0.5 && closeCommand && stableGripSeconds >= 0.05) {
        carryActive = true;
        remainedFreeDynamicBody = remainedFreeDynamicBody
          && mission.simulation.objectCarrier(workpiece).rawValue == 0;
        final link = mission.simulation.linkPose(mission.robotIndex, toolKinematics.link);
        final toolTip = toolKinematics.tip;
        final world_T_link = materia.spatial.Transform3.from(materia.spatial.Vec3.fromArray(link.position),
          materia.spatial.Quat.fromArray(link.rotation));
        final link_T_tcp = materia.spatial.Transform3.from(materia.spatial.Vec3(toolTip.x, toolTip.y, toolTip.z),
          materia.spatial.Quat(toolTip.qx, toolTip.qy, toolTip.qz, toolTip.qw));
        final tcp = world_T_link.compose(link_T_tcp);
        final objectPose = mission.simulation.objectPose(workpiece);
        final world_T_object = materia.spatial.Transform3.from(materia.spatial.Vec3(objectPose.x, objectPose.y,
          objectPose.z),
          materia.spatial.Quat(objectPose.qx, objectPose.qy, objectPose.qz, objectPose.qw));
        final relative = tcp.inverse().compose(world_T_object);
        if (gripStart == null) gripStart = relative;
        if (objectPose.z > freeCarryCenterZ && carryStart == null) {
          final initial = gripStart;
          if (initial != null) {
            for (corner in blankCorners) {
              final seatSlip = relative.transformPointVec(corner).sub(initial.transformPointVec(corner)).norm();
              carryPickupSeatSlip = Math.max(carryPickupSeatSlip, seatSlip);
            }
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
          final start = carryStart;
          final toolStart = carryStartTool;
          if (toolStart != null && (tcp.translation().sub(toolStart.translation()).norm() > 0.001
            || tcp.rotation().angularDistance(toolStart.rotation()) > 0.001)) {
            carryMotionObserved = true;
          }
          measuredCarryMotionObserved = measuredCarryMotionObserved || carryMotionObserved;
          final translationDelta = relative.translation().sub(start.translation());
          final translationSlip = translationDelta.norm();
          final rotationSlip = relative.rotation().angularDistance(start.rotation());
          carryTranslationSlip = Math.max(carryTranslationSlip, translationSlip);
          carryRotationSlip = Math.max(carryRotationSlip, rotationSlip);
          if (start != null) {
            for (corner in blankCorners) {
              final slip = relative.transformPointVec(corner).sub(start.transformPointVec(corner)).norm();
              if (slip > carrySlip) {
                carryPeakTime = simulationTime;
                carryPeakZ = objectPose.z;
              }
              carrySlip = Math.max(carrySlip, slip);
              worstSlip = Math.max(worstSlip, slip);
            }
          }
        }
        for (jointIndex in armJointIndices) {
          peakArmTorque = Math.max(peakArmTorque,
            Math.abs(runtimeSnapshot.effort.get(jointIndex)));
        }
        var leftContactThisStep = false;
        var rightContactThisStep = false;
        for (contact in mission.simulation.robotContacts(mission.robot.runtime)) {
          final fingerIndex = fingerLinks.indexOf(contact.linkIndex);
          if (contact.active && contact.otherKind == materia.robot.runtime.RobotContactOtherKind.Object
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
            final otherLink = contact.otherLink >= 0 && contact.otherLink < mission.robot.model.links.length
              ? mission.robot.model.links[contact.otherLink].id : 'link-${contact.otherLink}';
            final extra = '${contact.otherKind}:${contact.otherObject}/$otherLink@${contact.distance}';
            if (carryOtherContacts.length < 8
              && !carryOtherContacts.contains(extra)) {
              carryOtherContacts.push(extra);
            }
          }
        }
        if (objectPose.z > freeCarryCenterZ
          && (!leftContactThisStep || !rightContactThisStep)) {
          carryContactGapSteps++;
        }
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
    workpiece.setPoseForNextTick(materia.spatial.Transform3(3.0, 3.0, 1.0));
    final missDeadline = Present.of(simulation.activeSession()).simulationTime() + 120;
    while (mission.failure == null
      && Present.of(simulation.activeSession()).simulationTime() < missDeadline) {
      simulation.step();
    }
    check(mission.failure != null && mission.failure.contains("did not confirm a grasp"),
      'a blank removed during the pick is reported as a missed grasp: ${mission.failure}');
    var emptyClosed = false;
    for (frame in mission.robot.runtime.snapshot().sensors.toArray()) {
      if (frame.sensorId
        == "arm/tool/gripper/jaw-closed-empty" && frame.values.length > 0) {
        emptyClosed = frame.values.get(0) > 0.5;
      }
    }
    check(emptyClosed, "a missing blank drives the physical jaws to the closed-empty switch");
    println('parallel gripper: 50 physical round trips, ${Math.fround(worstSlip * 1000000) / 1000} mm peak slip, '
      + '${Math.fround(worstPickupSeatSlip * 1000000) / 1000} mm pickup seating, '
      + '${peakArmTorque.roundTo(2)} N m peak arm torque, empty grasp reported');
  }

  /** Scripted robot outputs exercise the cabinet bus, interlocks, real valves and one CNC pass. */
  public static function checkTendingRobotInterface(_root:String, stopMidCut:Bool = false):Void {
    final tendingCell = TendingControllers();
    final cell = SceneArtifact.decode(tendingCell.previewArtifact());
    final cellAssembly = cell.assemblyDefinition;
    final cellAssemblyState = cell.assemblyState;
    if (cellAssembly == null || cellAssemblyState == null) throw "Tending CNC preview has no assembly state";
    final loadCell = AssemblyState(cellAssembly, cellAssemblyState);
    final infeedBlanks = [for (item in cellAssembly.occurrences) if (item.id.startsWith("infeed/blank-")) item];
    if (infeedBlanks.length != 6) throw "Tending cell has no six free infeed blank occurrences";
    for (index in 0...3) {
      final axis = ["x", "y", "z"][index];
      loadCell.setJoint('mill/mill/$axis', tendingCell.mill.loadPosition[index]);
    }
    loadCell.setJoint("mill/door", 0.0);
    final trayBlankPose = loadCell.worldPose(infeedBlanks[0].id);
    // Keep the scripted probe outside the machine's collision envelope until the door opens.
    final blankStagePose = AssemblyFrame(trayBlankPose.x - 2000, trayBlankPose.y, trayBlankPose.z, trayBlankPose.qx,
      trayBlankPose.qy, trayBlankPose.qz, trayBlankPose.qw);
    // Reuse the real infeed blank definition as the free probe that the scripted robot loads.
    cellAssembly.occurrences.push({
      id: "interface-test-blank",
      definition: infeedBlanks[0].definition,
      initialPose: blankStagePose
    });
    final cellState = AssemblyState(cellAssembly, cellAssemblyState);
    for (axis in ["x", "y", "z"]) {
      final jointId = 'mill/mill/$axis';
      final joint = [for (item in cellState.definition.joints) if (item.id == jointId) item];
      final lower = joint.length == 1 ? joint[0].limits.lower : null;
      final upper = joint.length == 1 ? joint[0].limits.upper : null;
      if (lower == null || upper == null) throw 'Tending cell has no bounded CNC axis "$jointId"';
      cellState.setJoint(jointId, (lower + upper) / 2.0);
    }
    cellState.setJoint("mill/door", 0.0);
    cell.assemblyState = cellState.record();
    final enclosed = SceneArtifact.decode(BenchMillPreview.enclosed());
    final job = MachiningArtifact.machining(enclosed.extensions);
    if (job == null) throw "Enclosed mill has no bearing-block job";
    job.axes = [for (axis in job.axes) "mill/" + axis];
    job.spindle = "mill/" + job.spindle;
    // The static vise blank is the source geometry, but this run must machine the
    // free scripted blank so presence selection, contacts, and mass all use its body.
    job.stocks = ["interface-test-blank"];
    if (job.toolPart != null) job.toolPart = "mill/" + job.toolPart;
    job.channelScope = "mill/" + job.channelScope;
    job.controllerId = "mill/cncController";
    final targetId = job.target;
    if (targetId == null) throw "Enclosed job has no target part";
    final targetParts = [for (part in enclosed.parts) if (part.id == targetId) part];
    if (targetParts.length != 1) throw "Enclosed job target geometry is missing";
    final cellTargets = [for (part in cell.parts) if (part.id == targetId) part];
    if (cellTargets.length == 0) cell.parts.push(targetParts[0]);
    else if (cellTargets.length != 1) throw "Generated tending project has duplicate machining target geometry";
    final attached = MachiningArtifact.attach(cell, job);
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(SceneArtifact.encode(attached));
    if (generated.assemblyDefinition == null
      || generated.assemblyState == null) {
      throw "Generated tending CNC project has no assembly state";
    }
    var testBlank:Null<SceneObjectData> = null;
    for (object in generated.objects) {
      if (object.id == "project:interface-test-blank") testBlank = object;
    }
    if (testBlank == null) throw "Generated tending CNC project lost its scripted blank";
    testBlank.dynamicBody = true;
    testBlank.collisionEnabled = true;
    final generatedDefinition = generated.assemblyDefinition;
    if (generatedDefinition == null) throw "Generated tending cell lost its assembly definition";
    final generatedState = AssemblyState(generatedDefinition, generated.assemblyState);
    final generatedSensors = generatedDefinition.sensors;
    if (generatedSensors == null) throw "Generated tending cell lost its field sensors";
    final stockSensor = [for (sensor in generatedSensors) if (sensor.id == "mill/stock-present") sensor];
    final sensorOccurrence = stockSensor.length == 1 ? stockSensor[0].occurrence : null;
    final sensorConnector = stockSensor.length == 1 ? stockSensor[0].connector : null;
    if (sensorOccurrence == null
      || sensorConnector == null) {
      throw "Generated tending cell lost its vise presence-sensor connector";
    }
    final sensorPose = generatedState.worldConnector(sensorOccurrence, sensorConnector);
    if (Math.abs(generatedState.joint("mill/mill/y") - (cellState.joint("mill/mill/y")))
      > 1e-9) {
      throw 'Generated tending CNC project changed Y from ${cellState.joint("mill/mill/y")} to ${generatedState.joint("mill/mill/y")}';
    }
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      simulation.dispose();
      session.dispose();
    }
    check(simulation.rebuild(SensorConfiguration.of(session),
      session.scene, Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "tending CNC cell builds: " + simulation.error);
    final player = CncSessionProvider.player(simulation);
    final signals = simulation.signalBus();
    if (player == null || signals == null) throw "Tending CNC cell lost its interface runtime";
    final physicalSimulation:Simulation = Present.of(@:privateAccess simulation.simulation);
    final machineRuntime = (@:privateAccess player.robot).runtime;
    function signal(name:String):Bool {
      final value = Present.of(signals).input("robotController", name);
      return value != null && switch value {
        case Digital(on):
          on;
        case _:
          false;
      };
    }
    function sensorImage():String {
      final owner = simulation.world.robot("assembly:tending-controllers:mill/cncController");
      if (owner == null) return "missing CNC runtime";
      final snapshot = owner.snapshot();
      final doorIndex = owner.description().joints.indexOf("mill/door");
      final door = doorIndex < 0 ? "missing door joint" : 'doorQ=${snapshot.positions.get(doorIndex)}';
      final jawIndex = owner.description().joints.indexOf("mill/mill/vise/jaw");
      final jaw = jawIndex < 0 ? "missing vise jaw" : 'jawQ=${snapshot.positions.get(jawIndex)}';
      final values:Array<String> = [];
      for (frame in snapshot.sensors.toArray()) {
        values.push(frame.sensorId + "=" + (frame.values.length
          == 0 ? "empty" : '${frame.values.get(0)}'));
      }
      return '$door, $jaw; ${values.join(",")}';
    }
    function livePresenceFrame():Null<AssemblyFrame> {
      final sensorRuntime = simulation.world.robot("assembly:tending-controllers:mill/cncController");
      if (sensorRuntime == null) return null;
      var presence:Null<materia.robot.core.SensorFrame> = null;
      for (sample in sensorRuntime.snapshot().sensors.toArray()) {
        if (sample.sensorId
          == "mill/stock-present") {
          presence = sample;
        }
      }
      if (presence == null) return null;
      final presentation = simulation.capturePresentationSnapshot();
      final robotVisual = [for (robot in presentation.robots) if (robot.id
        == "assembly:tending-controllers:mill/cncController") robot];
      if (robotVisual.length != 1) return null;
      final link = [for (item in robotVisual[0].links) if (item.id == presence.linkId) item];
      if (link.length != 1) return null;
      final mount:AssemblyFrame = AssemblyFrame(presence.mountPosition.get(0),
        presence.mountPosition.get(1), presence.mountPosition.get(2), presence.mountRotation.get(0),
        presence.mountRotation.get(1), presence.mountRotation.get(2), presence.mountRotation.get(3));
      final actualSensor = AssemblyRobot.compose({position: link[0].position, rotation: link[0].rotation}, mount);
      return AssemblyFrame(actualSensor.position[0], actualSensor.position[1], actualSensor.position[2],
        actualSensor.rotation[0], actualSensor.rotation[1], actualSensor.rotation[2], actualSensor.rotation[3]);
    }
    function looseBlankImage():String {
      final object = simulation.environmentObject("project:interface-test-blank");
      final active = simulation.activeSession();
      if (object == null || active == null) return "missing loose blank";
      final frame = active.capture();
      final pose = frame.objectPose(object);
      frame.dispose();
      var liveSensor = "missing live sensor mount";
      final sensorFrame = livePresenceFrame();
      if (sensorFrame != null) {
        final blankLocal =
          AssemblyFrames.transformPoint(AssemblyFrames.inverse(sensorFrame),
          pose.x,
          pose.y,
          pose.z);
        final presentation = simulation.capturePresentationSnapshot();
        final stockVisual = [for (item in presentation.environment) if (item.id == "project:mill/mill/stock") item];
        var stockImage = "missing";
        if (stockVisual.length == 1) {
          final stockPosition = stockVisual[0].position;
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
          final execution = @:privateAccess Present.of(player).motion;
          final state = (@:privateAccess Present.of(player).robot).robot.snapshot();
          final requested = (@:privateAccess Present.of(player).restartRequest) != null;
          final pending = (@:privateAccess Present.of(player).pendingContinuation) != null;
          println('CNC restart trace: host=${execution.sessionState()}, running=${execution.running}, '
            + 'motionFailure=${execution.failure}, safety=${state.safety}, fault=${state.faultCode}, '
            + 'nativeActive=${state.trajectoryActive}, queue=${state.trajectoryQueueDepth}, '
            + 'requested=$requested, pending=$pending, line=${Present.of(player).currentLine}');
          _ = std.io.Stdio.stdout().flush();
        }
        if (signal(name) == expected) return;
        if (Present.of(player).interfaceAlarm != RobotInterfaceAlarm.None
          && !(resumingAfterAirLoss && Present.of(player).interfaceAlarm == RobotInterfaceAlarm.AirPressureLow)) {
          final spindleStopped = @:privateAccess Present.of(player).spindleStopped();
          final axesAtLoad = @:privateAccess Present.of(player).axesAtLoad();
          final runtime = (@:privateAccess Present.of(player).robot).runtime;
          final channels = @:privateAccess Present.of(player).channels;
          final commandedSpeed = switch runtime.channelValue(channels.spindleSpeed) {
            case Analog(value):
              '$value';
            case _:
              "<none>";
          };
          final commandedDirection = switch runtime.channelValue(channels.spindleDirection) {
            case Analog(value):
              '$value';
            case _:
              "<none>";
          };
          final diagnosticRobot = simulation.world.robot("assembly:tending-controllers:mill/cncController");
          final spindleIndex = diagnosticRobot
            == null ? -1 : diagnosticRobot.description().joints.indexOf("mill/mill/spindle-turn");
          final actualSpindleVelocity = spindleIndex
            < 0 ? "<missing>" : '${Present.of(diagnosticRobot).snapshot().velocities.get(spindleIndex)}';
          throw 'Robot interface alarm ${Present.of(player).interfaceAlarm} while waiting for $name=$expected '
            + '(ready=${signal(RobotInterfaceChannels.CNC_READY)}, doorClosed=${signal(RobotInterfaceChannels.DOOR_CLOSED)}, '
            + 'doorOpen=${signal(RobotInterfaceChannels.DOOR_OPEN)}, clamped=${signal(RobotInterfaceChannels.CLAMPED)}, '
            + 'unclamped=${signal(RobotInterfaceChannels.UNCLAMPED)}, partPresent=${signal(RobotInterfaceChannels.PART_PRESENT)}, '
            + 'spindleStopped=$spindleStopped (v=$actualSpindleVelocity, command=$commandedSpeed, direction=$commandedDirection), '
            + 'axesAtLoad=$axesAtLoad, ' + 'sensors=${sensorImage()})';
        }
        final failure = CncSessionProvider.failure(simulation);
        if (failure != null) throw 'CNC failed while waiting for $name: $failure';
      }
      final detail = if (name
        == RobotInterfaceChannels.PART_PRESENT) looseBlankImage()
        else if (name == RobotInterfaceChannels.CYCLE_COMPLETE) {
          final lines = (@:privateAccess Present.of(player).source).split("\n");
          final line = (if (Present.of(player).currentLine > 0
            && Present.of(player).currentLine <= lines.length) lines[Present.of(player).currentLine - 1].trim()
            else "<between lines>");
          final progress = (@:privateAccess Present.of(player).motion).progress();
          final playerRobot = @:privateAccess Present.of(player).robot;
          final playerChannels = @:privateAccess Present.of(player).channels;
          final spindleCommand = switch playerRobot.runtime.channelValue(playerChannels.spindleSpeed) {
            case Analog(value):
              '$value';
            case _:
              "<no analog command>";
          };
          final spindleDirection = switch playerRobot.runtime.channelValue(playerChannels.spindleDirection) {
            case Analog(value):
              '$value';
            case _:
              "<no analog command>";
          };
          final spindleDrive = [for (drive in playerRobot.blueprint.velocityDrives) if (drive.speedChannel
            == playerChannels.spindleSpeed)
            'joint=${drive.joint}, scale=${drive.radiansPerSpeedUnit}, maxRate=${drive.maxRate}, maxEffort=${drive.maxEffort}'];
          final owner = simulation.world.robot("assembly:tending-controllers:mill/cncController");
          final state = owner?.snapshot();
          final joints = (if (owner == null) [] else owner.description().joints);
          final links = (if (owner == null) [] else owner.description().links);
          final robotIds = simulation.simulatedRobotIds();
          final watchedLinks = [for (linkName in [
            "mill/mill/spindle",
            "mill/mill/spindleMotorPulley",
            "mill/mill/holder",
            "mill/mill/tool"
          ]) links.indexOf(linkName)];
          final watchedContacts = [for (contact in physicalSimulation.robotContacts(machineRuntime)) if (contact.active
            && watchedLinks.contains(contact.linkIndex)) {
              final otherRobotId = (if (contact.otherRobot >= 0
                && contact.otherRobot < robotIds.length) robotIds[contact.otherRobot] else "<unmapped robot>");
              final otherRobot = simulation.world.robot(otherRobotId);
              final otherLinks = (if (otherRobot == null) [] else otherRobot.description().links);
              final otherLink = (if (contact.otherLink >= 0
                && contact.otherLink < otherLinks.length) otherLinks[contact.otherLink]
                else 'link-${contact.otherLink}');
              '${links[contact.linkIndex]} -> ${contact.otherKind}/$otherRobotId/$otherLink d=${contact.distance}';
            }];
          final motionState:Array<String> = [];
          if (state != null) {
            for (jointName in [
              "mill/mill/x",
              "mill/mill/y",
              "mill/mill/z",
              "mill/mill/spindle-turn",
              "mill/mill/spindle-motor-turn"
            ]) {
              final joint = joints.indexOf(jointName);
              if (joint >= 0) {
                motionState.push('$jointName q=${state.positions.get(joint)}, '
                  + 'target=${state.setpointPositions.get(joint)}, v=${state.velocities.get(joint)}, e=${state.efforts.get(joint)}');
              }
            }
          }
          'line=${Present.of(player).currentLine} "$line", progress=${progress.op}/${progress.pathDistance}, '
            + 'passes=${Present.of(player).passes}, CNC failure=${Present.of(player).failure}, simulation failure=${CncSessionProvider.failure(simulation)}, '
            + 'spindle-command-rpm=$spindleCommand, direction=$spindleDirection, drive=${spindleDrive.join("; ")}, '
            + 'signals=${sensorImage()}, spindle-contacts=${watchedContacts.join("; ")}, '
            + 'joints=${motionState.join("; ")}';
        } else {
        "";
      };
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
    final machineRobot = simulation.world.robot("assembly:tending-controllers:mill/cncController");
    if (machineRobot == null) throw "Tending CNC controller disappeared after reaching its load position";
    final armContacts = [for (contact in physicalSimulation.robotContacts(machineRuntime)) if (contact.otherKind
      == materia.robot.runtime.RobotContactOtherKind.RobotLink && contact.active) contact];
    final machineLinks = machineRobot.description().links;
    check(armContacts.length == 0,
      'the checked ready pose leaves the CNC machine physically clear at its load position; '
      + 'contacts=' + [for (contact in armContacts) {
        final a = contact.linkIndex >= 0 && contact.linkIndex < machineLinks.length
          ? machineLinks[contact.linkIndex] : '${contact.linkIndex}';
        final b = contact.otherRobot == 0 && contact.otherLink >= 0 && contact.otherLink < machineLinks.length
          ? machineLinks[contact.otherLink] : '${contact.otherRobot}/${contact.otherLink}';
        '$b on $a d=${contact.distance}';
      }].join("; "));
    simulation.step();
    request(RobotInterfaceChannels.REQUEST_DOOR_OPEN, RobotInterfaceChannels.DOOR_OPEN, 800);
    final blankObject = simulation.environmentObject("project:interface-test-blank");
    if (blankObject == null) throw "The scripted loose blank has no simulation body";
    final presenceFrame = livePresenceFrame();
    if (presenceFrame == null) throw "The vise presence sensor has no live simulation frame";
    // Place the free physics blank at the geometry-derived vise seat. Its environmental contact
    // with the moving jaw is what should stop the clamp at the preset blank width.
    final blankCentre = AssemblyFrames.transformPoint(presenceFrame,
      BenchMill.STOCK_WIDTH * generated.metresPerUnit / 2,
      BenchMill.STOCK_DEPTH * generated.metresPerUnit / 2,
      BenchMill.STOCK_HEIGHT * generated.metresPerUnit / 2);
    blankObject.setPoseForNextTick(materia.spatial.Transform3(blankCentre.x,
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
      final active = Present.of(simulation.activeSession());
      final body = simulation.environmentObject("project:interface-test-blank");
      if (body == null) throw "The seated CNC blank lost its physics body";
      final frame = active.capture();
      final pose = frame.objectPose(body);
      frame.dispose();
      return [pose.x, pose.y, pose.z];
    }
    final seatedBeforeCut = blankPosition();
    if (stopMidCut) {
      request(RobotInterfaceChannels.CYCLE_START, RobotInterfaceChannels.IN_CYCLE, 100);
      for (_ in 0...2000) simulation.step();
      final interrupted = MachineTendingProjectTests.checkCncMidCutStop(simulation, player);
      simulation.setFluidSupplyPressure("mill/airSupply", 0.0);
      for (_ in 0...5) simulation.step();
      check(!simulation.restartToolpath(interrupted), "an operator restart cannot bypass lost clamp air");
      check(!player.restartFromLine(interrupted), "direct CNC restart also checks the physical interlocks");
      for (_ in 0...10) simulation.step();
      final rejected = (@:privateAccess player.robot).robot.snapshot();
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
      final cancelled = (@:privateAccess player.robot).robot.snapshot();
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
    } else {
      request(RobotInterfaceChannels.CYCLE_START, RobotInterfaceChannels.CYCLE_COMPLETE, 11000);
    }
    check(player.passes == 1, "the CNC controller runs one pass after cycle_start");
    check(player.interfaceAlarm == RobotInterfaceAlarm.None
      || (resumingAfterAirLoss && player.interfaceAlarm == RobotInterfaceAlarm.AirPressureLow),
      "the scripted cycle completes with only the expected held-cycle alarm");
    final seatedAfterCut = blankPosition();
    var blankTravelSquared = 0.0;
    for (axis in 0...3) {
      final difference = seatedAfterCut[axis] - seatedBeforeCut[axis];
      blankTravelSquared += difference * difference;
    }
    final blankTravel = Math.sqrt(blankTravelSquared);
    check(blankTravel < 0.00005,
      'the vise holds the free blank within 0.05 mm through real CNC accelerations, moved ${blankTravel * 1000} mm');
    check(player.completedStocks.length == 1 && player.completedStocks[0].occurrence == "interface-test-blank",
      "the presence input selects and finishes the loose blank occurrence");
    final finished = player.completedStocks[0];
    StockCutEvidence.finished(player, 0);
    final expectedRemoval = MachineTendingProjectTests.expectedBearingBlockRemoval();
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
        && !(resumingAfterAirLoss && player.interfaceAlarm == RobotInterfaceAlarm.AirPressureLow)) {
        throw 'Robot interface alarm ${player.interfaceAlarm} while waiting for spindle coast-down';
      }
    }
    if (!signal(RobotInterfaceChannels.CNC_READY)) {
      final spindleIndex = machineRobot.description().joints.indexOf("mill/mill/spindle-turn");
      final spindleVelocity = spindleIndex < 0 ? Math.NaN : machineRobot.snapshot().velocities.get(spindleIndex);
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
  }
}
