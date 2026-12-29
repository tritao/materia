package app;

import BenchMill;
import RobotKitRuntime;
import app.MachineTendingProjectTests.TendingCheck;
import app.ProjectSourceTestSupport.check;
import app.ProjectSourceTestSupport.checkJawOccurrencePoses;
import app.ProjectSourceTestSupport.heldSnapshot;
import app.ProjectSourceTestSupport.requiredAssemblyDefinition;
import app.ProjectSourceTestSupport.singleHandlingChannel;
import app.headless.MateriaProjectRunner;
import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cnc.controller.RobotCellAlarm;
import materia.cnc.controller.RobotInterfaceAlarm;
import materia.cnc.controller.RobotInterfaceChannels;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.robotics.DualArmGripperTool;
import materia.process.session.AssemblyRobot;
import materia.process.session.CellSignals;
import materia.process.session.MissionHandling;
import materia.process.session.MissionPlayer;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.scene.ProjectSceneId;
import materia.robot.core.Robot;
import materia.robot.execution.ProcessEventValue;
import materia.toolpath.motion.CncProgramPlayer;
import materia.toolpath.motion.CncSessionProvider;
import std.Int64;

@:access(materia.process.session.MissionPlayer)
@:access(materia.process.session.MissionHandling)
@:access(materia.process.session.MissionWelding)
@:access(materia.motion.robot.ManipulatorMotion)
@:access(materia.motion.robot.PlanExecutor)
@:access(materia.process.WeldingPlanRunner)
@:access(app.simulation.ApplicationSimulation) @:access(materia.sim.runtime.SimulationRuntime)
@:access(materia.robot.control.CellSignalBus)
@:access(materia.process.session.CellSignals)
@:access(materia.robot.runtime.RuntimeRobotAdapter)
@:access(materia.toolpath.motion.ToolpathPlayer)
@:access(materia.toolpath.motion.CncProgramPlayer)
/** Full physical production, route, vise, exchange, and offset-tray checks for the machine-tending cell. */
class MachineTendingProductionTests {
  /** MT14 C6: measured first clamp to fourth outfeed of the four-part job, seconds (machine-tending PLAN). */
  static inline final TENDING_FOURTH_OUTFEED_SECONDS:Float = 284.06;

  /** Four real blank-to-outfeed cycles through the saved robot mission and wired CNC interface. */
  public static function checkMachineTending(root:String, scope:TendingCheck):Void {
    TendingCyclePlan.TendingCyclePlanChecks.run();
    final cell = MachineTendingProjectTests.openTendingCell(root,
      scope == TendingCheck.OffsetTrays ? "offset-trays" : null,
      scope == TendingCheck.Performance);
    final session = cell.session;
    final simulation = cell.simulation;
    try {
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      final cnc = CncSessionProvider.player(simulation);
      if (mission == null || cnc == null) throw "Playable tending project lost its mission or CNC player";
      final jawDefinition = requiredAssemblyDefinition(session.projectAssemblyDefinition);
      checkJawOccurrencePoses(session,
        simulation,
        jawDefinition,
        AssemblyState(jawDefinition, session.projectAssemblyState),
        "mill/mill/vise");
      if (scope == TendingCheck.Performance) {
        var feedSeconds = 0.0;
        var physicsSeconds = 0.0;
        var presentationSeconds = 0.0;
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
          final started = std.time.Clock.unixTime();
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
      MachineTendingProjectTests.checkTendingHandlingOrientations(mission);
      // MT14 C4: each gripper channel carries its parts by contact physics, observed on every tick from here.
      final carryEvidence = GripperCarryEvidence.attach(simulation, mission);
      // MT13: the wrist camera's calibration and each blank it measures, against the CAD mount and the parts' truth.
      final cameraEvidence = CameraEvidence.attach(simulation, mission);
      if (scope == TendingCheck.Reach) {
        simulation.clear();
        return;
      }
      if (scope == TendingCheck.Vise) {
        final nativeSession = simulation.activeSession();
        final freeBlank = simulation.environmentObject("project:infeed/blank-0-0");
        var station:Null<materia.project.SceneArtifact.SceneArtifactPlace> = null;
        for (step in mission.mission.steps) {
          if (station == null && step.kind == "place") station = step.at;
        }
        if (nativeSession == null || freeBlank == null || station == null) throw "Vise seating fixture is incomplete";
        final drives = [for (drive in cnc.robot.blueprint.cylinderDrives) if (cnc.robot.model.joints[drive.joint].id
          == "mill/mill/vise/jaw") drive];
        if (drives.length != 1) throw "Vise seating fixture needs one real cylinder";
        final drive = drives[0];
        final retract = drive.channelB;
        if (retract == null) throw "Vise seating fixture needs two valve coils";
        cnc.robot.runtime.writeDigitalOutput(drive.channelA, false);
        cnc.robot.runtime.writeDigitalOutput(retract, true);
        for (_ in 0...100) nativeSession.step();
        final openJaw = cnc.robot.runtime.snapshot().q.get(drive.joint);
        final seat = mission.handling.liveConnectorFrame(station);
        final blankPart = mission.assemblyParts.get("project:infeed/blank-0-0");
        final center = blankPart.center;
        final at = AssemblyFrames.transformPoint(seat, center[0], center[1], center[2]);
        freeBlank.setPoseForNextTick(materia.spatial.Transform3(at.x,
          at.y,
          at.z + 0.001,
          seat.qx,
          seat.qy,
          seat.qz,
          seat.qw));
        for (_ in 0...100) nativeSession.step();
        final before = mission.handling.partFrame("infeed/blank-0-0");
        cnc.robot.runtime.writeDigitalOutput(retract, false);
        cnc.robot.runtime.writeDigitalOutput(drive.channelA, true);
        for (_ in 0...100) nativeSession.step();
        final after = mission.handling.partFrame("infeed/blank-0-0");
        final jawTravel = cnc.robot.runtime.snapshot().q.get(drive.joint) - openJaw;
        final normal = materia.spatial.Quat(after.qx,
          after.qy, after.qz, after.qw).conjugate().rotate(materia.spatial.Vec3(0,
          0,
          1));
        println('vise contact seating: before=${[before.x,before.y,before.z,before.qx,before.qy,before.qz,before.qw]} '
          + 'after=${[after.x,after.y,after.z,after.qx,after.qy,after.qz,after.qw]} normal=${normal.toArray()}');
        check(normal.z >= 1 - 1e-6, "The real pneumatic vise keeps a seated free blank aligned for machining");
        check(jawTravel > 0.0025 && jawTravel < 0.0035,
          'The real clamp closes onto the preset blank rather than an empty stroke ($jawTravel m)');
        // MT14 C2: the real blank, not a joint limit, takes p·A through the moving jaw, and the clamp holds it
        // under the cut's peak tooth force pushed along each horizontal axis in turn. The load also bends the table
        // drives the vise rides on, so the blank's slip is measured against the vise and that deflection apart from it.
        final jawJoints = [for (joint in cnc.robot.model.joints) if (joint.id == "mill/mill/vise/jaw") joint];
        if (jawJoints.length != 1) throw "Vise seating fixture lost its jaw joint";
        final jawLink = cnc.robot.model.links.indexOf(jawJoints[0].child);
        final blankHandle = freeBlank.handle.rawValue;
        function jawContacts():Array<materia.robot.runtime.RobotContact> return [
          for (contact in Present.of(cnc).robot.runtime.contacts())
            if (contact.active && contact.otherKind == materia.robot.runtime.RobotContactOtherKind.Object
            && contact.otherObject == blankHandle) contact
        ];
        var clampForce = 0.0;
        for (_ in 0...20) {
          nativeSession.step();
          for (contact in jawContacts()) {
            if (contact.linkIndex == jawLink && contact.wrenchValid)
              clampForce += Math.max(0.0, -contact.force.dot(contact.normal)) / 20;
          }
        }
        check(Math.abs(clampForce - drive.extensionForce) <= drive.extensionForce * 0.1,
          'the moving jaw presses the real blank with p·A within 10% (${clampForce} N against ${drive.extensionForce} N)');
        final cut = BearingBlockJob.peakToothForce(BenchMill(true, false));
        final viseOccurrence = station.occurrence;
        final handling = mission.handling;
        final blankInVise =
          () -> AssemblyFrames.compose(AssemblyFrames.inverse(handling.designFrame(viseOccurrence)),
          handling.partFrame("infeed/blank-0-0"));
        final held = blankInVise();
        final viseHeld = handling.designFrame(viseOccurrence);
        var worst = 0.0;
        var deflection = 0.0;
        var stillGripped = true;
        function distance(a:AssemblyFrame,
            b:AssemblyFrame):Float
          return Math.sqrt(Math.pow(a.x - b.x, 2) + Math.pow(a.y - b.y, 2) + Math.pow(a.z - b.z, 2));
        for (direction in [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [-1.0, 0.0, 0.0], [0.0, -1.0, 0.0]]) {
          for (_ in 0...20) {
            freeBlank.pushForNextTick([for (axis in direction) axis * cut], [0.0, 0.0, 0.0]);
            nativeSession.step();
          }
          worst = Math.max(worst, distance(blankInVise(), held));
          deflection = Math.max(deflection, distance(handling.designFrame(viseOccurrence), viseHeld));
          if ([for (contact in jawContacts()) if (contact.linkIndex == jawLink) contact].length == 0)
            stillGripped = false;
          for (_ in 0...10) nativeSession.step();
        }
        check(worst <= 2e-5 && stillGripped,
          'the clamped blank holds under the ${cut} N peak tooth force along each axis (slipped ${worst * 1000} mm in the vise)');
        println('vise clamp on the real blank: ${clampForce} N against p·A ${drive.extensionForce} N; '
          + '${cut} N cutting load slips it ${worst * 1000} mm in the vise, which deflects ${deflection * 1000} mm');
        simulation.dispose();
        session.dispose();
        return;
      }
      // Startup includes confirmed door and vise opening, insertion and clamping; use one bounded route
      // budget for nominal startup and for resuming after injected faults.
      final routeTickBudget = Math.ceil(120.0 / simulation.timestep);
      MachineTendingInterfaceTests.checkTendingAlarmClassification();
      final blank = simulation.environmentObject("project:infeed/blank-0-0");
      if (blank == null) throw "Tending cell has no free first infeed blank";
      final blankVisuals = simulation.capturePresentationSnapshot().environment;
      final blankPose = [for (entry in blankVisuals) if (entry.id == "project:infeed/blank-0-0") entry];
      if (blankPose.length != 1) throw "Tending cell could not capture its initial blank pose";
      final originalBlank = materia.spatial.Transform3(blankPose[0].position[0],
        blankPose[0].position[1],
        blankPose[0].position[2],
        blankPose[0].rotation[0],
        blankPose[0].rotation[1],
        blankPose[0].rotation[2],
        blankPose[0].rotation[3]);
      if (scope == TendingCheck.Route || scope == TendingCheck.RealtimeRoute) {
        final realtime = scope == TendingCheck.RealtimeRoute;
        if (realtime) simulation.start();
        function advanceRoute():Void {
          if (realtime) {
            final current = Present.of(mission).mission.steps[Present.of(mission).stepIndex];
            // Slow frames during the door handshake must not age CNC brake
            // feedback faster than the simulated door and controller advance.
            if (current.kind == "waitFor"
              && current.waitFor != null
              && current.waitFor.name == RobotInterfaceChannels.DOOR_OPEN) {
              std.time.Clock.sleep(0.04);
            }
            simulation.runTicks(1);
          } else {
            simulation.step();
          }
        }
        var clampCommand = -1;
        for (index in 0...mission.mission.steps.length) {
          final step = mission.mission.steps[index];
          if (step.kind == "signal"
            && step.signal != null && step.signal.name == RobotInterfaceChannels.REQUEST_CLAMP && step.signal.value) {
            clampCommand = index;
            break;
          }
        }
        if (clampCommand < 0) throw "Tending route has no seated-clamp command";
        var clampConfirmed = -1;
        for (index in clampCommand...mission.mission.steps.length) {
          final step = mission.mission.steps[index];
          if (step.kind == "waitFor" && step.waitFor != null && step.waitFor.name == RobotInterfaceChannels.CLAMPED) {
            clampConfirmed = index;
            break;
          }
        }
        if (clampConfirmed < 0) throw "Tending route has no physical clamp confirmation";
        var routeTicks = 0;
        var checkedPayloadCarrier = false;
        while (mission.stepIndex <= clampConfirmed && mission.failure == null && routeTicks < routeTickBudget) {
          advanceRoute();
          routeTicks++;
          if (!checkedPayloadCarrier
            && MachineTendingProjectTests.checkTendingPayloadCarriers(mission) > 0) {
            checkedPayloadCarrier = true;
          }
        }
        final signals = simulation.signalBus();
        var doorOpen = false;
        if (signals != null) {
          doorOpen = switch signals.input("robotController", RobotInterfaceChannels.DOOR_OPEN) {
            case Digital(value):
              value;
            case _:
              false;
          };
        }
        final clamped = signals != null && switch signals.input("robotController", RobotInterfaceChannels.CLAMPED) {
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
          final step = mission.mission.steps[index];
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
        final doorClosed = signals != null && switch signals.input("robotController",
          RobotInterfaceChannels.DOOR_CLOSED) {
            case Digital(value):
              value;
            case _:
              false;
          };
        check(mission.stepIndex == cycleCommand && mission.failure == null
          && doorClosed && materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length == 0
          && cnc.completedStocks.length == 0,
          "The startup route reaches machining readiness with the door closed and the gripper empty");
        final placed = mission.handling.partFrame("infeed/blank-0-0");
        final stockAxis = materia.spatial.Quat(placed.qx,
          placed.qy, placed.qz, placed.qw).conjugate().rotate(materia.spatial.Vec3(0,
          0,
          1));
        check(stockAxis.z >= 1 - 1e-6,
          'The robot seats and clamps its blank within the machining alignment bound (${stockAxis.toArray()})');
        println('tending startup route: blank seated and clamped at ${Present.of(simulation.activeSession()).simulationTime()} s');
        simulation.dispose();
        session.dispose();
        return;
      }
      blank.setPoseForNextTick(materia.spatial.Transform3(3.0, 3.0, 3.0));
      check(simulation.emergencyStopRobot(mission.robotId()),
        "the tending cell accepts a targeted emergency stop for its robot");
      for (_ in 0...5) {
        if (mission.failure != null) break;
        simulation.step();
      }
      check(mission.failure != null && mission.alarmCode == RobotCellAlarm.EmergencyStop,
        'an emergency stop fails the active mission with the stable emergency alarm code '
        + '(failure=${mission.failure}, alarm=${mission.alarmCode}, step=${mission.stepIndex}, status=${mission.statusLabel(true)})');
      final completedBeforeRecovery = mission.completed;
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
      final failedLook = mission.mission.steps[mission.stepIndex].look;
      check(mission.failure != null && mission.alarmCode == RobotCellAlarm.EmptyInfeed
        && mission.mission.steps[mission.stepIndex].kind == "look"
        && failedLook != null && failedLook.purpose == "measure",
        'an empty infeed pocket stops at measurement before grasp with the stable empty-infeed alarm '
        + '(failure=${mission.failure}, alarm=${mission.alarmCode}, step=${mission.stepIndex})');
      final completedBeforeRestock = mission.completed;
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
        final step = mission.mission.steps[index];
        if (step.kind == "pick" && step.at != null && step.at.occurrence == "infeed/blank-0-0") {
          firstPick = index;
          break;
        }
      }
      if (firstPick < 0) throw "Tending mission has no first infeed pick to fault-inject";
      var approachTicks = 0;
      final approachTimeout = (mission.stepIndex >= 0 && mission.stepIndex
        < mission.mission.steps.length) ? mission.mission.steps[mission.stepIndex].timeoutSeconds : null;
      final approachLimit = approachTimeout == null ? 2000 : (approachTimeout / 0.01).toInt() + 1;
      while (mission.stepIndex < firstPick && mission.failure == null && approachTicks < approachLimit) {
        simulation.step();
        approachTicks++;
      }
      check(mission.stepIndex == firstPick && mission.failure == null,
        'the mission confirms infeed presence and reaches its first pick after empty-slot recovery '
        + '(failure=${mission.failure}, step=${mission.stepIndex}, completed=${mission.completed}, '
        + 'ticks=$approachTicks/$approachLimit, runner=${mission.runner.status()})');
      final firstPickStep = mission.mission.steps[firstPick];
      final originalPickTimeout = firstPickStep.timeoutSeconds;
      final retryLimit = originalPickTimeout == null ? 2000 : (originalPickTimeout / simulation.timestep).toInt() + 1;
      var closeTicks = 0;
      var closeRequested = false;
      while (mission.failure == null && !closeRequested && closeTicks < retryLimit) {
        simulation.step();
        closeTicks++;
        final closeCoil = mission.robot.runtime.channelValue(DualArmGripperTool.TOOL_CHANNEL_A);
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
      blank.setPoseForNextTick(materia.spatial.Transform3(3.0, 3.0, 3.0));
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
      var retryTicks = 0;
      var retryOpened = false;
      while ((mission.failure != null || mission.stepIndex <= firstPick) && retryTicks < retryLimit) {
        simulation.step();
        retryTicks++;
        for (frame in mission.robot.runtime.snapshot().sensors.toArray()) {
          if (frame.sensorId
            == "arm/tool/gripperA/jaw-open" && frame.values.length > 0 && frame.values.get(0) >= 0.5) {
            retryOpened = true;
          }
        }
        if (mission.failure != null && !mission.recoveryPending) break;
      }
      check(mission.failure == null && mission.stepIndex > firstPick,
        'the restored blank is physically grasped after retrying the failed pick '
        + '(failure=${mission.failure}, step=${mission.stepIndex}, completed=${mission.completed}, '
        + 'ticks=$retryTicks/$retryLimit, runner=${mission.runner.status()})');
      check(retryOpened, "Retry opens the empty latched gripper before its new physical grasp");
      MachineTendingProjectTests.checkContactHeldZone(simulation, mission, cnc, blank);
      println('tending recovery: emergency stop, empty infeed and missed grasp passed at ${Present.of(simulation.activeSession()).simulationTime()} s');
      final carriedVisuals = simulation.capturePresentationSnapshot().environment;
      final carriedPose = [for (entry in carriedVisuals) if (entry.id == "project:infeed/blank-0-0") entry];
      if (carriedPose.length != 1) throw "The first blank disappeared before the part-drop fault check";
      final beforeDrop = materia.spatial.Transform3(carriedPose[0].position[0],
        carriedPose[0].position[1],
        carriedPose[0].position[2],
        carriedPose[0].rotation[0],
        carriedPose[0].rotation[1],
        carriedPose[0].rotation[2],
        carriedPose[0].rotation[3]);
      final gripperOccurrence = "arm/" + DualArmGripperTool.GRIPPER_A_BODY;
      final gripperPart = mission.robot.part("project:" + gripperOccurrence);
      final gripperFrame = mission.robot.toolFrames.get(gripperOccurrence);
      if (gripperFrame == null) throw "The first gripper has no TCP for part-drop recovery";
      final recoveredPhysics = simulation.simulation;
      if (recoveredPhysics == null) throw "Part-drop recovery has no physical simulation";
      function gripperTcpPose():materia.spatial.Transform3 {
        final link = Present.of(recoveredPhysics).linkPose(gripperPart.robotIndex, gripperPart.linkIndex);
        return materia.spatial.Transform3.fromArrays(link.position,
          link.rotation).compose(materia.spatial.Transform3.fromArrays(Present.of(gripperFrame).position,
          Present.of(gripperFrame).rotation));
      }
      final blankBeforeDrop = materia.spatial.Transform3.fromArrays([beforeDrop.x, beforeDrop.y, beforeDrop.z],
        [beforeDrop.qx, beforeDrop.qy, beforeDrop.qz, beforeDrop.qw]);
      final gripperToBlank = gripperTcpPose().inverse().compose(blankBeforeDrop);
      mission.robot.runtime.writeDigitalOutput(DualArmGripperTool.TOOL_CHANNEL_A, false);
      for (_ in 0...150) {
        if (mission.failure != null) break;
        simulation.step();
      }
      check(mission.failure != null && mission.alarmCode == RobotCellAlarm.PartDropped,
        "a physical jaw opening while carrying latches the stable part-dropped alarm");
      check(!materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation)
        .contains("project:infeed/blank-0-0"),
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
      final restoredBlank = gripperTcpPose().compose(gripperToBlank);
      blank.setPoseForNextTick(materia.spatial.Transform3(restoredBlank.translation().x,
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
      for (index in 0...mission.robot.model.joints.length) {
        if (mission.robot.model.joints[index].id
          == "arm/tool/gripperA/jaw-left-slide") {
          recoveredJaw = index;
        }
      }
      if (recoveredJaw < 0) throw "Part-drop recovery has no physical jaw joint";
      final recoveredFingers = [
        mission.robot.part("project:arm/tool/gripperA/fingerLeft").linkIndex,
        mission.robot.part("project:arm/tool/gripperA/fingerRight").linkIndex
      ];
      for (_ in 0...150) {
        // The operator supports the recovered blank while closing the jaws.
        // Entering the width switch's band alone does not establish a grasp.
        if (settledGripSeconds == 0.0) {
          blank.setPoseForNextTick(materia.spatial.Transform3(restoredBlank.translation().x,
            restoredBlank.translation().y,
            restoredBlank.translation().z,
            restoredBlank.rotation().x,
            restoredBlank.rotation().y,
            restoredBlank.rotation().z,
            restoredBlank.rotation().w));
        }
        simulation.step();
        final recoverySnapshot = mission.robot.runtime.snapshot();
        var widthConfirmed = false;
        for (frame in recoverySnapshot.sensors.toArray()) {
          if (frame.sensorId == "arm/tool/gripperA/gripped"
            && frame.values.length > 0 && frame.values.get(0) >= 0.5) {
            widthConfirmed = true;
          }
        }
        final fingerContact = [false, false];
        for (contact in recoveredPhysics.robotContacts(mission.robot.runtime)) {
          final finger = recoveredFingers.indexOf(contact.linkIndex);
          if (contact.active && contact.otherKind == materia.robot.runtime.RobotContactOtherKind.Object
            && contact.otherObject == blank.handle.rawValue && finger >= 0) {
            fingerContact[finger] = true;
          }
        }
        if (widthConfirmed && fingerContact[0] && fingerContact[1]
          && Math.abs(recoverySnapshot.dq.get(recoveredJaw)) < 0.005) {
          settledGripSeconds += simulation.timestep;
        }
        else {
          settledGripSeconds = 0.0;
        }
        gripRestored = settledGripSeconds >= 0.05;
        if (gripRestored) break;
      }
      check(gripRestored, "the recovered blank is supported by both settled physical jaws after operator support ends");
      check(materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation)
        .contains("project:infeed/blank-0-0"),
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
        final bus = simulation.signalBus();
        if (bus == null) return false;
        return switch bus.input("robotController", name) {
          case Digital(value):
            value;
          case _:
            false;
        };
      }
      function cncRequest(name:String):Bool {
        final bus = simulation.signalBus();
        if (bus == null) return false;
        return switch bus.input("mill/cncController", name) {
          case Digital(value):
            value;
          case _:
            false;
        };
      }
      var doorCommand = -1;
      var doorWait = -1;
      for (index in 0...mission.mission.steps.length) {
        final step = mission.mission.steps[index];
        if (step.kind == "signal" && step.signal != null && step.signal.name == RobotInterfaceChannels.REQUEST_DOOR_OPEN
          && step.signal.value && doorCommand < 0) {
          doorCommand = index;
        }
        if (step.kind == "waitFor" && step.waitFor != null
          && step.waitFor.name == RobotInterfaceChannels.DOOR_OPEN && doorWait < 0) {
          doorWait = index;
        }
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
      final robotIds = simulation.simulatedRobotIds();
      for (index in 0...robotIds.length) {
        if (robotIds[index].endsWith(":mill/cncController")) cncRobotIndex = index;
      }
      final doorJoint = cnc.robot.robot.description().joints.indexOf("mill/door");
      if (cncRobotIndex < 0
        || doorJoint < 0) {
        throw "Tending cell has no CNC door joint to hold against the open request";
      }
      final physics = simulation.simulation;
      if (physics == null) throw "Tending door fault has no physical simulation to jam";
      final doorPart = cnc.robot.part("project:mill/doorRight");
      final doorFrame = AssemblyRobot.partPose(physics, doorPart);
      final doorCenterOffset = AssemblyRobot.rotate(doorFrame.rotation, doorPart.center);
      final stopHalf:Array<Float> = [0.003, 0.006, 0.025];
      final stopOffset = AssemblyRobot.rotate(doorFrame.rotation, [0.0125 + stopHalf[0] + 0.0002, 0.0, 0.0]);
      final stopCenter = [for (axis in 0...3) doorFrame.position[axis] + doorCenterOffset[axis] + stopOffset[axis]];
      final jammedSession = simulation.activeSession();
      if (jammedSession == null) throw "Tending door fault lost its simulation session";
      jammedSession.stop();
      // A fixed stop sits 0.2 mm beyond the closed door's right edge. The powered
      // cylinder must meet real contact and fail to reach the open limit switch.
      final doorStop = jammedSession.createObject(nativekit.sim.MotionType.Static,
        nativekit.sim.SimShape.box(stopHalf[0], stopHalf[1], stopHalf[2]),
        materia.spatial.Transform3(stopCenter[0],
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
      final beforeDoorRetry = mission.completed;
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
      final doorContacts:Array<String> = [];
      if (mission.failure != null
        || !cellSignal(RobotInterfaceChannels.DOOR_OPEN)) {
        for (contact in physics.robotContacts(cnc.robot.runtime)) {
          if (!contact.active || contact.linkIndex != doorPart.linkIndex) continue;
          var other = "world";
          switch contact.otherKind {
            case materia.robot.runtime.RobotContactOtherKind.Object:
              other = 'object ${contact.otherObject}';
              for (entry in simulation.simulatedObjects) {
                if (entry.object.handle.rawValue
                  == contact.otherObject) {
                  other = entry.id;
                }
              }
            case materia.robot.runtime.RobotContactOtherKind.RobotLink:
              other = 'robot ${contact.otherRobot}/link ${contact.otherLink}';
              if (contact.otherRobot >= 0 && contact.otherRobot < simulation.simulatedLinks.length) {
                final links = simulation.simulatedLinks[contact.otherRobot];
                if (contact.otherLink >= 0 && contact.otherLink
                  < links.length) {
                  other = simulation.simulatedIds[contact.otherRobot] + "/" + links[contact.otherLink];
                }
              }
            case _:
              {}
          }
          doorContacts.push('$other (${contact.distance * 1000} mm)');
        }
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
      final beforeCycleRetry = mission.completed;
      check(simulation.retryFailedStep(), "clearing the invalid cycle request makes the failed step recoverable");
      for (_ in 0...20) {
        simulation.step();
        if (mission.failure == null) break;
      }
      check(mission.failure == null && mission.completed == beforeCycleRetry,
        "cycle-interlock recovery clears the PLC alarm and resumes the same mission step");
      println('tending recovery: physical door jam and CNC interlock passed at ${Present.of(simulation.activeSession()).simulationTime()} s');

      var clampCommand = -1;
      var clampWait = -1;
      for (index in 0...mission.mission.steps.length) {
        final step = mission.mission.steps[index];
        if (step.kind == "signal" && step.signal != null && step.signal.name == RobotInterfaceChannels.REQUEST_CLAMP
          && step.signal.value && clampCommand < 0) {
          clampCommand = index;
        }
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
      final failedStep = mission.mission.steps[mission.stepIndex];
      if (mission.failure != null && failedStep.kind == "place") {
        final destination = failedStep.at;
        if (destination == null) throw "Failed placement has no destination";
        final channel = mission.handling.channelFor(failedStep);
        final liveSeat = mission.handling.liveConnectorFrame(destination);
        final authored = Present.of(mission.placement).worldPose(destination.occurrence);
        final goal = mission.handling.placeContact(destination, failedStep.yaw, channel);
        final tcp = mission.toolContact(channel);
        final relativeRotation = mission.handling.heldToolRotations.get(channel);
        final rotationImage:Array<Float> = relativeRotation == null ? [] : relativeRotation.toArray();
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
      final seatedImages = [for (entry in simulation.capturePresentationSnapshot().environment) if (entry.id
        == "project:infeed/blank-0-0") entry];
      if (seatedImages.length != 1) throw "The first blank has no physical vise pose for clamp recovery";
      final seatedPose = materia.spatial.Transform3(seatedImages[0].position[0],
        seatedImages[0].position[1],
        seatedImages[0].position[2],
        seatedImages[0].rotation[0],
        seatedImages[0].rotation[1],
        seatedImages[0].rotation[2],
        seatedImages[0].rotation[3]);
      blank.setPoseForNextTick(materia.spatial.Transform3(3.0, 3.0, 3.0));
      for (_ in 0...30) {
        if (mission.failure != null) break;
        simulation.step();
      }
      check(mission.failure != null && mission.alarmCode == RobotCellAlarm.ClampWithoutPart,
        "a physical clamp request without a sensed blank raises the stable clamp alarm");
      blank.setPoseForNextTick(seatedPose);
      final beforeClampRetry = mission.completed;
      check(simulation.retryFailedStep(), "reseating the missing blank makes the clamp alarm recoverable");
      var clampRetryTicks = 0;
      while ((mission.failure != null || mission.stepIndex <= clampWait) && clampRetryTicks < 500) {
        simulation.step();
        clampRetryTicks++;
      }
      final retrySeat = mission.handling.partFrame("infeed/blank-0-0");
      final seatPlace = mission.mission.steps[clampCommand - 1].at;
      if (seatPlace == null) throw "Clamp recovery has no preceding placement station";
      final retryVise = mission.handling.liveConnectorFrame(seatPlace);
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
      final productionStart = Present.of(simulation.activeSession()).simulationTime();
      for (evidence in carryEvidence) evidence.restart();
      var ticks = 0;
      var spindleTicks = 0;
      var observedStocks = 0;
      var maxSimultaneousHeld = 0;
      var cellTicks = 0;
      var cellSpindleTicks = 0;
      var fourthOutfeedTime = 0.0;
      // MT13 removed the presence heads. Measure physical occupancy independently of camera registration,
      // using the real pocket frames and the free workpiece collision bodies.
      final outfeedVolumes:Array<{pose:materia.spatial.Transform3, half:Array<Float>}> = [];
      for (step in mission.mission.steps) {
        final at = step.at;
        if (step.kind != "place" || at == null || !at.occurrence.startsWith("outfeedTray/")) continue;
        final connector = mission.handling.connectorFrame(at);
        final scale = mission.handling.metres;
        final seat = AssemblyFrames.compose(mission.handling.designFrame(at.occurrence), AssemblyFrame(connector.x
          * scale, connector.y * scale, connector.z * scale, connector.qx, connector.qy, connector.qz, connector.qw));
        final centre = AssemblyFrames.compose(seat,
          AssemblyFrames.translation(0, 0, BenchMill.STOCK_HEIGHT * scale / 2));
        outfeedVolumes.push({
          pose: materia.spatial.Transform3(centre.x, centre.y, centre.z, centre.qx, centre.qy, centre.qz, centre.qw),
          half: [
            BenchMill.STOCK_WIDTH * scale * 0.45,
            BenchMill.STOCK_DEPTH * scale * 0.45,
            BenchMill.STOCK_HEIGHT * scale * 0.45
          ]
        });
      }
      final workpieces = [
        for (row in 0...2) for (column in 0...3)
          mission.assemblyParts.get(ProjectSceneId.of('infeed/blank-$row-$column'))
      ];
      function physicalOutfeeds():Int {
        var count = 0;
        for (volume in outfeedVolumes) {
          for (part in workpieces) {
            if (part.overlapsVolume(volume.pose, volume.half)) {
              count++;
              break;
            }
          }
        }
        return count;
      }
      check(outfeedVolumes.length == 4 && physicalOutfeeds() == 0,
        "four independent physical outfeed regions start empty");
      // MT14 C1: at every cycle start the blank sits on the vise seat within 0.1 mm / 2 mrad, and both
      // jaws touch it: the moving jaw, and an opposing contact along the same normal on the fixed side.
      var seatChecks = 0;
      final jawJoints = [for (joint in cnc.robot.model.joints) if (joint.id == "mill/mill/vise/jaw") joint];
      if (jawJoints.length != 1) throw "Tending cell lost its vise jaw joint";
      final movingJaw = cnc.robot.model.links.indexOf(jawJoints[0].child);
      if (movingJaw < 0) throw "Tending cell lost its moving vise jaw link";
      final blankNames = [for (row in 0...2) for (column in 0...3) 'infeed/blank-$row-$column'];
      function checkSeatedAtCycleStart():Void {
        final seat = Present.of(mission).handling.liveConnectorFrame({
          occurrence: "mill/mill/vise/body",
          connector: "seat"
        });
        var nearest = "";
        var offset = Math.POSITIVE_INFINITY;
        for (name in blankNames) {
          final frame = Present.of(mission).handling.partFrame(name);
          final distance = Math.sqrt(Math.pow(frame.x - seat.x, 2) + Math.pow(frame.y - seat.y,
            2) + Math.pow(frame.z - seat.z,
            2));
          if (distance < offset) {
            offset = distance;
            nearest = name;
          }
        }
        final placed = Present.of(mission).handling.partFrame(nearest);
        final dot = Math.abs(placed.qx * seat.qx + placed.qy * seat.qy + placed.qz * seat.qz + placed.qw * seat.qw);
        final tilt = 2 * Math.acos(Math.min(1.0, dot));
        final object = simulation.environmentObject("project:" + nearest);
        if (object == null) throw 'Seated blank $nearest has no physics object';
        final handle = object.handle.rawValue;
        final touching =
          [for (contact in Present.of(cnc).robot.runtime.contacts()) if (contact.active && contact.otherKind
          == materia.robot.runtime.RobotContactOtherKind.Object && contact.otherObject == handle) contact];
        final moving = [for (contact in touching) if (contact.linkIndex == movingJaw) contact];
        final opposed = moving.length > 0 && [for (contact in touching) if (contact.linkIndex != movingJaw
          && Math.abs(contact.normal.dot(moving[0].normal)) > 0.9) contact].length > 0;
        seatChecks++;
        if (!(offset <= 1e-4 && tilt <= 2e-3)) {
          for (evidence in carryEvidence) {
            for (carry in evidence.carryLog)
              println('tending carry trace ${evidence.channel} ${carry.part}:\n  ' + carry.trace.join("\n  "));
          }
        }
        check(offset <= 1e-4 && tilt <= 2e-3,
          'cycle start $seatChecks: $nearest sits on the vise seat within 0.1 mm / 2 mrad (${offset * 1000} mm, ${tilt * 1000} mrad)');
        check(moving.length > 0 && opposed,
          'cycle start $seatChecks: both vise jaws touch $nearest (${moving.length} moving-jaw contacts, opposed=$opposed)');
        println('tending seat at cycle start $seatChecks: $nearest ${offset * 1000} mm, ${tilt * 1000} mrad, '
          + '${moving.length} moving-jaw / ${touching.length} vise contacts');
        if (std.process.Environment.variable("MATERIA_TEST_STOCK_TRACE") != null) {
          println("tending seat frame: " + materia.project.CanonicalJson.write({
            occurrence: nearest,
            relative: AssemblyFrames.record(AssemblyFrames.compose(AssemblyFrames.inverse(seat), placed))
          }));
        }
      }
      var phaseStep = mission.stepIndex;
      var phaseStart = productionStart;
      final exchangeOnly = scope == TendingCheck.Exchange;
      var lastCycleStart = 0.0;
      var lastCycleTime = 0.0;
      var wasCycleActive = false;
      final cycleTimes:Array<Float> = [];
      var normalDoorClosing = false;
      var normalDoorCloses = 0;
      var normalDoorCloseTicks = 0;
      final expectedRemoval = MachineTendingProjectTests.expectedBearingBlockRemoval();
      // Conservative collision paths can take longer than the former exchange
      // prototype. Bound this replay by its remaining authored step budgets.
      var productionDeadline = productionStart;
      for (index in mission.stepIndex...mission.mission.steps.length) {
        final step = mission.mission.steps[index];
        final timeout = step.timeoutSeconds;
        final condition = step.waitFor;
        productionDeadline += timeout ?? (if (condition != null) condition.timeout else 1.0);
      }
      while (!mission.finished && Present.of(simulation.activeSession()).simulationTime() < productionDeadline) {
        try simulation.step() catch (error:Exception)
          throw 'Tending production step ${mission.stepIndex}/${mission.mission.steps.length}: $error';
        // Fail at the first observed C4 miss instead of machining the remaining
        // blanks before reporting the same unchanged carry bound.
        for (evidence in carryEvidence) {
          final slipFailure = evidence.slipFailure();
          if (slipFailure != null) {
            for (carry in evidence.carryLog) {
              if (carry.slip >= GripperCarryEvidence.SLIP_LIMIT_METRES)
                println('tending carry trace ${carry.part}:\n  ' + carry.trace.join("\n  "));
            }
            throw 'Tending production step ${mission.stepIndex}: $slipFailure';
          }
        }
        final heldNow = materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length;
        if (heldNow > maxSimultaneousHeld) maxSimultaneousHeld = heldNow;
        final signalBus = simulation.signalBus();
        // Keep observing after an interrupted close drops its coil: a PLC stop
        // must not hide a robot entry during an otherwise normal production close.
        final bridge = @:privateAccess cnc.interfaceBridge;
        final cabinet = bridge == null ? null : @:privateAccess bridge.lastOutputs;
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
          != null) {
          throw 'Tending mission failed at step ${mission.stepIndex}/${mission.mission.steps.length} after '
            + '${Present.of(simulation.activeSession()).simulationTime()} s: ${mission.failure} '
            + '(CNC interface alarm ${cnc.interfaceAlarm}, robot zone ${cnc.robotInZone ? "occupied" : "clear"}, '
            + 'CNC failure ${cnc.failure})';
        }
        if (mission.stepIndex != phaseStep) {
          final phase = mission.mission.steps[phaseStep];
          final seconds = Present.of(simulation.activeSession()).simulationTime() - phaseStart;
          if (seconds >= 1.0) {
            println('tending phase $phaseStep: ${phase.kind}, '
              + '${phase.at == null ? "signals" : phase.at.occurrence}, $seconds s');
          }
          phaseStep = mission.stepIndex;
          phaseStart = Present.of(simulation.activeSession()).simulationTime();
          final next = mission.mission.steps[mission.stepIndex];
          if (next.kind == "signal" && next.signal != null
            && next.signal.name == RobotInterfaceChannels.CYCLE_START && next.signal.value) {
            checkSeatedAtCycleStart();
          }
        }
        var machine:Null<Robot> = null;
        for (id in simulation.simulatedRobotIds()) {
          if (id.endsWith(":mill/cncController")) {
            machine =
              simulation.world.robot(id);
          }
        }
        if (machine == null) throw "Playable tending cell lost its CNC controller runtime";
        final spindle = machine.description().joints.indexOf("mill/mill/spindle-turn");
        if (spindle < 0) throw "Playable tending cell has no spindle encoder";
        final spindleRunning = Math.abs(machine.snapshot().velocities.get(spindle)) > 5.0 * 2 * Math.PI / 60.0;
        if (fourthOutfeedTime == 0.0) {
          cellTicks++;
          if (spindleRunning) cellSpindleTicks++;
          if (cnc.completedStocks.length == 4
            && heldNow == 0
            && physicalOutfeeds() == 4) {
            fourthOutfeedTime = Present.of(simulation.activeSession()).simulationTime();
          }
        }
        final cycleState = signalBus?.input("robotController", RobotInterfaceChannels.IN_CYCLE);
        final cycleActive = cycleState != null && switch cycleState {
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
          final zones = [for (zone in @:privateAccess simulation.zoneMonitors) zone.intruders];
          final links = mission.robot.model.links;
          throw 'Tending CNC interface alarm ${cnc.interfaceAlarm} after ${Present.of(simulation.activeSession()).simulationTime()} s '
            + '(step ${mission.stepIndex} ${mission.mission.steps[mission.stepIndex].kind}, zone intruders $zones; '
            + 'robot links ${[for (index in 0...links.length) '$index=${links[index].id}'].join(" ")})';
        }
        final finished = cnc.completedStocks;
        while (observedStocks < finished.length) {
          final stock = finished[observedStocks++];
          check(Math.abs(stock.removedVolume - expectedRemoval) < expectedRemoval * 0.02,
            'tending blank ${stock.occurrence} removes the bearing-block volume within 2%, got ${stock.removedVolume * 1e9} mm³');
          check(stock.targetMass > 0 && stock.massError <= 0.02,
            'finished blank mass is within 2% of its CAD target (${stock.massError * 100}%)');
          check(stock.leftover + stock.gouge < expectedRemoval * 0.02,
            'finished blank agrees with the CAD cut shape: leftover ${stock.leftover * 1e9} mm³, gouge ${stock.gouge * 1e9} mm³');
          check(stock.rapidContacts == 0 && stock.collisions == 0,
            'finished blank ${stock.occurrence} has no cutter rapid contacts or collisions');
          final now = Present.of(simulation.activeSession()).simulationTime();
          if (lastCycleStart <= 0) throw 'CNC cycle start was not observed before finishing ${stock.occurrence}';
          lastCycleTime = now - lastCycleStart;
          cycleTimes.push(lastCycleTime);
          println('tending cut: blank $observedStocks, $lastCycleTime s, ${stock.removedVolume * 1e9} mm³ removed, '
            + '${stock.leftover * 1e9} mm³ leftover, ${stock.gouge * 1e9} mm³ gouge');
          StockCutEvidence.finished(cnc, observedStocks - 1);
          final depth = StockCutEvidence.finishedDepth(cnc, observedStocks - 1);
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
      final outfeedCount = physicalOutfeeds();
      check(outfeedCount == 4, 'four finished blanks occupy their physical outfeed seats, got $outfeedCount');
      check(maxSimultaneousHeld == 2,
        'the MT12 exchange retains both independently gripped workpieces, max $maxSimultaneousHeld');
      check(cycleTimes.length == 4 && lastCycleTime > 0 && ticks > 0 && spindleTicks > 0,
        'the tending run reports all four CNC cycle intervals and spindle time');
      check(fourthOutfeedTime > productionStart
        && fourthOutfeedTime <= Present.of(simulation.activeSession()).simulationTime(),
        "whole-cell measurement ends at the fourth physical outfeed with every physical gripper empty");
      final productionSeconds = fourthOutfeedTime - productionStart;
      println('tending door closes: $normalDoorCloses closes, $normalDoorCloseTicks ticks with no robot-zone entry');
      final spindleUse = spindleTicks / ticks;
      final cellSpindleUse = cellSpindleTicks / cellTicks;
      check(Math.abs(cnc.spindleUtilization - spindleUse) < 0.01,
        'CNC-panel spindle utilization agrees with encoder sampling, got ${cnc.spindleUtilization * 100}% vs ${spindleUse * 100}%');
      final measuredUse = cnc.spindleUtilization;
      for (_ in 0...20) simulation.step();
      check(Math.abs(cnc.spindleUtilization - measuredUse) < 1e-12,
        "spindle utilization holds its completed-cycle measurement while the cell is idle");
      // MT14 C6: the 75% target is cutting utilisation, the CNC's in-cycle time over the whole cell window.
      // Spindle-on use also counts run-up and coast-down, so it is reported but not the target.
      var cuttingSeconds = 0.0;
      for (seconds in cycleTimes) cuttingSeconds += seconds;
      final cuttingUse = cuttingSeconds / productionSeconds;
      println('tending production: ${cnc.completedStocks.length} blanks, first clamp to fourth outfeed '
        + '${productionSeconds} s, cutting utilisation ${Math.fround(cuttingUse * 1000) / 10}%, '
        + 'spindle-on use ${Math.fround(cellSpindleUse * 1000) / 10}%, '
        + 'spindle active within cuts ${Math.fround(cnc.spindleUtilization * 1000) / 10}%, cycle intervals ${cycleTimes.join(", ")} s');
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
        for (carry in evidence.carryLog) {
          if (carry.slip >= GripperCarryEvidence.SLIP_LIMIT_METRES)
            println('tending carry trace ${carry.part}:\n  ' + carry.trace.join("\n  "));
        }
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
        final sessionError = '$disposeError';
        cleanupError = cleanupError == null ? sessionError : cleanupError + "; " + sessionError;
      }
      if (cleanupError != null) throw '$error (cleanup also failed: $cleanupError)';
      throw error;
    }
    simulation.dispose();
    session.dispose();
  }
}
