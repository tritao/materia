import cnckit.controller.RobotInterface;
import cnckit.controller.RobotInterfaceChannels;
import machinekit.robotics.DualArmGripperTool;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** The playable four-part machine-tending project. */
class TendingCell {
  public static function preview():Bytes return project(new TendingControllers());

  /**
   * The same cell with its trays set down off the certified layout, within what a fitter's placement leaves:
   * the infeed tray 8 mm along X, 6 mm back along Y and turned 4 degrees, the outfeed tray 7 mm, 5 mm and -3 degrees.
   */
  public static function offsetTraysPreview():Bytes {
    function installed(x:Float, y:Float, degrees:Float):AssemblyFrame {
      var half = degrees * Math.PI / 360;
      return new AssemblyFrame(x, y, 0, 0, 0, Math.sin(half), Math.cos(half));
    }
    return project(new TendingControllers(null, {infeed: installed(8, -6, 4), outfeed: installed(-7, 5, -3)}));
  }

  static function project(cell:TendingControllers):Bytes {
    var scene = SceneArtifact.decode(cell.previewArtifact());
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Tending cell lost its assembly";
    scene = {
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: presentation(definition),
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: [{controllerId: TendingMission.ROBOT_CONTROLLER, loop: false,
        steps: TendingMission.generate(cell)}],
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }

  public static function presentation(definition:materia.assembly.AssemblyDefinition):materia.presentation.AssemblyPresentation {
    var presentation = projectkit.presentation.Presentations.assembled(definition, -1.1, 0.35, "machine-tending");
    function view(id:String, label:String, occurrence:String, yaw:Float):Void {
      presentation.views.push(new materia.presentation.AssemblyPresentation.PresentationView(id,
        label,
        Frame([{occurrence: occurrence, subtree: true}], yaw, 0.35, 1.3),
        [],
        [],
        0,
        Generated("machine-tending")));
    }
    view("robot", "Robot and tool", "arm", -1.1);
    view("machine", "Machine interface", "mill", -1.1);
    view("infeed", "Infeed workpieces", "infeed", -1.1);
    presentation = {
      schemaVersion: presentation.schemaVersion,
      definition: presentation.definition,
      defaultView: presentation.defaultView,
      views: presentation.views,
      explode: presentation.explode,
      procedures: [{
        id: "cell-review",
        label: "Review the tending cell",
        kind: Service,
        start: Assembled,
        source: Generated("machine-tending"),
        steps: [
          {
            id: "infeed",
            title: "Review the infeed",
            instruction: "Inspect the loaded workpieces and their tray registration.",
            view: "infeed",
            highlight: [],
            action: Note
          },
          {
            id: "robot",
            title: "Review the robot tool",
            instruction: "Inspect the wrist tool and approach clearance.",
            view: "robot",
            highlight: [],
            action: Note
          },
          {
            id: "machine",
            title: "Review the machine interface",
            instruction: "Inspect the door, workholding and machine access. Use the executable mission to run the tending cycle.",
            view: "machine",
            highlight: [],
            action: Note
          }
        ]
      }]
    };
    materia.presentation.PresentationCodec.validate(definition, presentation);
    return presentation;
  }
}

class TendingMissionChecks {
  public static function run():Void {
    TendingCyclePlan.TendingCyclePlanChecks.run();
    var scene = SceneArtifact.decode(TendingCell.preview());
    var missions = scene.missions;
    if (missions == null || missions.length == 0) throw "Tending cell preview has no mission";
    check(missions[0]);
    var unsafeMissions = SceneArtifact.decode(SceneArtifact.encode(scene)).missions;
    if (unsafeMissions == null || unsafeMissions.length == 0) throw "Tending cell preview lost its mission";
    var unsafe:SceneArtifact.SceneArtifactMission = unsafeMissions[0];
    check(unsafe);
    var changed = false;
    for (index in 0...unsafe.steps.length) {
      var condition = unsafe.steps[index].waitFor;
      if (unsafe.steps[index].kind != "waitFor" || condition == null
        || condition.name != RobotInterfaceChannels.DOOR_CLOSED) {
        continue;
      }
      for (before in 0...index - 1) {
        var request = unsafe.steps[before].signal;
        if (unsafe.steps[before].kind == "signal" && request != null
          && request.name == RobotInterfaceChannels.REQUEST_DOOR_CLOSE && request.value) {
          var s = unsafe.steps[index];
          unsafe.steps[index] = {
            kind: s.kind,
            configuration: s.configuration,
            pose: s.pose,
            at: s.at,
            yaw: s.yaw,
            toolYaw: s.toolYaw,
            grasp: s.grasp,
            weld: s.weld,
            screw: s.screw,
            joints: s.joints,
            contactWork: s.contactWork,
            signal: s.signal,
            waitFor: {
              name: condition.name,
              value: condition.value,
              timeout: condition.timeout,
              retryStep: before,
              alarm: condition.alarm
            },
            poses: s.poses,
            timeoutSeconds: s.timeoutSeconds,
            approachDistance: s.approachDistance,
            tool: s.tool,
            targetToolId: s.targetToolId,
            look: s.look,
            toolRotation: s.toolRotation,
            approachAxis: s.approachAxis,
            bend: s.bend,
            regrip: s.regrip
          };
          changed = true;
          break;
        }
      }
      break;
    }
    if (!changed) throw "Door-close retry regression fixture lost its early request";
    var rejected = false;
    try check(unsafe) catch (_:Exception) rejected = true;
    if (!rejected) throw "The mission checker accepted a door retry that replays the completed retreat";
  }

  /** Validate the shipped sequence without constructing another CAD cell. */
  public static function check(mission:Null<SceneArtifact.SceneArtifactMission>):Void {
    if (mission == null || mission.controllerId != TendingMission.ROBOT_CONTROLLER || mission.loop == true)
      throw "Tending cell needs its finite robot-controlled mission";
    var picks = [for (step in mission.steps) if (step.kind == "pick") step];
    var places = [for (step in mission.steps) if (step.kind == "place") step];
    var cuts:Array<materia.project.SceneArtifact.SceneArtifactMissionStep> = [];
    for (step in mission.steps) {
      var waitFor = step.waitFor;
      if (step.kind == "waitFor" && waitFor != null && waitFor.name == "cnc.cycle_complete") cuts.push(step);
    }
    var via = [for (step in mission.steps) if (step.kind == "moveVia") step];
    var requests = [for (step in mission.steps) if (step.kind == "signal") step];
    function signalCount(name:String, value:Bool):Int {
      var count = 0;
      for (step in requests) {
        var signal = step.signal;
        if (signal != null && signal.name == name && signal.value == value) count++;
      }
      return count;
    }
    if (picks.length != 8 || places.length != 8 || cuts.length != 4 || via.length < 12 || requests.length == 0)
      throw 'Tending mission must unroll four pick/place/cut cycles; got ${picks.length}/${places.length}/${cuts.length}/${via.length}';
    // Calibration comes first and can reach a view with one target. The first collection still owns
    // both its tray-clearance and approach targets immediately before the initial pick.
    var firstPickIndex = mission.steps.indexOf(picks[0]);
    var firstCollection:Null<materia.project.SceneArtifact.SceneArtifactMissionStep> = null;
    for (step in mission.steps.slice(0, firstPickIndex)) {
      if (step.kind == "moveVia") firstCollection = step;
    }
    if (firstCollection == null || firstCollection.poses == null || firstCollection.poses.length < 2)
      throw "The first collection needs complete joint waypoints through tray clearance to approach";
    if (signalCount(RobotInterfaceChannels.REQUEST_DOOR_OPEN, true) != 5
      || signalCount(RobotInterfaceChannels.REQUEST_DOOR_CLOSE, true) != 10
      || signalCount(RobotInterfaceChannels.REQUEST_CLAMP, true) != 4
      || signalCount(RobotInterfaceChannels.REQUEST_UNCLAMP, true) != 5
      || signalCount(RobotInterfaceChannels.CYCLE_START, true) != 4) {
      throw "Each tending cycle needs door, clamp, unclamp and CNC start outputs";
    }
    for (step in mission.steps) {
      var waitFor = step.waitFor;
      if (step.kind == "waitFor" && waitFor != null && waitFor.name.startsWith("cnc.")
        && waitFor.name != RobotInterfaceChannels.CYCLE_COMPLETE
        && waitFor.timeout <= RobotInterface.DEFAULT_REQUEST_TIMEOUT_SECONDS) {
        throw 'Mission wait for ${waitFor.name} must leave a signal round trip after the PLC timeout';
      }
    }
    // Closing overlaps the exit, but retrying its confirmation must not replay that exit.
    var previousClose = -1, closeConfirmations = 0;
    for (index in 0...mission.steps.length) {
      var condition = mission.steps[index].waitFor;
      if (mission.steps[index].kind != "waitFor" || condition == null
        || condition.name != RobotInterfaceChannels.DOOR_CLOSED) {
        continue;
      }
      var retry = condition.retryStep;
      if (retry == null || retry != index - 1)
        throw "Door-close confirmation must retry its adjacent request after the robot exit";
      var anchor = mission.steps[retry].signal;
      if (mission.steps[retry].kind != "signal" || anchor == null
        || anchor.name != RobotInterfaceChannels.REQUEST_DOOR_CLOSE || !anchor.value) {
        throw "Door-close retry lost its close request";
      }
      var earlyRequest = -1, lastMotion = -1;
      for (before in previousClose + 1...retry) {
        var earlier = mission.steps[before];
        if (earlier.kind == "signal" && earlier.signal != null
          && earlier.signal.name == RobotInterfaceChannels.REQUEST_DOOR_CLOSE && earlier.signal.value) {
          earlyRequest = before;
        }
        if (earlier.kind == "moveVia" || earlier.kind == "pick" || earlier.kind == "place") lastMotion = before;
      }
      if (earlyRequest < 0 || lastMotion <= earlyRequest || retry <= lastMotion)
        throw "Door closure must overlap the robot exit and retry only after its completed motion";
      previousClose = index;
      closeConfirmations++;
    }
    if (closeConfirmations != 5) throw "Production needs five independently retryable door closures";
    var selectedSlots = ["0-0", "0-1", "0-2", "1-0"];
    var outfeedSeats = ["seat-r0-c0-x-1-y-1", "seat-r0-c1-x-1-y-1", "seat-r0-c2-x-1-y-1", "seat-r1-c0-x-1-y-1"];
    var production = TendingCyclePlan.bearingBlocks();
    var plannedPicks = new Map<String, Array<String>>();
    for (operation in production.operations()) {
      switch operation {
        case Collect(slot, tool, _, _) | Unload(slot, tool):
          var part = 'infeed/blank-${production.rowOf(slot)}-${production.columnOf(slot)}';
          var assignments = plannedPicks.get(part);
          if (assignments == null) plannedPicks.set(part, assignments = []);
          assignments.push(tool);
        case _: {}
      }
    }
    var inventory = new Map<String, String>(), handled = new Map<String, Int>();
    var sourcePicks = new Map<String, Int>(), outfeeds = new Map<String, Int>();
    var maximumHeld = 0;
    for (index in 0...mission.steps.length) {
      var step = mission.steps[index], at = step.at, tool = step.tool;
      if (step.kind != "pick" && step.kind != "place") continue;
      if (at == null || tool == null || step.yaw != null || step.toolYaw == null || !Math.isFinite(step.toolYaw))
        throw 'Handling step $index needs its own physical TCP and checked roll';
      if (step.kind == "pick") {
        var cycle = selectedSlots.indexOf(at.occurrence.removePrefix("infeed/blank-"));
        var assignments = plannedPicks.get(at.occurrence), handledBefore = handled.get(at.occurrence);
        var pickNumber = handledBefore ?? 0;
        if (!at.occurrence.startsWith("infeed/blank-") || cycle < 0 || at.connector != "grasp"
          || inventory.exists(tool) || assignments == null || pickNumber >= assignments.length
          || tool != assignments[pickNumber]) {
          throw 'Pick $index has the wrong part, occupied gripper or TCP';
        }
        var count = handled.get(at.occurrence);
        if (count == null) sourcePicks.set(at.occurrence, index);
        handled.set(at.occurrence, count == null ? 1 : count + 1);
        inventory.set(tool, at.occurrence);
        var held = [for (part in inventory) part].length;
        maximumHeld = Math.max(maximumHeld, held).toInt();
      } else {
        var part = inventory.get(tool);
        if (part == null) throw 'Place $index has no part in its selected gripper';
        var cycle = selectedSlots.indexOf(part.removePrefix("infeed/blank-"));
        var load = at.occurrence == "mill/mill/vise/body" && at.connector == "load";
        if (!load && (at.occurrence != "outfeedTray/" + outfeedSeats[cycle] || at.connector != "seat"))
          throw 'Place $index has the wrong destination for $part';
        if (!load) outfeeds.set(part, index);
        inventory.remove(tool);
      }
    }
    if (maximumHeld != 2 || [for (part in inventory) part].length != 0)
      throw "The exchange must carry two distinct parts and finish with both grippers empty";
    for (slot in selectedSlots) {
      if (handled.get("infeed/blank-" + slot) != 2
        || !outfeeds.exists("infeed/blank-" + slot)) {
        throw 'Blank $slot must be loaded, unloaded and delivered to outfeed';
      }
    }
    var viaA = 0, viaB = 0;
    for (step in via) {
      var at = step.at, poses = step.poses;
      if (at == null || poses == null || poses.length == 0)
        throw "Every tending travel must use checked via-points at the mounted TCP";
      if (at.occurrence == "arm/" + DualArmGripperTool.GRIPPER_A_BODY) viaA++;
      if (at.occurrence == "arm/" + DualArmGripperTool.GRIPPER_B_BODY) viaB++;
    }
    if (viaA == 0 || viaB == 0) throw "Tending via-paths must be certified for both physical gripper TCPs";
    for (step in mission.steps) {
      if ((step.kind == "pick" || step.kind == "place" || step.kind == "moveVia")
        && (step.timeoutSeconds == null || step.timeoutSeconds <= 0)) {
        throw 'Tending ${step.kind} step needs a simulation-time deadline';
      }
    }
    for (step in mission.steps) {
      if ((step.kind == "pick" || step.kind == "place")
        && (step.approachDistance == null || step.approachDistance <= 0)) {
        throw 'Tending ${step.kind} step needs its reach-checked physical approach distance';
      }
    }
    for (index in 0...mission.steps.length) {
      var step = mission.steps[index];
      if (step.kind != "waitFor" || step.waitFor == null) continue;
      var retry = step.waitFor.retryStep;
      if (retry != null) {
        var retryIndex = retry;
        var retryCommand = retryIndex >= 0 && retryIndex < mission.steps.length ? mission.steps[retryIndex] : null;
        if (retryIndex < 0 || retryIndex >= index || retryCommand == null || retryCommand.kind != "signal"
          || retryCommand.signal == null || retryCommand.signal.value != true) {
          throw 'Tending wait at step $index does not retry a prior asserted output';
        }
      }
    }
    // The camera calibrates before production, then measures each blank's pocket before reaching for it and each
    // outfeed pocket before setting a finish down.
    var calibrationViews = [
      for (step in mission.steps) if (step.kind == "look" && step.look != null && step.look.purpose == "calibrate") step
    ];
    var solves = [for (index in 0...mission.steps.length) if (mission.steps[index].kind == "solveCamera") index];
    if (calibrationViews.length != TendingPoses.CALIBRATION_VIEWS + 1 || solves.length != 1)
      throw "The tending camera needs its calibration views and one solve before production";
    for (cycle in 0...4) {
      var row = (cycle / 3).toInt(), column = cycle % 3, blank = 'infeed/blank-$row-$column';
      var lookIndex = -1, pickIndex = -1;
      for (index in 0...mission.steps.length) {
        var step = mission.steps[index], view = step.look;
        if (step.kind == "look" && view != null && view.sites != null && lookIndex < 0
          && [for (site in view.sites) if (site.part == blank) site].length == 1) {
          lookIndex = index;
        }
        if (step.kind == "pick" && step.at != null && step.at.occurrence == blank && pickIndex < 0) pickIndex = index;
      }
      if (lookIndex < 0 || lookIndex < solves[0] || pickIndex <= lookIndex)
        throw 'Tending cycle $cycle must measure its blank after calibrating and before reaching for it';
    }
    for (index in 0...mission.steps.length) {
      var step = mission.steps[index], destination = step.at;
      if (step.kind != "place" || destination == null
        || !destination.occurrence.startsWith("outfeedTray/")) {
        continue;
      }
      var pocket = destination.occurrence, checked = -1;
      for (before in 0...index) {
        var observed = mission.steps[before], view = observed.look;
        var sites = view?.sites;
        if (observed.kind == "look" && view != null && view.purpose == "measure" && sites != null) {
          for (site in sites) {
            if (site.part == null && site.at.occurrence == pocket
              && site.at.connector == destination.connector) {
              checked = before;
            }
          }
        }
      }
      if (checked < solves[0]) throw 'Tending place $index must find its outfeed pocket empty after calibration';
      for (between in checked + 1...index) {
        if (mission.steps[between].kind == "pick"
          || mission.steps[between].kind == "place") {
          throw 'Tending place $index needs its own fresh empty-pocket measurement';
        }
      }
    }
    // Every wait names the operator alarm its timeout raises.
    for (index in 0...mission.steps.length) {
      var condition = mission.steps[index].waitFor;
      if (mission.steps[index].kind == "waitFor" && (condition == null || condition.alarm == null))
        throw 'Tending wait at step $index names no operator alarm';
    }
    var completedCycles = [for (index in 0...mission.steps.length) {
      var step = mission.steps[index], waitFor = step.waitFor;
      step.kind == "waitFor" && waitFor != null && waitFor.name == "cnc.cycle_complete" ? index : -1;
    }].filter(index -> index >= 0);
    if (completedCycles.length != 4) throw "The tending mission needs four CNC-complete handshakes";
    var cycleStarts:Array<Int> = [];
    for (index in 0...mission.steps.length) {
      var signal = mission.steps[index].signal;
      if (mission.steps[index].kind == "signal" && signal != null && signal.name == RobotInterfaceChannels.CYCLE_START
        && signal.value) {
        cycleStarts.push(index);
      }
    }
    if (cycleStarts.length != 4) throw "Every unattended cut needs one CNC start edge";
    for (cycle in 0...3) {
      var nextPick = sourcePicks.get("infeed/blank-" + selectedSlots[cycle + 1]);
      var finishedOutfeed = outfeeds.get("infeed/blank-" + selectedSlots[cycle]);
      if (nextPick == null || nextPick <= cycleStarts[cycle] || nextPick >= completedCycles[cycle]
        || finishedOutfeed == null || finishedOutfeed <= cycleStarts[cycle + 1]) {
        throw 'Cycle $cycle must pre-stage during cutting and deliver its finish after starting the next cut';
      }
    }
    for (cycle in 0...completedCycles.length) {
      var complete = completedCycles[cycle];
      var staging = -1;
      for (index in cycleStarts[cycle]...complete) {
        if (mission.steps[index].kind == "moveVia") staging = index;
      }
      var assignments = plannedPicks.get("infeed/blank-" + selectedSlots[cycle]);
      if (assignments == null || assignments.length != 2)
        throw "Each cycle needs a source pick and an unload assignment";
      var unloadingBody = assignments[1] == DualArmGripperTool.TOOL_CHANNEL_A ? DualArmGripperTool.GRIPPER_A_BODY
        : assignments[1] == DualArmGripperTool.TOOL_CHANNEL_B ? DualArmGripperTool.GRIPPER_B_BODY
        : throw "Unknown unloading gripper";
      var stagingAt = staging < 0 ? null : mission.steps[staging].at;
      if (stagingAt == null || stagingAt.occurrence != "arm/" + unloadingBody)
        throw 'Cycle $cycle must stage its unloading gripper before CNC completion';
      var end = cycle + 1 < completedCycles.length ? completedCycles[cycle + 1] : mission.steps.length;
      var start = complete + 1;
      var ready = -1, door = -1, unclamp = -1, unclamped = -1, pick = -1;
      for (stepIndex in start...end) {
        var step = mission.steps[stepIndex];
        var waitFor = step.waitFor, signal = step.signal;
        if (ready < 0 && step.kind == "waitFor" && waitFor != null && waitFor.name == "cnc.ready") ready = stepIndex;
        if (door < 0 && step.kind == "waitFor" && waitFor != null && waitFor.name == "cnc.door_open") door = stepIndex;
        if (unclamp < 0 && step.kind == "signal" && signal != null && signal.name == "robot.request_unclamp"
          && signal.value) {
          unclamp = stepIndex;
        }
        if (unclamped < 0 && step.kind == "waitFor" && waitFor != null && waitFor.name == "cnc.unclamped")
          unclamped = stepIndex;
        if (pick < 0 && step.kind == "pick") pick = stepIndex;
      }
      if (ready <= complete || door <= ready || unclamp <= door || unclamped <= unclamp || pick <= unclamped)
        throw 'Tending cycle $cycle must wait for CNC completion, standstill and open door, then unclamp before picking';
    }
    println('Tending cell mission: ${mission.steps.length} steps, four unattended cycles');
  }
}
