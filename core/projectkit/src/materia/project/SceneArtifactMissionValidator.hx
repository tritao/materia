package materia.project;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.CabinetKind;
import materia.project.SceneArtifact.SceneArtifactScrewEngagementMode;
import materia.project.artifact.SceneArtifactMissionTypes;
import materia.project.artifact.SceneArtifactMotionTypes;
import materia.project.artifact.SceneArtifactToolTypes;
import materia.project.artifact.SceneArtifactTypes;
import std.json.JsonValue;

/** Validation routines for `SceneArtifact` robot missions, welds, tool changers, and cameras. */
class SceneArtifactMissionValidator {
  internal static function validateScrewEntrySearch(search:Null<SceneArtifactScrewEntrySearch>,
      hasScrews:Bool,
      maximumApproachMeters:Float,
      data:SceneArtifactData,
      fail:(String) -> Void):Void {
    if (search == null) return;
    if (!hasScrews) fail("has a screw entry-search profile but no screw steps");
    if (search.sensor == null || search.sensor == "") fail("entry search needs a force/torque sensor ID");
    final drivers = data.robotTools == null ? [] : [for (tool in data.robotTools) if (tool.kind == "screwdriver") tool];
    if (drivers.length != 1) fail("entry search needs exactly one screwdriver tool");
    final sensor = data.robotSensors == null ? [] : [for (item in data.robotSensors) if (item.id == search.sensor
      && item.kind == "force_torque") item];
    if (sensor.length != 1) fail('entry search sensor "${search.sensor}" must name one force/torque sensor');
    if (drivers.length == 1 && sensor.length == 1 && sensor[0].mount.occurrence != drivers[0]
      .contact.occurrence) {
      fail("entry search force/torque sensor must be mounted on the screwdriver tool occurrence");
    }
    for (value in [
      search.maximumAgeSeconds,
      search.contactForceN,
      search.contactThresholdN,
      search.maximumLinearSpeed,
      search.maximumAngularSpeed,
      search.maximumStepSeconds,
      search.approachSpeed,
      search.maximumForceN,
      search.maximumTorqueNm,
      search.maximumTravelMeters,
      search.maximumTravelRadians,
      search.maximumRunSeconds,
      search.regionHalfUMeters,
      search.regionHalfVMeters,
      search.spiralRadiusMeters,
      search.spiralPitchMeters,
      search.spiralSpeed,
      search.spiralTrackingGainPerSecond,
      search.spiralTrackingToleranceMeters,
      search.entryAdvanceMeters,
      search.stallSeconds
    ]) {
      if (!SceneArtifactValidator.finite(value)
        || value <= 0) {
        fail("entry search needs finite positive commissioned limits and thresholds");
      }
    }
    if (search.maximumAgeSeconds > 3600
      || search.maximumRunSeconds > 3600) {
      fail("entry-search freshness and run bounds cannot exceed one hour");
    }
    if (search.confirmationSamples < 1
      || search.confirmationSamples > 1000) {
      fail("entry search needs between one and 1000 confirming samples");
    }
    if (search.virtualMass == null || search.virtualMass.length != 6 || search.damping == null
      || search.damping.length != 6) {
      fail("entry search needs six virtual masses and dampings in its search axes");
    }
    else {
      for (axis in 0...6) {
        final mass = search.virtualMass[axis];
        final damping = search.damping[axis];
        if (!SceneArtifactValidator.finite(mass) || mass <= 0 || !SceneArtifactValidator.finite(damping)
          || damping <= 0) {
          fail('entry-search axis $axis needs positive finite virtual mass and damping');
        }
        else if (search.maximumStepSeconds * damping / mass
          > 1.0) {
          fail('entry-search timestep is unstable on axis $axis');
        }
      }
    }
    if (!(search.contactThresholdN < search.contactForceN && search.contactForceN < search.maximumForceN))
      fail("entry search needs its contact threshold below its contact force, and that below the force bound");
    if (search.approachSpeed > search.maximumLinearSpeed || search.spiralSpeed
      > search.maximumLinearSpeed) {
      fail("entry-search approach and spiral speeds must fit the linear speed bound");
    }
    if (search.spiralPitchMeters > search.spiralRadiusMeters
      || search.spiralRadiusMeters + search.spiralTrackingToleranceMeters > Math.min(search.regionHalfUMeters,
      search.regionHalfVMeters)) {
      fail("entry-search spiral must fit inside the registered region with a pitch below its radius");
    }
    if (search.maximumTravelMeters < ScrewEntrySearchBounds.requiredTravelMeters(maximumApproachMeters,
      search.entryAdvanceMeters,
      search.regionHalfUMeters,
      search.regionHalfVMeters,
      search.maximumLinearSpeed * search.maximumStepSeconds)
      || search.maximumRunSeconds < ScrewEntrySearchBounds.minimumRunSeconds(maximumApproachMeters,
      search.entryAdvanceMeters,
      search.approachSpeed,
      search.spiralRadiusMeters,
      search.spiralPitchMeters,
      search.spiralSpeed) || search.maximumAngularSpeed * search.maximumRunSeconds > search.maximumTravelRadians
      + 1e-12) {
      fail("entry-search travel, rotation and run bounds cannot cover the CAD approach and one full spiral");
    }
  }

  internal static function validateScrewEngagement(engagement:Null<SceneArtifactScrewEngagement>,
      hasScrews:Bool,
      fail:(String) -> Void):Void {
    if (engagement == null) return;
    if (engagement.mode == SceneArtifactScrewEngagementMode.ProcessModel) {
      if (engagement.maximumAxialForceN != null || engagement.threadStiffnessNPerM
        != null) {
        fail("process-model screw engagement cannot declare a physical axial-force cap or thread stiffness");
      }
      return;
    }
    if (engagement.mode != SceneArtifactScrewEngagementMode.PhysicalThread) {
      fail("screw engagement needs a supported simulation mode");
      return;
    }
    if (!hasScrews) fail("physical screw engagement needs screw steps");
    final force = engagement.maximumAxialForceN;
    if (force == null) {
      fail("physical screw engagement needs an explicit positive axial-force cap");
      return;
    }
    final forceN:Float = force;
    if (!SceneArtifactValidator.finite(forceN)
      || forceN <= 0) {
      fail("physical screw engagement needs an explicit positive axial-force cap");
    }
    final stiffness = engagement.threadStiffnessNPerM;
    if (stiffness == null || !SceneArtifactValidator.finite(stiffness)
      || stiffness <= 0) {
      fail("physical screw engagement needs an explicit positive thread stiffness");
    }
  }

  internal static function validateMission(mission:SceneArtifactMission, data:SceneArtifactData):Void {
    if (mission.screwFeeders != null) {
      materia.project.SceneScrewFeeder.SceneScrewFeeders.validate(mission.screwFeeders,
        mission,
        data);
    }
    if (mission.blowFeeds != null) {
      materia.project.SceneBlowFeed.SceneBlowFeeds.validate(mission.blowFeeds,
        mission,
        data);
    }
    function fail(detail:String):Void throw 'Scene artifact mission $detail';
    // A program works only with its own controller's tools.
    final ownedTools = data.robotTools
      == null ? [] : [for (tool in data.robotTools) if (tool.controller == mission.controllerId) tool];
    SceneArtifactValidator.validatePowerUpOffsets(mission.powerUpOffsets, data.assemblyDefinition);
    SceneArtifactValidator.validatePowerUpSideOffsets(mission.powerUpSideOffsets, data.assemblyDefinition);
    if (mission.steps == null || mission.steps.length == 0) fail("has no steps");
    SceneScrewInvocation.validate(mission.steps);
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
    var changerHasHandlingTool = false;
    var changerHasScrewdriverTool = false;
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
            if (robotTool.kind == "gripper" || robotTool.kind == "suction") changerHasHandlingTool = true;
            if (robotTool.kind == "screwdriver") changerHasScrewdriverTool = true;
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
    var screws = false;
    var registrations = false;
    var screwdriverRegistrations = false;
    var activeToolId:Null<String> = changer?.initialToolId;
    var hasToolChanges = false;
    var registrationOccurrence:Null<String> = null;
    var registrationConnector:Null<String> = null;
    var registrationToolKind:Null<String> = null;
    final handlingTools:Array<SceneArtifactRobotTool> = ownedTools
      == null ? [] : [for (tool in ownedTools) if (tool.kind == "gripper" || tool.kind == "suction") tool];
    function validateJointWaypoints(index:Int, targets:Null<Array<SceneArtifactJointTarget>>):Void {
      if (targets == null || targets.length == 0 || targets.length > 64) {
        fail('step $index joint via-point needs between one and 64 targets');
        return;
      }
      final seen = Map<String, Bool>();
      for (target in targets) {
        if (target == null || target.joint == null || !SceneArtifactValidator.finite(target.position)
          || seen.exists(target.joint)) {
          fail('step $index has an invalid or repeated via-point joint');
        }
        seen.set(target.joint, true);
        final mc = missionController;
        if (mc == null || !mc.joints.contains(target.joint)) {
          fail('step $index targets joint "${target.joint}" outside its controller');
        }
        final flatDef = flat;
        final found = flatDef == null ? [] : [for (joint in flatDef.joints) if (joint.id == target.joint) joint];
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
      if (step.bend != null && step.kind != "bend") fail('step $index has bend data on another step kind');
      if (step.regrip != null && step.kind != "regrip") fail('step $index has regrip data on another step kind');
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
          if (step.kind == "regrip") {
            final regrip = step.regrip;
            final sheets = data.sheets;
            if (regrip == null || sheets == null) {
              fail('step $index needs a physical stock regrip definition');
            }
            else {
              if (!exists(regrip.toolFrame)) fail('step $index names no mounted regrip datum');
              final selected = [for (tool in handlingTools) if (step.tool == null || tool.channel == step.tool) tool];
              if (selected.length != 1 || regrip.toolFrame.occurrence != selected[0].contact.occurrence)
                fail('step $index regrip datum must belong to one selected tool contact carrier');
              final stocks = [for (stock in sheets) if (stock.occurrence == regrip.stock) stock];
              if (stocks.length != 1) fail('step $index names no unique regrip stock');
              else SceneBending.validateRegrip(regrip, stocks[0]);
              final approach = regrip.approach;
              if (approach != null) {
                if (approach.length == 0 || approach.length > 64) fail('step $index needs a bounded regrip approach');
                for (waypoint in approach) {
                  if (waypoint.pose != null || waypoint.joints == null)
                    fail('step $index needs checked regrip joint waypoints');
                  else validateJointWaypoints(index, waypoint.joints);
                }
              }
            }
          }
        case "bend":
          handles = true;
          requiresRobotController(index);
          final bend = step.bend;
          final motion = data.machineMotion;
          final sheets = data.sheets;
          final press = motion?.pressBrake;
          if (bend == null || sheets == null || press == null || press.bending == null) {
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
            final stocks = [for (stock in sheets) if (stock.occurrence == bend.stock) stock];
            if (stocks.length != 1) fail('step $index names no unique physical bend stock');
            else SceneBending.validateBend(bend, stocks[0], press.steps.length);
            final clampApproach = bend.clampApproach;
            if (clampApproach != null) {
              if (bend.clampRegrip == null) fail('step $index has a clamp approach without a material grip handoff');
              validateJointWaypoints(index, clampApproach);
            }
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
              validateJointWaypoints(index, waypoint.joints);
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
          screws = true;
          if (changer != null) {
            final selected = changerRobotTool(activeToolId);
            if (selected == null
              || selected.kind != "screwdriver") {
              fail('step $index needs the active changer tool to be a screwdriver');
            }
          }
          final screw = SceneScrewInvocation.job(step.screw, mission.steps);
          if (screw == null || flat == null) fail('step $index needs a screw definition and assembly');
          else SceneScrewDefinition.validateScene(screw, flat, data);

        case "changeTool":
          hasToolChanges = true;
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
          welds = true;
          validateWeld(step.weld, index, flat, fail);
          if (step.weld != null && step.weld.trackingSensor != null) {
            final id = step.weld.trackingSensor;
            final matching = data.robotSensors == null ? [] : [for (sensor in data.robotSensors)
              if (sensor.id == id && sensor.kind == "laser") sensor];
            if (id == "" || matching.length != 1) fail('step $index names no laser tracking sensor "$id"');
          }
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
            if (selected.kind == "screwdriver") {
              screwdriverRegistrations = true;
              final sensor = (data.robotSensors == null
                || step.at == null) ? [] : [for (item in data.robotSensors) if (item.kind == "tool_contact"
                && item.mount.occurrence == step.at.occurrence && item.mount.connector == step.at.connector) item];
              if (sensor.length
                != 1) {
                fail('step $index needs one digital tool-contact sensor mounted at the screwdriver TCP');
              }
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
    final torches = ownedTools == null ? 0 : [for (tool in ownedTools) if (tool.kind == "torch") tool].length;
    if (welds && torches != 1) fail('welds, but the robot has $torches torches, not one');
    final tools = ownedTools;
    if (welds && torches == 1 && tools != null) {
      final feeder = [for (tool in tools) if (tool.kind == "torch") tool][0].torch;
      if (feeder != null) {
        for (index in 0...mission.steps.length) {
          final weld = mission.steps[index].weld;
          if (weld != null
            && weld.passes != null) {
            for (pass in weld.passes) {
              if (pass.process.wireSpeed > feeder.maxWireSpeedMPerMin)
                fail('step $index pass "${pass.name}" needs ${pass.process.wireSpeed} m/min of wire, past the feeder\'s top speed of ${feeder.maxWireSpeedMPerMin} m/min');
            }
          }
        }
      }
    }
    var maximumApproachMeters = 0.0;
    for (step in mission.steps) {
      if (step.kind == "screw") {
        final job = SceneScrewInvocation.job(step.screw, mission.steps);
        if (job != null) maximumApproachMeters = Math.max(maximumApproachMeters, job.approach);
      }
    }
    final drivers = ownedTools == null ? [] : [for (tool in ownedTools) if (tool.kind == "screwdriver") tool];
    if (screws && (drivers.length != 1 || (handles && changer == null)
      || welds)) {
      fail("screwdriving needs one screwdriver and a commissioned changer to share a handling mission");
    }
    if (handles && screws && changer != null
      && !hasToolChanges) {
      fail("a mission that alternates handling and screwdriving needs an explicit changeTool step");
    }
    if (handles && screws && changer != null && (!changerHasHandlingTool
      || !changerHasScrewdriverTool)) {
      fail("combined handling and screwdriving changer must declare both tool capabilities");
    }
    validateScrewEntrySearch(mission.screwEntrySearch, screws, maximumApproachMeters, data, fail);
    validateScrewEngagement(mission.screwEngagement, screws, fail);
    if ((screws || screwdriverRegistrations) && torches
      > 0) {
      fail("screwdriving registration and torch work need an automatic tool change before they can share a mission");
    }
    if (screws && registrations && registrationToolKind
      != "screwdriver") {
      fail("a named screw mission needs screwdriver touch registration at its selected tool TCP");
    }
    if (screws && drivers.length == 1) {
      final capacity = drivers[0].screwdriver;
      if (capacity == null) fail("screwdriver capacity is missing");
      else for (step in mission.steps) {
        final screw = SceneScrewInvocation.job(step.screw, mission.steps);
        if (screw != null && (screw.program.finalTorqueLimit > capacity.maxTorque || screw.program.runDownSpeed
          > capacity.maxSpeed || screw.program.finalSpeed > capacity.maxSpeed || screw.program.maximumStroke
          > capacity.strokeMm)) {
          fail('fastening "${screw.fastening}" program exceeds the screwdriver capacity');
        }
      }
    }

    if (handles && (welds
      || registrations)) {
      fail("picks and places and probes or welds: the robot's arm carries one tool at a time");
    }
    if (welds
      && screwdriverRegistrations) {
      fail("a mission cannot weld and probe with a screwdriver before automatic tool change is commissioned");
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

  static function validateWeld(weld:Null<SceneArtifactWeld>,
      index:Int,
      flat:Null<AssemblyDefinition>,
      fail:(String) -> Void):Void {
    if (weld == null) {
      fail('step $index welds nothing');
      return;
    }
    if (flat == null || weld.metal == null || [for (item in flat.occurrences) if (item.id == weld.metal) item].length
      != 1) {
      fail('step $index puts its weld metal on "${weld.metal}", which is not an occurrence of the assembly');
    }
    if (weld.frame != null
      && weld.frame != "" && (flat == null || [for (item in flat.occurrences) if (item.id == weld.frame) item].length
      != 1)) {
      fail('step $index places its path by "${weld.frame}", which is not an occurrence of the assembly');
    }
    if (weld.path == null || weld.path.length == 0) {
      fail('step $index welds no path');
      return;
    }
    if (weld.path.length > 64) fail('step $index welds a path of more than 64 segments');
    function pose(value:Null<SceneArtifactTorchPose>, label:String):Void {
      if (value == null || value.position == null
        || value.position.length != 3 || value.rotation == null || value.rotation.length != 4) {
        fail('step $index has no $label pose');
        return;
      }
      for (number in value.position.concat(value.rotation)) {
        if (!SceneArtifactValidator.finite(number))
          fail('step $index has a $label pose that is not finite');
      }
      final norm = Math.sqrt(value.rotation[0] * value.rotation[0] + value.rotation[1]
        * value.rotation[1] + value.rotation[2] * value.rotation[2] + value.rotation[3] * value.rotation[3]);
      if (Math.abs(norm - 1) > 1e-3) fail('step $index has a $label rotation that is not a unit quaternion');
    }
    var previous:Null<SceneArtifactWeldSegment> = null;
    for (number in 0...weld.path.length) {
      final segment = weld.path[number];
      if (segment == null) {
        fail('step $index has an empty segment');
        return;
      }
      final label = weld.path.length == 1 ? "" : ' segment $number';
      if (segment.kind != "line") fail('step $index$label is a "${segment.kind}", and only lines are welded');
      if (segment.seam == null || segment.seam == "") fail('step $index$label needs a seam name');
      if (segment.faces == null || segment.faces.length != 2) {
        fail('step $index$label needs two CAD seam faces');
        return;
      }
      for (face in segment.faces) {
        if (face == null || face.face == null || face.face == "") {
          fail('step $index$label needs a named CAD face');
          return;
        }
        final member = face.member;
        if (flat == null || [for (item in flat.occurrences) if (item.id == member) item].length
          != 1) {
          fail('step $index$label welds a seam of "$member", which is not an occurrence of the assembly');
        }
      }
      if (segment.joint
        != "fillet") {
        fail('step $index$label welds a "${segment.joint}" joint, and only fillets are deposited');
      }
      pose(segment.start, "start");
      pose(segment.stop, "stop");
      var length = 0.0;
      for (axis in 0...3) {
        length += (segment.stop.position[axis]
          - segment.start.position[axis]) * (segment.stop.position[axis] - segment.start.position[axis]);
      }
      if (!(length > 1e-8)) fail('step $index$label has a seam with no length');
      if (previous != null) {
        var gap = 0.0;
        for (axis in 0...3) {
          gap += (segment.start.position[axis]
            - previous.stop.position[axis]) * (segment.start.position[axis] - previous.stop.position[axis]);
        }
        if (!(gap < 1e-10)) fail('step $index$label does not start where the segment before it ends');
      }
      previous = segment;
      if (segment.normals == null
        || segment.normals.length != 2) {
        fail('step $index$label needs the two faces\' normals');
      }
      else {
        for (normal in segment.normals) {
          if (normal == null || normal.length != 3) {
            fail('step $index$label has a face normal that is not a vector');
            continue;
          }
          var norm = 0.0;
          for (component in normal) {
            if (!SceneArtifactValidator.finite(component))
              fail('step $index$label has a face normal that is not finite');
            norm += component * component;
          }
          if (Math.abs(Math.sqrt(norm) - 1) > 1e-3)
            fail('step $index$label has a face normal that is not a unit vector');
        }
      }
      final a = segment.normals[0];
      final b = segment.normals[1];
      final cosine = a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
      if (Math.abs(cosine)
        > 1 - 1e-6) {
        fail('step $index$label has faces that are parallel, which make no corner to fill');
      }
      // The wire (+Z of the tip pose) points into the corner from its open side: against the sum of the outward normals.
      for (end in [segment.start, segment.stop]) {
        final q = end.rotation;
        final wire = [
          2 * (q[0] * q[2] + q[3] * q[1]),
          2 * (q[1] * q[2] - q[3] * q[0]),
          1 - 2 * (q[0] * q[0] + q[1] * q[1])
        ];
        if (!(wire[0] * (a[0] + b[0]) + wire[1] * (a[1] + b[1]) + wire[2] * (a[2] + b[2])
          < 0)) {
          fail('step $index$label has a wire that points out of the corner, not into it');
        }
      }
    }
    if (!(SceneArtifactValidator.finite(weld.legSize)
      && weld.legSize > 0 && weld.legSize <= 0.05)) {
      fail('step $index needs a leg size between 0 and 50 mm');
    }
    if (weld.passes == null || weld.passes.length == 0 || weld.passes.length > 16) {
      fail('step $index needs between 1 and 16 weld passes');
      return;
    }
    for (pass in weld.passes) {
      if (pass == null) {
        fail('step $index has an empty pass');
        return;
      }
      if (pass.name == null || pass.name == "") fail('step $index has an unnamed pass');
      if (pass.offset == null || pass.offset.length != 2) {
        fail('step $index needs two face offsets');
        return;
      }
      for (offset in pass.offset) {
        if (!(SceneArtifactValidator.finite(offset)
          && offset >= 0 && offset <= 0.05)) {
          fail('step $index needs face offsets between 0 and 50 mm');
        }
      }
      if (!(SceneArtifactValidator.finite(pass.interpassDwell) && pass.interpassDwell >= 0
        && pass.interpassDwell <= 10)) {
        fail('step $index needs interpass dwell between 0 and 10 s');
      }
      final weave = pass.weave;
      if (weave != null) {
        if (weave.pattern != "sine"
          && weave.pattern != "triangle" && weave.pattern != "zigzag") {
          fail('step $index has an unknown weave pattern');
        }
        if (!(SceneArtifactValidator.finite(weave.amplitude) && weave.amplitude > 0
          && weave.amplitude <= 0.025)) {
          fail('step $index needs weave amplitude between 0 and 25 mm');
        }
        if (!(SceneArtifactValidator.finite(weave.cyclesPerMetre) && weave.cyclesPerMetre > 0
          && weave.cyclesPerMetre <= 1000)) {
          fail('step $index needs weave frequency between 0 and 1000 cycles/m');
        }
        if (!(SceneArtifactValidator.finite(weave.edgeDwell)
          && weave.edgeDwell >= 0 && weave.edgeDwell <= 10)) {
          fail('step $index needs edge dwell between 0 and 10 s');
        }
      }
      final process = pass.process;
      if (process == null) {
        fail('step $index has no process');
        return;
      }
      if (!(SceneArtifactValidator.finite(process.wireSpeed) && process.wireSpeed >= 1
        && process.wireSpeed <= 30)) {
        fail('step $index needs a wire speed between 1 and 30 m/min');
      }
      if (!(SceneArtifactValidator.finite(process.voltage)
        && process.voltage > 0 && process.voltage <= 60)) {
        fail('step $index needs a voltage between 0 and 60 V');
      }
      if (!(SceneArtifactValidator.finite(process.travelSpeed) && process.travelSpeed > 0
        && process.travelSpeed <= 0.05)) {
        fail('step $index needs a travel speed between 0 and 50 mm/s');
      }
      if (!(SceneArtifactValidator.finite(process.approach) && process.approach > 0
        && process.approach <= 0.5)) {
        fail('step $index needs an approach distance between 0 and 500 mm');
      }
      for (seconds in [process.startDwell, process.craterDwell]) {
        if (!(SceneArtifactValidator.finite(seconds)
          && seconds >= 0 && seconds <= 10)) {
          fail('step $index needs dwell times between 0 and 10 s');
        }
      }
      if (!(SceneArtifactValidator.finite(process.burnback) && process.burnback >= 0.05 && process.burnback
        <= 10)) {
        fail('step $index needs a burnback between 0.05 and 10 s: with none the wire sticks in the pool');
      }
      if (weave != null && !(2 * process.travelSpeed * weave.edgeDwell * weave.cyclesPerMetre
        < 1)) {
        fail('step $index has edge dwells that consume the entire weave period');
      }
    }
  }

  /** A weld from its JSON section, typed field by field. */
}
