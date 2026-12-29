package materia.process.screwdriving;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.process.screwdriving.SceneBlowFeed.SceneBlowFeeds;
import materia.process.screwdriving.SceneScrewDefinition;
import materia.process.screwdriving.SceneScrewFeeder.SceneScrewFeeders;
import materia.process.screwdriving.SceneScrewInvocation;
import materia.process.screwdriving.SceneScrewInvocation.ScrewInvocation;
import materia.process.screwdriving.ScrewEntrySearchBounds;
import materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagement;
import materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagementMode;
import materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEntrySearch;
import materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewdriver;
import materia.process.screwdriving.ScrewdrivingSceneTypes.SceneScrewdrivingMission;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactExtension;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.spatial.LengthUnit;
import std.wire.MessagePack;

/**
 * Screwdriving as scene artifact extensions: the screwdriver on its robot tool, supplies and commissioning on the
 * mission, and each fastening on its `screw` step. `validate` checks them against the artifact that carries them; the
 * artifact codec itself does not.
 */
class ScrewdrivingArtifact {
  public static inline final DRIVER:String = "materia.process.screwdriver";
  public static inline final MISSION:String = "materia.process.screwdriving";
  public static inline final SCREW:String = "materia.process.screw";

  public static function screwdriverExtension(driver:SceneArtifactScrewdriver):SceneArtifactExtension
    return {id: DRIVER, payload: MessagePack.encode(driver)};

  public static function missionExtension(settings:SceneScrewdrivingMission):SceneArtifactExtension
    return {id: MISSION, payload: MessagePack.encode(settings)};

  public static function screwExtension(invocation:ScrewInvocation):SceneArtifactExtension
    return {id: SCREW, payload: MessagePack.encode(invocation)};

  public static function screwdriver(tool:SceneArtifactRobotTool):Null<SceneArtifactScrewdriver> {
    final payload = SceneArtifactExtensions.find(tool.extensions, DRIVER);
    if (payload == null) return null;
    return switch MessagePack.decode<SceneArtifactScrewdriver>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene screwdriver payload is corrupt";
    };
  }

  /** The program's screwdriving record, empty when it has none. */
  public static function settings(mission:SceneArtifactMission):SceneScrewdrivingMission {
    final payload = SceneArtifactExtensions.find(mission.extensions, MISSION);
    if (payload == null) return {};
    return switch MessagePack.decode<SceneScrewdrivingMission>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene screwdriving mission payload is corrupt";
    };
  }

  public static function invocation(step:SceneArtifactMissionStep):Null<ScrewInvocation> {
    final payload = SceneArtifactExtensions.find(step.extensions, SCREW);
    if (payload == null) return null;
    return switch MessagePack.decode<ScrewInvocation>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene screw invocation payload is corrupt";
    };
  }

  public static function validator():SceneArtifactExtensionValidator return validate;

  /** Check every screwdriving record of an artifact whose header the project core has already validated. */
  public static function validate(data:SceneArtifactData):Void {
    final tools = data.robotTools;
    if (tools != null) validateTools(tools, data);
    final missions = data.missions;
    if (missions != null) {
      for (mission in missions) validateMission(mission, data);
    }
  }

  static function validateTools(tools:Array<SceneArtifactRobotTool>, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact robot tool $detail';
    for (tool in tools) {
      if (tool.kind != "screwdriver" && SceneArtifactExtensions.find(tool.extensions, DRIVER) != null)
        fail("has screwdriver data on another tool kind");
    }
    final driverTools = [for (tool in tools) if (tool.kind == "screwdriver") tool];
    if (driverTools.length == 0) return;
    final definition = data.assemblyDefinition;
    if (definition == null) {
      fail("needs the robot's assembly definition");
      return;
    }
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    // Driver channels share one namespace with every tool's own channels and a torch's setpoints.
    final channels = Map<String, Bool>();
    for (tool in tools) {
      channels.set(tool.channel, true);
      final welder = tool.torch;
      if (welder != null) {
        channels.set(welder.wireSpeedChannel, true);
        channels.set(welder.voltageChannel, true);
      }
    }
    final drivers = Map<String, Bool>();
    for (tool in driverTools) {
      final contact = tool.contact;
      final memberIds = Map<String, Bool>();
      for (member in tool.members) memberIds.set(member, true);
      function driverProblem(detail:String):Void fail('"${contact.occurrence}" $detail');
      final controller = tool.controller ?? "";
      if (drivers.exists(controller) || tool.torch != null || tool.gripper != null || tool.sensor == null) {
        driverProblem("needs one screwdriver, a sensor and no other process description");
      }
      drivers.set(controller, true);
      final driver = screwdriver(tool);
      if (driver == null) {
        driverProblem("has no screwdriver description");
        return;
      }
      if (driver.bitMember == null || !memberIds.exists(driver.bitMember))
        driverProblem('needs its exact screwdriver bit member, "${driver.bitMember}"');
      final bitMounts = [for (joint in flat.joints) if (joint.type == "fixed"
        && ((joint.parent == contact.occurrence && joint.child == driver.bitMember)
        || (joint.child == contact.occurrence && joint.parent == driver.bitMember))) joint];
      if (bitMounts.length
        != 1) {
        driverProblem('needs its bit member "${driver.bitMember}" fixed directly to the spindle');
      }
      if (driver.bit == null || (switch driver.bit.kind {
        case "hex-socket" | "hexalobular" | "cross" | "hex-head" | "slot": false;
        default: true;
      }) || driver.bit.size == null || driver.bit.size == "") {
        driverProblem("has an invalid bit drive");
      }
      if (driver.bit.kind != "hexalobular") {
        final size = Float.parse(driver.bit.size.trim()).unwrapOr(Float.NaN);
        if (!Math.isFinite(size) || '$size' != driver.bit.size
          || (driver.bit.kind == "cross" ? size < 0
          || size != Math.floor(size) : size <= 0)) {
          driverProblem("has an invalid numeric bit size");
        }
      }
      for (value in [driver.maxTorque, driver.maxSpeed, driver.strokeMm, driver.springRate]) {
        if (!Math.isFinite(value)
          || value <= 0) {
          driverProblem("needs finite positive capacity, stroke and spring rate");
        }
      }
      for (name in [driver.directionChannel, driver.programChannel, driver.vacuumChannel]) {
        if (name == null
          || name == "" || channels.exists(name)) {
          driverProblem("needs distinct driver channels");
        }
        channels.set(name, true);
      }
      final feed = [for (joint in flat.joints) if (joint.id == driver.feedJoint && joint.type == "prismatic") joint];
      final spindle = [for (joint in flat.joints) if (joint.id == driver.spindleJoint
        && joint.type == "continuous") joint];
      if (feed.length != 1 || spindle.length != 1 || spindle[0].child != contact.occurrence || spindle[0].parent
        != feed[0].child) {
        driverProblem("needs its real feed and spindle joints on the contact chain");
      }
      final limits = feed[0].limits;
      final millimetresPerUnit = LengthUnit.metresPerUnit(flat.lengthUnit ?? "mm") * 1000;
      if (limits == null || limits.lower == null || limits.upper == null
        || Math.abs((limits.upper - limits.lower) * millimetresPerUnit - driver.strokeMm)
        > 1e-6) {
        driverProblem("feed limits disagree with its stated stroke");
      }
      final rotation = spindle[0].limits;
      if (rotation == null || rotation.velocity == null || rotation.effort == null
        || Math.abs(rotation.velocity - driver.maxSpeed) > 1e-6 || Math.abs(rotation.effort
        - driver.maxTorque) > 1e-6) {
        driverProblem("spindle limits disagree with its stated capacity");
      }
      if (limits.effort == null || Math.abs(limits.effort - driver.springRate * driver.strokeMm)
        > 1e-6) {
        driverProblem("feed effort disagrees with its spring at full stroke");
      }
      final encoders = flat.encoders ?? [];
      if ([for (encoder in encoders) if (encoder.id == driver.strokeEncoder
        && encoder.joint == driver.feedJoint) encoder].length != 1) {
        driverProblem("needs its feed stroke encoder");
      }
    }
  }

  static function validateMission(mission:SceneArtifactMission, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact mission $detail';
    final settings = settings(mission);
    final feeders = settings.screwFeeders;
    if (feeders != null) SceneScrewFeeders.validate(feeders, mission, data);
    final blowFeeds = settings.blowFeeds;
    // Every blow delivery must name a path, so missions without the list are checked too.
    SceneBlowFeeds.validate(blowFeeds, mission, data);
    for (index in 0...mission.steps.length) {
      final step = mission.steps[index];
      if (step.kind != "screw" && SceneArtifactExtensions.find(step.extensions, SCREW) != null)
        fail('step $index has screw data on another step kind');
    }
    SceneScrewInvocation.validate(mission.steps);
    final definition = data.assemblyDefinition;
    final flat = definition == null ? null : AssemblyDefinitionFlattener.flattenView(definition);
    final ownedTools = data.robotTools == null
      ? [] : [for (tool in data.robotTools) if (tool.controller == mission.controllerId) tool];
    final changer = mission.toolChanger;
    var activeToolId:Null<String> = changer?.initialToolId;
    function changerChannel(id:Null<String>):Null<String> {
      if (changer == null) return null;
      for (tool in changer.tools) {
        if (tool.id == id) return tool.channel;
      }
      return null;
    }
    var handles = false;
    var welds = false;
    var screws = false;
    var registrations = false;
    var screwdriverRegistrations = false;
    var hasToolChanges = false;
    var registrationToolKind:Null<String> = null;
    var maximumApproachMeters = 0.0;
    for (index in 0...mission.steps.length) {
      final step = mission.steps[index];
      switch step.kind {
        case "pick" | "place" | "regrip" | "bend":
          handles = true;
        case "weld" | "stow":
          welds = true;
        case "changeTool":
          hasToolChanges = true;
          activeToolId = step.targetToolId;
        case "findWork":
          registrations = true;
          final at = step.at;
          final selected = at == null ? [] : [for (tool in ownedTools) if ((tool.kind == "torch"
            || tool.kind == "screwdriver") && tool.contact.occurrence == at.occurrence
            && tool.contact.connector == at.connector) tool];
          if (selected.length == 1) registrationToolKind = selected[0].kind;
          if (at != null && selected.length == 1 && selected[0].kind == "screwdriver") {
            screwdriverRegistrations = true;
            final sensor = data.robotSensors == null ? [] : [for (item in data.robotSensors)
              if (item.kind == "tool_contact" && item.mount.occurrence == at.occurrence
              && item.mount.connector == at.connector) item];
            if (sensor.length != 1)
              fail('step $index needs one digital tool-contact sensor mounted at the screwdriver TCP');
          }
        case "screw":
          screws = true;
          if (changer != null) {
            final channel = changerChannel(activeToolId);
            if ([for (tool in ownedTools) if (tool.channel == channel && tool.kind == "screwdriver") tool].length == 0)
              fail('step $index needs the active changer tool to be a screwdriver');
          }
          final screw = SceneScrewInvocation.job(invocation(step), mission.steps);
          if (screw == null || flat == null) fail('step $index needs a screw definition and assembly');
          else {
            SceneScrewDefinition.validateScene(screw, flat, data);
            maximumApproachMeters = Math.max(maximumApproachMeters, screw.approach);
          }
        default:
      }
    }
    final torches = [for (tool in ownedTools) if (tool.kind == "torch") tool].length;
    final drivers = [for (tool in ownedTools) if (tool.kind == "screwdriver") tool];
    if (screws && (drivers.length != 1 || (handles && changer == null) || welds))
      fail("screwdriving needs one screwdriver and a commissioned changer to share a handling mission");
    if (handles && screws && changer != null) {
      if (!hasToolChanges)
        fail("a mission that alternates handling and screwdriving needs an explicit changeTool step");
      var handling = false;
      var driving = false;
      for (configured in changer.tools) {
        for (tool in ownedTools) {
          if (tool.channel != configured.channel) continue;
          if (tool.kind == "gripper" || tool.kind == "suction") handling = true;
          if (tool.kind == "screwdriver") driving = true;
        }
      }
      if (!handling || !driving) fail("combined handling and screwdriving changer must declare both tool capabilities");
    }
    validateScrewEntrySearch(settings.screwEntrySearch, screws, maximumApproachMeters, data, fail);
    validateScrewEngagement(settings.screwEngagement, screws, fail);
    if ((screws || screwdriverRegistrations) && torches > 0)
      fail("screwdriving registration and torch work need an automatic tool change before they can share a mission");
    if (screws && registrations && registrationToolKind != "screwdriver")
      fail("a named screw mission needs screwdriver touch registration at its selected tool TCP");
    if (screws && drivers.length == 1) {
      final capacity = screwdriver(drivers[0]);
      if (capacity == null) fail("screwdriver capacity is missing");
      else for (step in mission.steps) {
        final screw = SceneScrewInvocation.job(invocation(step), mission.steps);
        if (screw != null && (screw.program.finalTorqueLimit > capacity.maxTorque || screw.program.runDownSpeed
          > capacity.maxSpeed || screw.program.finalSpeed > capacity.maxSpeed || screw.program.maximumStroke
          > capacity.strokeMm)) {
          fail('fastening "${screw.fastening}" program exceeds the screwdriver capacity');
        }
      }
    }
    if (welds && screwdriverRegistrations)
      fail("a mission cannot weld and probe with a screwdriver before automatic tool change is commissioned");
  }

  public static function validateScrewEntrySearch(search:Null<SceneArtifactScrewEntrySearch>,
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
      if (!Math.isFinite(value)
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
        if (!Math.isFinite(mass) || mass <= 0 || !Math.isFinite(damping)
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

  public static function validateScrewEngagement(engagement:Null<SceneArtifactScrewEngagement>,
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
    if (!Math.isFinite(forceN)
      || forceN <= 0) {
      fail("physical screw engagement needs an explicit positive axial-force cap");
    }
    final stiffness = engagement.threadStiffnessNPerM;
    if (stiffness == null || !Math.isFinite(stiffness)
      || stiffness <= 0) {
      fail("physical screw engagement needs an explicit positive thread stiffness");
    }
  }
}
