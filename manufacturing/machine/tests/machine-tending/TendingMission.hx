import TendingCyclePlan.TendingOperation;
import TendingCyclePlan.TendingTransferRequest;
import TendingPoses.TendingSite;
import TendingPoses.TendingStance;
import TendingPoses.TendingTray;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cnc.controller.RobotCellAlarm;
import materia.cnc.controller.RobotInterfaceClient;
import materia.cnc.controller.RobotInterfaceClient.RobotInterfaceExchange;
import materia.machine.robotics.DualArmGripperTool;
import materia.project.SceneArtifact.SceneArtifactJointTarget;
import materia.project.SceneArtifact.SceneArtifactLook;
import materia.project.SceneArtifact.SceneArtifactLookSite;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactMissionWait;
import materia.project.SceneArtifact.SceneArtifactMissionWaypoint;
import materia.project.SceneArtifact.SceneArtifactPlace;

/** Unrolled, signal-interlocked tending cycles from the cell's checked reach poses. */
class TendingMission {
  public static inline final ROBOT_CONTROLLER:String = "robotController";
  public static inline final CNC_CONTROLLER:String = "mill/cncController";
  /** The wrist camera, as a robot sensor. */
  public static inline final CAMERA:String = "arm/tool/camera";
  static inline final CYCLE_TIMEOUT:Float = 180.0;
  /** A look triggers the camera and waits for its frame; the frame itself arrives within MissionPerception's timeout. */
  static inline final LOOK_TIMEOUT:Float = 10.0;
  // Main CollisionKit's conservative joint-space path through the door and vise
  // is bounded by this per-step simulation-time budget, including planning and settling.
  static inline final MOTION_TIMEOUT:Float = 90.0;

  /** Resolve the production sequence into frames, outputs and certified paths. */
  public static function generate(cell:TendingControllers):Array<SceneArtifactMissionStep> {
    if (cell == null) throw "Tending mission needs its configured cell";
    final result:Array<SceneArtifactMissionStep> = [];
    function signal(name:String, value:Bool):Int {
      final index = result.length;
      result.push({kind: "signal", signal: {name: name, value: value}});
      return index;
    }
    function wait(name:String, value:Bool, timeout:Float, alarm:RobotCellAlarm, retryStep:Int = -1):Void {
      final condition:SceneArtifactMissionWait = retryStep >= 0
        ? {name: name, value: value, timeout: timeout, alarm: alarm, retryStep: retryStep}
        : {name: name, value: value, timeout: timeout, alarm: alarm};
      result.push({kind: "waitFor", waitFor: condition});
    }
    // Robot interface requests: assert, wait for every confirm (each naming its alarm), release.
    function request(exchange:RobotInterfaceExchange):Int {
      final name = exchange.request;
      if (name == null) throw "A robot interface wait has no request to assert";
      return signal(name, true);
    }
    function confirm(exchange:RobotInterfaceExchange, requestStep:Int):Void
      for (reply in exchange.confirms) wait(reply.channel, reply.value, exchange.timeoutSeconds, reply.alarm,
        requestStep);
    function release(exchange:RobotInterfaceExchange):Void {
      final name = exchange.request;
      if (name == null) throw "A robot interface wait has no request to release";
      signal(name, false);
    }
    function exchange(value:RobotInterfaceExchange):Int {
      final requestStep = request(value);
      confirm(value, requestStep);
      release(value);
      return requestStep;
    }
    function movePath(positions:Array<Array<Float>>, tool:String):Void {
      result.push({
        kind: "moveVia",
        at: {occurrence: toolTcp(tool), connector: "tcp"},
        poses: [for (position in positions) jointWaypointAt(cell, position)],
        timeoutSeconds: MOTION_TIMEOUT
      });
    }
    function transfer(transferRequest:TendingTransferRequest):Array<Array<Float>>
      return TendingReach.transferPositions(cell.reach, transferRequest);
    function reversed(path:Array<Array<Float>>):Array<Array<Float>> {
      final copy = path.copy();
      copy.reverse();
      return copy;
    }
    function moveToVise(tool:String, site:TendingSite):Void
      movePath(transfer(TendingCyclePlan.viseEntry(site, tool)).slice(1), tool);
    function moveFromVise(tool:String, site:TendingSite):Void {
      final path = reversed(transfer(TendingCyclePlan.viseEntry(site, tool)));
      // In pneumatic mode, pick/place already retracted to the approach pose (path[0]); skip the redundant waypoint.
      // Electric mode uses approachDistance = 0 and still lifts straight up to path[0] before retreating.
      movePath(cell.production.electricProcess ? path : path.slice(1), tool);
    }
    // The wrist camera registers a tray by its corner markers, measured from its base plate's frame.
    function look(tray:TendingTray, purpose:String, ?sites:Array<SceneArtifactLookSite>):Void {
      final name = tray == InfeedTray ? "infeedTray" : "outfeedTray";
      final view:SceneArtifactLook = sites != null ? {
        camera: CAMERA,
        target: '$name/${PartTray.BASE}',
        purpose: purpose,
        markers: [for (index in 0...4) '$name/${PartTray.markerOccurrence(index)}'],
        sites: sites
      } : {
        camera: CAMERA,
        target: '$name/${PartTray.BASE}',
        purpose: purpose,
        markers: [for (index in 0...4) '$name/${PartTray.markerOccurrence(index)}']
      };
      result.push({kind: "look", look: view, timeoutSeconds: LOOK_TIMEOUT});
    }
    // A slot's search volume is its own pocket, short of its neighbours, up to twice a blank's height.
    final infeedLayout = [for (tray in cell.reach.trays) if (tray.id == "infeedTray") tray][0];
    function pocket():Array<Float> return [infeedLayout.pitchX - 4, infeedLayout.pitchY - 4,
      2 * BenchMill.STOCK_HEIGHT];
    final grasp = cell.reach.grasp;
    function pick(occurrence:String, site:TendingSite, tool:String):Void result.push({
      kind: "pick",
      at: {occurrence: occurrence, connector: "grasp"},
      tool: tool,
      timeoutSeconds: MOTION_TIMEOUT,
      approachDistance: cell.production.electricProcess ? 0 : cell.reach.handlingApproachMm / 1000,
      toolYaw: TendingReach.toolYaw(cell.reach, At(site, Contact), tool),
      grasp: AssemblyFrame(grasp.x / 1000, grasp.y / 1000, grasp.z / 1000, grasp.qx, grasp.qy, grasp.qz, grasp.qw)
    });
    function place(target:SceneArtifactPlace, site:TendingSite, tool:String):Void result.push({
      kind: "place",
      at: target,
      tool: tool,
      timeoutSeconds: MOTION_TIMEOUT,
      approachDistance: cell.production.electricProcess ? 0 : cell.reach.handlingApproachMm / 1000,
      toolYaw: TendingReach.toolYaw(cell.reach, At(site, Contact), tool)
    });
    function rowOf(slot:Int):Int return cell.production.rowOf(slot);
    function columnOf(slot:Int):Int return cell.production.columnOf(slot);
    function blankOf(slot:Int):String return 'infeed/blank-${rowOf(slot)}-${columnOf(slot)}';
    function openDoor():Void exchange(RobotInterfaceClient.openDoor());
    function unclampPart():Void exchange(RobotInterfaceClient.unclamp());
    function clampPart():Void exchange(RobotInterfaceClient.clamp());
    function startCycle():Int return exchange(RobotInterfaceClient.startCycle());
    function calibrate(tool:String):Void {
      var previous:Null<Int> = null;
      for (view in TendingCyclePlan.calibrationViews()) {
        movePath(transfer(TendingCyclePlan.calibration(previous, view, tool)).slice(1), tool);
        look(InfeedTray, "calibrate");
        previous = view;
      }
      result.push({kind: "solveCamera",
        look: {camera: CAMERA, target: 'infeedTray/${PartTray.BASE}', purpose: "solve"}});
    }
    function collect(slot:Int, tool:String, fromTool:String, initial:Bool):Void {
      final site = cell.production.infeedSite(slot);
      final arrive = transfer(TendingCyclePlan.trayLook(InfeedTray, tool, fromTool));
      // Production starts at the infeed look, where the calibration ended.
      if (!initial) movePath(arrive.slice(1), tool);
      look(InfeedTray, "measure",
        [{at: cell.infeedPlace(rowOf(slot), columnOf(slot)), part: blankOf(slot), regionMm: pocket()}]);
      final inventory = transfer(initial
        ? TendingCyclePlan.startup(site, tool) : TendingCyclePlan.inventory(site, tool));
      final approach = transfer(TendingCyclePlan.trayApproachRoute(site, tool));
      movePath(inventory.slice(1).concat(approach.slice(1)), tool);
      pick(blankOf(slot), site, tool);
      // Back through the inventory route and the look to the staging, as `fromTool` stands there.
      final leave = transfer(TendingCyclePlan.inventory(site, tool));
      final stage = transfer(TendingCyclePlan.trayLook(InfeedTray, tool, initial ? tool : fromTool));
      movePath(reversed(approach).slice(1).concat(reversed(leave).slice(1)).concat(reversed(stage).slice(1)),
        initial ? tool : fromTool);
    }
    function load(tool:String, ?fromTool:String):Void {
      if (fromTool != null) movePath(transfer(TendingCyclePlan.exchange(tool, fromTool)).slice(1), tool);
      else moveToVise(tool, ViseLoad);
      place(cell.viseLoadPlace(), ViseLoad, tool);
      if (!cell.production.electricProcess) clampPart();
    }
    var cycleRequest = -1;
    var doorCloseRequest = -1;
    for (operation in cell.production.operations()) {
      switch operation {
        case Calibrate(tool):
          calibrate(tool);
        case Collect(slot, tool, fromTool, initial):
          collect(slot, tool, fromTool, initial);
        case OpenDoor:
          openDoor();
        case RequestDoorClose:
          if (doorCloseRequest >= 0) throw "Tending production repeats an unfinished door-close request";
          doorCloseRequest = request(RobotInterfaceClient.closeDoor());
        case DoorClosed:
          if (doorCloseRequest < 0) throw "Tending production waits without a door-close request";
          // Reassert after the completed robot exit. A failed confirmation retries
          // this command, never the already finished retreat between the first request and here.
          final close = RobotInterfaceClient.closeDoor();
          final retryClose = request(close);
          confirm(close, retryClose);
          release(close);
          doorCloseRequest = -1;
        case Unclamp:
          unclampPart();
        case Clamp:
          clampPart();
        case Load(tool, fromTool):
          load(tool, fromTool);
        case LeaveVise(tool):
          moveFromVise(tool, ViseLoad);
        case StartCycle:
          cycleRequest = startCycle();
        case CycleReady:
          if (cycleRequest < 0) throw "Tending production waits without a cycle request";
          // A started cut belongs to the machine: the robot only waits for its end and the readiness after it,
          // and a retry waits again rather than asking for a second cut. A start that never took is the
          // in-cycle confirm's to retry.
          for (item in RobotInterfaceClient.cycleFinished(CYCLE_TIMEOUT)) {
            for (reply in item.confirms) wait(reply.channel, reply.value, item.timeoutSeconds, reply.alarm);
          }
        case Unload(slot, tool):
          moveToVise(tool, Vise);
          if (cell.production.electricProcess) {
            pick(blankOf(slot), Vise, tool);
            unclampPart();
          } else {
            unclampPart();
            pick(blankOf(slot), Vise, tool);
          }
        case Retreat(tool):
          moveFromVise(tool, Vise);
        case Reorient(tool, fromTool):
          movePath(transfer(TendingCyclePlan.reorientation(tool, fromTool)).slice(1), tool);
        case Deliver(slot, tool, fromTool, returnToStage):
          final site = cell.production.outfeedSite(slot);
          final arrive = transfer(TendingCyclePlan.trayLook(OutfeedTray, tool, fromTool));
          movePath(arrive.slice(1), tool);
          // A finished part goes only into an empty pocket: an occupied one stops the cell before the place.
          look(OutfeedTray, "measure", [{at: cell.outfeedPlace(rowOf(slot), columnOf(slot)), regionMm: pocket()}]);
          final inventory = transfer(TendingCyclePlan.inventory(site, tool));
          final approach = transfer(TendingCyclePlan.trayApproachRoute(site, tool));
          movePath(inventory.slice(1).concat(approach.slice(1)), tool);
          place(cell.outfeedPlace(rowOf(slot), columnOf(slot)), site, tool);
          if (returnToStage) {
            movePath(reversed(approach).slice(1).concat(reversed(inventory).slice(1)).concat(reversed(arrive).slice(1)),
              fromTool);
          }
      }
    }
    return result;
  }

  static function toolTcp(tool:String):String {
    if (tool == DualArmGripperTool.TOOL_CHANNEL_A) return "arm/" + DualArmGripperTool.GRIPPER_A_BODY;
    if (tool == DualArmGripperTool.TOOL_CHANNEL_B) return "arm/" + DualArmGripperTool.GRIPPER_B_BODY;
    throw 'Tending mission does not know gripper channel "$tool"';
  }

  static function jointWaypointAt(cell:TendingControllers, position:Array<Float>):SceneArtifactMissionWaypoint {
    if (position.length != cell.arm.modules.length) throw "Tending reach waypoint has the wrong joint count";
    final targets:Array<SceneArtifactJointTarget> = [];
    for (joint in 0...cell.arm.modules.length) targets.push({joint: 'arm/j${joint + 1}', position: position[joint]});
    return {joints: targets};
  }
}
