package app;

import RobotKitRuntime;
import TendingCell.TendingMissionChecks;
import TendingReachCertificate;
import TendingReachLayout;
import app.Present;
import app.ProjectSourceTestSupport.check;
import app.ProjectSourceTestSupport.checkJawOccurrencePoses;
import app.ProjectSourceTestSupport.heldSnapshot;
import app.ProjectSourceTestSupport.requiredAssemblyDefinition;
import app.ProjectSourceTestSupport.singleHandlingChannel;
import app.project.ProjectDocumentSession;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.Path;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cnc.controller.RobotCellAlarm;
import materia.cnc.controller.RobotInterfaceAlarm;
import materia.cnc.controller.RobotInterfaceChannels;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.robotics.DualArmGripperTool;
import materia.machine.sim.runtime.SimulatedCameras;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.process.session.CellSignals;
import materia.process.session.MissionHandling;
import materia.process.session.MissionPlayer;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.scene.ProjectLoadControl;
import materia.robot.execution.ProcessEventValue;
import materia.robot.world.RobotWorld;
import materia.sim.ui.EditorSceneSimulationHost;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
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
@:access(app.EditorApp)
@:access(materia.process.session.CellSignals)
@:access(materia.robot.runtime.RuntimeRobotAdapter)
@:access(materia.toolpath.motion.ToolpathPlayer)
@:access(materia.toolpath.motion.CncProgramPlayer)
class MachineTendingProjectTests {
  /** One cell assembly produces independent CNC and cobot runtimes. */
  public static function checkTendingControllers(root:String):Void {
    MachineTendingInterfaceTests.checkTendingControllers(root);
  }

  /** A physical pneumatic gripper carries a dynamic blank between the robot-arm cell's pads. */
  public static function checkParallelGripperMission(root:String):Void {
    MachineTendingInterfaceTests.checkParallelGripperMission(root);
  }

  /** Scripted robot outputs exercise the cabinet bus, interlocks, real valves and one CNC pass. */
  public static function checkTendingRobotInterface(root:String, stopMidCut:Bool = false):Void {
    MachineTendingInterfaceTests.checkTendingRobotInterface(root, stopMidCut);
  }

  /** Four real blank-to-outfeed cycles through the saved robot mission and wired CNC interface. */
  public static function checkMachineTending(root:String, scope:TendingCheck):Void {
    MachineTendingProductionTests.checkMachineTending(root, scope);
  }

  /** Stop a physically cutting mill; its unbraked spindle coasts with zero drive torque. */
  public static function checkCncMidCutStop(simulation:ApplicationSimulation, cnc:CncProgramPlayer):Int {
    final owner = @:privateAccess cnc.robot;
    final spindle = @:privateAccess cnc.spindleVelocityJoint;
    final before = owner.robot.snapshot();
    check(spindle >= 0, "the cutting mill has a spindle velocity joint");
    final speedBefore = Math.abs(before.velocities.get(spindle));
    final line = cnc.currentLine;
    final completed = cnc.completedStocks.length;
    check(speedBefore > 1.0, "the mid-cut stop interrupts a physically turning spindle");
    check(simulation.emergencyStopRobot(cnc.robotId()), "the mill accepts an emergency stop mid-cut");
    for (_ in 0...100) simulation.step();
    final stopped = owner.robot.snapshot();
    var fastest = 0.0;
    for (joint in (@:privateAccess cnc.axisJoints)) {
      fastest = Math.max(fastest,
        Math.abs(stopped.velocities.get(joint)));
    }
    check(fastest < 0.01 && stopped.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP,
      'the mill axes hold still with emergency stop latched ($fastest m/s, safety ${stopped.safety})');
    final speedAfter = Math.abs(stopped.velocities.get(spindle));
    check(Math.abs(stopped.efforts.get(spindle)) < 1e-6 && speedAfter <= speedBefore * 1.01,
      'the unpowered spindle supplies no drive torque and does not accelerate ($speedBefore to $speedAfter rad/s)');
    final bridge = @:privateAccess cnc.interfaceBridge;
    if (bridge == null) throw "The tended mill lost its physical interlock sensor definitions";
    final sensors = @:privateAccess bridge.sensorIds;
    for (id in [sensors.doorClosed, sensors.viseClamped]) {
      final sensor = owner.blueprint.sensorById(id);
      if (sensor == null || sensor.kind != "joint_switch" || sensor.joint < 0)
        throw 'The tended mill has no joint-switch interlock "$id"';
      final position = stopped.positions.get(sensor.joint);
      check(position >= sensor.windowLower && position <= sensor.windowUpper,
        'the stopped mill physically retains $id ($position in ${sensor.windowLower}...${sensor.windowUpper})');
    }
    check(cnc.completedStocks.length == completed, "the emergency-stopped cut cannot complete itself");
    println('tending mid-cut emergency stop: axes $fastest m/s, spindle coasting $speedAfter rad/s, '
      + 'drive torque ${stopped.efforts.get(spindle)} Nm');
    _ = std.io.Stdio.stdout().flush();
    return line;
  }

  /** A confirmed grasp carries every CAD piece even when stock has a separate cutter contact policy. */
  public static function checkTendingPayloadCarriers(mission:MissionPlayer):Int {
    var checked = 0;
    for (channel => active in mission.handling.carrying) {
      if (active) {
        final held = mission.handling.heldParts.get(channel);
        final kinematics = mission.handling.kinematics.get(channel);
        if (held == null || kinematics == null) throw "The loaded route lost its grasp carrier";
        final tool = mission.handling.tools.get(channel);
        if (tool == null) throw "The loaded route lost its handling tool";
        final captured = heldSnapshot(mission.cellCollisionSnapshot([]));
        final payload = [for (body in captured.hulls) if (body.member == held.occurrence) body];
        check(payload.length > 0, "Confirmed machining stock has CAD clearance geometry");
        for (piece in payload) {
          final carrier = switch piece.owner {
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
    }
    return checked;
  }

  /** A contact-held free blank must itself occupy a zone, independent of arm links. */
  public static function checkContactHeldZone(simulation:ApplicationSimulation,
      mission:MissionPlayer,
      cnc:CncProgramPlayer,
      blank:materia.sim.SimObject):Void {
    final physics = simulation.simulation;
    final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
    if (physics == null || tools == null) throw "Zone probe needs live physics and grippers";
    check(physics.objectCarrier(blank).rawValue == 0, "The zone probe's stock is a free body held by contact");
    final machineIndex = cnc.robot.parts[0].robotIndex;
    final root = physics.linkPose(machineIndex, 0);
    final pose = physics.objectPose(blank);
    final local = materia.spatial.Transform3.fromArrays(root.position, root.rotation).inverse()
      .transformPoint(pose.x, pose.y, pose.z);
    final sensors =
      [for (sensor in cnc.robot.blueprint.externalSensorLayout()) if (sensor.kind == "zone_input") sensor];
    if (sensors.length != 1) throw "Zone probe needs the mill's declared input";
    final blueprint = materia.robot.runtime.RobotRuntimeBlueprint(1, 0, 1);
    blueprint.sensors.push(materia.robot.runtime.RobotRuntimeSensorBlueprint(sensors[0].id,
      "zone_input",
      {
        frameId: "probe",
        linkId: "base",
        link: 0,
        position: [0, 0, 0],
        rotation: [0, 0, 0, 1]
      },
      {zoneBoxes: [local.x, local.y, local.z, 0.002, 0.002, 0.002]}));
    final probeRuntime = materia.robot.runtime.RobotRuntime.create(blueprint);
    final probe = materia.robot.simulation.SimulatedRobotZoneAdapter(physics,
      probeRuntime,
      blueprint,
      machineIndex,
      {
        mechanisms: [{robotIndex: mission.robotIndex, shapes: mission.robot.blueprint.linkCollisionShapes}],
        objects: [blank],
        margin: 0,
        makeWorld: () -> materia.collision.native.NativeCollisionWorld(),
        grippers: tools.grippers
      });
    defer {
      probe.dispose();
      probeRuntime.dispose();
    }
    probe.afterSimulationStep(physics.sourceTimestampNs());
    check(probe.intruders.length == 1 && probe.intruders[0].contains("object 0"),
      "A small zone inside the free blank detects its confirmed two-pad contact grasp");
  }

  /** Exported joint approaches keep their certified heading; vision corrects tray insertion at runtime. */
  public static function checkTendingHandlingOrientations(mission:MissionPlayer):Void {
    final placement = mission.placement;
    if (placement == null) throw "Tending reach needs its authored joint coordinates";
    final steps = mission.mission.steps;
    for (index in 0...steps.length) {
      final step = steps[index];
      if (step.kind != "place") continue;
      final channel = step.tool;
      final at = step.at;
      final yaw = step.toolYaw;
      if (channel == null
        || at == null || yaw == null || index == 0) {
        throw "Tending placement needs a selected tool, seat and approach";
      }
      final previous = steps[index - 1];
      final poses = previous.poses;
      if (previous.kind != "moveVia"
        || poses == null || poses.length == 0) {
        throw "Tending placement needs its reach-certified joint approach";
      }
      final targets = poses[poses.length - 1].joints;
      if (targets == null) throw "Tending approach lost its mechanical joint targets";
      final tool = mission.handling.tools.get(channel);
      if (tool == null) throw "Tending placement selects an unknown tool";
      final group = mission.toolArm(tool);
      final q:Array<Float> = [for (_ in 0...group.group.count()) 0.0];
      final indices = [for (target in group.toJointTargets(q)) target.joint];
      for (joint in 0...indices.length) {
        final name = mission.robot.model.joints[indices[joint]].name;
        final matches = [for (target in targets) if (target.joint == name) target];
        if (matches.length != 1) throw 'Tending approach has no unique target for "$name"';
        q[joint] = matches[0].position - placement.joint(name);
      }
      final picks = [for (pick in steps) if (pick.kind == "pick" && pick.tool == channel) pick];
      if (picks.length == 0) throw "Tending placement has no preceding grasp";
      final pickAt = picks[0].at;
      if (pickAt == null) throw "Tending grasp lost its part frame";
      final grasp = mission.handling.findGrasp(pickAt, channel);
      var carrierRotation = mission.handling.placementRotation(at);
      final trays = TendingReachLayout.decode(TendingReachCertificate.JSON).result.trays;
      for (tray in trays) {
        if (at.occurrence.startsWith(tray.id + "/")) {
          final measured = [for (earlier in steps.slice(0, index)) if (earlier.kind == "look" && earlier.look != null
            && earlier.look.purpose == "measure" && earlier.look.sites != null)
            for (site in earlier.look.sites) if (site.at.occurrence == at.occurrence
            && site.at.connector == at.connector) site];
          check(measured.length > 0, "A nominal tray approach must have a camera measurement before insertion");
          final base = mission.handling.designFrame(tray.id + "/base");
          final target = mission.handling.designFrame(at.occurrence);
          final local = materia.spatial.Quat(base.qx, base.qy, base.qz, base.qw).conjugate()
            .multiply(materia.spatial.Quat(target.qx, target.qy, target.qz, target.qw));
          final frame = tray.frame;
          carrierRotation = materia.spatial.Quat(frame.qx, frame.qy, frame.qz, frame.qw).multiply(local);
        }
      }
      final rotation = MissionHandling.yawRotation(yaw).multiply(carrierRotation.multiply(grasp.toolRotation));
      final pose = materia.motion.robot.ManipulatorKinematics(group, 1e-8).forward(q);
      final desired = materia.spatial.Transform3(pose.x,
        pose.y,
        pose.z,
        rotation.x,
        rotation.y,
        rotation.z,
        rotation.w);
      final error = materia.motion.path.PoseMath.angle(pose, desired);
      check(error <= 0.0002, 'Tending placement $index approach disagrees with its insertion heading by $error rad');
    }
  }

  /**
   * MT14 C5: physical faults during the four-part job. Each raises its typed alarm; fixing the fault and retrying
   * resumes the mission, and the job still delivers all four parts.
   */
  static inline final BEHIND_JAW:Int = 0;

  static inline final RAIL_DEBRIS:Int = 1;

  static inline final IN_JAW_GAP:Int = 2;

  public static function checkTendingFaults(root:String):Void {
    // The scanner-intrusion reversal path is covered separately by TendingZonePlanningTests.
    final cell = openTendingCell(root);
    final session = cell.session;
    final simulation = cell.simulation;
    var scenario = "setup";
    try {
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      final cnc = CncSessionProvider.player(simulation);
      final physics = simulation.activeSession();
      if (mission == null || cnc == null
        || physics == null) {
        throw "Tending fault cell lost its mission, CNC or physics";
      }
      CameraEvidence.attach(simulation, mission);
      // C5d/C5e obstructions: a stop behind the moving jaw, one in its closing gap and debris on the door rail, parked
      // well below the cell until a scenario keyframes one into place. Made before any tick: adding bodies rebuilds
      // the physics model, which a moving robot does not survive.
      final parked = [for (index in 0...3) materia.spatial.Transform3(10.0 + index, 10.0, -10.0)];
      final obstaclePoses = parked.copy();
      physics.stop();
      final obstacles = physics.createActor([
        materia.sim.SimShape.box(0.004, 0.0005, 0.004),
        materia.sim.SimShape.box(0.005, 0.008, 0.005),
        materia.sim.SimShape.box(0.004, 0.0005, 0.004)
      ], parked);
      function now():Float return Present.of(physics).simulationTime();
      function runUntil(label:String, done:() -> Bool, seconds:Float, ?expectedAlarm:RobotCellAlarm):Void {
        scenario = label;
        final deadline = now() + seconds;
        while (!done()) {
          if (Present.of(mission).failure != null
            && (expectedAlarm == null || Present.of(mission).alarmCode != expectedAlarm)) {
            throw '$label: the mission failed at step ${Present.of(mission).stepIndex}: ${Present.of(mission).failure}';
          }
          if (now() > deadline) throw '$label: not reached within $seconds s (step ${Present.of(mission).stepIndex})';
          simulation.step();
        }
      }
      final cncState = (@:privateAccess cnc.robot);
      final jawJoint = cncState.robot.description().joints.indexOf("mill/mill/vise/jaw");
      final doorJoint = cncState.robot.description().joints.indexOf("mill/door");
      final viseLoadDrives = [for (drive in cncState.blueprint.cylinderDrives) if (drive.joint == jawJoint) drive];
      check(viseLoadDrives.length == 1
        && viseLoadDrives[0].control == materia.robot.runtime.CylinderControl.PressureHeld,
        "The tending vise is plumbed through the declared load-holding checks");
      /** A machine output as the robot's cabinet reads it. */
      function machineSays(channel:String):Bool {
        final bus = simulation.signalBus();
        final value = bus?.input("robotController", channel);
        return value != null && switch value {
          case Digital(on): on;
          case _: false;
        };
      }
      function machineJoints():String {
        final positions = cncState.robot.snapshot().positions;
        return 'jaw ${jawJoint < 0 ? Math.NaN : positions.get(jawJoint) * 1000} mm, door ${doorJoint < 0 ? Math.NaN : positions.get(doorJoint) * 1000} mm';
      }
      function faultState():String {
        var rawDoor = "unavailable";
        try rawDoor = ("" + (Present.of(mission).simulation.jointSample(cncState.parts[0].robotIndex,
          doorJoint).get_position() * 1000)) catch (_:Exception) {
            // The report says "unavailable" when the physical joint cannot be read.
          }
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
        final deadline = now() + seconds;
        final before = machineJoints();
        // On failure, the machine's joints and its contacts by the other side's kind every 0.1 s show what moved.
        final trace:Array<String> = [];
        var ticks = 0;
        while (Present.of(mission).failure == null && now() < deadline) {
          simulation.step();
          if (ticks++ % 100 == 0 && trace.length < 40) {
            final kinds = [0, 0, 0];
            for (contact in cncState.runtime.contacts()) {
              if (contact.active) kinds[contact.otherKind]++;
            }
            trace.push('${now().roundTo(2)} s ${machineJoints()}, contacts world/object/link $kinds');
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
        final deadline = now() + 1.0;
        while (Present.of(mission).failure != null && now() < deadline) simulation.step();
        check(Present.of(mission).failure == null,
          '$label: the retried mission runs again (${Present.of(mission).failure})');
        reportFault('$label resumed');
      }
      function stepWhere(match:(SceneArtifactMissionStep) -> Bool):Int {
        for (index in Present.of(mission).stepIndex...Present.of(mission).mission.steps.length) {
          if (match(Present.of(mission).mission.steps[index]))
            return index;
        }
        throw "The tending mission has no step for this fault";
      }
      function object(id:String):materia.sim.SimObject {
        final found = simulation.environmentObject("project:" + id);
        if (found == null) throw 'Tending fault cell has no part $id';
        return found;
      }
      final gripperA = DualArmGripperTool.TOOL_CHANNEL_A;

      // C5a: an emergency stop while gripper A carries its blank. The latched valve keeps the grip.
      runUntil("first carry", () -> Present.of(mission).handling.carrying.get(gripperA) == true
        && Present.of(mission).mission.steps[Present.of(mission).stepIndex].kind == "moveVia", 60);
      for (_ in 0...15) simulation.step();
      final heldPart = mission.handling.heldParts.get(gripperA);
      if (heldPart == null) throw "Gripper A carries no named blank";
      final carried = object(heldPart.occurrence);
      final gripped = GripperCarryEvidence.partInTool(mission, gripperA, carried);
      check(simulation.emergencyStopRobot(mission.robotId()), "the tending robot accepts an emergency stop mid-carry");
      expectAlarm("an emergency stop mid-carry", RobotCellAlarm.EmergencyStop, 1.0);
      for (_ in 0...100) simulation.step();
      final held = GripperCarryEvidence.partInTool(mission, gripperA, carried);
      final drift = held.translation().sub(gripped.translation()).norm();
      final forces = GripperCarryEvidence.padForces(mission, gripperA, carried);
      check(drift < 0.001 && forces[0] > 0 && forces[1] > 0,
        'the stopped gripper keeps its blank for a second (${drift * 1000} mm, pad forces $forces N)');
      println('tending stopped carry: ${drift * 1000} mm drift, pad forces $forces N after one second');
      retry("emergency stop mid-carry");
      runUntil("carry after the emergency stop", () -> Present.of(mission).handling.carrying.get(gripperA) != true, 90);

      // C5f: the next infeed blank goes missing before the camera checks its pocket.
      final pocket = stepWhere(step -> step.kind == "look" && step.look != null && step.look.sites != null
        && [for (site in step.look.sites) if (site.part == "infeed/blank-0-1") site].length == 1);
      runUntil("the second collect", () -> Present.of(mission).stepIndex >= pocket - 1, 120);
      final missing = object("infeed/blank-0-1");
      final missingPose = mission.simulation.objectPose(missing);
      missing.setPoseForNextTick(materia.spatial.Transform3(3.0, 3.0, 3.0));
      expectAlarm("a part missing mid-run", RobotCellAlarm.EmptyInfeed, 15);
      missing.setPoseForNextTick(missingPose);
      for (_ in 0...12) simulation.step();
      retry("missing part");
      runUntil("the restocked collect", () -> Present.of(mission).stepIndex > pocket, 30);

      // C5g: a part already sits in the outfeed pocket the first finished blank is going to.
      final outfeed = stepWhere(step -> step.kind == "look" && step.look != null && step.look.purpose == "measure"
        && step.look.target.startsWith("outfeedTray/"));
      final outfeedPlace = stepWhere(step -> step.kind == "place" && step.at != null
        && step.at.occurrence.startsWith("outfeedTray/"));
      runUntil("the first delivery", () -> Present.of(mission).stepIndex >= outfeed - 1, 300);
      final stray = object("infeed/blank-1-2");
      final strayPose = mission.simulation.objectPose(stray);
      final outfeedTarget = mission.mission.steps[outfeedPlace].at;
      if (outfeedTarget == null) throw "The outfeed place has no target";
      final seat = mission.handling.liveConnectorFrame(outfeedTarget);
      final center = mission.assemblyParts.get("project:infeed/blank-1-2").center;
      final strayAt = AssemblyFrames.transformPoint(seat, center[0], center[1], center[2]);
      stray.setPoseForNextTick(materia.spatial.Transform3(strayAt.x, strayAt.y, strayAt.z + 0.001,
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
          final wait = Present.of(mission).mission.steps[index].waitFor;
          if (Present.of(mission).mission.steps[index].kind == "waitFor" && wait != null && wait.name == name
            && wait.value) {
            return index;
          }
        }
        throw 'The tending mission never confirms $name after step $request';
      }
      function partFrame(id:String):AssemblyFrame {
        final live = Present.of(mission).assemblyParts.get("project:" + id).pose();
        return AssemblyFrame(live.position[0], live.position[1], live.position[2], live.rotation[0],
          live.rotation[1], live.rotation[2], live.rotation[3]);
      }
      /** Bounds of an occurrence's collision pieces in `frame` (world, metres): [min, max]. */
      function boundsIn(id:String, frame:AssemblyFrame):Array<Array<Float>> {
        final part = Present.of(mission).assemblyParts.get("project:" + id);
        final local = AssemblyFrames.compose(AssemblyFrames.inverse(frame), partFrame(id));
        final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
        final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
        for (piece in part.pieces) {
          for (vertex in 0...(piece.length / 3).toInt()) {
            final point = AssemblyFrames.transformPoint(local, piece[3 * vertex], piece[3 * vertex + 1],
              piece[3 * vertex + 2]);
            final values = [point.x, point.y, point.z];
            for (axis in 0...3) {
              low[axis] = Math.min(low[axis], values[axis]);
              high[axis] = Math.max(high[axis], values[axis]);
            }
          }
        }
        return [low, high];
      }
      // Each obstruction is a part of the kinematic actor made before the run, keyframed in and back to its park.
      function obstruction(part:Int, frame:AssemblyFrame, centre:Array<Float>):Int {
        final at = AssemblyFrames.transformPoint(frame, centre[0], centre[1], centre[2]);
        obstaclePoses[part] = materia.spatial.Transform3(at.x, at.y, at.z, frame.qx, frame.qy, frame.qz, frame.qw);
        final moving = partFrame("mill/mill/vise/movingJaw");
        final fixed = partFrame("mill/mill/vise/fixedJaw");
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
        final at = obstaclePoses[part];
        obstaclePoses[part] = materia.spatial.Transform3(at.x, at.y, at.z + 0.05, at.qx, at.qy, at.qz, at.qw);
        final withdrawn = now() + 0.5;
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
      final blankSize = mission.handling.partBounds("infeed/blank-0-0");
      final jawSize = mission.handling.partBounds("mill/mill/vise/movingJaw");
      final blankHalfY = (blankSize.maximum[1] - blankSize.minimum[1]) / 2;
      final jawDepth = jawSize.maximum[1] - jawSize.minimum[1];
      // Halfway between the blank's end and the jaw's.
      final jawEndX = ((blankSize.maximum[0] - blankSize.minimum[0]) / 2
        + (jawSize.maximum[0] - jawSize.minimum[0]) / 2) / 2;
      final jawMidZ = Math.min((blankSize.maximum[2] - blankSize.minimum[2]) / 2, 0.01);

      // C5e: something behind the moving jaw stops it short of the unclamped switch.
      final unclampRequest = signalStep(RobotInterfaceChannels.REQUEST_UNCLAMP);
      final unclampConfirm = confirmAfter(unclampRequest, RobotInterfaceChannels.UNCLAMPED);
      // Placed at the request: the robot already holds still at the vise, and the PLC starts the jaw a tick later.
      // Placed earlier, the box would stand in the robot's approach path and its clearance monitor would stop it.
      runUntil("the next unclamp", () -> Present.of(mission).stepIndex >= unclampRequest, 300);
      check(machineSays(RobotInterfaceChannels.CLAMPED),
        'the vise is still clamped before the unclamp (${machineJoints()})');
      // A millimetre behind the clamped jaw's back face.
      final behindJaw = obstruction(BEHIND_JAW, viseSeat(), [jawEndX, blankHalfY + jawDepth + 0.0015, jawMidZ]);
      expectAlarm("a jaw stuck on unclamp", RobotCellAlarm.ViseFailure, 15);
      clearedAfter("stuck jaw on unclamp", behindJaw, unclampConfirm);

      // C5e: something in the jaw's closing gap, past the blank's end, stops it short of the clamped switch.
      final clampRequest = signalStep(RobotInterfaceChannels.REQUEST_CLAMP);
      final clampConfirm = confirmAfter(clampRequest, RobotInterfaceChannels.CLAMPED);
      // The place step before the request still moves the fingers in the vise; the PLC starts the jaw a tick later.
      runUntil("the next clamp", () -> Present.of(mission).stepIndex >= clampRequest, 300);
      check(machineSays(RobotInterfaceChannels.UNCLAMPED),
        'the vise is still open before the clamp (${machineJoints()})');
      // In the open jaw's 3 mm gap, a millimetre from the blank's face: the jaw closes onto it first.
      final inGap = obstruction(IN_JAW_GAP, viseSeat(), [jawEndX, blankHalfY + 0.0015, jawMidZ]);
      expectAlarm("a jaw stuck on clamp", RobotCellAlarm.ViseFailure, 15);
      clearedAfter("stuck jaw on clamp", inGap, clampConfirm);

      // Keep both jaw faults and the door jam in this exchange, leaving the
      // third cut for E-stop and the fourth for loss of air.
      // C5d: debris on the door rail stops the closing door short of its closed switch.
      final closeRequest = signalStep(RobotInterfaceChannels.REQUEST_DOOR_CLOSE);
      final closeConfirm = confirmAfter(closeRequest, RobotInterfaceChannels.DOOR_CLOSED);
      runUntil("the step before the next door close", () -> Present.of(mission).stepIndex >= closeRequest - 1, 120);
      check(machineSays(RobotInterfaceChannels.DOOR_OPEN),
        'the door is still open before the close (${machineJoints()})');
      final sliderFrame = partFrame("mill/doorSlider");
      final slider = boundsIn("mill/doorSlider", sliderFrame);
      // The door closes toward the slider's -X; the debris sits on the rail 50 mm ahead of it.
      final debris = obstruction(RAIL_DEBRIS, sliderFrame, [
        slider[0][0] - 0.05,
        (slider[0][1] + slider[1][1]) / 2,
        (slider[0][2] + slider[1][2]) / 2
      ]);
      expectAlarm("a jammed door", RobotCellAlarm.DoorJam, 15);
      clearedAfter("door jam", debris, closeConfirm);

      // C5b: an emergency stop of the mill mid-cut. The axes stop and the spindle loses drive torque.
      // This spindle has no brake, so it may coast behind the closed enclosure until the operator restarts.
      final cycleRequest = signalStep(RobotInterfaceChannels.CYCLE_START);
      check(cnc.completedStocks.length == 2, "the jaw and door faults leave the third cut for the mid-cut E-stop");
      final cycleComplete = confirmAfter(cycleRequest, RobotInterfaceChannels.CYCLE_COMPLETE);
      runUntil("the next cut", () -> Present.of(mission).stepIndex > cycleRequest && Present.of(cnc).currentLine > 0,
        120);
      final cutStart = now();
      runUntil("mid-cut", () -> now() > cutStart + 20, 30);
      final completedBefore = cnc.completedStocks.length;
      final cutPhases:Array<std.json.JsonValue> = [];
      var restartedDepth = Math.POSITIVE_INFINITY;
      function cutEvidence(label:String, saveTrace:Bool = false):Void {
        final cut = Present.of(cnc).stock;
        if (cut == null || cut.target == null) throw "Cut evidence lost the active stock or target";
        final captured = cut.stock.snapshot();
        final grids:Array<{
          axis:String,
          volume:Float,
          deepestRayGap:Float,
          source:Int,
          from:Array<Float>,
          to:Array<Float>
        }> = [];
        for (comparison in cut.stock.compareAll(cut.target)) {
          var deepest = 0;
          final size = comparison.largestGouge.length;
          for (i in 1...size) {
            if (comparison.largestGouge[i] > comparison.largestGouge[deepest]) deepest = i;
          }
          final source = size == 0 ? -1 : comparison.gougeSource[deepest];
          var from:Array<Float> = [];
          var to:Array<Float> = [];
          if (source >= 0
            && source < captured.history.length) {
            if (captured.history[source].motion is Path(Line(a, b))) {
              from = [a.x, a.y, a.z];
              to = [b.x, b.y, b.z];
            }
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
        final actual:{position:Array<Float>, rotation:Array<Float>} = @:privateAccess cut.stockPart.pose();
        final bodySeat = Present.of(mission).handling.liveConnectorFrame({
          occurrence: "mill/mill/vise/body",
          connector: "seat"
        });
        final relative = AssemblyFrames.compose(AssemblyFrames.inverse(bodySeat),
          AssemblyFrame(actual.position[0], actual.position[1], actual.position[2], actual.rotation[0],
          actual.rotation[1], actual.rotation[2], actual.rotation[3]));
        var depth:Null<GougeDepthEvidence.GougeMeasurement> = null;
        if (label == "finished-restarted-cut") {
          GougeDepthEvidence.controls();
          depth = StockCutEvidence.physicalDepth(Present.of(cnc), cut);
          restartedDepth = depth.maximumDepth;
        }
        final evidence = materia.project.CanonicalJson.toJsonValue({
          phase: label,
          time: now(),
          line: Present.of(cnc).currentLine,
          moves: captured.history.length,
          deviation: cut.deviation(),
          stockAtSeat: relative,
          grids: grids,
          physicalGouge: depth
        });
        cutPhases.push(evidence);
        println("tending cut evidence: " + materia.project.CanonicalJson.writeJson(evidence));
        final folder = std.process.Environment.variable("MATERIA_TEST_STOCK_TRACE");
        if (saveTrace && folder != null) {
          StockCutEvidence.write(Present.of(cnc), cut,
            Present.of(cnc).completedStocks[Present.of(cnc).completedStocks.length - 1].occurrence,
            captured.history, cutPhases, folder + "/restarted-cut.json");
        }
        captured.dispose();
      }
      cutEvidence("before-estop");
      final interruptedLine = checkCncMidCutStop(simulation, cnc);
      cutEvidence("stopped-before-restart");
      check(mission.failure == null && mission.stepIndex <= cycleComplete,
        'the robot waits for cycle completion during the mill emergency stop (step ${mission.stepIndex}, '
        + 'completion $cycleComplete, failure ${mission.failure})');
      check(simulation.restartToolpath(interruptedLine), 'the operator restarts the cut at line $interruptedLine');
      cutEvidence("restart-queued");
      runUntil("the restarted cut", () -> Present.of(mission).stepIndex > cycleComplete, 240);
      cutEvidence("finished-restarted-cut", true);
      check(cnc.completedStocks.length == completedBefore + 1, "the restarted cut finishes its part");
      final restarted = cnc.completedStocks[cnc.completedStocks.length - 1];
      check(restarted.collisions == 0, 'the restarted cut has no collisions (${restarted.collisions})');
      // A literal zero rejects finite CAM/stock round-off. Acceptance is 0.01 mm
      // physical depth against the CAD target; raw removed target volume is still reported.
      final restartedGouge = restarted.gouge;
      println('tending C5b gouge: maximum depth ${restartedDepth * 1000} mm, volume ${restartedGouge * 1e9} mm³ (depth bound 0.01 mm)');

      // C5c: the mill loses its air. Idle, the machine alarms and refuses the robot's request until the air is back;
      // mid-cut, it also holds the cut, which the operator restarts once the air is back.
      final millAir = "mill/airSupply";
      check(simulation.fluidSupplyIds().contains(millAir),
        'the mill\'s air supply is simulated (${simulation.fluidSupplyIds()})');
      final airUnclamp = signalStep(RobotInterfaceChannels.REQUEST_UNCLAMP);
      final airUnclampConfirm = confirmAfter(airUnclamp, RobotInterfaceChannels.UNCLAMPED);
      runUntil("the next unclamp", () -> Present.of(mission).stepIndex >= airUnclamp - 1, 300);
      simulation.setFluidSupplyPressure(millAir, 0.0);
      expectAlarm("air lost at the machine", RobotCellAlarm.AirPressureLow, 15);
      simulation.setFluidSupplyPressure(millAir, 600000.0);
      for (_ in 0...5) simulation.step();
      retry("air restored");
      runUntil("the unclamp after the air returned", () -> Present.of(mission).stepIndex > airUnclampConfirm, 30);

      final airCycle = signalStep(RobotInterfaceChannels.CYCLE_START);
      check(cnc.completedStocks.length == 3, "the fourth cut remains available for mid-cut loss of air");
      final airCycleComplete = confirmAfter(airCycle, RobotInterfaceChannels.CYCLE_COMPLETE);
      runUntil("the last cut", () -> Present.of(mission).stepIndex > airCycle && Present.of(cnc).currentLine > 0, 120);
      final lastCutStart = now();
      runUntil("mid-cut", () -> now() > lastCutStart + 20, 30);
      final airCompleted = cnc.completedStocks.length;
      simulation.setFluidSupplyPressure(millAir, 0.0);
      for (_ in 0...20) simulation.step();
      check(cnc.held() && cnc.interfaceAlarm == RobotInterfaceAlarm.AirPressureLow,
        'losing air mid-cut holds the cut and alarms (held ${cnc.held()}, alarm ${cnc.interfaceAlarm})');
      reportFault("mid-cut air loss holds and alarms");
      // Supply pressure is genuinely zero; the declared pilot checks must retain real jaw force.
      final airHeldStock = cnc.stock;
      if (airHeldStock == null) throw "Air-loss clamp proof lost its actual stock";
      final airHeldPart =
        cast(@:privateAccess airHeldStock.stockPart,
        materia.process.session.SimulationAssemblyParts.SimulationAssemblyPart);
      final airHeldHandle = airHeldPart.freeBody().handle.rawValue;
      final airJawLink = cncState.model.links.indexOf(cncState.model.joints[jawJoint].child);
      var retainedJawForce = 0.0;
      for (contact in cncState.runtime.contacts()) {
        if (contact.active && contact.wrenchValid
          && contact.linkIndex == airJawLink
          && contact.otherKind == materia.robot.runtime.RobotContactOtherKind.Object
          && contact.otherObject == airHeldHandle)
          {
          retainedJawForce += Math.max(0.0, -contact.force.dot(contact.normal));
        }
      }
      check(Math.abs(retainedJawForce - viseLoadDrives[0].extensionForce) <= 0.1 * viseLoadDrives[0].extensionForce,
        'Loss of upstream air retains p*A on the real blank (${retainedJawForce} N vs ${viseLoadDrives[0].extensionForce} N)');
      println('tending air-loss retained jaw force: $retainedJawForce N');
      final heldLine = cnc.currentLine;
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
      final faultDepths:Array<Float> = [];
      for (index in 0...cnc.completedStocks.length) {
        StockCutEvidence.finished(cnc, index);
        final depth = StockCutEvidence.finishedDepth(cnc, index);
        faultDepths.push(depth.maximumDepth);
        println('fault cut ${index + 1}: maximum gouge depth ${depth.maximumDepth * 1000} mm, '
          + 'volume ${cnc.completedStocks[index].gouge * 1e9} mm³');
      }
      for (index in 0...faultDepths.length) {
        check(faultDepths[index] <= GougeDepthEvidence.MAXIMUM_DEPTH,
          'fault cut ${index + 1} maximum gouge depth ${faultDepths[index] * 1000} mm <= 0.01 mm against CAD');
      }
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

  /** Play prepares on a worker; UI frames, cancellation and transport remain usable. */
  public static function checkTendingInteractive(_root:String):Void {
    final generated = MachineTendingSceneFixture.loadCell();
    final work = "/tmp/materia-tending-interactive-" + std.process.Environment.id();
    std.fs.Files.createDirectory(work).unwrap();
    final fonts = FontCollection.create();
    fonts.add(tests.TestPaths.font());
    final editor = EditorApp(fonts, work + "/workspace.json");
    ApplicationSimulation.of(editor).backgroundPacing = true;
    var stopGate:Null<std.thread.Semaphore> = null;
    try {
      editor.session.openGeneratedProject(generated, null);
      editor.documentChanged();
      final queued = std.time.Clock.unixTime();
      editor.commands.execute("sim.play");
      final playMilliseconds = (std.time.Clock.unixTime() - queued) * 1000;
      check(materia.sim.ui.SimulationHostState.of(editor).simulationBuild != null,
        "Play queues preparation without building on the UI thread");
      editor.cancelSimulationBuild();
      var deadline = std.time.Clock.unixTime() + 60.0;
      while (materia.sim.ui.SimulationHostState.of(editor).simulationBuild != null
        && std.time.Clock.unixTime() < deadline) {
        editor.tick();
        std.time.Clock.sleep(0.001);
      }
      check(materia.sim.ui.SimulationHostState.of(editor).simulationBuild == null
        && !ApplicationSimulation.of(editor).isActive(),
        "Cancelled preparation installs no partial simulation");
      editor.commands.execute("sim.play");
      var frames = 0;
      var slowestFrame = 0.0;
      deadline = std.time.Clock.unixTime() + 60.0;
      while (materia.sim.ui.SimulationHostState.of(editor).simulationBuild != null
        && std.time.Clock.unixTime() < deadline) {
        final started = std.time.Clock.unixTime();
        editor.tick();
        editor.submit(LayoutFrame(1320.0, 900.0));
        slowestFrame = Math.max(slowestFrame, std.time.Clock.unixTime() - started);
        frames++;
        std.time.Clock.sleep(0.005);
      }
      check(materia.sim.ui.SimulationHostState.of(editor).simulationBuild == null
        && ApplicationSimulation.of(editor).isRunning(),
        "Completed preparation starts background playback: "
        + editor.logLines.join(" | ") + "; simulation error=" + ApplicationSimulation.of(editor).error);
      check(frames > 0, "The editor renders while simulation preparation is pending");
      final simulation = ApplicationSimulation.of(editor);
      final installedCameras:SimulatedCameras = Present.of(simulation.cameras);
      check(installedCameras != null, "Background installation transfers the live cameras");
      check(@:privateAccess installedCameras.host == simulation,
        "Installed cameras read live poses from the receiving application");
      check(@:privateAccess installedCameras.scene == EditorSceneSimulationHost.of(editor.scene),
        "Installed cameras render the receiving editor scene");
      check(simulation.fluidSupplyIds().length > 0, "Background installation transfers the physical fluid supplies");
      deadline = std.time.Clock.unixTime() + 15.0;
      while (simulation.capturePresentationSnapshot().simulationTime < 0.2 && std.time.Clock.unixTime() < deadline) {
        editor.tick();
        editor.submit(LayoutFrame(1320.0, 900.0));
        std.time.Clock.sleep(0.005);
      }
      check(simulation.capturePresentationSnapshot().simulationTime >= 0.2 && simulation.error == null,
        "Background playback advances and publishes complete presentation snapshots: simulation error="
        + simulation.error);
      editor.commands.execute("sim.pause");
      final paused = Present.of(simulation.activeSession()).simulationTime();
      std.time.Clock.sleep(0.02);
      check(Present.of(simulation.activeSession()).simulationTime() == paused, "Pause joins playback before returning");
      editor.commands.execute("sim.step");
      check(Present.of(simulation.activeSession()).simulationTime() > paused,
        "Paused playback can step on the UI owner");
      editor.commands.execute("sim.reset");
      check(Present.of(simulation.activeSession()).simulationTime() == 0, "Reset restores the fixed simulation clock");
      // Queue the controlled delay while playback is paused, before its first tick can
      // start motion planning. Otherwise waiting for that plan races the Stop test setup.
      final entered = std.thread.Semaphore();
      stopGate = std.thread.Semaphore();
      final gate = stopGate;
      @:privateAccess simulation.playbackState.withVoid(s -> s.commands.push(() -> {
        entered.release();
        gate.tryAcquire(10.0);
      }));
      editor.commands.execute("sim.play");
      deadline = std.time.Clock.unixTime() + 60.0;
      while (materia.sim.ui.SimulationHostState.of(editor).simulationBuild != null
        && std.time.Clock.unixTime() < deadline) {
        editor.tick();
        std.time.Clock.sleep(0.001);
      }
      check(simulation.isRunning(), "Playback starts before the delayed Stop check: " + editor.logLines.join(" | "));
      final pbDiag = @:privateAccess simulation.playbackState.with(s -> {failure: s.failure,
        queued: s.commands.length});
      check(entered.tryAcquire(5.0),
        "The controlled playback delay starts: "
        + editor.logLines.join(" | ") + "; error=" + simulation.error + "; playback="
        + pbDiag.failure + "; active=" + @:privateAccess simulation.playbackActive + "; queued="
        + pbDiag.queued + "; time="
        + Present.of(simulation.activeSession()).simulationTime());
      final stopStarted = std.time.Clock.unixTime();
      editor.commands.execute("sim.stop");
      final stopMilliseconds = (std.time.Clock.unixTime() - stopStarted) * 1000;
      check(materia.sim.ui.SimulationHostState.of(editor).simulationStop != null,
        "Stop queues shutdown without joining playback");
      check(stopMilliseconds < 100, "Stop returns promptly while playback is still busy");
      final shutdown = materia.sim.ui.SimulationHostState.of(editor).simulationStop;
      editor.commands.execute("sim.play");
      editor.commands.execute("sim.reset");
      editor.commands.execute("sim.step");
      editor.commands.execute("sim.stop");
      check(materia.sim.ui.SimulationHostState.of(editor).simulationStop == shutdown
        && materia.sim.ui.SimulationHostState.of(editor).simulationBuild == null,
        "Transport commands cannot replace or restart an in-flight shutdown");
      var stopFrames = 0;
      var slowestStopFrame = 0.0;
      for (_ in 0...5) {
        final frameStarted = std.time.Clock.unixTime();
        editor.tick();
        editor.submit(LayoutFrame(1320.0, 900.0));
        slowestStopFrame = Math.max(slowestStopFrame, std.time.Clock.unixTime() - frameStarted);
        stopFrames++;
      }
      check(materia.sim.ui.SimulationHostState.of(editor).simulationStop != null,
        "UI frames continue while shutdown waits for playback");
      gate.release();
      stopGate = null;
      deadline = std.time.Clock.unixTime() + 30.0;
      while (materia.sim.ui.SimulationHostState.of(editor).simulationStop != null
        && std.time.Clock.unixTime() < deadline) {
        final frameStarted = std.time.Clock.unixTime();
        editor.tick();
        editor.submit(LayoutFrame(1320.0, 900.0));
        slowestStopFrame = Math.max(slowestStopFrame, std.time.Clock.unixTime() - frameStarted);
        stopFrames++;
        std.time.Clock.sleep(0.001);
      }
      check(materia.sim.ui.SimulationHostState.of(editor).simulationStop == null && !simulation.isActive()
        && !simulation.isRunning(),
        "Async Stop retires playback and native worlds: " + editor.logLines.join(" | "));
      check(editor.logLines.contains("Returned to design mode"),
        "Stop returns to design after all retirement workers finish");
      // A second build must not overlap the process-wide planner shutdown, and app close drains retirement.
      editor.commands.execute("sim.play");
      deadline = std.time.Clock.unixTime() + 60.0;
      while (materia.sim.ui.SimulationHostState.of(editor).simulationBuild != null
        && std.time.Clock.unixTime() < deadline) {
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
      stopGate?.release();
      editor.dispose();
      fonts.dispose();
      throw error;
    }
    editor.dispose();
    fonts.dispose();
  }

  /** The playable tending cell on MuJoCo, built from its project with its saved mission checked. */
  public static function openTendingCell(_root:String,
      ?variant:String,
      performance:Bool = false):{
        session:ProjectDocumentSession,
        simulation:ApplicationSimulation,
        loadSeconds:Float,
        buildSeconds:Float,
        loadControl:Null<ProjectLoadControl>
      } {
    final loadStarted = std.time.Clock.unixTime();
    final loadControl = performance ? ProjectLoadControl() : null;
    final generated = MachineTendingSceneFixture.loadCell(variant, loadControl);
    final loadSeconds = std.time.Clock.unixTime() - loadStarted;
    final savedMission = Present.of(generated.missions)[0];
    if (savedMission == null
      || savedMission.steps.length == 0) {
      throw "The playable tending project does not save its robot mission";
    }
    TendingMissionChecks.check(savedMission);
    for (step in savedMission.steps) {
      if (step.kind == "pick" || step.kind == "place") {
        check(step.yaw == null
          && step.toolYaw != null && Math.isFinite(step.toolYaw),
          "each reach-certified tending grasp saves its tool roll separately from part heading");
      }
    }
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    final buildStarted = std.time.Clock.unixTime();
    if (!simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
      final error = simulation.error;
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

  /** Nominal material removed by the checked bearing-block toolpath, in cubic metres. */
  public static function expectedBearingBlockRemoval():Float return (Math.PI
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
