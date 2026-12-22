package materia.project;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.presentation.AssemblyPresentation;
import materia.presentation.PresentationCodec;
import materia.project.Appearance;
import materia.project.Appearance.Appearances;
import materia.project.CabinetKind;
import materia.project.MaterialLibrary;
import materia.project.MeshMassProperties;
import materia.project.SceneArtifact.SceneArtifactScrewEngagementMode;
import materia.project.SceneArtifactBend;
import materia.project.SceneArtifactBend.SceneArtifactBendControl;
import materia.project.SceneArtifactBend.SceneArtifactBendOrientation;
import materia.project.SceneArtifactBend.SceneArtifactPressBending;
import materia.project.SceneArtifactBend.SceneArtifactRegrip;
import materia.project.SceneArtifactBend.SceneArtifactSheetGrip;
import materia.project.artifact.SceneArtifactMotionTypes;
import materia.project.artifact.SceneArtifactMissionTypes;
import materia.project.artifact.SceneArtifactProcessTypes;
import materia.project.SceneArtifactSheet;
import materia.project.SceneArtifactSuction;
import materia.project.SceneArtifactSuction.SuctionModels;
import materia.project.artifact.SceneArtifactToolTypes;
import materia.project.artifact.SceneArtifactTypes;
import materia.project.SceneBending;
import materia.project.SceneWireCutting;
import materia.project.SceneWireCutting.SceneWireCuttingCodec;
import materia.project.SurfaceDetailRenderData;
import materia.project.SurfaceDetailRenderData.SurfaceDetailRenderDataValues;
import materia.project.ThreadRenderData;
import materia.project.ThreadRenderData.ThreadRenderDataValues;
import spatialkit.LengthUnit;
import std.bytes.Bytes;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Validation routines for `SceneArtifact` headers, parts, machines, tools, and sensors. */
@:allow(materia.project)
class SceneArtifactValidator {
  static function validateProject(project:SceneArtifactProject, data:SceneArtifactData):Void {
    SceneArtifactCodec.decodeProject(project);
    if (project.dynamicParts.length > 1000 || project.motions.length > 64) throw "Too many project settings";
    var definition = data.assemblyDefinition
      == null ? null : AssemblyDefinitionFlattener.flattenView(data.assemblyDefinition);
    var occurrences = definition
      == null ? [for (part in data.parts) part.id] : [for (item in definition.occurrences) item.id];
    if (project.sources != null) materia.project.SceneSourceMap.SceneSourceMaps.validate(project.sources, data);
    if (project.histories != null) {
      var historyIds = new Map<String, Bool>();
      for (history in project.histories) {
        if (occurrences.indexOf(history.occurrence) < 0
          || historyIds.exists(history.occurrence)) throw "Invalid project history occurrence";
        historyIds.set(history.occurrence, true);
      }
    }
    if (project.navigation != null) {
      var navigationIds = new Map<String, Bool>();
      for (link in project.navigation) {
        if (occurrences.indexOf(link.occurrence) < 0
          || navigationIds.exists(link.occurrence)) throw "Invalid scene navigation occurrence";
        navigationIds.set(link.occurrence, true);
        for (text in [link.label, link.variant, link.target]) materia.project.SceneSourceMap.SceneSourceMaps.text(text);
      }
    }
    var joints = definition == null ? [] : [for (item in definition.joints) item.id];
    var seen = new Map<String, Bool>();
    for (id in project.dynamicParts) {
      if (occurrences.indexOf(id) < 0 || seen.exists(id)) throw "Invalid project dynamic part";
      seen.set(id, true);
    }
    seen = new Map();
    for (motion in project.motions) {
      if (joints.indexOf(motion.joint) < 0 || seen.exists(motion.joint)
        || motion.keys.length < 2 || motion.keys.length > 10000) throw "Invalid project joint motion";
      seen.set(motion.joint, true);
      var previous = -1.0;
      for (key in motion.keys) {
        if (!Math.isFinite(key.time) || !Math.isFinite(key.position) || key.time < 0
          || key.time <= previous || (previous < 0 && key.time != 0)) throw "Invalid project motion key";
        previous = key.time;
      }
      if (motion.loop && Math.abs(motion.keys[0].position - motion.keys[motion.keys.length - 1].position)
        > 1e-9) throw "Project motion loop must return to its starting position";
    }
  }

  static function validateMachineMotion(motion:SceneArtifactMachineMotion, data:SceneArtifactData):Void {
    var source = data.assemblyDefinition;
    if (source == null) throw "Machine motion needs an assembly";
    if (motion.belts == null || motion.belts.length > 128) throw "Machine motion needs a bounded belt list";
    var definition = AssemblyDefinitionFlattener.flattenView(source);
    var occurrences = [for (value in definition.occurrences) value.id];
    var joints = [for (value in definition.joints) value.id];
    var guard = motion.enclosureGuard;
    if (guard != null) {
      if (motion.program != null || motion.digitalProgram != null
        || motion.pressBrake != null || motion.virtualDevice == true || data.machining != null || data.printing != null
        || data.wireCutting != null || data.missions != null)
        throw "Enclosure guard currently requires exclusive hobber/door execution ownership";
      if (joints.indexOf(guard.doorJoint) < 0
        || guard.spindleJoints == null || guard.axisJoints == null || guard.spindleJoints.length == 0
        || guard.axisJoints.length == 0) throw "Enclosure guard needs a door, spindle and axis bindings";
      for (v in [
        guard.stroke,
        guard.setupSpeedLimit,
        guard.timeoutSeconds,
        guard.lockTravelSeconds,
        guard.linearStandstillTolerance,
        guard.rotaryStandstillTolerance,
        guard.standstillConfirmationSeconds
      ]) if (!Math.isFinite(v) || v <= 0) throw "Enclosure guard policy must be finite and positive";
      if (guard.standstillConfirmationSeconds
        >= guard.timeoutSeconds) throw "Standstill confirmation must fit inside the guard timeout";
      var observed = [guard.doorJoint];
      for (id in guard.spindleJoints.concat(guard.axisJoints)) {
        if (joints.indexOf(id) < 0
          || observed.indexOf(id) >= 0) throw "Enclosure guard observations must name distinct existing joints";
        observed.push(id);
      }
      if (motion.hobbing != null) for (id in motion.hobbing.axes) if (observed.indexOf(id) < 0
        || id == guard.doorJoint) throw "Enclosure guard must observe every cutting axis";
      if (guard.closedSensor == guard.openSensor) throw "Enclosure guard needs separate end switches";
      for (id in [guard.closedSensor,
        guard.openSensor]) if (definition.sensors == null || [for (sensor in definition.sensors) if (sensor.id == id
        && sensor.kind == "joint_switch" && sensor.joint == guard.doorJoint) sensor].length
        != 1) throw "Enclosure guard end switches must observe its actual door joint";
    }

    var hobbing = motion.hobbing;
    if (hobbing != null) {
      if (hobbing.scenario != null && (["idle", "cutting", "loading"].indexOf(hobbing.scenario) < 0 || guard == null
        || hobbing.handling == null)) throw "Unified hobbing scenarios require a guard and handling configuration";
      if (motion.program != null || motion.digitalProgram != null
        || motion.pressBrake != null || motion.virtualDevice == true || data.machining != null
        || data.printing != null || data.wireCutting != null
        || data.missions != null) throw "Hobbing requires exclusive machine-program ownership";
      if (hobbing.axes == null || hobbing.axes.length != 6
        || occurrences.indexOf(hobbing.stock) < 0) throw "Hobbing needs six joints and a stock occurrence";
      for (i in 0...6) if (joints.indexOf(hobbing.axes[i]) < 0
        || hobbing.axes.indexOf(hobbing.axes[i]) != i) throw "Invalid hobbing joint bindings";
      for (v in [
        hobbing.module,
        hobbing.width,
        hobbing.outside,
        hobbing.length,
        hobbing.wall,
        hobbing.radialStep,
        hobbing.axialStep,
        hobbing.tolerance,
        hobbing.feed,
        hobbing.cuttingSpeed,
        hobbing.controllerHz
      ]) if (!Math.isFinite(v) || v <= 0) throw "Invalid hobbing dimensions or timing";
      if (hobbing.teeth < 3 || hobbing.starts < 1 || hobbing.gashes < 2
        || hobbing.gashes > 128 || hobbing.teeth > 2000 || hobbing.starts > 16 || hobbing.controllerHz < 1
        || hobbing.controllerHz > 20000 || !Math.isFinite(hobbing.pressureAngle) || hobbing.pressureAngle <= 0
        || hobbing.pressureAngle >= Math.PI / 2) throw "Invalid hobbing gear or controller";
      var circles = Math.ceil((2.25
        * hobbing.module + hobbing.wall) / hobbing.radialStep) * Math.ceil(hobbing.width / hobbing.axialStep);
      if (!Math.isFinite(circles) || circles > 250000 || hobbing.module * hobbing.teeth
        / 2 - 1.25 * hobbing.module - hobbing.wall <= 0) throw "Hobbing stock exceeds the retained allocation budget";
    }
    for (belt in motion.belts) {
      if (occurrences.indexOf(belt.occurrence) < 0
        || joints.indexOf(belt.driverJoint) < 0 || belt.wraps == null || belt.wraps.length < 2
        || belt.wraps.length > 128 || belt.driverWrap < 0 || belt.driverWrap >= belt.wraps.length
        || (belt.driverSign != 1.0 && belt.driverSign != -1.0)) throw "Invalid moving belt attachments";
      for (value in [belt.pitch,
        belt.width, belt.thickness]) if (!Math.isFinite(value) || value <= 0.0) throw "Invalid moving belt dimensions";
      for (wrap in belt.wraps) {
        if (occurrences.indexOf(wrap.occurrence) < 0
          || wrap.connector == null || wrap.connector.length == 0 || !Math.isFinite(wrap.radius)
          || wrap.radius <= 0.0 || (wrap.side != 1 && wrap.side != -1)) throw "Invalid moving belt wrap";
        var occurrence = [for (value in definition.occurrences) if (value.id == wrap.occurrence) value][0];
        var found = false;
        for (component in definition.definitions) if (component.id
          == occurrence.definition) for (connector in component.connectors) if (connector.name
          == wrap.connector) found = true;
        if (!found) throw "Moving belt wrap connector is missing";
      }
    }
    var chains = motion.cableChains;
    if (chains != null) {
      if (chains.length > 128) throw "Too many moving cable chains";
      var seen:Map<String, Bool> = [];
      for (chain in chains) {
        if (occurrences.indexOf(chain.occurrence) < 0 || seen.exists(chain.occurrence)
          || joints.indexOf(chain.axisJoint) < 0) throw "Cable chain needs a distinct occurrence and known joint";
        seen.set(chain.occurrence, true);
        for (v in [chain.bendRadius, chain.innerWidth, chain.innerHeight, chain.wall,
          chain.travel]) if (!finite(v) || v <= 0) throw "Cable chain dimensions must be finite and positive";
        if (chain.bendRadius <= chain.innerHeight / 2 + chain.wall) throw "Cable chain bend is too tight";
        for (end in [chain.fixed, chain.moving]) {
          var found = false;
          if (end == null) throw "Cable chain end is missing";
          for (o in definition.occurrences) if (o.id == end.occurrence) for (c in definition.definitions) if (c.id
            == o.definition) for (k in c.connectors) if (k.name == end.connector) found = true;
          if (!found) throw "Cable chain end connector is missing";
        }
      }
    }
    var contacts = motion.contacts;
    if (contacts != null) {
      if (contacts.length > 1000) throw "Machine contact surface list is too large";
      var seen = new Map<String, Bool>();
      for (contact in contacts) {
        if (occurrences.indexOf(contact.occurrence) < 0
          || seen.exists(contact.occurrence)) throw "Machine contact surfaces need distinct known occurrences";
        seen.set(contact.occurrence, true);
        var surface = contact.surface;
        if (surface == null || surface.friction == null || surface.friction.length != 3
          || surface.filter == null) throw "Machine contact surface needs friction and a filter";
        for (value in surface.friction) if (!finite(value)
          || value < 0) throw "Machine contact friction must be finite and non-negative";
        if (surface.frictionDimensions != 0
          && surface.frictionDimensions != 1 && surface.frictionDimensions != 3 && surface.frictionDimensions != 4
          && surface.frictionDimensions != 6) throw "Machine contact friction dimensions must be 0, 1, 3, 4 or 6";
        for (value in [surface.contactTimeConstant, surface.contactDampingRatio]) if (!finite(value)
          || value < 0) throw "Machine contact compliance must be finite and non-negative";
      }
    }
    var patterns = motion.printedPatterns;
    if (patterns != null) {
      if (patterns.length > 1000) throw "Printed pattern list is too large";
      for (pattern in patterns) {
        if (pattern == null || occurrences.indexOf(pattern.occurrence) < 0)
          throw "A printed pattern needs a known occurrence";
        if (pattern.position == null || pattern.position.length != 3 || pattern.rotation == null
          || pattern.rotation.length != 4) throw "A printed pattern needs a position and a rotation";
        var norm = 0.0;
        for (value in pattern.position) if (!finite(value)) throw "A printed pattern's position must be finite";
        for (value in pattern.rotation) {
          if (!finite(value)) throw "A printed pattern's rotation must be finite";
          norm += value * value;
        }
        if (Math.abs(norm - 1) > 1e-6) throw "A printed pattern's rotation must be a unit quaternion";
        if (!finite(pattern.widthMm) || pattern.widthMm <= 0 || !finite(pattern.heightMm)
          || pattern.heightMm <= 0) throw "A printed pattern needs a positive size";
        var marker = pattern.marker, board = pattern.board;
        if ((marker == null) == (board == null)) throw "A printed pattern is exactly one marker or board";
        if (marker != null && (marker.dictionary < 1 || marker.dictionary > 3
          || marker.id < 0)) throw "A printed marker needs a VisionKit dictionary and an id";
        if (board != null && (board.columns < 3 || board.rows < 3 || board.columns > 100 || board.rows > 100
          || !finite(board.squareMm) || !finite(board.markerMm) || board.markerMm <= 0
          || board.markerMm >= board.squareMm || board.dictionary < 1 || board.dictionary > 3))
          throw "A printed board needs 3 to 100 squares a side, markers smaller than its squares and a dictionary";
      }
    }
    var press = motion.pressBrake;
    if (press != null) {
      if (motion.digitalProgram != null
        || motion.virtualDevice == true) throw "Press controller cannot share timed outputs or a virtual axis device";
      var owned = [press.ramJoint, press.depthAxis, press.gaugeX];
      if (press.gaugeR != null) owned.push(press.gaugeR);
      var seen = new Map<String, Bool>();
      for (id in owned) {
        if (id == null || joints.indexOf(id) < 0
          || seen.exists(id)) throw "Press controller needs distinct known ram and positioning axes";
        for (joint in definition.joints) if (joint.id == id && joint.type != materia.assembly
          .AssemblyDefinition.AssemblyJointType.Prismatic) throw 'Press controller axis "$id" must have linear travel';
        seen.set(id, true);
      }
      if (press.fingerSwitches == null || press.fingerSwitches.length != 2
        || press.fingerSwitches[0] == press.fingerSwitches[1] || press.fingerSwitches.indexOf(press.topSwitch)
        >= 0) throw "Press controller needs distinct top and two finger switches";
      for (id in [press.topSwitch].concat(press.fingerSwitches)) {
        var found = false;
        var sensors = definition.sensors;
        if (sensors != null) for (sensor in sensors) if (sensor.id == id && sensor.kind == "joint_switch") found = true;
        if (!found) throw 'Press controller switch "$id" is missing';
      }
      for (value in [
        press.positionToleranceMm,
        press.requestTimeoutSeconds,
        press.releaseTravelMm,
        press.releaseClosingForceN
      ]) if (!finite(value)
        || value <= 0) throw "Press controller needs positive finite tolerances and unloading limits";
      var extraction = press.extraction;
      if (extraction != null) for (value in [extraction.stationarySpeedMmPerSecond, extraction.stationarySeconds])
        if (!finite(value) || value <= 0) throw "Press extraction needs positive finite standstill limits";
      if (press.steps == null || press.steps.length == 0
        || press.steps.length > 10000) throw "Press controller needs a bounded nonempty program";
      function pressTravel(id:String, millimetres:Float):Void {
        for (joint in definition.joints) if (joint.id == id) {
          var bounds = joint.limits;
          var coordinate = millimetres * 0.001 / data.metresPerUnit;
          if (bounds == null || bounds.lower == null || bounds.upper == null || coordinate < bounds.lower
            || coordinate > bounds.upper) throw 'Press program exceeds bounded travel of axis "$id"';
        }
      }
      var gaugeClearanceRmm = press.gaugeClearanceRmm;
      if (gaugeClearanceRmm != null) {
        var gaugeR = press.gaugeR;
        if (gaugeR == null || !finite(gaugeClearanceRmm))
          throw "Press gauge clearance needs a finite R coordinate";
        pressTravel(gaugeR, gaugeClearanceRmm);
      }
      for (step in press.steps) {
        if (step.station == null || step.station.length == 0)
          throw "Press program step needs an installed station identity";
        if (step.holdAfterDecompression == true && press.extraction == null)
          throw "An extraction hold needs the measured readiness capability";
        for (value in [step.gaugeXmm, step.clampTravelMm, step.depthTravelMm, step.withdrawalMm])
          if (!finite(value) || value < 0) throw "Press program coordinates must be finite and nonnegative";
        if (!finite(step.gaugeRmm) || (step.gaugeRmm < 0 && press.gaugeClearanceRmm == null))
          throw "Below-zero R registration needs a finite coordinate and a derived clearance position";
        if (step.depthTravelMm <= step.clampTravelMm || step.clampTravelMm <= press.positionToleranceMm
          || press.releaseTravelMm >= step.depthTravelMm - step.clampTravelMm
          || step.withdrawalMm <= 0 || (press.gaugeR == null
          && step.gaugeRmm != 0)) throw "Press program needs ordered clamp/depth travel, withdrawal and supported R";
        pressTravel(press.ramJoint, step.clampTravelMm);
        pressTravel(press.ramJoint, step.depthTravelMm);
        pressTravel(press.depthAxis, step.depthTravelMm);
        pressTravel(press.gaugeX, step.gaugeXmm);
        pressTravel(press.gaugeX, step.gaugeXmm + step.withdrawalMm);
        if (press.gaugeR != null) pressTravel(press.gaugeR, step.gaugeRmm);
      }
      var controls = data.controllers;
      if (controls != null && controls.length > 0) {
        var matches = [for (control in controls) if (control.id == press.controllerId) control];
        if (matches.length != 1) throw "Press controller binding is missing";
        for (id in owned) if (matches[0].joints.indexOf(id) < 0) throw 'Press controller does not own joint "$id"';
        for (id in [press.topSwitch].concat(press.fingerSwitches)) if (matches[0].sensors.indexOf(id)
          < 0) throw 'Press controller does not own switch "$id"';
      } else if (press.controllerId != null) throw "Press controller binding names an absent cabinet";
      var bending = press.bending;
      if (bending != null) {
        SceneBending.validatePress(bending, at -> frameExists(definition, at), id -> occurrences.indexOf(id) >= 0);
        for (step in press.steps)
          if ([for (station in bending.stations) if (station.id == step.station) station].length != 1)
            throw 'Press program station "${step.station}" has no unique installed process binding';
      }
    }
    var digital = motion.digitalProgram;
    if (digital != null) {
      if (motion.program != null || motion.virtualDevice == true || data.machining != null
        || data.missions != null) throw "Machine digital program needs exclusive execution ownership";
      if (!finite(digital.durationSec) || digital.durationSec <= 0
        || digital.durationSec * 1e9 > 9007199254740991.0 || digital.events == null || digital.events.length == 0
        || digital.events.length > 10000) throw "Machine digital program needs a bounded duration and output list";
      var previous = 0.0;
      var times = new Map<String, Float>();
      for (event in digital.events) {
        if (!finite(event.timeSec)
          || event.timeSec < previous || event.timeSec >= digital.durationSec || event.channel == null
          || event.channel.length == 0) throw "Machine digital events need ordered times before the end and a channel";
        var last = times.get(event.channel);
        if (last != null && last == event.timeSec) throw "Machine digital output is assigned twice at one time";
        times.set(event.channel, event.timeSec);
        previous = event.timeSec;
      }
    }
    var program = motion.program;
    if (motion.virtualDevice == true && program == null) throw "A virtual machine device needs an axis program";
    if (program != null) {
      if (program.positionTolerance != null && (!Math.isFinite(program.positionTolerance)
        || program.positionTolerance <= 0.0)) throw "Machine program position tolerance must be finite and positive";
      if (program.axes == null || program.axes.length < 1 || program.axes.length > 64 || program.waypoints == null
        || program.waypoints.length < 1 || program.waypoints.length > 10000) throw "Invalid machine axis program";
      var seen = new Map<String, Bool>();
      for (id in program.axes) {
        if (joints.indexOf(id) < 0 || seen.exists(id)) throw "Machine program needs distinct known axes";
        seen.set(id, true);
      }
      for (point in program.waypoints) {
        if (point == null || point.length != program.axes.length) throw "Machine waypoint joint count mismatch";
        for (value in point) if (!Math.isFinite(value)) throw "Machine waypoint must be finite";
      }
    }
  }


  static function validateHeader(data:SceneArtifactData):Void {
    if (data == null || !finite(data.metresPerUnit) || data.metresPerUnit <= 0.0 || data.parts == null
      || data.parts.length == 0 || data.parts.length > 1000) throw "Scene artifact has invalid units or part count";
    if (data.lengthUnit != null && Math.abs(LengthUnit.metresPerUnit(data.lengthUnit) - data.metresPerUnit)
      > 1e-12) throw "Scene artifact length unit and scale disagree";
    var ids = new Map<String, Bool>();
    for (part in data.parts) {
      if (part.id == null || part.id.trim().length == 0
        || ids.exists(part.id)) throw "Scene artifact has a duplicate or empty part ID";
      ids.set(part.id, true);
    }
    if (data.assemblyState != null
      && data.assemblyDefinition == null) throw "Scene artifact assembly state has no definition";
    if (data.presentation != null) {
      if (data.assemblyDefinition == null) throw "Scene artifact presentation has no definition";
      PresentationCodec.validate(data.assemblyDefinition, data.presentation);
    }
    var assemblyDefinition = data.assemblyDefinition;
    if (assemblyDefinition != null) {
      AssemblyDefinitionCodec.validate(assemblyDefinition);
      assemblyDefinition = AssemblyDefinitionFlattener.flattenView(assemblyDefinition);
      for (definition in assemblyDefinition.definitions) if (!ids.exists(definition.id))
        throw 'Assembly component definition "${definition.id}" has no geometry part';
      if (data.assemblyState != null) AssemblyDefinitionCodec.validateState(assemblyDefinition, data.assemblyState);
    }
    if (data.project != null) validateProject(data.project, data);
    if (data.sheets != null) validateSheets(data);
    var missions = data.missions;
    if (data.machining != null && missions != null) for (program in missions) if (data.machining.controllerId == null
      || program.controllerId == null || data.machining.controllerId
      == program.controllerId) throw "Scene artifact CNC job and mission need distinct controller owners";
    if (data.printing != null && (data.machining != null
      || missions != null)) throw "Scene artifact cannot combine a print job with machining or a mission";
    if (data.wireCutting != null) {
      var motion = data.machineMotion;
      if (data.machining != null || data.printing != null || missions != null || data.sheets != null
        || (motion != null && (motion.program != null || motion.digitalProgram != null || motion.pressBrake != null
        || motion.hobbing != null || motion.enclosureGuard != null)))
        throw "Scene artifact wire cutting needs exclusive execution ownership";
      SceneWireCuttingCodec.validate(data.wireCutting, data);
    }
    if (data.printing != null) validatePrinting(data.printing, data);
    if (data.machining != null) validateMachining(data.machining, ids, data.assemblyDefinition);
    if (data.mobileBase != null) validateMobileBase(data.mobileBase, data.assemblyDefinition);
    if (data.robotTools != null) validateRobotTools(data.robotTools, data);
    if (data.robotSensors != null) validateRobotSensors(data.robotSensors, data);
    if (data.machineMotion != null) validateMachineMotion(data.machineMotion, data);
    if (data.controllers != null || data.signals != null) validateCell(data);
    if (missions != null) {
      if (missions.length == 0) throw "Scene artifact missions are empty";
      // Without modelled controllers the scene is one robot with one implicit controller and one program.
      if (data.controllers == null && (missions.length != 1 || missions[0].controllerId
        != null)) throw "Scene artifact without controllers holds one program for its one robot";
      var owners = new Map<String, Bool>();
      for (program in missions) {
        var owner = program.controllerId;
        if (data.controllers != null && (owner == null || owners.exists(owner)))
          throw 'Scene artifact missions need one program per robot controller, not "$owner" again';
        if (owner != null) owners.set(owner, true);
        SceneArtifactMissionValidator.validateMission(program, data);
      }
    }
  }

  static function validateSheets(data:SceneArtifactData):Void {
    var stocks = data.sheets, assembly = data.assemblyDefinition, project = data.project;
    if (stocks == null || stocks.length == 0 || stocks.length > 1000 || assembly == null || project == null)
      throw "Scene sheet stock needs an assembly and dynamic project occurrences";
    var flat = AssemblyDefinitionFlattener.flattenView(assembly), seen = new Map<String, Bool>();
    for (stock in stocks) {
      if (stock.occurrence == null || seen.exists(stock.occurrence)
        || project.dynamicParts.indexOf(stock.occurrence) < 0
        || [for (item in flat.occurrences) if (item.id == stock.occurrence) item].length != 1)
        throw "Scene sheet stock needs one distinct dynamic occurrence";
      seen.set(stock.occurrence, true);
      for (joint in flat.joints) if (joint.parent == stock.occurrence || joint.child == stock.occurrence)
        throw "Scene sheet stock cannot be a joint member";
      if (stock.graph == null || stock.initialAngles == null || !finite(stock.maximumErrorMm)
        || stock.maximumErrorMm <= 0)
        throw "Scene sheet stock needs a graph, actual angles and positive patch resolution";
      materia.sheetmetal.SheetDefinition.SheetDefinitions.validateVersion(stock.graph);
      var bends = new Map<Int, Bool>();
      for (entry in stock.initialAngles) {
        if (bends.exists(entry.bend) || !finite(entry.angle) || Math.abs(entry.angle) > Math.PI
          || [for (bend in stock.graph.bends) if (bend.id == entry.bend) bend].length != 1)
          throw "Scene sheet stock has a duplicate, unknown or invalid actual bend angle";
        bends.set(entry.bend, true);
      }
    }
  }

  static function validateCell(data:SceneArtifactData):Void {
    var controllers = data.controllers;
    if (controllers == null || controllers.length == 0 || controllers.length > 32
      || data.assemblyDefinition == null) throw "Scene artifact cell needs controllers and an assembly";
    var flat = AssemblyDefinitionFlattener.flatten(data.assemblyDefinition);
    var validJoints = new Map<String, Bool>();
    for (joint in flat.joints) if ('${joint.role}' == "tree"
      && '${joint.type}' != "fixed") validJoints.set(joint.id,
      true);
    var validSensors = new Map<String, Bool>();
    if (flat.sensors != null) for (sensor in flat.sensors) validSensors.set(sensor.id, true);
    var owners = new Map<String, String>();
    var sensorOwners = new Map<String, String>();
    var cabinetIds = new Map<String, Bool>();
    var outputs = new Map<String, Array<String>>();
    for (cabinet in controllers) {
      if (cabinet == null || cabinet.id == null || cabinet.id.length == 0
        || cabinetIds.exists(cabinet.id) || (cabinet.kind != Robot && cabinet.kind != Cnc
        && cabinet.kind != PressBrake) || cabinet.joints == null || cabinet.sensors == null
        || cabinet.channels == null || cabinet.analogChannels == null)
        throw "Scene artifact cell has an invalid controller";
      for (channel in cabinet.analogChannels) if (cabinet.channels.indexOf(channel) < 0)
        throw 'Scene artifact controller "${cabinet.id}" has analog channel "$channel" outside its channels';
      cabinetIds.set(cabinet.id, true);
      var channelIds = new Map<String, Bool>();
      for (channel in cabinet.channels) {
        if (channel == null || channel.length == 0 || channelIds.exists(channel))
          throw 'Scene artifact controller "${cabinet.id}" has a duplicate or empty channel';
        channelIds.set(channel, true);
      }
      outputs.set(cabinet.id, cabinet.channels);
      for (joint in cabinet.joints) {
        if (!validJoints.exists(joint)
          || owners.exists(joint)) throw 'Scene artifact cell joint "$joint" has no unique owner';
        owners.set(joint, cabinet.id);
      }
      for (sensor in cabinet.sensors) {
        if (!validSensors.exists(sensor)
          || sensorOwners.exists(sensor)) throw 'Scene artifact cell sensor "$sensor" has no unique owner';
        sensorOwners.set(sensor, cabinet.id);
      }
    }
    for (joint in validJoints.keys()) if (!owners.exists(joint))
      throw 'Scene artifact cell joint "$joint" has no controller';
    if (flat.couplings != null) for (coupling in flat.couplings) if (owners.get(coupling.source)
      != owners.get(coupling.target)) throw 'Scene artifact coupling "${coupling.id}" crosses controllers';
    if (flat.sensors != null) for (sensor in flat.sensors) {
      var owner = sensorOwners.get(sensor.id);
      if (owner == null) throw 'Scene artifact cell sensor "${sensor.id}" has no controller';
      if (sensor.joint != null && owners.exists(sensor.joint) && owners.get(sensor.joint)
        != owner)
        throw 'Scene artifact sensor "${sensor.id}" is wired to "$owner" but observes joint "${sensor.joint}" owned by "${owners.get(sensor.joint)}"';
    }
    if (flat.actuators != null) for (actuator in flat.actuators) {
      var cabinet = owners.get(actuator.joint), channels = cabinet == null ? null : outputs.get(cabinet);
      function requireChannel(channel:String):Void {
        var available = channels;
        if (available == null || available.indexOf(channel)
          < 0) throw 'Scene artifact actuator "${actuator.id}" has no output "$channel" on its joint owner';
      }
      var cylinder = actuator.cylinder;
      if (cylinder != null) {
        requireChannel(cylinder.channelA);
        if (cylinder.channelB != null) requireChannel(cylinder.channelB);
      }
      var speed = actuator.processVelocity;
      if (speed != null) {
        requireChannel(speed.speedChannel);
        requireChannel(speed.directionChannel);
      }
      var brake = actuator.brake;
      if (brake != null) requireChannel(brake.releaseChannel);
    }
    var signalIds = new Map<String, Bool>(), destinations = new Map<String, Bool>();
    if (data.signals != null) for (signal in data.signals) {
      if (signal == null || signal.name == null || signal.name.length == 0 || signal.from == null
        || signal.to == null || !cabinetIds.exists(signal.from.controller) || !cabinetIds.exists(signal.to.controller)
        || signal.from.port == null || signal.from.port.length == 0 || signal.to.port == null
        || signal.to.port.length == 0 || signalIds.exists(signal.name) || destinations.exists(signal.to.controller
        + "/" + signal.to.port)) throw "Scene artifact cell has an invalid signal";
      signalIds.set(signal.name, true);
      destinations.set(signal.to.controller + "/" + signal.to.port, true);
      var sourceChannels = outputs.get(signal.from.controller);
      if (sourceChannels == null || sourceChannels.indexOf(signal.name)
        < 0) throw 'Scene artifact signal "${signal.name}" has no source output channel';
      var source = [for (c in controllers) if (c.id == signal.from.controller) c][0];
      if ((source.analogChannels.indexOf(signal.name) >= 0) != signal.analog)
        throw 'Scene artifact signal "${signal.name}" and its source terminal disagree on analog';
    }
    if (data.machining != null
      && (data.machining.controllerId == null || [for (c in controllers) if (c.id == data.machining.controllerId
      && c.kind == Cnc) c].length != 1)) throw "Scene artifact machining job needs its CNC controller";
    var machining = data.machining;
    if (machining != null) for (axis in machining.axes) if (owners.get(axis)
      != machining.controllerId) throw 'Scene artifact CNC axis "$axis" belongs to a different controller';
    var motion = data.machineMotion;
    if (motion != null && motion.pressBrake != null) {
      var press = motion.pressBrake;
      if (press.controllerId == null
        || [for (c in controllers) if (c.id == press.controllerId && c.kind == PressBrake) c].length != 1)
        throw 'Scene artifact press program controller "${press.controllerId}" must name its press-brake cabinet';
    }
    if (motion != null && motion.program != null) {
      var axes = motion.program.axes;
      if (axes.length == 0 || !owners.exists(axes[0])) throw "Scene artifact axis program has no controller";
      for (axis in axes) if (owners.get(axis)
        != owners.get(axes[0])) throw 'Scene artifact axis program crosses controllers at "$axis"';
    }
    var printing = data.printing;
    if (printing != null) for (axis in printing.axes) if (owners.get(axis) != owners.get(printing.extruder))
      throw 'Scene artifact print axis "$axis" and the extruder belong to different controllers';
    if (data.missions != null) for (program in data.missions) if (program.controllerId == null
      || [for (c in controllers) if (c.id == program.controllerId
      && c.kind == Robot) c].length != 1) throw "Scene artifact mission needs its robot controller";
  }


  public static function toolController(data:SceneArtifactData, tool:SceneArtifactRobotTool):Null<String> {
    var controllers = data.controllers, definition = data.assemblyDefinition;
    if (controllers == null || definition == null || tool == null || tool.contact == null) return null;
    var flat = AssemblyDefinitionFlattener.flattenView(cast definition);
    var start = tool.contact.occurrence;
    if (data.missions != null) for (program in data.missions) {
      // A changeable tool rides the changer master on the arm, not a joint of its own.
      var changer = program.toolChanger;
      if (changer != null) for (candidate in changer.tools) if (candidate.channel == tool.channel
        && (candidate.occurrence == tool.contact.occurrence
        || tool.contact.occurrence.startsWith(candidate.occurrence + "/"))) start = changer.master.occurrence;
    }
    var current = start, visited = new Map<String, Bool>();
    while (current != null && !visited.exists(current)) {
      visited.set(current, true);
      var incoming = [for (joint in flat.joints) if (joint.child == current) joint];
      if (incoming.length == 0) return null;
      for (controller in controllers) if (controller.kind == Robot
        && controller.joints.indexOf(incoming[0].id) >= 0) return controller.id;
      current = incoming[0].parent;
    }
    return null;
  }

  /** Records each tool's carrying controller (`toolController`) in a scene with modelled controllers. */
  public static function assignToolControllers(data:SceneArtifactData):Void {
    if (data.controllers == null || data.robotTools == null) return;
    for (tool in data.robotTools) {
      var owner = toolController(data, tool);
      if (owner == null) throw 'Robot tool "${tool.contact.occurrence}" is carried by no robot controller';
      tool.controller = owner;
    }
  }

  static function pneumaticDoubleSolenoid(cylinder:Null<materia.assembly.AssemblyDefinition.AssemblyCylinderDrive>):Bool {
    if (cylinder == null || cylinder.channelB == null) return false;
    return switch cylinder.control {
      case Pneumatic(_, _, _): true;
      case Hydraulic(_, _, _, _): false;
    };
  }

  static function validateRobotTools(tools:Array<SceneArtifactRobotTool>, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact robot tool $detail';
    var definition = data.assemblyDefinition;
    if (definition == null) fail("needs the robot's assembly definition");
    var flat = AssemblyDefinitionFlattener.flattenView(cast definition);
    var channels = new Map<String, Bool>();
    var torches = new Map<String, Int>(), drivers = new Map<String, Int>();
    function count(counts:Map<String, Int>, owner:String):Int {
      var next = (counts.exists(owner) ? counts.get(owner) : 0) + 1;
      counts.set(owner, next);
      return next;
    }
    for (tool in tools) {
      if (tool == null || (tool.kind != "suction" && tool.kind != "gripper" && tool.kind != "torch"
        && tool.kind != "screwdriver")) fail('kind "${tool == null ? null : tool.kind}" is unknown');
      var contact = tool.contact;
      var occurrence = contact == null ? [] : [for (item in flat.occurrences) if (item.id == contact.occurrence) item];
      if (occurrence.length != 1) fail("touches with no occurrence of the assembly");
      var found = false;
      for (component in flat.definitions) if (component.id
        == occurrence[0].definition) for (connector in component.connectors) if (connector.name
        == contact.connector) found = true;
      if (!found) fail('has no contact connector "${contact.connector}" on "${contact.occurrence}"');
      if (tool.members == null || tool.members.length == 0 || tool.members.indexOf(contact.occurrence)
        < 0) fail("needs its exact CAD tool members, including the contact occurrence");
      var memberIds = new Map<String, Bool>();
      for (member in tool.members) {
        if (memberIds.exists(member) || [for (item in flat.occurrences) if (item.id
          == member) item].length != 1) fail('has an invalid or repeated CAD tool member "$member"');
        memberIds.set(member, true);
      }
      if (tool.channel == null
        || tool.channel.length == 0 || channels.exists(tool.channel)) fail("needs a channel of its own");
      channels.set(tool.channel, true);
      // The tool belongs to the robot controller whose arm carries it: a joint that controller drives lies on
      // the tool's path to the assembly root.
      if (data.controllers == null) {
        if (tool.controller
          != null) fail('"${contact.occurrence}" names controller "${tool.controller}" in a scene without controllers');
      } else {
        var owners = [for (candidate in data.controllers) if (candidate.id == tool.controller) candidate];
        if (owners.length != 1
          || owners[0].kind != Robot) fail('"${contact.occurrence}" names no robot controller "${tool.controller}"');
        if (toolController(data, tool) != tool.controller)
          fail('"${contact.occurrence}" is not carried by an arm of controller "${tool.controller}"');
      }
      if (tool.sensor != null && tool.sensor.length == 0) fail("has an empty sensor name");
      if (tool.kind != "screwdriver" && tool.screwdriver != null) fail("has screwdriver data on another tool kind");
      if (tool.kind == "screwdriver") {
        function driverProblem(detail:String):Void fail('"${contact.occurrence}" $detail');
        if (count(drivers,
          tool.controller == null ? "" : tool.controller) > 1 || tool.torch != null || tool.gripper != null
          || tool.sensor == null) driverProblem("needs one screwdriver, a sensor and no other process description");
        var driver = tool.screwdriver;
        if (driver == null) {
          driverProblem("has no screwdriver description");
          return;
        }
        if (driver.bitMember == null || !memberIds.exists(driver.bitMember))
          driverProblem('needs its exact screwdriver bit member, "${driver.bitMember}"');
        var bitMounts = [for (joint in flat.joints) if (joint.type == "fixed"
          && ((joint.parent == contact.occurrence && joint.child == driver.bitMember)
          || (joint.child == contact.occurrence && joint.parent == driver.bitMember))) joint];
        if (bitMounts.length
          != 1) driverProblem('needs its bit member "${driver.bitMember}" fixed directly to the spindle');
        if (driver.bit == null || ["hex-socket", "hexalobular", "cross", "hex-head", "slot"].indexOf(driver.bit.kind)
          < 0 || driver.bit.size == null || driver.bit.size.length == 0) driverProblem("has an invalid bit drive");
        if (driver.bit.kind != "hexalobular") {
          var size = Float.parse(driver.bit.size.trim()).unwrapOr(Float.NaN);
          if (!finite(size) || '$size' != driver.bit.size || (driver.bit.kind == "cross" ? size < 0
            || size != Math.floor(size) : size <= 0)) driverProblem("has an invalid numeric bit size");
        }
        for (value in [driver.maxTorque, driver.maxSpeed, driver.strokeMm, driver.springRate]) if (!finite(value)
          || value <= 0) driverProblem("needs finite positive capacity, stroke and spring rate");
        for (name in [driver.directionChannel, driver.programChannel, driver.vacuumChannel]) {
          if (name == null
            || name.length == 0 || channels.exists(name)) driverProblem("needs distinct driver channels");
          channels.set(name, true);
        }
        var feed = [for (joint in flat.joints) if (joint.id == driver.feedJoint && joint.type == "prismatic") joint];
        var spindle = [for (joint in flat.joints) if (joint.id == driver.spindleJoint
          && joint.type == "continuous") joint];
        if (feed.length != 1 || spindle.length != 1 || spindle[0].child != contact.occurrence || spindle[0].parent
          != feed[0].child) driverProblem("needs its real feed and spindle joints on the contact chain");
        var limits = feed[0].limits;
        var millimetresPerUnit = LengthUnit.metresPerUnit(flat.lengthUnit == null ? "mm" : flat.lengthUnit) * 1000;
        if (limits == null || limits.lower == null || limits.upper == null
          || Math.abs(((cast limits.upper:Float) - (cast limits.lower:Float)) * millimetresPerUnit - driver.strokeMm)
          > 1e-6) driverProblem("feed limits disagree with its stated stroke");
        var rotation = spindle[0].limits;
        if (rotation == null || rotation.velocity == null || rotation.effort == null
          || Math.abs((cast rotation.velocity:Float) - driver.maxSpeed) > 1e-6 || Math.abs((cast rotation.effort:Float)
          - driver.maxTorque) > 1e-6) driverProblem("spindle limits disagree with its stated capacity");
        if (limits.effort == null || Math.abs((cast limits.effort:Float) - driver.springRate * driver.strokeMm)
          > 1e-6) driverProblem("feed effort disagrees with its spring at full stroke");
        var encoders = flat.encoders == null ? [] : flat.encoders;
        if ([for (encoder in encoders) if (encoder.id == driver.strokeEncoder
          && encoder.joint == driver.feedJoint) encoder].length != 1) driverProblem("needs its feed stroke encoder");
        continue;
      }
      if (tool.kind == "suction") {
        if (tool.torch != null || tool.gripper != null) fail("is a suction tool with another tool description");
        SuctionModels.validate(tool.suction);
        var cups = tool.suctionContacts;
        if (cups == null || cups.length == 0) fail("needs its actual suction cup contacts");
        else {
          var cupIds = new Map<String, Bool>();
          for (cup in cups) {
            if (cup == null || !memberIds.exists(cup.occurrence)) fail("has a cup outside its mounted tool");
            else {
              var key = cup.occurrence + "/" + cup.connector;
              if (cupIds.exists(key)) fail("repeats a suction cup contact");
              cupIds.set(key, true);
              var cupOccurrence = [for (item in flat.occurrences) if (item.id == cup.occurrence) item];
              var connected = false;
              for (component in flat.definitions) if (component.id
                == cupOccurrence[0].definition) for (connector in component.connectors) if (connector.name
                == cup.connector) connected = true;
              if (!connected) fail("has a cup without its CAD contact connector");
            }
          }
        }
        continue;
      }
      if (tool.suction != null || tool.suctionContacts != null) fail("has suction assumptions on another tool kind");
      if (tool.kind == "gripper") {
        if (tool.torch != null) fail("is a gripper with a torch description");
        if (tool.sensor == null) fail("has no jaw-state sensor");
        var gripper = tool.gripper;
        if (gripper == null) {
          fail("is a gripper with no jaw description");
          return;
        }
        if (!finite(gripper.minimumPartWidthMm) || !finite(gripper.nominalPartWidthMm)
          || !finite(gripper.maximumPartWidthMm) || !finite(gripper.fingerLengthMm)
          || !finite(gripper.fingerPadFrictionCoefficient) || !(gripper.fingerPadFrictionCoefficient > 0)
          || !finite(gripper.fingerPadTorsionalFrictionMm) || !(gripper.fingerPadTorsionalFrictionMm > 0)
          || !(gripper.minimumPartWidthMm > 0) || gripper.minimumPartWidthMm > gripper.nominalPartWidthMm
          || gripper.nominalPartWidthMm > gripper.maximumPartWidthMm
          || !(gripper.fingerLengthMm > 0)) fail("has invalid jaw width or finger reach data");
        if (gripper.padMembers == null || gripper.padMembers.length == 0 || gripper.envelopeMembers == null
          || gripper.envelopeMembers.length == 0) fail("needs named CAD pads and its gripper envelope");
        for (member in gripper.envelopeMembers) if (!memberIds.exists(member))
          fail('gripper envelope member "$member" is outside its mounted tool');
        for (member in gripper.padMembers) if (gripper.envelopeMembers.indexOf(member)
          < 0) fail('gripper pad "$member" is outside its envelope');
        var sensors = flat.sensors == null ? [] : flat.sensors;
        var foundSwitch = [for (sensor in sensors) if (sensor.id == tool.sensor
          && sensor.kind == "joint_switch") sensor];
        if (foundSwitch.length != 1) fail('has no physical joint switch "${tool.sensor}"');
        var actuators = flat.actuators == null ? [] : flat.actuators;
        var cylinders = [for (actuator in actuators) if (actuator.joint == foundSwitch[0].joint
          && pneumaticDoubleSolenoid(actuator.cylinder)) actuator];
        if (cylinders.length
          != 1) fail('has no unique double-solenoid cylinder on jaw switch joint "${foundSwitch[0].joint}"');
        continue;
      }
      // A torch is worked on three channels and reports on one sensor; the weld circuit closes through its work.
      var welder = tool.torch;
      if (welder == null) {
        fail("is a torch with no welder description");
        return;
      }
      if (tool.sensor == null) fail("is a torch with no weld sensor");
      if (count(torches,
        tool.controller == null ? "" : tool.controller) > 1) fail("is a second torch: the robot welds with one");
      for (name in [welder.wireSpeedChannel, welder.voltageChannel]) {
        if (name == null
          || name.length == 0 || channels.exists(name)) fail("needs wire speed and voltage channels of its own");
        channels.set(name, true);
      }
      if (welder.groundedWork == null || welder.groundedWork.length
        == 0) fail("is a torch with no grounded work: the arc has nothing to return through");
      var grounded = new Map<String, Bool>();
      for (id in welder.groundedWork) {
        if (grounded.exists(id) || [for (item in flat.occurrences) if (item.id == id) item].length
          != 1) fail('names grounded work "$id", which is not a distinct occurrence of the assembly');
        grounded.set(id, true);
      }
      if (!(finite(welder.maxCurrentA)
        && welder.maxCurrentA > 0 && welder.maxCurrentA <= 2000)) fail("needs a supply rating between 0 and 2000 A");
      if (!(finite(welder.efficiency)
        && welder.efficiency > 0 && welder.efficiency <= 1)) fail("needs a supply efficiency in (0, 1]");
      if (!(finite(welder.wireDiameterMm)
        && welder.wireDiameterMm >= 0.5 && welder.wireDiameterMm <= 4.0)) fail("needs a wire between 0.5 and 4 mm");
      if (!(finite(welder.stickoutMm)
        && welder.stickoutMm > 0 && welder.stickoutMm <= 50)) fail("needs a stickout between 0 and 50 mm");
      if (!(finite(welder.maxWireSpeedMPerMin) && welder.maxWireSpeedMPerMin >= 1
        && welder.maxWireSpeedMPerMin <= 60)) fail("needs a top wire speed between 1 and 60 m/min");
      if (!(finite(welder.depositionEfficiency) && welder.depositionEfficiency > 0.3
        && welder.depositionEfficiency <= 1)) fail("needs a deposition efficiency between 0.3 and 1");
    }
  }

  static function validateRobotSensors(sensors:Array<SceneArtifactRobotSensor>, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact robot sensor $detail';
    var definition = data.assemblyDefinition;
    if (definition == null) fail("needs the robot's assembly definition");
    var flat = AssemblyDefinitionFlattener.flattenView(cast definition);
    var ids = new Map<String, Bool>();
    for (sensor in sensors) {
      if (sensor == null || (sensor.kind != "lidar" && sensor.kind != "camera" && sensor.kind != "laser"
        && sensor.kind != "tool_contact" && sensor.kind != "force_torque"))
        fail('kind "${sensor == null ? null : sensor.kind}" is unknown');
      if (sensor.id == null || sensor.id.length == 0 || ids.exists(sensor.id)) fail("needs an id of its own");
      ids.set(sensor.id, true);
      var mount = sensor.mount;
      var occurrence = mount == null ? [] : [for (item in flat.occurrences) if (item.id == mount.occurrence) item];
      if (occurrence.length != 1) fail('"${sensor.id}" is mounted on no occurrence of the assembly');
      var found = false;
      for (component in flat.definitions) if (component.id
        == occurrence[0].definition) for (connector in component.connectors) if (connector.name
        == mount.connector) found = true;
      if (!found) fail('"${sensor.id}" has no mount connector "${mount.connector}" on "${mount.occurrence}"');
      if (sensor.kind == "lidar" || sensor.kind == "camera" || sensor.kind == "laser") {
        var rate = sensor.updateRate;
        if (rate == null || !finite(rate) || rate <= 0) fail('"${sensor.id}" needs a positive rate');
      }
      var lidar = sensor.lidar, camera = sensor.camera, laser = sensor.laser;
      if ((sensor.kind == "lidar") != (lidar != null) || (sensor.kind == "camera") != (camera != null)
        || (sensor.kind == "laser") != (laser != null))
        fail('"${sensor.id}" needs exactly the model of its kind');
      if (lidar != null) {
        if (lidar.rayCount < 2 || lidar.rayCount > 360) fail('"${sensor.id}" needs 2 to 360 rays');
        if (!finite(lidar.maxRange) || lidar.maxRange <= 0) fail('"${sensor.id}" needs a positive range');
      }
      if (camera != null) {
        if (camera.width < 1 || camera.height < 1 || camera.width > 8192
          || camera.height > 8192) fail('"${sensor.id}" needs an image of 1 to 8192 pixels a side');
        if (!finite(camera.fx) || camera.fx <= 0 || !finite(camera.fy) || camera.fy <= 0
          || !finite(camera.cx) || !finite(camera.cy))
          fail('"${sensor.id}" needs finite intrinsics with positive focal lengths');
        if (!finite(camera.nearPlane) || camera.nearPlane <= 0 || !finite(camera.farPlane)
          || camera.farPlane <= camera.nearPlane)
          fail('"${sensor.id}" needs a positive near plane before its far plane');
        for (value in [
          camera.imageNoise,
          camera.depthNoiseConstant,
          camera.depthNoiseQuadratic,
          camera.depthQuantization
        ]) if (!finite(value) || value < 0) fail('"${sensor.id}" needs finite, non-negative noise');
      }
      if (laser != null) {
        if (laser.width < 2 || laser.height < 2 || laser.width > (536870911 / laser.height).toInt()
          || !finite(laser.fovY) || laser.fovY <= 0 || laser.fovY >= Math.PI
          || !finite(laser.nearMeters) || laser.nearMeters <= 0 || !finite(laser.farMeters)
          || laser.farMeters <= laser.nearMeters || !finite(laser.sheetOffsetMeters)
          || !finite(laser.maxSurfaceStepMeters) || laser.maxSurfaceStepMeters <= 0
          || !finite(laser.deliveryLatencySeconds) || laser.deliveryLatencySeconds < 0)
          fail("laser calibration has invalid dimensions, projection or timing");
        function unit(value:Null<Array<Float>>):Bool {
          if (value == null || value.length != 3) return false;
          var squared = 0.0;
          for (item in value) {
            if (!finite(item)) return false;
            squared += item * item;
          }
          return Math.abs(squared - 1) <= 1e-6;
        }
        if (!unit(laser.sheetNormal) || !unit(laser.transverseAxis)) fail("laser sheet axes must be unit vectors");
        var dot = 0.0;
        for (index in 0...3) dot += laser.sheetNormal[index] * laser.transverseAxis[index];
        if (Math.abs(dot) > 1e-6) fail("laser transverse axis must lie in its sheet");
      }
      if (sensor.kind != "lidar" && sensor.kind != "camera" && sensor.kind != "laser" && sensor.updateRate != null)
        fail('"${sensor.id}" contact or force/torque source cannot carry scan settings');
    }
  }

  /** Robot sensors from their JSON section, typed field by field. */

  static function validatePrinting(job:SceneArtifactPrinting, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact print job $detail';
    if (data.assemblyDefinition == null) fail("needs the printer's assembly definition");
    var definition = AssemblyDefinitionFlattener.flattenView(cast data.assemblyDefinition);
    var joints = new Map<String, String>();
    for (joint in definition.joints) joints.set(joint.id, '${joint.type}');
    var occurrences = [for (item in definition.occurrences) item.id];
    if (job.source == null || job.source.length == 0) fail("has no program");
    if (job.axes == null || job.axes.length != 3) fail("needs three axes");
    for (index in 0...3) {
      var axis = job.axes[index];
      if (!joints.exists(axis) || joints.get(axis) != "prismatic"
        || job.axes.indexOf(axis) != index) fail('axis "$axis" is not a distinct prismatic joint');
    }
    if (!joints.exists(job.extruder)
      || job.axes.indexOf(job.extruder) >= 0) fail('extruder "${job.extruder}" is not a joint of its own');
    for (value in [job.filamentDiameter,
      job.gearRadius, job.maxFlow, job.rampLength, job.pressureAdvanceWindow]) if (!finite(value)
      || value <= 0.0) fail("has a filament, gear, flow, ramp or window size that is not positive");
    if (!finite(job.pressureAdvance)
      || job.pressureAdvance < 0.0 || job.pressureAdvance > 1.0) fail("has a pressure advance outside 0 to 1 s");
    if (!finite(job.meltLag) || job.meltLag < 0.0 || job.meltLag > 1.0) fail("has a melt lag outside 0 to 1 s");
    if (!finite(job.minExtrusionTemperature)
      || job.minExtrusionTemperature < 0.0) fail("has a minimum extrusion temperature below 0");
    if (job.controller == null || job.controller.stepTickHz <= 0) fail("needs a controller step rate");
    if (job.deposit != null && occurrences.indexOf(job.deposit)
      < 0) fail('shows what is printed on "${job.deposit}", which is no occurrence');
    var shaped = new Map<String, Bool>();
    if (job.shaping != null) for (shaper in job.shaping) {
      if (job.axes.indexOf(shaper.axis) < 0 || shaped.exists(shaper.axis))
        fail('shapes axis "${shaper.axis}", which is not one of its axes or is shaped twice');
      shaped.set(shaper.axis, true);
      if (["zv", "mzv", "ei"].indexOf(shaper.kind) < 0) fail('has an input shaper of unknown kind "${shaper.kind}"');
      if (!finite(shaper.frequency) || shaper.frequency < 1.0
        || shaper.frequency > 1000.0) fail("has an input shaper frequency outside 1 to 1000 Hz");
      if (!finite(shaper.damping)
        || shaper.damping < 0.0 || shaper.damping > 0.9) fail("has an input shaper damping outside 0 to 0.9");
    }
    if (job.heaters == null || job.heaters.length == 0 || job.heaters.length > 2) fail("needs one or two heaters");
    var slots = new Map<Int, Bool>(), channels = new Map<String, Bool>();
    for (heater in job.heaters) {
      if (heater.slot < 0 || heater.slot > 7
        || slots.exists(heater.slot)) fail('heater "${heater.name}" has a bad or repeated sensor slot');
      slots.set(heater.slot, true);
      if (occurrences.indexOf(heater.mount) < 0) fail('heater "${heater.name}" is mounted on no occurrence');
      for (channel in [heater.target, heater.fan]) if (channel != null) {
        if (channel.length == 0 || channels.exists(channel)) fail('channel "$channel" is empty or repeated');
        channels.set(channel, true);
      }
      for (value in [
        heater.r0Ohm,
        heater.t0Celsius,
        heater.beta,
        heater.pullupOhm,
        heater.vRef,
        heater.kp,
        heater.ki,
        heater.kd,
        heater.maxDuty,
        heater.maxTemperature,
        heater.bandCelsius,
        heater.pidRangeCelsius,
        heater.gainWindowSeconds,
        heater.gainMinCelsius,
        heater.hysteresisCelsius,
        heater.hysteresisWindowSeconds,
        heater.heatCapacity,
        heater.power,
        heater.loss,
        heater.fanLoss,
        heater.ambient
      ]) if (!finite(value)) fail('heater "${heater.name}" has a value that is not a number');
      // The board's own rules (`HeaterConfig::valid`, `Plant::valid`), so a job the device would refuse is refused when it is read.
      for (value in [
        heater.r0Ohm,
        heater.beta,
        heater.pullupOhm,
        heater.vRef,
        heater.maxDuty,
        heater.bandCelsius,
        heater.pidRangeCelsius,
        heater.gainMinCelsius,
        heater.hysteresisCelsius,
        heater.maxTemperature,
        heater.gainWindowSeconds,
        heater.hysteresisWindowSeconds,
        heater.heatCapacity,
        heater.power,
        heater.loss
      ]) if (!(value
        > 0.0)) fail('heater "${heater.name}" needs its thermistor, limits, windows and plant to be positive');
      if (heater.kp < 0.0 || heater.ki < 0.0
        || heater.kd < 0.0 || heater.fanLoss < 0.0) fail('heater "${heater.name}" has a negative gain or fan loss');
      if (heater.maxDuty > 1.0) fail('heater "${heater.name}" has a duty limit above 1');
      if (!(heater.t0Celsius > -273.0)) fail('heater "${heater.name}" has a reference temperature below absolute zero');
      if (!(heater.ambient > -50.0
        && heater.ambient < 60.0)) fail('heater "${heater.name}" has a room temperature outside -50 to 60 C');
      if (job.minExtrusionTemperature >= heater.maxTemperature && heater.feedsExtruder)
        fail('heater "${heater.name}" cannot reach the minimum extrusion temperature of its material');
    }
  }

  /** Robot tools from their JSON section, typed field by field. */

  static function finiteFloorPose(pose:Null<SceneArtifactFloorPose>):Bool return pose != null
    && finite(pose.x) && finite(pose.y) && finite(pose.yaw);

  /** `project` with each part history's document read as the JSON value it holds, so its canonical form is taken too. */

  static function frameExists(definition:Null<AssemblyDefinition>, place:Null<SceneArtifactPlace>):Bool {
    if (place == null || definition == null) return false;
    var occurrence = [for (item in definition.occurrences) if (item.id == place.occurrence) item];
    if (occurrence.length != 1) return false;
    for (component in definition.definitions) if (component.id
      == occurrence[0].definition) for (connector in component.connectors) if (connector.name
      == place.connector) return true;
    return false;
  }


  static function validatePowerUpSideOffsets(offsets:Null<Array<SceneArtifactPowerUpSideOffset>>,
      definition:Null<AssemblyDefinition>):Void {
    if (offsets == null) return;
    if (definition == null || offsets.length > 512) throw "Power-up sides require a bounded machine layout";
    var flat = AssemblyDefinitionFlattener.flattenView(definition), seen = new Map<String, Bool>();
    for (entry in offsets) {
      if (entry == null || entry.homeSwitch == null || !finite(entry.offset)) throw "Invalid power-up side offset";
      var drive:Null<String> = null;
      if (flat.switches != null) for (contact in flat.switches) if (contact.id == entry.homeSwitch
        && contact.role == "home" && contact.driveJoint != contact.joint) {
        for (joint in flat.joints) if (joint.id == contact.joint
          && '${joint.type}' == "prismatic") drive = contact.driveJoint;
      }
      if (drive == null || seen.exists(drive)) throw "Power-up sides require distinct home motor drives";
      seen.set(drive, true);
    }
  }

  static function validatePowerUpOffsets(offsets:Null<Array<SceneArtifactPowerUpOffset>>,
      definition:Null<AssemblyDefinition>):Void {
    if (offsets == null) return;
    if (definition == null || offsets.length > 512) throw "Power-up offsets require a bounded machine layout";
    var flat = AssemblyDefinitionFlattener.flattenView(definition), seen = new Map<String, Bool>();
    for (entry in offsets) {
      if (entry == null || entry.joint == null || seen.exists(entry.joint)
        || !finite(entry.offset)) throw "Power-up offsets require distinct joints and finite SI displacements";
      seen.set(entry.joint, true);
      var found = false, home = false;
      for (joint in flat.joints) if (joint.id == entry.joint && '${joint.type}' == "prismatic") found = true;
      if (flat.switches != null) for (contact in flat.switches) if (contact.joint == entry.joint
        && contact.role == "home") home = true;
      if (!found || !home) throw 'Power-up joint "${entry.joint}" requires a prismatic home axis';
    }
  }


  static function validateMobileBase(base:SceneArtifactMobileBase, definition:Null<AssemblyDefinition>):Void {
    function fail(detail:String):Void throw 'Scene artifact mobile base $detail';
    if (definition == null) {
      fail("needs the robot's assembly definition");
      return;
    }
    var flat = AssemblyDefinitionFlattener.flattenView(definition);
    var prefix = base.robot == null ? "" : base.robot + "/";
    if (base.robot != null && [for (item in flat.occurrences) if (item.id.startsWith(prefix)) item].length == 0)
      fail('robot "${base.robot}" has no occurrences');
    for (wheel in [base.leftWheel, base.rightWheel]) {
      var joint = [for (joint in flat.joints) if (joint.id == wheel) joint];
      if (joint.length != 1) fail('wheel "$wheel" is not a joint');
      var type = '${joint[0].type}';
      if (type != "continuous" && type != "revolute") fail('wheel "$wheel" is a $type joint, not a rotary one');
      if (!joint[0].child.startsWith(prefix)) fail('wheel "$wheel" is not part of the robot');
    }
    if (base.origin != null && !finiteFloorPose(base.origin)) fail("needs a finite origin");
    if (base.leftWheel == base.rightWheel) fail("needs two different wheels");
    for (value in [
      base.wheelRadius,
      base.trackWidth,
      base.maxLinearSpeed,
      base.maxAngularSpeed,
      base.maxLinearAcceleration,
      base.maxAngularAcceleration
    ]) if (!finite(value) || value <= 0) fail("needs positive dimensions and limits");
    if ((base.footprintLength == null) != (base.footprintWidth == null)) fail("needs both footprint sides or neither");
    if (base.footprintLength != null) {
      var length:Float = cast base.footprintLength, width:Float = cast base.footprintWidth;
      if (!finite(length) || length <= 0 || !finite(width) || width <= 0) fail("needs a positive footprint");
    }
    if (base.energy != null) {
      var energy = base.energy;
      var occurrences = new Map<String, Bool>();
      for (item in flat.occurrences) occurrences.set(item.id, true);
      for (name in [energy.batteryOccurrence, energy.chargerOccurrence]) if (name == null
        || name.length == 0 || !occurrences.exists(name)) fail('energy profile names no occurrence "$name"');
      if (!finite(energy.initialChargeFraction) || energy.initialChargeFraction < 0
        || energy.initialChargeFraction > 1) fail("needs a valid initial charge fraction");
      for (value in [
        energy.nominalVolts,
        energy.capacityWh,
        energy.fullVoltage,
        energy.emptyVoltage,
        energy.cutoffVoltage,
        energy.internalResistanceOhms,
        energy.maxDischargeCurrentA,
        energy.maxChargePowerW,
        energy.inverterContinuousWatts,
        energy.computerLoadWatts,
        energy.chargerPowerWatts
      ]) if (!finite(value) || value <= 0) fail("needs positive battery, load and charger ratings");
      for (value in [
        energy.chargeEfficiency,
        energy.inverterEfficiency,
        energy.armSupplyEfficiency,
        energy.driveSupplyEfficiency,
        energy.computerSupplyEfficiency,
        energy.armDriveEfficiency,
        energy.driveMotorEfficiency,
        energy.driveGearEfficiency
      ]) if (!finite(value) || value <= 0 || value > 1) fail("needs conversion efficiencies in (0, 1]");
      if (!(energy.emptyVoltage < energy.nominalVolts && energy.nominalVolts < energy.fullVoltage
        && energy.emptyVoltage < energy.cutoffVoltage && energy.cutoffVoltage < energy.fullVoltage)
        || !finiteFloorPose(energy.dockPose)) fail("has an invalid voltage curve or dock pose");
      if (!finite(energy.dockPositionToleranceMeters)
        || energy.dockPositionToleranceMeters <= 0 || energy.dockPositionToleranceMeters > 0.18
        || !finite(energy.dockHeadingToleranceRadians) || energy.dockHeadingToleranceRadians <= 0
        || energy.dockHeadingToleranceRadians >= Math.PI / 2) fail("has invalid charging-contact alignment tolerances");
    }
  }

  /** A mobile base from its JSON section, typed field by field. */

  static function validateMachining(machining:SceneArtifactMachining,
      parts:Map<String, Bool>,
      definition:Null<AssemblyDefinition>):Void {
    function fail(detail:String):Void throw 'Scene artifact machining job $detail';
    if (machining.mission != null) {
      for (text in [machining.mission.id, machining.mission.label]) {
        if (text == null
          || text.trim().length == 0 || text.length > 500) fail("has an invalid mission identity");
        for (i in 0...text.length) if (text.charCodeAt(i) == 0) fail("has an invalid mission identity");
      }
      if (machining.loop == true) fail("mission must finish rather than loop automatically");
    }
    validatePowerUpOffsets(machining.powerUpOffsets, definition);
    validatePowerUpSideOffsets(machining.powerUpSideOffsets, definition);
    SceneArtifactProgram.validate(machining);
    if (machining.channelScope == null) fail("has no process-channel scope");
    if (machining.channelScope.length > 0) for (part in machining.channelScope.split("/")) if (part.trim()
      != part || part.length == 0 || part == "." || part == "..") fail("has an invalid process-channel scope");
    if (definition == null) throw "Scene artifact machining job needs the machine's assembly definition";
    var occurrences = new Map<String, Bool>(), joints = new Map<String, Bool>();
    for (occurrence in definition.occurrences) occurrences.set(occurrence.id, true);
    for (joint in definition.joints) joints.set(joint.id, true);
    var setupIds = new Map<String, Bool>();
    if (machining.setupJoints != null) for (condition in machining.setupJoints) {
      if (!joints.exists(condition.joint) || setupIds.exists(condition.joint) || !finite(condition.position)
        || !finite(condition.tolerance) || condition.tolerance <= 0) fail("has an invalid setup joint condition");
      setupIds.set(condition.joint, true);
      if (machining.axes != null
        && machining.axes.indexOf(condition.joint) >= 0) fail("setup condition cannot constrain a machining axis");
    }
    if (machining.axes == null || machining.axes.length != 3) fail("needs three axes");
    for (index in 0...3) {
      var axis = machining.axes[index];
      if (!joints.exists(axis) || machining.axes.indexOf(axis) != index) fail('axis "$axis" is not a distinct joint');
    }
    if (machining.rotaryAxis != null
      && (!joints.exists(machining.rotaryAxis) || machining.axes.indexOf(machining.rotaryAxis) >= 0))
      fail('rotary axis "${machining.rotaryAxis}" is not a joint apart from the linear axes');
    if (machining.kinematicPreview == true) for (axis in machining.axes) {
      var limit:materia.assembly.AssemblyDefinition.AssemblyJointLimits = [for (j in definition.joints) if (j.id
        == axis) j.limits][0];
      var velocity = limit.velocity, acceleration = limit.acceleration;
      if (velocity == null || acceleration == null
        || !finite(velocity) || !finite(acceleration) || velocity <= 0 || acceleration
        <= 0) fail("kinematic preview requires explicit positive velocity and acceleration bounds");
    }
    if (!occurrences.exists(machining.spindle)) fail('spindle "${machining.spindle}" is not an occurrence');
    if (machining.stocks == null) fail("needs a stock occurrence list");
    var stockIds = new Map<String, Bool>();
    for (stock in machining.stocks) {
      if (!occurrences.exists(stock)) fail('stock "$stock" is not an occurrence');
      if (stockIds.exists(stock)) fail('stock "$stock" is listed more than once');
      stockIds.set(stock, true);
    }
    if (machining.sacrificial != null) for (id in machining.sacrificial) if (!occurrences.exists(id))
      fail('sacrificial part "$id" is not an occurrence');
    if (machining.toolPart != null
      && !occurrences.exists(machining.toolPart)) fail('tool part "${machining.toolPart}" is not an occurrence');
    if (machining.workOffset == null || machining.workOffset.length != 3 || !finite(machining.workOffset[0])
      || !finite(machining.workOffset[1]) || !finite(machining.workOffset[2])) fail("needs a finite work offset");
    var load = machining.loadPosition;
    if (load != null && (load.length != 3 || !finite(load[0]) || !finite(load[1])
      || !finite(load[2]))) fail("needs a finite three-axis load position");
    var offsets = new Map<Int, Bool>();
    offsets.set(54, true);
    if (machining.workOffsets != null) for (entry in machining.workOffsets) {
      if (entry.number < 55 || entry.number > 59 || offsets.exists(entry.number)
        || entry.offset == null || entry.offset.length != 3) fail("has an invalid or duplicate additional work offset");
      for (value in entry.offset) if (!finite(value)) fail("has a non-finite work offset");
      offsets.set(entry.number, true);
    }
    var stockSpacing = machining.stockSpacing;
    if (stockSpacing != null
      && (!finite(stockSpacing) || stockSpacing <= 0)) fail("needs positive finite stock spacing");
    var targetIds = new Map<String, Bool>();
    if (machining.targets != null) {
      if (machining.target != null) fail("cannot combine legacy target and per-part targets");
      for (entry in machining.targets) {
        if (entry.id == null || entry.id.trim().length == 0 || targetIds.exists(entry.id)
          || !parts.exists(entry.part) || !stockIds.exists(entry.stock) || entry.position == null
          || entry.position.length != 3 || !finite(entry.angle)) fail("has an invalid per-part target");
        for (value in entry.position) if (!finite(value)) fail("has a non-finite target position");
        targetIds.set(entry.id, true);
      }
    }
    if (machining.tools == null || machining.tools.length == 0) fail("needs a tool table");
    var numbers = new Map<Int, Bool>();
    for (tool in machining.tools) {
      if (tool.number <= 0
        || numbers.exists(tool.number)) fail('has a duplicate or invalid tool number ${tool.number}');
      numbers.set(tool.number, true);
      if (!finite(tool.length) || tool.length <= 0) fail('tool ${tool.number} needs a positive length');
      if (tool.profile == null || tool.profile.length == 0) fail('tool ${tool.number} has no profile');
      for (row in tool.profile) {
        if (row == null) throw 'Scene artifact machining job tool ${tool.number} has an empty profile row';
        for (value in row) if (!finite(value)) fail('tool ${tool.number} profile is not finite');
      }
    }
    if (machining.loadedTool != null && !numbers.exists(machining.loadedTool))
      fail('starts with tool ${machining.loadedTool}, which is not in its tool table');
    if (machining.target != null
      && !parts.exists(machining.target)) fail('target "${machining.target}" is not one of its parts');
    var controller = machining.controller;
    if (controller != null && controller.stepTickHz < 1) fail("has a controller with no step rate");
  }

  /** A machining job from its JSON section, typed field by field. */

  static function validatePart(part:SceneArtifactPart, requireEdgeIds:Bool = false):Void {
    if (part.name == null || part.name.trim().length == 0
      || part.vertexCount <= 0 || part.vertexCount > SceneArtifactCodec.MAX_VERTICES || part.indexCount <= 0
      || part.indexCount % 3 != 0
      || part.indexCount / 3 > SceneArtifactCodec.MAX_TRIANGLES || part.faceRanges == null
      || part.faceRanges.length > SceneArtifactCodec.MAX_FACE_RANGES
      || part.vertices == null || part.vertices.length != part.vertexCount * 24
      || part.normals == null || part.normals.length != part.vertexCount * 24 || part.indices == null
      || part.indices.length != part.indexCount * 4) throw 'Scene artifact part "${part.id}" has invalid mesh streams';
    var edgeSegments = part.edgeSegments;
    if (edgeSegments != null) {
      if (edgeSegments.length % 48 != 0
        || edgeSegments.length > SceneArtifact.MAX_BYTES)
        throw 'Scene artifact part "${part.id}" has invalid edge segments';
      for (offset in 0...(edgeSegments.length / 8).toInt()) if (!finite(edgeSegments.getDouble(offset
        * 8))) throw 'Scene artifact part "${part.id}" has a non-finite edge endpoint';
    }
    if ((requireEdgeIds && edgeSegments != null && edgeSegments.length > 0 && part.edgeIds == null)
      || (part.edgeIds != null && (edgeSegments == null || part.edgeIds.length != (edgeSegments.length
      / 48).toInt() * 4))) throw 'Scene artifact part "${part.id}" has inconsistent edge identities';
    for (color in [part.red, part.green, part.blue]) if (!finite(color)
      || color < 0.0 || color > 1.0) throw 'Scene artifact part "${part.id}" has an invalid color';
    var appearance = part.appearance;
    var materialId = part.materialId, materialDensity = part.materialDensity, materialSpec = part.materialSpec;
    if (materialId != null && MaterialLibrary.get(materialId) == null && (materialDensity == null
      || materialSpec == null)) throw 'Scene artifact part "${part.id}" needs resolved custom material properties';
    if (materialId != null
      && (materialId.trim().length == 0 || Bytes.ofString(materialId).length
      > 4096)) throw 'Scene artifact part "${part.id}" has an invalid material ID';
    if (materialDensity != null && (!finite(materialDensity)
      || materialDensity <= 0)) throw 'Scene artifact part "${part.id}" has an invalid density';
    if (materialSpec != null
      && (materialSpec.trim().length == 0 || Bytes.ofString(materialSpec).length
      > 4096)) throw 'Scene artifact part "${part.id}" has an invalid material specification';
    var volume = part.volume, physicalMassKg = part.physicalMassKg;
    if (volume != null && (!finite(volume) || volume <= 0) || part.centerOfMass != null
      && part.centerOfMass.length != 3 || part.inertia != null && part.inertia.length != 9 || physicalMassKg
      != null && (!finite(physicalMassKg) || physicalMassKg < 0) || part.physicalInertiaKgM2 != null
      && part.physicalInertiaKgM2.length != 9) throw 'Scene artifact part "${part.id}" has invalid mass properties';
    if (part.centerOfMass != null) for (coordinate in part.centerOfMass) if (!finite(coordinate))
      throw 'Scene artifact part "${part.id}" has invalid centre of mass';
    if (part.inertia != null) for (component in part.inertia) if (!finite(component))
      throw 'Scene artifact part "${part.id}" has invalid inertia';
    if (part.physicalInertiaKgM2 != null) for (component in part.physicalInertiaKgM2) if (!finite(component))
      throw 'Scene artifact part "${part.id}" has invalid physical inertia';
    if (appearance != null && (appearance.finish == null || appearance.finish.trim().length == 0
      || Bytes.ofString(appearance.finish).length > 4096 || !finite(appearance.metallic)
      || appearance.metallic < 0 || appearance.metallic > 1 || !finite(appearance.roughness) || appearance.roughness < 0
      || appearance.roughness > 1)) throw 'Scene artifact part "${part.id}" has an invalid appearance';
    if (part.threads != null) {
      if (part.threads.length > SceneArtifactCodec.MAX_FACE_RANGES) throw 'Part ${part.id} has too many threads';
      for (thread in part.threads) {
        ThreadRenderDataValues.validate(thread);
        var found = false;
        for (range in part.faceRanges) if (range.faceIndex == thread.faceIndex) found = true;
        if (!found) throw 'Thread ${part.id}/${thread.faceName} has no tessellated face range';
      }
    }

    if (part.details != null) {
      if (part.details.length > SceneArtifactCodec.MAX_FACE_RANGES)
        throw 'Part ${part.id} has too many surface details';
      for (detail in part.details) {
        SurfaceDetailRenderDataValues.validate(detail);
        var found = false;
        for (range in part.faceRanges) if (range.faceIndex == detail.faceIndex) found = true;
        if (!found) throw 'Surface detail ${part.id}/${detail.faceName} has no tessellated face range';
      }
    }

    for (range in part.faceRanges) if (range.faceIndex < 0 || range.firstIndex < 0 || range.indexCount < 0
      || range.firstIndex % 3 != 0 || range.indexCount % 3 != 0 || range.firstIndex + range.indexCount
      > part.indexCount) throw 'Scene artifact part "${part.id}" has an invalid face range';
    for (vertex in 0...part.vertexCount) for (axis in 0...3) {
      var offset = vertex * 24 + axis * 8;
      if (!finite(part.vertices.getDouble(offset)) || !finite(part.normals.getDouble(offset)))
        throw 'Scene artifact part "${part.id}" has a non-finite vertex or normal';
    }
    for (index in 0...part.indexCount) {
      var vertex = part.indices.getInt32(index * 4);
      if (vertex < 0 || vertex >= part.vertexCount) throw 'Scene artifact part "${part.id}" has an out-of-range index';
    }
  }

  static inline function finite(value:Float):Bool return value == value && value - value == 0.0;

}
