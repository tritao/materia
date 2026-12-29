package materia.project;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.material.MaterialLibrary;
import materia.presentation.PresentationCodec;
import materia.project.SceneWireCutting.SceneWireCuttingCodec;
import materia.project.SurfaceDetailRenderData.SurfaceDetailRenderDataValues;
import materia.project.ThreadRenderData.ThreadRenderDataValues;
import materia.project.artifact.SceneArtifactMissionTypes;
import materia.project.artifact.SceneArtifactMotionTypes;
import materia.project.artifact.SceneArtifactToolTypes;
import materia.project.artifact.SceneArtifactTypes;
import materia.spatial.LengthUnit;
import std.bytes.Bytes;

/** Validation routines for `SceneArtifact` headers, parts, machines, tools, and sensors. */
class SceneArtifactValidator {
  static function validateProject(project:SceneArtifactProject, data:SceneArtifactData):Void {
    SceneArtifactCodec.decodeProject(project);
    if (project.dynamicParts.length > 1000 || project.motions.length > 64) throw "Too many project settings";
    final definition = data.assemblyDefinition
      == null ? null : AssemblyDefinitionFlattener.flattenView(data.assemblyDefinition);
    final occurrences = definition
      == null ? [for (part in data.parts) part.id] : [for (item in definition.occurrences) item.id];
    if (project.sources != null) materia.project.SceneSourceMap.SceneSourceMaps.validate(project.sources, data);
    if (project.histories != null) {
      final historyIds = Map<String, Bool>();
      for (history in project.histories) {
        if (!occurrences.contains(history.occurrence)
          || historyIds.exists(history.occurrence)) {
          throw "Invalid project history occurrence";
        }
        historyIds.set(history.occurrence, true);
      }
    }
    if (project.navigation != null) {
      final navigationIds = Map<String, Bool>();
      for (link in project.navigation) {
        if (!occurrences.contains(link.occurrence)
          || navigationIds.exists(link.occurrence)) {
          throw "Invalid scene navigation occurrence";
        }
        navigationIds.set(link.occurrence, true);
        for (text in [link.label, link.variant, link.target]) materia.project.SceneSourceMap.SceneSourceMaps.text(text);
      }
    }
    final joints = definition == null ? [] : [for (item in definition.joints) item.id];
    var seen = Map<String, Bool>();
    for (id in project.dynamicParts) {
      if (!occurrences.contains(id) || seen.exists(id)) throw "Invalid project dynamic part";
      seen.set(id, true);
    }
    seen = Map();
    for (motion in project.motions) {
      if (!joints.contains(motion.joint) || seen.exists(motion.joint)
        || motion.keys.length < 2 || motion.keys.length > 10000) {
        throw "Invalid project joint motion";
      }
      seen.set(motion.joint, true);
      var previous = -1.0;
      for (key in motion.keys) {
        if (!Math.isFinite(key.time) || !Math.isFinite(key.position) || key.time < 0
          || key.time <= previous || (previous < 0 && key.time != 0)) {
          throw "Invalid project motion key";
        }
        previous = key.time;
      }
      if (motion.loop && Math.abs(motion.keys[0].position - motion.keys[motion.keys.length - 1].position)
        > 1e-9) {
        throw "Project motion loop must return to its starting position";
      }
    }
  }

  internal static function validateHeader(data:SceneArtifactData):Void {
    if (data == null || !finite(data.metresPerUnit) || data.metresPerUnit <= 0.0 || data.parts == null
      || data.parts.length == 0 || data.parts.length > 1000) {
      throw "Scene artifact has invalid units or part count";
    }
    if (data.lengthUnit != null && Math.abs(LengthUnit.metresPerUnit(data.lengthUnit) - data.metresPerUnit)
      > 1e-12) {
      throw "Scene artifact length unit and scale disagree";
    }
    final ids = Map<String, Bool>();
    for (part in data.parts) {
      if (part.id == null || part.id.trim() == ""
        || ids.exists(part.id)) {
        throw "Scene artifact has a duplicate or empty part ID";
      }
      ids.set(part.id, true);
    }
    if (data.assemblyState != null
      && data.assemblyDefinition == null) {
      throw "Scene artifact assembly state has no definition";
    }
    if (data.presentation != null) {
      if (data.assemblyDefinition == null) throw "Scene artifact presentation has no definition";
      PresentationCodec.validate(data.assemblyDefinition, data.presentation);
    }
    var assemblyDefinition = data.assemblyDefinition;
    if (assemblyDefinition != null) {
      AssemblyDefinitionCodec.validate(assemblyDefinition);
      assemblyDefinition = AssemblyDefinitionFlattener.flattenView(assemblyDefinition);
      for (definition in assemblyDefinition.definitions) {
        if (!ids.exists(definition.id))
          throw 'Assembly component definition "${definition.id}" has no geometry part';
      }
      if (data.assemblyState != null) AssemblyDefinitionCodec.validateState(assemblyDefinition, data.assemblyState);
    }
    if (data.project != null) validateProject(data.project, data);
    if (data.sheets != null) validateSheets(data);
    final missions = data.missions;
    if (data.machining != null && missions != null) {
      for (program in missions) {
        if (data.machining.controllerId == null
          || program.controllerId == null || data.machining.controllerId
          == program.controllerId) {
          throw "Scene artifact CNC job and mission need distinct controller owners";
        }
      }
    }
    if (data.printing != null && (data.machining != null
      || missions != null)) {
      throw "Scene artifact cannot combine a print job with machining or a mission";
    }
    if (data.wireCutting != null) {
      final motion = data.machineMotion;
      if (data.machining != null || data.printing != null || missions != null || data.sheets != null
        || (motion != null && (motion.program != null || motion.digitalProgram != null || motion.pressBrake != null
        || motion.hobbing != null || motion.enclosureGuard != null))) {
        throw "Scene artifact wire cutting needs exclusive execution ownership";
      }
      SceneWireCuttingCodec.validate(data.wireCutting, data);
    }
    if (data.printing != null) SceneArtifactProcessValidator.validatePrinting(data.printing, data);
    if (data.machining != null) {
      SceneArtifactProcessValidator.validateMachining(data.machining, ids,
        data.assemblyDefinition);
    }
    if (data.mobileBase != null) {
      SceneArtifactRobotValidator.validateMobileBase(data.mobileBase,
        data.assemblyDefinition);
    }
    if (data.robotTools != null) SceneArtifactRobotValidator.validateRobotTools(data.robotTools, data);
    if (data.robotSensors != null) SceneArtifactRobotValidator.validateRobotSensors(data.robotSensors, data);
    if (data.machineMotion != null) SceneArtifactMotionValidator.validateMachineMotion(data.machineMotion, data);
    if (data.controllers != null || data.signals != null) validateCell(data);
    if (missions != null) {
      if (missions.length == 0) throw "Scene artifact missions are empty";
      // Without modelled controllers the scene is one robot with one implicit controller and one program.
      if (data.controllers == null && (missions.length != 1 || missions[0].controllerId
        != null)) {
        throw "Scene artifact without controllers holds one program for its one robot";
      }
      final owners = Map<String, Bool>();
      for (program in missions) {
        final owner = program.controllerId;
        if (data.controllers != null && (owner == null || owners.exists(owner)))
          throw 'Scene artifact missions need one program per robot controller, not "$owner" again';
        if (owner != null) owners.set(owner, true);
        SceneArtifactMissionValidator.validateMission(program, data);
      }
    }
  }

  static function validateSheets(data:SceneArtifactData):Void {
    final stocks = data.sheets;
    final assembly = data.assemblyDefinition;
    final project = data.project;
    if (stocks == null || stocks.length == 0 || stocks.length > 1000 || assembly == null || project == null)
      throw "Scene sheet stock needs an assembly and dynamic project occurrences";
    final flat = AssemblyDefinitionFlattener.flattenView(assembly);
    final seen = Map<String, Bool>();
    for (stock in stocks) {
      if (stock.occurrence == null || seen.exists(stock.occurrence)
        || !project.dynamicParts.contains(stock.occurrence)
        || [for (item in flat.occurrences) if (item.id == stock.occurrence) item].length != 1) {
        throw "Scene sheet stock needs one distinct dynamic occurrence";
      }
      seen.set(stock.occurrence, true);
      for (joint in flat.joints) {
        if (joint.parent == stock.occurrence || joint.child == stock.occurrence)
          throw "Scene sheet stock cannot be a joint member";
      }
      if (stock.graph == null || stock.initialAngles == null || !finite(stock.maximumErrorMm)
        || stock.maximumErrorMm <= 0) {
        throw "Scene sheet stock needs a graph, actual angles and positive patch resolution";
      }
      materia.sheetmetal.SheetDefinition.SheetDefinitions.validateVersion(stock.graph);
      final bends = Map<Int, Bool>();
      for (entry in stock.initialAngles) {
        if (bends.exists(entry.bend) || !finite(entry.angle) || Math.abs(entry.angle) > Math.PI
          || [for (bend in stock.graph.bends) if (bend.id == entry.bend) bend].length != 1) {
          throw "Scene sheet stock has a duplicate, unknown or invalid actual bend angle";
        }
        bends.set(entry.bend, true);
      }
    }
  }

  static function validateCell(data:SceneArtifactData):Void {
    final controllers = data.controllers;
    if (controllers == null || controllers.length == 0 || controllers.length > 32
      || data.assemblyDefinition == null) {
      throw "Scene artifact cell needs controllers and an assembly";
    }
    final flat = AssemblyDefinitionFlattener.flatten(data.assemblyDefinition);
    final validJoints = Map<String, Bool>();
    for (joint in flat.joints) {
      if ('${joint.role}' == "tree"
        && '${joint.type}' != "fixed") {
        validJoints.set(joint.id,
          true);
      }
    }
    final validSensors = Map<String, Bool>();
    if (flat.sensors != null) {
      for (sensor in flat.sensors) validSensors.set(sensor.id, true);
    }
    final owners = Map<String, String>();
    final sensorOwners = Map<String, String>();
    final cabinetIds = Map<String, Bool>();
    final outputs = Map<String, Array<String>>();
    for (cabinet in controllers) {
      if (cabinet == null || cabinet.id == null || cabinet.id == ""
        || cabinetIds.exists(cabinet.id) || (cabinet.kind != Robot && cabinet.kind != Cnc
        && cabinet.kind != PressBrake) || cabinet.joints == null || cabinet.sensors == null
        || cabinet.channels == null || cabinet.analogChannels == null) {
        throw "Scene artifact cell has an invalid controller";
      }
      for (channel in cabinet.analogChannels) {
        if (!cabinet.channels.contains(channel))
          throw 'Scene artifact controller "${cabinet.id}" has analog channel "$channel" outside its channels';
      }
      cabinetIds.set(cabinet.id, true);
      final channelIds = Map<String, Bool>();
      for (channel in cabinet.channels) {
        if (channel == null || channel == "" || channelIds.exists(channel))
          throw 'Scene artifact controller "${cabinet.id}" has a duplicate or empty channel';
        channelIds.set(channel, true);
      }
      outputs.set(cabinet.id, cabinet.channels);
      for (joint in cabinet.joints) {
        if (!validJoints.exists(joint)
          || owners.exists(joint)) {
          throw 'Scene artifact cell joint "$joint" has no unique owner';
        }
        owners.set(joint, cabinet.id);
      }
      for (sensor in cabinet.sensors) {
        if (!validSensors.exists(sensor)
          || sensorOwners.exists(sensor)) {
          throw 'Scene artifact cell sensor "$sensor" has no unique owner';
        }
        sensorOwners.set(sensor, cabinet.id);
      }
    }
    for (joint in validJoints.keys()) {
      if (!owners.exists(joint))
        throw 'Scene artifact cell joint "$joint" has no controller';
    }
    if (flat.couplings != null) {
      for (coupling in flat.couplings) {
        if (owners.get(coupling.source)
          != owners.get(coupling.target)) {
          throw 'Scene artifact coupling "${coupling.id}" crosses controllers';
        }
      }
    }
    if (flat.sensors != null) {
      for (sensor in flat.sensors) {
        final owner = sensorOwners.get(sensor.id);
        if (owner == null) throw 'Scene artifact cell sensor "${sensor.id}" has no controller';
        if (sensor.joint != null && owners.exists(sensor.joint) && owners.get(sensor.joint)
          != owner) {
          throw 'Scene artifact sensor "${sensor.id}" is wired to "$owner" but observes joint "${sensor.joint}" owned by "${owners.get(sensor.joint)}"';
        }
      }
    }
    if (flat.actuators != null) {
      for (actuator in flat.actuators) {
        final cabinet = owners.get(actuator.joint);
        final channels = cabinet == null ? null : outputs.get(cabinet);
        function requireChannel(channel:String):Void {
          final available = channels;
          if (available == null || !available.contains(channel)) {
            throw 'Scene artifact actuator "${actuator.id}" has no output "$channel" on its joint owner';
          }
        }
        final cylinder = actuator.cylinder;
        if (cylinder != null) {
          requireChannel(cylinder.channelA);
          if (cylinder.channelB != null) requireChannel(cylinder.channelB);
        }
        final speed = actuator.processVelocity;
        if (speed != null) {
          requireChannel(speed.speedChannel);
          requireChannel(speed.directionChannel);
        }
        final brake = actuator.brake;
        if (brake != null) requireChannel(brake.releaseChannel);
      }
    }
    final signalIds = Map<String, Bool>();
    final destinations = Map<String, Bool>();
    if (data.signals != null) {
      for (signal in data.signals) {
        if (signal == null || signal.name == null || signal.name == "" || signal.from == null
          || signal.to == null || !cabinetIds.exists(signal.from.controller) || !cabinetIds.exists(signal.to.controller)
          || signal.from.port == null || signal.from.port == "" || signal.to.port == null
          || signal.to.port == "" || signalIds.exists(signal.name) || destinations.exists(signal.to.controller
          + "/" + signal.to.port)) {
          throw "Scene artifact cell has an invalid signal";
        }
        signalIds.set(signal.name, true);
        destinations.set(signal.to.controller + "/" + signal.to.port, true);
        final sourceChannels = outputs.get(signal.from.controller);
        if (sourceChannels == null || !sourceChannels.contains(signal.name)) {
          throw 'Scene artifact signal "${signal.name}" has no source output channel';
        }
        final source = [for (c in controllers) if (c.id == signal.from.controller) c][0];
        if ((source.analogChannels.contains(signal.name)) != signal.analog)
          throw 'Scene artifact signal "${signal.name}" and its source terminal disagree on analog';
      }
    }
    if (data.machining != null
      && (data.machining.controllerId == null || [for (c in controllers) if (c.id == data.machining.controllerId
      && c.kind == Cnc) c].length != 1)) {
      throw "Scene artifact machining job needs its CNC controller";
    }
    final machining = data.machining;
    if (machining != null) {
      for (axis in machining.axes) {
        if (owners.get(axis)
          != machining.controllerId) {
          throw 'Scene artifact CNC axis "$axis" belongs to a different controller';
        }
      }
    }
    final motion = data.machineMotion;
    if (motion != null && motion.pressBrake != null) {
      final press = motion.pressBrake;
      if (press.controllerId == null
        || [for (c in controllers) if (c.id == press.controllerId && c.kind == PressBrake) c].length != 1) {
        throw 'Scene artifact press program controller "${press.controllerId}" must name its press-brake cabinet';
      }
    }
    if (motion != null && motion.program != null) {
      final axes = motion.program.axes;
      if (axes.length == 0 || !owners.exists(axes[0])) throw "Scene artifact axis program has no controller";
      for (axis in axes) {
        if (owners.get(axis)
          != owners.get(axes[0])) {
          throw 'Scene artifact axis program crosses controllers at "$axis"';
        }
      }
    }
    final printing = data.printing;
    if (printing != null) {
      for (axis in printing.axes) {
        if (owners.get(axis) != owners.get(printing.extruder))
          throw 'Scene artifact print axis "$axis" and the extruder belong to different controllers';
      }
    }
    if (data.missions != null) {
      for (program in data.missions) {
        if (program.controllerId == null
          || [for (c in controllers) if (c.id == program.controllerId
          && c.kind == Robot) c].length != 1) {
          throw "Scene artifact mission needs its robot controller";
        }
      }
    }
  }

  public static function toolController(data:SceneArtifactData, tool:SceneArtifactRobotTool):Null<String> {
    final controllers = data.controllers;
    final definition = data.assemblyDefinition;
    if (controllers == null || definition == null || tool == null || tool.contact == null) return null;
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    var start = tool.contact.occurrence;
    if (data.missions != null) {
      for (program in data.missions) {
        // A changeable tool rides the changer master on the arm, not a joint of its own.
        final changer = program.toolChanger;
        if (changer != null) {
          for (candidate in changer.tools) {
            if (candidate.channel == tool.channel
              && (candidate.occurrence == tool.contact.occurrence
              || tool.contact.occurrence.startsWith(candidate.occurrence + "/"))) {
              start = changer.master.occurrence;
            }
          }
        }
      }
    }
    var current = start;
    final visited = Map<String, Bool>();
    while (current != null && !visited.exists(current)) {
      visited.set(current, true);
      final incoming = [for (joint in flat.joints) if (joint.child == current) joint];
      if (incoming.length == 0) return null;
      for (controller in controllers) {
        if (controller.kind == Robot
          && controller.joints.contains(incoming[0].id)) {
          return controller.id;
        }
      }
      current = incoming[0].parent;
    }
    return null;
  }

  /** Records each tool's carrying controller (`toolController`) in a scene with modelled controllers. */
  public static function assignToolControllers(data:SceneArtifactData):Void {
    final tools = data.robotTools;
    if (data.controllers == null || tools == null) return;
    for (i in 0...tools.length) {
      final tool = tools[i];
      final owner = toolController(data, tool);
      if (owner == null) throw 'Robot tool "${tool.contact.occurrence}" is carried by no robot controller';
      tools[i] = {
        kind: tool.kind,
        controller: owner,
        members: tool.members,
        contact: tool.contact,
        channel: tool.channel,
        sensor: tool.sensor,
        gripper: tool.gripper,
        torch: tool.torch,
        screwdriver: tool.screwdriver,
        suction: tool.suction,
        suctionContacts: tool.suctionContacts
      };
    }
  }

  internal static function finiteFloorPose(pose:Null<SceneArtifactFloorPose>):Bool return pose != null
    && finite(pose.x) && finite(pose.y) && finite(pose.yaw);

  /** `project` with each part history's document read as the JSON value it holds, so its canonical form is taken too. */

  internal static function frameExists(definition:Null<AssemblyDefinition>, place:Null<SceneArtifactPlace>):Bool {
    if (place == null || definition == null) return false;
    final occurrence = [for (item in definition.occurrences) if (item.id == place.occurrence) item];
    if (occurrence.length != 1) return false;
    for (component in definition.definitions) {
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

  internal static function validatePowerUpSideOffsets(offsets:Null<Array<SceneArtifactPowerUpSideOffset>>,
      definition:Null<AssemblyDefinition>):Void {
    SceneArtifactProcessValidator.validatePowerUpSideOffsets(offsets, definition);
  }

  internal static function validatePowerUpOffsets(offsets:Null<Array<SceneArtifactPowerUpOffset>>,
      definition:Null<AssemblyDefinition>):Void {
    SceneArtifactProcessValidator.validatePowerUpOffsets(offsets, definition);
  }

  internal static function validatePart(part:SceneArtifactPart, requireEdgeIds:Bool = false):Void {
    if (part.name == null || part.name.trim() == ""
      || part.vertexCount <= 0 || part.vertexCount > SceneArtifactCodec.MAX_VERTICES || part.indexCount <= 0
      || part.indexCount % 3 != 0
      || part.indexCount / 3 > SceneArtifactCodec.MAX_TRIANGLES || part.faceRanges == null
      || part.faceRanges.length > SceneArtifactCodec.MAX_FACE_RANGES
      || part.vertices == null || part.vertices.length != part.vertexCount * 24
      || part.normals == null || part.normals.length != part.vertexCount * 24 || part.indices == null
      || part.indices.length != part.indexCount * 4) {
      throw 'Scene artifact part "${part.id}" has invalid mesh streams';
    }
    final edgeSegments = part.edgeSegments;
    if (edgeSegments != null) {
      if (edgeSegments.length % 48 != 0
        || edgeSegments.length > SceneArtifact.MAX_BYTES) {
        throw 'Scene artifact part "${part.id}" has invalid edge segments';
      }
      for (offset in 0...(edgeSegments.length / 8).toInt()) {
        if (!finite(edgeSegments.getDouble(offset
          * 8))) {
          throw 'Scene artifact part "${part.id}" has a non-finite edge endpoint';
        }
      }
    }
    if ((requireEdgeIds && edgeSegments != null && edgeSegments.length > 0 && part.edgeIds == null)
      || (part.edgeIds != null && (edgeSegments == null || part.edgeIds.length != (edgeSegments.length
      / 48).toInt() * 4))) {
      throw 'Scene artifact part "${part.id}" has inconsistent edge identities';
    }
    for (color in [part.red, part.green, part.blue]) {
      if (!finite(color)
        || color < 0.0 || color > 1.0) {
        throw 'Scene artifact part "${part.id}" has an invalid color';
      }
    }
    final appearance = part.appearance;
    final materialId = part.materialId;
    final materialDensity = part.materialDensity;
    final materialSpec = part.materialSpec;
    if (materialId != null && MaterialLibrary.get(materialId) == null && (materialDensity == null
      || materialSpec == null)) {
      throw 'Scene artifact part "${part.id}" needs resolved custom material properties';
    }
    if (materialId != null
      && (materialId.trim() == "" || Bytes.ofString(materialId).length
      > 4096)) {
      throw 'Scene artifact part "${part.id}" has an invalid material ID';
    }
    if (materialDensity != null && (!finite(materialDensity)
      || materialDensity <= 0)) {
      throw 'Scene artifact part "${part.id}" has an invalid density';
    }
    if (materialSpec != null
      && (materialSpec.trim() == "" || Bytes.ofString(materialSpec).length
      > 4096)) {
      throw 'Scene artifact part "${part.id}" has an invalid material specification';
    }
    final volume = part.volume;
    final physicalMassKg = part.physicalMassKg;
    if ((volume != null && (!finite(volume) || volume <= 0)) || (part.centerOfMass != null
      && part.centerOfMass.length != 3) || (part.inertia != null && part.inertia.length != 9) || (physicalMassKg
      != null && (!finite(physicalMassKg) || physicalMassKg < 0)) || (part.physicalInertiaKgM2 != null
      && part.physicalInertiaKgM2.length != 9)) {
      throw 'Scene artifact part "${part.id}" has invalid mass properties';
    }
    if (part.centerOfMass != null) {
      for (coordinate in part.centerOfMass) {
        if (!finite(coordinate))
          throw 'Scene artifact part "${part.id}" has invalid centre of mass';
      }
    }
    if (part.inertia != null) {
      for (component in part.inertia) {
        if (!finite(component))
          throw 'Scene artifact part "${part.id}" has invalid inertia';
      }
    }
    if (part.physicalInertiaKgM2 != null) {
      for (component in part.physicalInertiaKgM2) {
        if (!finite(component))
          throw 'Scene artifact part "${part.id}" has invalid physical inertia';
      }
    }
    if (appearance != null && (appearance.finish == null || appearance.finish.trim() == ""
      || Bytes.ofString(appearance.finish).length > 4096 || !finite(appearance.metallic)
      || appearance.metallic < 0 || appearance.metallic > 1 || !finite(appearance.roughness) || appearance.roughness < 0
      || appearance.roughness > 1)) {
      throw 'Scene artifact part "${part.id}" has an invalid appearance';
    }
    if (part.threads != null) {
      if (part.threads.length > SceneArtifactCodec.MAX_FACE_RANGES) throw 'Part ${part.id} has too many threads';
      for (thread in part.threads) {
        ThreadRenderDataValues.validate(thread);
        var found = false;
        for (range in part.faceRanges) {
          if (range.faceIndex == thread.faceIndex) found = true;
        }
        if (!found) throw 'Thread ${part.id}/${thread.faceName} has no tessellated face range';
      }
    }

    if (part.details != null) {
      if (part.details.length > SceneArtifactCodec.MAX_FACE_RANGES)
        throw 'Part ${part.id} has too many surface details';
      for (detail in part.details) {
        SurfaceDetailRenderDataValues.validate(detail);
        var found = false;
        for (range in part.faceRanges) {
          if (range.faceIndex == detail.faceIndex) found = true;
        }
        if (!found) throw 'Surface detail ${part.id}/${detail.faceName} has no tessellated face range';
      }
    }

    for (range in part.faceRanges) {
      if (range.faceIndex < 0 || range.firstIndex < 0 || range.indexCount < 0
        || range.firstIndex % 3 != 0 || range.indexCount % 3 != 0 || range.firstIndex + range.indexCount
        > part.indexCount) {
        throw 'Scene artifact part "${part.id}" has an invalid face range';
      }
    }
    for (vertex in 0...part.vertexCount) {
      for (axis in 0...3) {
        final offset = vertex * 24 + axis * 8;
        if (!finite(part.vertices.getDouble(offset)) || !finite(part.normals.getDouble(offset)))
          throw 'Scene artifact part "${part.id}" has a non-finite vertex or normal';
      }
    }
    for (index in 0...part.indexCount) {
      final vertex = part.indices.getInt32(index * 4);
      if (vertex < 0 || vertex >= part.vertexCount) throw 'Scene artifact part "${part.id}" has an out-of-range index';
    }
  }

  internal static inline function finite(value:Float):Bool return Math.isFinite(value);
}
