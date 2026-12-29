package materia.project;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.CabinetKind;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.project.artifact.SceneArtifactMissionTypes;
import materia.project.artifact.SceneArtifactMotionTypes;
import materia.project.artifact.SceneArtifactToolTypes;
import materia.project.artifact.SceneArtifactTypes;
import std.json.JsonValue;

/** Validation routines for `SceneArtifact` robot missions, tool changers, and cameras. */
class SceneArtifactMissionValidator {
  /** Check joint via-points of mission step `index` against the mission's controller and the joint limits. */
  public static function validateJointTargets(mission:SceneArtifactMission, data:SceneArtifactData, index:Int,
      targets:Null<Array<SceneArtifactJointTarget>>):Void {
    function fail(detail:String):Void throw 'Scene artifact mission $detail';
    if (targets == null || targets.length == 0 || targets.length > 64) {
      fail('step $index joint via-point needs between one and 64 targets');
      return;
    }
    final controllers = data.controllers;
    var missionController:Null<SceneArtifactCellController> = null;
    if (mission.controllerId != null && controllers != null) {
      for (controller in controllers) {
        if (controller.id == mission.controllerId) missionController = controller;
      }
    }
    final definition = data.assemblyDefinition;
    final flat = definition == null ? null : AssemblyDefinitionFlattener.flattenView(definition);
    final seen = Map<String, Bool>();
    for (target in targets) {
      if (target == null || target.joint == null || !SceneArtifactValidator.finite(target.position)
        || seen.exists(target.joint)) {
        fail('step $index has an invalid or repeated via-point joint');
      }
      seen.set(target.joint, true);
      if (missionController == null || !missionController.joints.contains(target.joint)) {
        fail('step $index targets joint "${target.joint}" outside its controller');
      }
      final found = flat == null ? [] : [for (joint in flat.joints) if (joint.id == target.joint) joint];
      if (found.length != 1 || '${found[0].role}' != "tree" || ('${found[0].type}' != "revolute"
        && '${found[0].type}' != "continuous" && '${found[0].type}'
        != "prismatic")) {
        fail('step $index names no movable joint "${target.joint}"');
      }
      else {
        final joint = found[0];
        final scale = '${joint.type}' == "prismatic" ? data.metresPerUnit : 1.0;
        if ((joint.limits.lower != null
          && target.position < joint.limits.lower * scale) || (joint.limits.upper != null && target.position
          > joint.limits.upper * scale)) {
          fail('step $index targets joint "${target.joint}" past its limits');
        }
      }
    }
  }

  internal static function validateMission(mission:SceneArtifactMission, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact mission $detail';
    // A program works only with its own controller's tools.
    final ownedTools = data.robotTools
      == null ? [] : [for (tool in data.robotTools) if (tool.controller == mission.controllerId) tool];
    SceneArtifactValidator.validatePowerUpOffsets(mission.powerUpOffsets, data.assemblyDefinition);
    SceneArtifactValidator.validatePowerUpSideOffsets(mission.powerUpSideOffsets, data.assemblyDefinition);
    if (mission.steps == null || mission.steps.length == 0) fail("has no steps");
    SceneArtifactExtensions.validate(mission.extensions, "Scene artifact mission");
    final expectedDuration = mission.expectedDurationSeconds;
    if (expectedDuration != null && (!SceneArtifactValidator.finite(expectedDuration) || expectedDuration <= 0))
      fail("expected duration must be finite positive seconds");
    final definition = data.assemblyDefinition;
    final flat = definition == null ? null : AssemblyDefinitionFlattener.flattenView(definition);
    var missionController:Null<SceneArtifactCellController> = null;
    if (mission.controllerId != null && data.controllers != null) {
      for (controller in data.controllers) {
        if (controller.id
          == mission.controllerId) {
          missionController = controller;
        }
      }
    }
    function requiresRobotController(index:Int):Void {
      final mc = missionController;
      if (mission.controllerId == null || mc == null
        || mc.kind != Robot) {
        fail('step $index needs a robot mission controller');
      }
    }
    function hasSignal(name:String, output:Bool):Bool {
      if (data.signals == null || mission.controllerId == null) return false;
      for (wire in data.signals) {
        if (wire.name == name && (output
          ? wire.from.controller == mission.controllerId : wire.to.controller == mission.controllerId)) {
          return true;
        }
      }
      return false;
    }
    function hasInput(name:String):Bool {
      // A wait can observe either a local field sensor or a signal routed from
      // another controller. Both are inputs owned by this controller.
      final mc = missionController;
      return (mc != null && mc.sensors.contains(name)) || hasSignal(name, false);
    }
    function hasDigitalInput(name:String):Bool {
      final mc = missionController;
      final flatDef = flat;
      final sensors = flatDef?.sensors;
      if (mc != null && mc.sensors.contains(name) && sensors != null) {
        for (sensor in sensors) {
          if (sensor.id == name
            && (sensor.kind == "presence" || sensor.kind == "joint_switch" || sensor.kind == "at_speed"
            || sensor.kind == "brake_released")) {
            return true;
          }
        }
      }
      return hasSignal(name, false);
    }
    /** Whether `place` names an existing connector of an existing occurrence. */
    function exists(place:Null<SceneArtifactPlace>):Bool {
      final flatDef = flat;
      if (place == null || flatDef == null) return false;
      final occurrence = [for (item in flatDef.occurrences) if (item.id == place.occurrence) item];
      if (occurrence.length != 1) return false;
      for (component in flatDef.definitions) {
        if (component.id
          == occurrence[0].definition) {
          for (connector in component.connectors) {
            if (connector.name
              == place.connector) {
              return true;
            }
          }
        }
      }
      return false;
    }
    final changer = mission.toolChanger;
    if (changer != null) {
      if (!exists(changer.master)) fail("tool changer names no CAD master connector");
      if (changer.lockOutput == null || changer.lockOutput == "" || !hasSignal(changer.lockOutput,
        true)) {
        fail("tool changer lock output is not wired from the robot mission controller");
      }
      if (changer.lockedInput == null || changer.lockedInput == "" || !hasDigitalInput(changer.lockedInput))
        fail("tool changer lock feedback is not an input of the robot mission controller");
      if (!SceneArtifactValidator.finite(changer.maximumObservationAgeSeconds)
        || changer.maximumObservationAgeSeconds <= 0 || changer.maximumObservationAgeSeconds
        > 3600) {
        fail("tool changer feedback age must be finite and between zero and one hour");
      }
      if (changer.identityInputs == null || changer.identityInputs.length < 1
        || changer.identityInputs.length > 16) {
        fail("tool changer needs between one and 16 identity inputs");
      }
      final inputNames = Map<String, Bool>();
      if (changer.lockedInput != null) inputNames.set(changer.lockedInput, true);
      if (changer.identityInputs != null) {
        for (input in changer.identityInputs) {
          if (input == null || input == "" || inputNames.exists(input)
            || !hasDigitalInput(input)) {
            fail('tool changer identity input "$input" is empty, repeated or not wired to the robot mission controller');
          }
          else {
            inputNames.set(input, true);
          }
        }
      }
      if (changer.tools == null || changer.tools.length < 2
        || changer.tools.length > 16) {
        fail("tool changer needs between two and 16 physical tools");
      }
      final maxCode = (changer.identityInputs == null || changer.identityInputs.length < 1
        || changer.identityInputs.length > 16) ? 0x7fffffff : (1 << changer.identityInputs.length) - 1;
      final toolIds = Map<String, Bool>();
      final toolChannels = Map<String, Bool>();
      final identityCodes = Map<Int, Bool>();
      final docks = Map<String, Bool>();
      if (changer.tools != null) {
        for (tool in changer.tools) {
          if (tool == null || tool.id == null || tool.id == "" || toolIds.exists(tool.id)) {
            fail("tool changer has an empty or repeated physical tool identity");
            continue;
          }
          toolIds.set(tool.id, true);
          if (tool.channel == null || tool.channel == "" || toolChannels.exists(tool.channel))
            fail('tool changer tool "${tool.id}" needs a unique robot tool channel');
          else toolChannels.set(tool.channel, true);
          if (tool.identityCode <= 0 || tool.identityCode > maxCode || identityCodes.exists(tool.identityCode))
            fail('tool changer tool "${tool.id}" needs a unique nonzero identity code within its input width');
          else identityCodes.set(tool.identityCode, true);
          if (tool.occurrence == null
            || tool.occurrence == "" || tool.connector == null || tool.connector == "" || !exists({
              occurrence: tool.occurrence,
              connector: tool.connector
            })) {
            fail('tool changer tool "${tool.id}" needs a CAD body occurrence and connector');
          }
          if (!exists(tool.dock)) {
            fail('tool changer tool "${tool.id}" names no CAD dock connector');
          }
          else {
            final dockKey = tool.dock.occurrence + "/" + tool.dock.connector;
            if (docks.exists(dockKey)) fail('tool changer tools share dock connector "$dockKey"');
            docks.set(dockKey, true);
          }
          final matching = ownedTools
            == null ? [] : [for (candidate in ownedTools) if (candidate.channel == tool.channel) candidate];
          if (matching.length
            != 1) {
            fail('tool changer tool "${tool.id}" names no unique robot tool channel "${tool.channel}"');
          }
          else {
            final robotTool = matching[0];
            if (robotTool.kind != "gripper" && robotTool.kind != "suction" && robotTool.kind
              != "screwdriver") {
              fail('tool changer tool "${tool.id}" has unsupported robot tool kind "${robotTool.kind}"');
            }
            if (robotTool.contact == null) fail('tool changer tool "${tool.id}" has no robot working contact');
            else if (tool.occurrence != null
              && robotTool.contact.occurrence != tool.occurrence
              && !robotTool.contact.occurrence.startsWith(tool.occurrence + "/")) {
              fail('tool changer tool "${tool.id}" CAD occurrence does not contain its declared working contact');
            }
          }
        }
      }
      if (changer.initialToolId == null || !toolIds.exists(changer.initialToolId))
        fail("tool changer initial identity does not name one of its physical tools");
    }
    function changerToolById(id:Null<String>):Null<SceneArtifactToolChangerTool> {
      final activeChanger = changer;
      final tools = activeChanger?.tools;
      if (id == null || tools == null) return null;
      for (tool in tools) {
        if (tool != null && tool.id == id) return tool;
      }
      return null;
    }
    function changerRobotTool(id:Null<String>):Null<SceneArtifactRobotTool> {
      final configured = changerToolById(id);
      if (configured == null || ownedTools == null) return null;
      for (tool in ownedTools) {
        if (tool.channel == configured.channel) return tool;
      }
      return null;
    }
    var handles = false;
    var welds = false;
    var registrations = false;
    var activeToolId:Null<String> = changer?.initialToolId;
    var registrationOccurrence:Null<String> = null;
    var registrationConnector:Null<String> = null;
    var registrationToolKind:Null<String> = null;
    final handlingTools:Array<SceneArtifactRobotTool> = ownedTools
      == null ? [] : [for (tool in ownedTools) if (tool.kind == "gripper" || tool.kind == "suction") tool];
    for (index in 0...mission.steps.length) {
      final step = mission.steps[index];
      if (step == null) fail('step $index is empty');
      if ((step.toolRotation != null || step.approachAxis != null) && step.kind != "pick" && step.kind != "place"
        && step.kind != "regrip") {
        fail('step $index has handling orientation on another step kind');
      }
      final rotation = step.toolRotation;
      if (rotation != null) {
        if (rotation.length != 4 || step.yaw != null || step.toolYaw != null)
          fail('step $index needs one explicit handling quaternion without yaw overrides');
        var norm = 0.0;
        for (value in rotation) {
          if (!SceneArtifactValidator.finite(value)) fail('step $index has a non-finite handling quaternion');
          norm += value * value;
        }
        if (Math.abs(Math.sqrt(norm) - 1) > 1e-3) fail('step $index has a non-unit handling quaternion');
      }
      final axis = step.approachAxis;
      if (axis != null) {
        if (axis.length != 3) fail('step $index needs three handling approach values');
        var norm = 0.0;
        for (value in axis) {
          if (!SceneArtifactValidator.finite(value)) fail('step $index has a non-finite handling approach');
          norm += value * value;
        }
        if (Math.abs(Math.sqrt(norm) - 1) > 1e-3) fail('step $index has a non-unit handling approach');
      }
      if (step.configuration != null) {
        final pin:SceneArtifactArmConfiguration = step.configuration;
        if (step.kind != "pick" && step.kind != "place"
          && step.kind != "weld" && step.kind != "screw" && step.kind != "moveJoints" && step.kind != "moveVia"
          && step.kind != "changeTool") {
          fail('step $index cannot carry an arm configuration pin');
        }
        if ((pin.shoulder != "front" && pin.shoulder != "back") || (pin.elbow != "up" && pin.elbow != "down")
          || (pin.wrist != "no-flip" && pin.wrist != "flip")) {
          fail('step $index has an invalid arm configuration');
        }
        if (pin.turns != null && pin.turns.length != 6) fail('step $index configuration turns need six arm joints');
      }
      final timeoutSeconds = step.timeoutSeconds;
      if (timeoutSeconds != null && (!SceneArtifactValidator.finite(timeoutSeconds) || timeoutSeconds <= 0
        || timeoutSeconds > 3600)) {
        fail('step $index needs a finite timeout between 0 and 3600 seconds');
      }
      final approachDistance = step.approachDistance;
      if (approachDistance != null && step.kind != "pick" && step.kind != "place"
        && step.kind != "regrip") {
        fail('step $index can set a handling approach only for pick or place');
      }
      if (approachDistance != null && (!SceneArtifactValidator.finite(approachDistance) || approachDistance <= 0
        || approachDistance > 1)) {
        fail('step $index needs a finite handling approach between 0 and 1 metre');
      }
      if (step.tool != null && step.kind != "pick" && step.kind != "place" && step.kind != "bend"
        && step.kind != "regrip") {
        fail('step $index can select a tool only for pick or place');
      }
      if (step.targetToolId != null
        && step.kind != "changeTool") {
        fail('step $index can select a physical tool identity only with changeTool');
      }
      if (step.toolYaw != null
        && step.kind != "pick" && step.kind != "place") {
        fail('step $index can set a tool yaw only for pick or place');
      }
      SceneArtifactExtensions.validate(step.extensions, 'Scene artifact mission step $index');
      final grasp = step.grasp;
      if (grasp != null) {
        if (step.kind != "pick") fail('step $index can declare a certified grasp only for pick');
        final norm = Math.sqrt(grasp.qx * grasp.qx + grasp.qy * grasp.qy + grasp.qz * grasp.qz + grasp.qw * grasp.qw);
        if (!SceneArtifactValidator.finite(grasp.x) || !SceneArtifactValidator.finite(grasp.y)
          || !SceneArtifactValidator.finite(grasp.z) || !SceneArtifactValidator.finite(norm)
          || Math.abs(norm - 1) > 1e-6) {
          fail('step $index needs a finite grasp with a unit rotation');
        }
      }
      switch step.kind {
        case "goTo":
          if (data.mobileBase == null) fail('step $index drives, but the assembly has no mobile base');
          if (!SceneArtifactValidator.finiteFloorPose(step.pose)) fail('step $index needs a finite pose');
        case "pick" | "place" | "regrip":
          handles = true;
          if (step.yaw != null && !SceneArtifactValidator.finite(step.yaw)) fail('step $index needs a finite yaw');
          if (step.toolYaw != null
            && !SceneArtifactValidator.finite(step.toolYaw)) {
            fail('step $index needs a finite tool yaw');
          }
          if (!exists(step.at)) fail('step $index names no connector of an occurrence in the assembly');
          if (handlingTools.length == 0) fail('step $index needs a handling tool');
          if (handlingTools.length > 1 && step.tool == null
            && changer == null) {
            fail('step $index must select a tool because this robot has multiple handling tools');
          }
          if (step.tool != null && [for (tool in handlingTools) if (tool.channel
            == step.tool) tool].length != 1) {
            fail('step $index names no unique handling tool channel "${step.tool}"');
          }
          if (changer != null) {
            final selected = changerRobotTool(activeToolId);
            if (selected == null || (selected.kind != "gripper"
              && selected.kind != "suction")) {
              fail('step $index needs an active changer tool that can handle parts');
            }
            else if (step.tool != null && step.tool != selected.channel)
              fail('step $index selects handling channel "${step.tool}" while physical tool "${activeToolId}" exposes "${selected.channel}"');
          }
        case "bend":
          handles = true;
          requiresRobotController(index);
          final press = data.machineMotion?.pressBrake;
          if (press == null) {
            fail('step $index needs physical stock and an installed press process binding');
          }
          else {
            if (!exists(step.at)) fail('step $index names no mounted bend tool frame');
            final tools = [for (tool in handlingTools) if (step.tool == null || tool.channel == step.tool) tool];
            if (tools.length != 1) fail('step $index needs one selected handling tool');
            else if (step.at != null && step.at.occurrence != tools[0].contact.occurrence)
              fail('step $index bend frame must belong to its selected tool contact carrier');
            if (press.controllerId == null || press.controllerId == mission.controllerId)
              fail('step $index needs a distinct press controller');
          }
        case "moveJoints":
          if (!exists(step.at)) fail('step $index names no connector of an occurrence in the assembly');
          final stepJoints = step.joints;
          if (stepJoints == null || stepJoints.length == 0
            || stepJoints.length > 64) {
            fail('step $index needs between one and 64 joint targets');
            continue;
          }
          final seen = Map<String, Bool>();
          for (target in stepJoints) {
            if (target == null || !SceneArtifactValidator.finite(target.position)
              || seen.exists(target.joint)) {
              fail('step $index has an invalid or repeated joint target');
            }
            seen.set(target.joint, true);
            final found = flat == null ? [] : [for (joint in flat.joints) if (joint.id == target.joint) joint];
            if (found.length != 1 || '${found[0].role}' != "tree" || ('${found[0].type}' != "revolute"
              && '${found[0].type}' != "continuous" && '${found[0].type}'
              != "prismatic")) {
              fail('step $index names no movable joint "${target.joint}"');
            }
            final joint = found[0];
            final scale = '${joint.type}' == "prismatic" ? data.metresPerUnit : 1.0;
            if ((joint.limits.lower != null
              && target.position < joint.limits.lower * scale) || (joint.limits.upper != null && target.position
              > joint.limits.upper * scale)) {
              fail('step $index targets joint "${target.joint}" past its limits');
            }
          }
        case "signal":
          requiresRobotController(index);
          if (step.signal == null || step.signal.name == null
            || step.signal.name == "") {
            fail('step $index needs a named digital output');
          }
          else if (!hasSignal(step.signal.name,
            true)) {
            fail('step $index writes no output wire owned by controller "${mission.controllerId}"');
          }
        case "waitFor":
          requiresRobotController(index);
          final condition = step.waitFor;
          if (condition == null
            || condition.name == null || condition.name == "") {
            fail('step $index needs a named digital input');
          }
          else {
            if (!hasInput(condition.name))
              fail('step $index reads no input signal or sensor owned by controller "${mission.controllerId}"');
            if (!SceneArtifactValidator.finite(condition.timeout) || condition.timeout <= 0
              || condition.timeout > 3600) {
              fail('step $index needs a finite timeout between 0 and 3600 seconds');
            }
            if (condition.retryStep != null) {
              final retry = condition.retryStep;
              final retryCommand = retry >= 0 && retry < mission.steps.length ? mission.steps[retry] : null;
              if (retry < 0
                || retry >= index || retryCommand == null || retryCommand.kind != "signal" || retryCommand.signal
                == null) {
                fail('step $index retryStep must name an earlier digital output command');
              }
              else if (retryCommand.signal.value
                != true) {
                fail('step $index retryStep must repeat an asserted output request');
              }
            }
            if (condition.alarm != null
              && condition.alarm <= 0) {
              fail('step $index alarm must be a positive operator alarm code');
            }
          }
        case "moveVia":
          requiresRobotController(index);
          if (!exists(step.at)) fail('step $index names no connector of an occurrence in the assembly');
          final stepPoses = step.poses;
          if (stepPoses == null || stepPoses.length == 0
            || stepPoses.length > 64) {
            fail('step $index needs between one and 64 via-points');
            continue;
          }
          var jointSpace:Null<Bool> = null;
          for (waypoint in stepPoses) {
            if (waypoint == null || (waypoint.joints == null) == (waypoint.pose == null)) {
              fail('step $index via-points need exactly one joint or pose target');
              continue;
            }
            final usesJoints = waypoint.joints != null;
            if (jointSpace != null
              && jointSpace != usesJoints) {
              fail('step $index cannot mix joint and pose via-points');
            }
            jointSpace = usesJoints;
            if (usesJoints) {
              validateJointTargets(mission, data, index, waypoint.joints);
            } else {
              final pose = waypoint.pose;
              if (pose == null
                || pose.position == null || pose.position.length != 3 || pose.rotation == null || pose.rotation.length
                != 4) {
                fail('step $index has a via pose without three position and four rotation values');
              }
              else {
                for (value in pose.position.concat(pose.rotation)) {
                  if (!SceneArtifactValidator.finite(value))
                    fail('step $index has a non-finite via pose');
                }
                final norm = Math.sqrt(pose.rotation[0] * pose.rotation[0] + pose.rotation[1]
                  * pose.rotation[1] + pose.rotation[2] * pose.rotation[2] + pose.rotation[3] * pose.rotation[3]);
                if (Math.abs(norm - 1)
                  > 1e-3) {
                  fail('step $index has a via-pose rotation that is not a unit quaternion');
                }
              }
            }
          }
        case "screw":
        // The screwdriving extension owner checks the fastening, its tool and its supplies.
        case "changeTool":
          requiresRobotController(index);
          if (step.timeoutSeconds == null) fail('step $index needs a finite timeout for physical tool exchange');
          if (changer == null) fail('step $index changes a tool, but the mission has no commissioned changer');
          if (step.targetToolId == null
            || step.targetToolId == "") {
            fail('step $index needs a physical target tool identity');
          }
          else if (changerToolById(step.targetToolId)
            == null) {
            fail('step $index names unknown changer tool "${step.targetToolId}"');
          }
          else if (step.targetToolId
            == activeToolId) {
            fail('step $index already has physical tool "${step.targetToolId}" selected');
          }
          else {
            activeToolId = step.targetToolId;
          }

        case "weld":
          // The welding extension owner checks the seam, its passes and the torch that runs them.
          welds = true;
        case "findWork":
          registrations = true;
          if (!exists(step.at)) fail('step $index names no contact connector');
          final contactTools = ownedTools == null ? [] : [for (tool in ownedTools) if ((tool.kind == "torch"
            || tool.kind == "screwdriver") && step.at != null
            && tool.contact.occurrence == step.at.occurrence && tool.contact.connector == step.at.connector) tool];
          if (contactTools.length != 1) {
            fail('step $index needs one torch or screwdriver contact connector');
          }
          else {
            final selected = contactTools[0];
            if (registrationOccurrence != null && (registrationOccurrence != selected.contact.occurrence
              || registrationConnector != selected.contact.connector || registrationToolKind
              != selected.kind)) {
              fail("all contact-registration steps must use the same mounted probe tool");
            }
            registrationOccurrence = selected.contact.occurrence;
            registrationConnector = selected.contact.connector;
            registrationToolKind = selected.kind;
            if (changer != null) {
              final selectedChangerTool = changerRobotTool(activeToolId);
              if (selectedChangerTool == null || selectedChangerTool.channel != selected.channel)
                fail('step $index probes with a tool that is not the measured active changer identity');
            }
          }
          final contactWork = step.contactWork;
          if (contactWork == null) fail('step $index needs contactWork registration data');
          else SceneContactRegistration.validate(contactWork,
            flat == null ? [] : [for (item in flat.occurrences) item.id]);
        case "stow":
          welds = true;
        case "look" | "solveCamera":
          final look:Null<SceneArtifactLook> = step.look;
          if (look == null) fail('step $index needs its camera view');
          else validateLook(step.kind, look, index, data, flat, exists, fail);
        default:
          fail('step $index has unknown kind "${step.kind}"');
      }
    }
    final suctions = ownedTools == null ? 0 : [for (tool in ownedTools) if (tool.kind == "suction") tool].length;
    final grippers = ownedTools == null ? 0 : [for (tool in ownedTools) if (tool.kind == "gripper") tool].length;
    if (handles && suctions + grippers == 0) fail("picks and places, but the robot has no suction or gripper tool");
    if (handles && suctions > 0 && grippers > 0 && changer
      == null) {
      fail("picks and places with both suction and gripper tools; the robot must use one handling tool type");
    }
    if (handles && (welds
      || registrations)) {
      fail("picks and places and probes or welds: the robot's arm carries one tool at a time");
    }
  }

  static function validateLook(kind:String,
      look:SceneArtifactLook,
      index:Int,
      data:SceneArtifactData,
      flat:Null<AssemblyDefinition>,
      exists:(Null<SceneArtifactPlace>) -> Bool,
      fail:(String) -> Void):Void {
    final cameraId = look.camera;
    final targetId = look.target;
    final cameras = data.robotSensors == null ? [] : [for (sensor in data.robotSensors) if (sensor.kind == "camera"
      && sensor.id == cameraId) sensor];
    if (cameras.length != 1) fail('step $index names no robot camera "$cameraId"');
    if (flat == null || [for (item in flat.occurrences) if (item.id == targetId) item].length != 1)
      fail('step $index views no occurrence "$targetId"');
    final sites = look.sites;
    final markers = look.markers;
    if (kind == "solveCamera") {
      if (look.purpose != "solve" || sites != null || markers != null)
        fail('step $index solves a camera and views nothing');
      return;
    }
    final printed = data.machineMotion?.printedPatterns;
    if (markers == null || markers.length == 0) {
      fail('step $index views no markers');
      return;
    }
    for (marker in markers) {
      if (printed == null || [for (pattern in printed) if (pattern.occurrence == marker
        && pattern.marker != null) pattern].length != 1) {
        fail('step $index views "$marker", which carries no single printed marker');
      }
    }
    if (look.purpose == "calibrate") {
      if (sites != null) fail('step $index calibrates and measures no sites');
    } else if (look.purpose == "measure") {
      if (sites == null || sites.length == 0) {
        fail('step $index measures no sites');
        return;
      }
      for (site in sites) {
        if (!exists(site.at)) fail('step $index measures a place the assembly lacks');
        final region = site.regionMm;
        if (region == null || region.length != 3
          || [for (size in region) if (!SceneArtifactValidator.finite(size) || size <= 0) size].length > 0) {
          fail('step $index measures a site with no positive search volume');
        }
        final part = site.part;
        if (part != null && (flat == null || [for (item in flat.occurrences) if (item.id == part) item].length != 1))
          fail('step $index expects an unknown part "$part"');
      }
    } else {
      fail('step $index has an unknown camera purpose "${look.purpose}"');
    }
  }
}
