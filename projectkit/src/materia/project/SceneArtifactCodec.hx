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

/** Encoding, decoding, and content digesting for `SceneArtifact`. */
@:allow(materia.project)
class SceneArtifactCodec {
  public static inline var MAX_VERTICES:Int = 2000000;
  public static inline var MAX_TRIANGLES:Int = 4000000;
  public static inline var MAX_FACE_RANGES:Int = 100000;

  public static function encode(data:SceneArtifactData):Bytes return write(data, false);

  /**
   * The artifact's content identity: the lowercase hex SHA-256 of its encoding with every JSON section, and every JSON
   * document a section carries as text (part histories, face descriptors, the recipe document), in its canonical form
   * (`CanonicalJson`). Two artifacts of the same content have the same digest however their JSON was written.
   */
  public static function digest(data:SceneArtifactData):String
    return std.crypto.Sha256.digest(write(data, true)).toHex();

  /** `data` encoded, its JSON as written (`encode`) or canonical (`digest`). */
  static function write(data:SceneArtifactData, canonical:Bool):Bytes {
    SceneArtifactValidator.validateHeader(data);
    function json(value:Dynamic):Bytes
      return Bytes.ofString(canonical ? CanonicalJson.encode(value) : CanonicalJson.write(value));
    function text(value:String):Bytes
      return Bytes.ofString(canonical && value.length > 0 ? CanonicalJson.encodeText(value) : value);
    var unit = data.lengthUnit == null ? LengthUnit.fromScale(data.metresPerUnit) : data.lengthUnit;
    var unitText = Bytes.ofString(unit);
    var names:Array<{
      id:Bytes,
      name:Bytes,
      finish:Bytes,
      materialId:Bytes,
      materialSpec:Bytes,
      density:Float,
      volume:Float,
      center:Array<Float>,
      inertia:Array<Float>,
      physicalMass:Float,
      physicalMassDeclared:Bool,
      physicalInertia:Array<Float>,
      faces:Bytes,
      threads:Bytes,
      details:Bytes
    }> = [];
    var assemblyDef = data.assemblyDefinition;
    var assemblyDefinition = assemblyDef
      == null ? Bytes.alloc(0) : text(AssemblyDefinitionCodec.encode(assemblyDef));
    var assemblyState = data.assemblyState == null
      || assemblyDef == null ? Bytes.alloc(0) : text(AssemblyDefinitionCodec.encodeState(assemblyDef,
      data.assemblyState));
    var presentation = data.presentation == null
      || assemblyDef == null ? Bytes.alloc(0) : text(PresentationCodec.encode(assemblyDef, data.presentation));
    if (presentation.length > 2000000) throw "Scene artifact presentation is too large";
    var recipeDocument = data.recipeDocument == null ? Bytes.alloc(0) : text(data.recipeDocument);
    var recipeDiagnostics = data.recipeDiagnostics
      == null ? Bytes.alloc(0) : json(data.recipeDiagnostics);
    if (assemblyDefinition.length > SceneArtifact.MAX_ASSEMBLY_BYTES
      || assemblyState.length > SceneArtifact.MAX_ASSEMBLY_BYTES) throw "Scene artifact assembly metadata is too large";
    if (recipeDocument.length > 2000000) throw "Scene artifact recipe document is too large";
    if (recipeDiagnostics.length > 2000000) throw "Scene artifact recipe diagnostics are too large";
    var machining = data.machining == null ? Bytes.alloc(0) : json(data.machining);
    if (machining.length > 8000000) throw "Scene artifact machining job is too large";
    var mobileBase = data.mobileBase == null ? Bytes.alloc(0) : json(data.mobileBase);
    var mission = data.missions == null
      ? Bytes.alloc(0) : text("[" + [for (program in data.missions) encodeMission(program)].join(",") + "]");
    if (mission.length > 1000000) throw "Scene artifact mission is too large";
    var robotTools = data.robotTools == null ? Bytes.alloc(0) : json(data.robotTools);
    if (robotTools.length > 100000) throw "Scene artifact robot tools are too large";
    var robotSensors = data.robotSensors
      == null ? Bytes.alloc(0) : json(data.robotSensors);
    if (robotSensors.length > 100000) throw "Scene artifact robot sensors are too large";
    var project = data.project == null ? Bytes.alloc(0) : json(canonical ? projectRecord(data.project) : data.project);
    if (project.length > 2000000) throw "Scene artifact project settings are too large";
    var authoredMotion = data.machineMotion;
    var machineMotion = authoredMotion == null ? Bytes.alloc(0) : text(JsonWire.encode(authoredMotion));
    if (machineMotion.length > 1000000) throw "Scene artifact machine motion is too large";
    var controllers = data.controllers == null ? Bytes.alloc(0) : json(data.controllers);
    var signals = data.signals == null ? Bytes.alloc(0) : json(data.signals);
    if (controllers.length > 100000 || signals.length > 100000) throw "Scene artifact cell wiring is too large";
    var authoredSheets = data.sheets;
    var sheets = authoredSheets == null ? Bytes.alloc(0) : text(JsonWire.encode(authoredSheets));
    if (sheets.length > 2000000) throw "Scene artifact sheet stock is too large";
    var printing = data.printing == null ? Bytes.alloc(0) : json(data.printing);
    if (printing.length > 40000000) throw "Scene artifact print job is too large";
    var authoredWireCutting = data.wireCutting;
    var wireCutting = authoredWireCutting == null
      ? Bytes.alloc(0) : text(SceneWireCuttingCodec.encode(authoredWireCutting));
    if (wireCutting.length > 8000000) throw "Scene artifact wire-cutting job is too large";
    var length = 40 + presentation.length + unitText.length + assemblyDefinition.length + assemblyState.length
      + recipeDocument.length + recipeDiagnostics.length + 4 + machining.length + 4 + mobileBase.length
      + 4 + mission.length + 4 + robotTools.length + 4 + robotSensors.length + 4 + machineMotion.length
      + 4 + controllers.length + 4 + signals.length + 4 + project.length + 4 + sheets.length + 4 + printing.length + 4
      + wireCutting.length + 4;
    for (part in data.parts) {
      SceneArtifactValidator.validatePart(part, true);
      var id = Bytes.ofString(part.id), name = Bytes.ofString(part.name);
      if (id.length == 0 || id.length > 4096
        || name.length == 0 || name.length > 4096) throw "Scene artifact has an invalid part ID or name";
      var finish = Bytes.ofString(part.appearance == null ? "neutral" : part.appearance.finish);
      var idValue = part.materialId == null ? "neutral" : part.materialId;
      var materialId = Bytes.ofString(idValue);
      var spec = part.materialSpec == null ? MaterialLibrary.require(idValue).physical.spec : part.materialSpec;
      var materialSpec = Bytes.ofString(spec);
      var density = part.materialDensity
        == null ? MaterialLibrary.require(idValue).physical.density : part.materialDensity;
      var meshProperties = MeshMassProperties.compute(part.vertices, part.indices);
      var volume = part.volume == null ? meshProperties.volume : part.volume;
      var physicalMass = part.physicalMassKg == null ? volume * density * Math.pow(data.metresPerUnit,
        3) : cast part.physicalMassKg;
      var physicalInertia = part.physicalInertiaKgM2 == null
        ? [for (value in (part.inertia == null ? meshProperties.inertia : part.inertia)) value * density
        * Math.pow(data.metresPerUnit,
        5) * (physicalMass / (volume * density * Math.pow(data.metresPerUnit,
        3)))] : part.physicalInertiaKgM2.copy();
      var faceDescriptors = part.faceDescriptors;
      var faces = faceDescriptors == null ? Bytes.alloc(0) : text(faceDescriptors);
      var threads = part.threads == null
        || part.threads.length == 0 ? Bytes.alloc(0) : text(JsonWire.encode(part.threads));
      var details = part.details == null
        || part.details.length == 0 ? Bytes.alloc(0) : text(JsonWire.encode(part.details));
      names.push({
        id: id,
        name: name,
        finish: finish,
        materialId: materialId,
        materialSpec: materialSpec,
        density: density,
        faces: faces,
        threads: threads,
        details: details,
        volume: volume,
        center: part.centerOfMass == null ? meshProperties.centerOfMass : part.centerOfMass,
        inertia: part.inertia == null ? meshProperties.inertia : part.inertia,
        physicalMass: physicalMass,
        physicalMassDeclared: part.physicalMassDeclared == null ? part.physicalMassKg
          != null : part.physicalMassDeclared,
        physicalInertia: physicalInertia
      });
      length += 250 + finish.length + materialId.length + materialSpec.length + id.length
        + name.length + part.vertices.length + part.normals.length + part.indices.length + (part.edgeSegments
        == null ? 0 : part.edgeSegments.length) + (part.edgeIds == null ? 0 : part.edgeIds.length)
        + part.faceRanges.length * 12 + 4 + faces.length + 4 + threads.length + 4 + details.length;
      if (length > SceneArtifact.MAX_BYTES) throw "Scene artifact exceeds the 150 MB limit";
    }
    var result = Bytes.alloc(length), offset = 0;
    for (byte in [77, 84, 82, 71]) result.set(offset++, byte); // MTRG.
    offset = putInt(result, offset, SceneArtifact.VERSION);
    result.setDouble(offset, data.metresPerUnit);
    offset += 8;
    offset = putInt(result, offset, unitText.length);
    result.blit(offset, unitText, 0, unitText.length);
    offset += unitText.length;
    offset = putInt(result, offset, data.parts.length);
    for (index in 0...data.parts.length) {
      var part = data.parts[index], text = names[index];
      offset = putInt(result, offset, text.id.length);
      result.blit(offset, text.id, 0, text.id.length);
      offset += text.id.length;
      offset = putInt(result, offset, text.name.length);
      result.blit(offset, text.name, 0, text.name.length);
      offset += text.name.length;
      for (color in [part.red, part.green, part.blue]) {
        result.setFloat(offset, color);
        offset += 4;
      }
      offset = putInt(result, offset, text.finish.length);
      result.blit(offset, text.finish, 0, text.finish.length);
      offset += text.finish.length;
      var appearance = part.appearance == null ? Appearances.neutral() : part.appearance;
      result.setFloat(offset, appearance.metallic);
      offset += 4;
      result.setFloat(offset, appearance.roughness);
      offset += 4;
      offset = putInt(result, offset, text.materialId.length);
      result.blit(offset, text.materialId, 0, text.materialId.length);
      offset += text.materialId.length;
      result.setDouble(offset, text.density);
      offset += 8;
      offset = putInt(result, offset, text.materialSpec.length);
      result.blit(offset, text.materialSpec, 0, text.materialSpec.length);
      offset += text.materialSpec.length;
      result.setDouble(offset, text.volume);
      offset += 8;
      for (coordinate in text.center) {
        result.setDouble(offset, coordinate);
        offset += 8;
      }
      for (component in text.inertia) {
        result.setDouble(offset, component);
        offset += 8;
      }
      result.setDouble(offset, text.physicalMass);
      offset += 8;
      result.set(offset++, text.physicalMassDeclared ? 1 : 0);
      for (component in text.physicalInertia) {
        result.setDouble(offset, component);
        offset += 8;
      }
      result.set(offset++, part.closed == true ? 1 : 0);
      offset = putInt(result, offset, part.vertexCount);
      offset = putInt(result, offset, part.indexCount);
      offset = putInt(result, offset, part.faceRanges.length);
      offset = putInt(result, offset, part.edgeSegments == null ? 0 : part.edgeSegments.length);
      for (buffer in [part.vertices, part.normals, part.indices]) {
        result.blit(offset, buffer, 0, buffer.length);
        offset += buffer.length;
      }
      if (part.edgeSegments != null) {
        result.blit(offset, part.edgeSegments, 0, part.edgeSegments.length);
        offset += part.edgeSegments.length;
      }
      if (part.edgeIds != null) {
        result.blit(offset, part.edgeIds, 0, part.edgeIds.length);
        offset += part.edgeIds.length;
      }
      for (range in part.faceRanges) {
        offset = putInt(result, offset, range.faceIndex);
        offset = putInt(result, offset, range.firstIndex);
        offset = putInt(result, offset, range.indexCount);
      }
      offset = putInt(result, offset, text.faces.length);
      result.blit(offset, text.faces, 0, text.faces.length);
      offset += text.faces.length;
      offset = putInt(result, offset, text.threads.length);
      result.blit(offset, text.threads, 0, text.threads.length);
      offset += text.threads.length;
      offset = putInt(result, offset, text.details.length);
      result.blit(offset, text.details, 0, text.details.length);
      offset += text.details.length;
    }
    offset = putInt(result, offset, assemblyDefinition.length);
    result.blit(offset, assemblyDefinition, 0, assemblyDefinition.length);
    offset += assemblyDefinition.length;
    offset = putInt(result, offset, assemblyState.length);
    result.blit(offset, assemblyState, 0, assemblyState.length);
    offset += assemblyState.length;
    offset = putInt(result, offset, presentation.length);
    result.blit(offset, presentation, 0, presentation.length);
    offset += presentation.length;
    offset = putInt(result, offset, recipeDocument.length);
    result.blit(offset, recipeDocument, 0, recipeDocument.length);
    offset += recipeDocument.length;
    offset = putInt(result, offset, recipeDiagnostics.length);
    result.blit(offset, recipeDiagnostics, 0, recipeDiagnostics.length);
    offset += recipeDiagnostics.length;
    offset = putInt(result, offset, machining.length);
    result.blit(offset, machining, 0, machining.length);
    offset += machining.length;
    offset = putInt(result, offset, mobileBase.length);
    result.blit(offset, mobileBase, 0, mobileBase.length);
    offset += mobileBase.length;
    offset = putInt(result, offset, mission.length);
    result.blit(offset, mission, 0, mission.length);
    offset += mission.length;
    offset = putInt(result, offset, robotTools.length);
    result.blit(offset, robotTools, 0, robotTools.length);
    offset += robotTools.length;
    offset = putInt(result, offset, robotSensors.length);
    result.blit(offset, robotSensors, 0, robotSensors.length);
    offset += robotSensors.length;
    offset = putInt(result, offset, machineMotion.length);
    result.blit(offset, machineMotion, 0, machineMotion.length);
    offset += machineMotion.length;
    offset = putInt(result, offset, controllers.length);
    result.blit(offset, controllers, 0, controllers.length);
    offset += controllers.length;
    offset = putInt(result, offset, signals.length);
    result.blit(offset, signals, 0, signals.length);
    offset += signals.length;
    offset = putInt(result, offset, project.length);
    result.blit(offset, project, 0, project.length);
    offset += project.length;
    offset = putInt(result, offset, sheets.length);
    result.blit(offset, sheets, 0, sheets.length);
    offset += sheets.length;
    offset = putInt(result, offset, printing.length);
    result.blit(offset, printing, 0, printing.length);
    offset += printing.length;
    offset = putInt(result, offset, wireCutting.length);
    result.blit(offset, wireCutting, 0, wireCutting.length);
    offset += wireCutting.length;
    if (offset != result.length) throw "Scene artifact size mismatch";
    return result;
  }

  static function parseJson(source:String):JsonValue return switch Json.parse(source) {
    case Ok(value): value;
    case Err(error): throw 'Invalid scene artifact JSON: $error';
  };

  static function decodeProjectJson(raw:JsonValue):SceneArtifactProject {
    var obj = raw.asObject();
    if (obj == null) throw "Invalid artifact project settings";
    var variant:Null<String> = null;
    var variantValue = obj.field("variant");
    if (variantValue != null && variantValue != JsonValue.Null) {
      variant = variantValue.asText();
      if (variant == null || variant.trim().length == 0
        || variant.length > 500) throw "Invalid artifact project variant";
      for (i in 0...variant.length) if (variant.charCodeAt(i) == 0) throw "Invalid artifact project variant";
    }
    var parts = obj.array("dynamicParts"), motions = obj.array("motions");
    if (parts == null || motions == null) throw "Invalid artifact project settings";
    var dynamicParts:Array<String> = [];
    for (idValue in parts) {
      var id = idValue.asText();
      if (id == null) throw "Invalid project dynamic part";
      dynamicParts.push(id);
    }
    var tracks:Array<SceneArtifactProjectMotion> = [];
    for (motionValue in motions) {
      var motion = motionValue.asObject();
      if (motion == null) throw "Invalid project motion";
      var joint = motion.string("joint"), loop = motion.bool("loop"), rawKeys = motion.array("keys");
      if (joint == null || loop == null || rawKeys == null) throw "Invalid project motion";
      var keys:Array<{time:Float, position:Float}> = [];
      for (keyValue in rawKeys) {
        var key = keyValue.asObject();
        if (key == null) throw "Invalid project motion key";
        var time = key.number("time"), position = key.number("position");
        if (time == null || position == null) throw "Invalid project motion key";
        keys.push({time: time, position: position});
      }
      tracks.push({joint: joint, loop: loop, keys: keys});
    }
    for (field in ["initialView", "inspectionCameras", "hiddenPrefixes"]) if (obj.has(field))
      throw 'Removed project presentation field "$field"; use AssemblyPresentation';
    var sourcesValue = obj.field("sources");
    var sources:Null<materia.project.SceneSourceMap> = sourcesValue == null
      || sourcesValue == JsonValue.Null
      ? null : materia.project.SceneSourceMap.SceneSourceMaps.decodeJson(sourcesValue);
    var navValue = obj.field("navigation");
    var navigation:Null<Array<materia.project.SceneSourceMap.SceneNavigation>> = navValue == null
      || navValue == JsonValue.Null
      ? null : materia.project.SceneSourceMap.SceneSourceMaps.decodeNavigationJson(navValue);
    var histories:Null<Array<SceneArtifactHistory>> = null;
    var historiesValue = obj.field("histories");
    if (historiesValue != null && historiesValue != JsonValue.Null) {
      var rawHistories = historiesValue.asList();
      if (rawHistories == null || rawHistories.length > 256) throw "Invalid project histories";
      histories = [];
      for (entryValue in rawHistories) {
        var entry = entryValue.asObject();
        if (entry == null) throw "Invalid project history";
        var occurrence = entry.string("occurrence"), document = entry.string("document");
        if (occurrence == null || document == null || occurrence.length == 0 || document.length == 0
          || document.length > 1000000) throw "Invalid project history";
        histories.push({occurrence: occurrence, document: document});
      }
    }
    return {
      variant: variant,
      dynamicParts: dynamicParts,
      motions: tracks,
      sources: sources,
      navigation: navigation,
      histories: histories
    };
  }

  /** Decode the portable project settings without retaining dynamic JSON object graphs. */
  public static function decodeProject(raw:Dynamic):SceneArtifactProject
    return decodeProjectJson((raw is JsonValue) ? cast raw : CanonicalJson.toJsonValue(raw));


  public static function decode(source:Bytes):SceneArtifactData {
    if (source == null || source.length > SceneArtifact.MAX_BYTES) throw "Scene artifact is missing or too large";
    return new SceneArtifactReader(source).read();
  }

  /** Decode while borrowing mesh buffers from source. Keep source immutable while using the result.
	 * Views retain the source buffer; decode() still returns independent mesh buffers. */
  public static function decodeView(source:Bytes):SceneArtifactData {
    if (source == null || source.length > SceneArtifact.MAX_BYTES) throw "Scene artifact is missing or too large";
    return new SceneArtifactReader(source, true).read();
  }


  static function decodeControllers(raw:JsonValue):Array<SceneArtifactCellController> {
    function fail():Dynamic throw "Scene artifact controllers are invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function name(value:Null<JsonValue>):String {
      var result = value == null ? null : value.asText();
      return result != null ? result : fail();
    }
    function names(value:Null<JsonValue>):Array<String> {
      var list = value == null ? null : value.asList();
      if (list == null) return fail();
      return [for (item in list) name(item)];
    }
    function kind(value:Null<JsonValue>):CabinetKind return switch name(value) {
      case "robot": Robot;
      case "cnc": Cnc;
      case "pressBrake": PressBrake;
      case _: fail();
    };
    var list = raw.asList();
    if (list == null) return fail();
    return [for (itemValue in list) {
      var item = object(itemValue);
      {
        id:name(item.field("id")),
          kind:kind(item.field("kind")),
          joints:names(item.field("joints")),
          sensors:names(item.field("sensors")),
          channels:names(item.field("channels")),
          analogChannels:names(item.field("analogChannels"))
      };
    }];
  }

  static function decodeSignals(raw:JsonValue):Array<SceneArtifactCellSignal> {
    function fail():Dynamic throw "Scene artifact signals are invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function name(value:Null<JsonValue>):String {
      var result = value == null ? null : value.asText();
      return result != null ? result : fail();
    }
    function flag(value:Null<JsonValue>):Bool {
      var result = value == null ? null : value.asBool();
      return result != null ? result : fail();
    }
    function port(value:Null<JsonValue>):SceneArtifactSignalPort {
      var obj = object(value);
      return {controller: name(obj.field("controller")), port: name(obj.field("port"))};
    }
    var list = raw.asList();
    if (list == null) return fail();
    return [for (itemValue in list) {
      var item = object(itemValue);
      {
        name:name(item.field("name")),
          from:port(item.field("from")),
          to:port(item.field("to")),
          analog:flag(item.field("analog"))
      };
    }];
  }

  /**
	 * The robot controller that carries `tool`: the one driving a joint on the path from the tool (or, for a
	 * changeable tool, its changer master) to the assembly root. Null without modelled controllers or when none does.
	 */

  static function decodeRobotSensors(decoded:JsonValue):Array<SceneArtifactRobotSensor> {
    function fail():Dynamic throw "Scene artifact robot sensors are invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function text(value:JsonObject, name:String):String {
      var item = value.string(name);
      return item != null ? item : fail();
    }
    function number(value:JsonObject, name:String):Float {
      var item = value.number(name);
      return item != null ? item : fail();
    }
    function integer(value:JsonObject, name:String):Int {
      var item = number(value, name);
      return item == Math.ffloor(item) && Math.abs(item) < 2147483648.0 ? item.toInt() : fail();
    }
    function optionalNumber(value:JsonObject, name:String):Null<Float> {
      var item = value.field(name);
      if (item == null || item == JsonValue.Null) return null;
      var num = item.asNumber();
      return num != null ? num : fail();
    }
    var list = decoded.asList();
    if (list == null) return fail();
    return [for (rawValue in list) {
      var raw = object(rawValue);
      var mount = object(raw.field("mount"));
      var sensor:SceneArtifactRobotSensor = {
        kind: text(raw, "kind"),
        id: text(raw, "id"),
        mount: {occurrence: text(mount, "occurrence"), connector: text(mount, "connector")},
        updateRate: optionalNumber(raw, "updateRate")
      };
      var lidarVal = raw.field("lidar");
      if (lidarVal != null && lidarVal != JsonValue.Null) {
        var lidar = object(lidarVal);
        sensor.lidar = {rayCount: integer(lidar, "rayCount"), maxRange: number(lidar, "maxRange")};
      }
      var cameraVal = raw.field("camera");
      if (cameraVal != null && cameraVal != JsonValue.Null) {
        var camera = object(cameraVal);
        sensor.camera = {
          width: integer(camera, "width"),
          height: integer(camera, "height"),
          fx: number(camera, "fx"),
          fy: number(camera, "fy"),
          cx: number(camera, "cx"),
          cy: number(camera, "cy"),
          nearPlane: number(camera, "nearPlane"),
          farPlane: number(camera, "farPlane"),
          imageNoise: number(camera, "imageNoise"),
          depthNoiseConstant: number(camera, "depthNoiseConstant"),
          depthNoiseQuadratic: number(camera, "depthNoiseQuadratic"),
          depthQuantization: number(camera, "depthQuantization")
        };
      }
      var laserVal = raw.field("laser");
      if (laserVal != null && laserVal != JsonValue.Null) {
        var laser = object(laserVal);
        function vector(value:JsonObject, name:String):Array<Float> {
          var fieldVal = value.field(name);
          var items = fieldVal == null ? null : fieldVal.asList();
          if (items == null) return fail();
          return [for (item in items) {
            var num = item.asNumber();
            num != null ? num : fail();
          }];
        }
        sensor.laser = {
          width: integer(laser, "width"),
          height: integer(laser, "height"),
          fovY: number(laser, "fovY"),
          nearMeters: number(laser, "nearMeters"),
          farMeters: number(laser, "farMeters"),
          sheetNormal: vector(laser, "sheetNormal"),
          sheetOffsetMeters: number(laser, "sheetOffsetMeters"),
          transverseAxis: vector(laser, "transverseAxis"),
          maxSurfaceStepMeters: number(laser, "maxSurfaceStepMeters"),
          deliveryLatencySeconds: number(laser, "deliveryLatencySeconds")
        };
      }
      sensor;
    }];
  }



  /** A print job from its JSON section, typed field by field. */
  static function decodePrinting(decodedValue:JsonValue):SceneArtifactPrinting {
    function fail():Dynamic throw "Scene artifact print job is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function array(value:Null<JsonValue>):Array<JsonValue> {
      var result = value == null ? null : value.asList();
      return result != null ? result : fail();
    }
    function number(value:Null<JsonValue>):Float {
      var result = value == null ? null : value.asNumber();
      return result != null ? result : fail();
    }
    function field(value:JsonObject, name:String):Float return number(value.field(name));
    function text(value:JsonObject, name:String):String {
      var item = value.string(name);
      return item != null ? item : fail();
    }
    function flag(value:JsonObject, name:String):Bool {
      var item = value.bool(name);
      return item != null ? item : fail();
    }
    function integer(value:JsonObject, name:String):Int {
      var result = field(value, name);
      return result == Math.floor(result) ? result.toInt() : fail();
    }
    var decoded = object(decodedValue);
    var controller = object(decoded.field("controller"));
    var job:SceneArtifactPrinting = {source: text(decoded, "source"),
      axes: [for (axis in array(decoded.field("axes"))) {
        var s = axis.asText();
        s != null ? s : fail();
      }],
        extruder: text(decoded, "extruder"),
        filamentDiameter: field(decoded, "filamentDiameter"),
        gearRadius: field(decoded, "gearRadius"),
        maxFlow: field(decoded, "maxFlow"),
        pressureAdvance: field(decoded, "pressureAdvance"),
        pressureAdvanceWindow: field(decoded, "pressureAdvanceWindow"),
        meltLag: field(decoded, "meltLag"),
        rampLength: field(decoded, "rampLength"),
        minExtrusionTemperature: field(decoded, "minExtrusionTemperature"),
        heaters: [for (rawValue in array(decoded.field("heaters"))) {
      var raw = object(rawValue);
      var heater:SceneArtifactHeater = {
        name: text(raw, "name"),
        sensor: text(raw, "sensor"),
        slot: integer(raw, "slot"),
        mount: text(raw, "mount"),
        target: text(raw, "target"),
        feedsExtruder: flag(raw, "feedsExtruder"),
        r0Ohm: field(raw, "r0Ohm"),
        t0Celsius: field(raw, "t0Celsius"),
        beta: field(raw, "beta"),
        pullupOhm: field(raw, "pullupOhm"),
        vRef: field(raw, "vRef"),
        kp: field(raw, "kp"),
        ki: field(raw, "ki"),
        kd: field(raw, "kd"),
        maxDuty: field(raw, "maxDuty"),
        maxTemperature: field(raw, "maxTemperature"),
        bandCelsius: field(raw, "bandCelsius"),
        pidRangeCelsius: field(raw, "pidRangeCelsius"),
        gainWindowSeconds: field(raw, "gainWindowSeconds"),
        gainMinCelsius: field(raw, "gainMinCelsius"),
        hysteresisCelsius: field(raw, "hysteresisCelsius"),
        hysteresisWindowSeconds: field(raw, "hysteresisWindowSeconds"),
        heatCapacity: field(raw, "heatCapacity"),
        power: field(raw, "power"),
        loss: field(raw, "loss"),
        fanLoss: field(raw, "fanLoss"),
        ambient: field(raw, "ambient")
      };
      var fanValue = raw.field("fan");
      if (fanValue != null && fanValue != JsonValue.Null) {
        var fan = fanValue.asText();
        heater.fan = fan != null ? fan : fail();
      }
      heater;
    }],
      controller: {stepTickHz: integer(controller, "stepTickHz")}};
    var depositValue = decoded.field("deposit");
    if (depositValue != null && depositValue != JsonValue.Null) {
      var deposit = depositValue.asText();
      job.deposit = deposit != null ? deposit : fail();
    }
    var shapingValue = decoded.field("shaping");
    if (shapingValue != null && shapingValue != JsonValue.Null) job.shaping = [for (rawValue in array(shapingValue)) {
      var raw = object(rawValue);
      {
        axis:text(raw, "axis"),
          kind:text(raw, "kind"),
          frequency:field(raw, "frequency"),
          damping:field(raw, "damping")
      };
    }];
    return job;
  }


  static function decodeRobotTools(decoded:JsonValue):Array<SceneArtifactRobotTool> {
    function fail():Dynamic throw "Scene artifact robot tools are invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function text(value:JsonObject, name:String):String {
      var item = value.string(name);
      return item != null ? item : fail();
    }
    function members(value:JsonObject, name:String):Array<String> {
      var raw = value.array(name);
      if (raw == null) return fail();
      return [for (item in raw) {
        var s = item.asText();
        s != null ? s : fail();
      }];
    }
    function number(value:JsonObject, name:String):Float {
      var item = value.number(name);
      return item != null ? item : fail();
    }
    var list = decoded.asList();
    if (list == null) return fail();
    return [for (rawValue in list) {
      var raw = object(rawValue);
      var contact = object(raw.field("contact"));
      var tool:SceneArtifactRobotTool = {
        kind: text(raw, "kind"),
        members: members(raw, "members"),
        contact: {occurrence: text(contact, "occurrence"), connector: text(contact, "connector")},
        channel: text(raw, "channel")
      };
      var sensorVal = raw.field("sensor");
      if (sensorVal != null && sensorVal != JsonValue.Null) tool.sensor = text(raw, "sensor");
      var controllerVal = raw.field("controller");
      if (controllerVal != null && controllerVal != JsonValue.Null) tool.controller = text(raw, "controller");
      var gripperVal = raw.field("gripper");
      if (gripperVal != null && gripperVal != JsonValue.Null) {
        var gripper = object(gripperVal);
        tool.gripper = {
          padMembers: members(gripper, "padMembers"),
          envelopeMembers: members(gripper, "envelopeMembers"),
          minimumPartWidthMm: number(gripper, "minimumPartWidthMm"),
          nominalPartWidthMm: number(gripper, "nominalPartWidthMm"),
          maximumPartWidthMm: number(gripper, "maximumPartWidthMm"),
          fingerLengthMm: number(gripper, "fingerLengthMm"),
          fingerPadFrictionCoefficient: number(gripper, "fingerPadFrictionCoefficient"),
          fingerPadTorsionalFrictionMm: number(gripper, "fingerPadTorsionalFrictionMm")
        };
      }
      var driverVal = raw.field("screwdriver");
      if (driverVal != null && driverVal != JsonValue.Null) {
        var driver = object(driverVal);
        var bit = object(driver.field("bit"));
        tool.screwdriver = {
          bit: {kind: text(bit, "kind"), size: text(bit, "size")},
          bitMember: text(driver, "bitMember"),
          directionChannel: text(driver, "directionChannel"),
          programChannel: text(driver, "programChannel"),
          vacuumChannel: text(driver, "vacuumChannel"),
          feedJoint: text(driver, "feedJoint"),
          spindleJoint: text(driver, "spindleJoint"),
          strokeEncoder: text(driver, "strokeEncoder"),
          maxTorque: number(driver, "maxTorque"),
          maxSpeed: number(driver, "maxSpeed"),
          strokeMm: number(driver, "strokeMm"),
          springRate: number(driver, "springRate")
        };
      }
      var welderVal = raw.field("torch");
      if (welderVal != null && welderVal != JsonValue.Null) {
        var welder = object(welderVal);
        var work = welder.array("groundedWork");
        if (work == null) return fail();
        tool.torch = {wireSpeedChannel: text(welder, "wireSpeedChannel"),
          voltageChannel: text(welder, "voltageChannel"),
          groundedWork: [for (id in work) {
            var s = id.asText();
            s != null ? s : fail();
          }],
            maxCurrentA: number(welder, "maxCurrentA"),
            efficiency: number(welder, "efficiency"),
            wireDiameterMm: number(welder, "wireDiameterMm"),
            stickoutMm: number(welder, "stickoutMm"),
            maxWireSpeedMPerMin: number(welder, "maxWireSpeedMPerMin"),
            depositionEfficiency: number(welder, "depositionEfficiency")};
      }
      var suctionVal = raw.field("suction");
      if (suctionVal != null && suctionVal != JsonValue.Null) {
        var suction = object(suctionVal);
        tool.suction = {
          sealedVacuumKpa: number(suction, "sealedVacuumKpa"),
          graspThresholdKpa: number(suction, "graspThresholdKpa"),
          pickupPressDepthMetres: number(suction, "pickupPressDepthMetres")
        };
      }
      var suctionContactsVal = raw.field("suctionContacts");
      if (suctionContactsVal != null && suctionContactsVal != JsonValue.Null) {
        var cups = suctionContactsVal.asList();
        if (cups == null) return fail();
        tool.suctionContacts = [for (cupVal in cups) {
          var cup = object(cupVal);
          {
            occurrence:text(cup, "occurrence"), connector:text(cup, "connector")
          };
        }];
      }
      tool;
    }];
  }


  static function projectRecord(project:SceneArtifactProject):Dynamic {
    var fields:Array<std.json.JsonField> = [];
    var source = CanonicalJson.toJsonValue(project).asObject();
    if (source != null) {
      for (entry in source) {
        if (entry.name == "histories" && project.histories != null) {
          fields.push(new std.json.JsonField("histories", JsonValue.List([
            for (history in project.histories)
              JsonValue.Object(JsonObject.of([
                new std.json.JsonField("occurrence", JsonValue.Text(history.occurrence)),
                new std.json.JsonField("document", parseJson(history.document))
              ]))
          ])));
        } else {
          fields.push(entry);
        }
      }
    }
    return JsonValue.Object(JsonObject.of(fields));
  }

  /** Mission envelopes retain their ordinary fields; wire invocations use their explicit IDs. */
  static function encodeMission(mission:SceneArtifactMission):String {
    var obj = CanonicalJson.toJsonValue(mission).asObject();
    var parts:Array<String> = [];
    if (obj != null) for (entry in obj) if (entry.name != "steps"
      && entry.name != "screwFeeders" && entry.name != "blowFeeds") parts.push(CanonicalJson.write(entry.name) + ":"
      + CanonicalJson.writeJson(entry.value));
    if (mission.blowFeeds != null) parts.push('"blowFeeds":'
      + SceneWireJson.preserveNumbers(JsonWire.encode(mission.blowFeeds)));
    if (mission.screwFeeders != null) parts.push('"screwFeeders":'
      + SceneWireJson.preserveNumbers(JsonWire.encode(mission.screwFeeders)));
    var steps:Array<String> = [];
    for (step in mission.steps) {
      var stepObj = CanonicalJson.toJsonValue(step).asObject();
      var stepParts:Array<String> = [];
      if (stepObj != null) for (entry in stepObj) if (entry.name != "screw")
        stepParts.push(CanonicalJson.write(entry.name)
        + ":" + CanonicalJson.writeJson(entry.value));
      var invocation = step.screw;
      if (invocation != null) stepParts.push('"screw":' + SceneWireJson.preserveNumbers(JsonWire.encode(invocation)));
      else if (stepObj != null && stepObj.has("screw")) stepParts.push('"screw":null');
      steps.push("{" + stepParts.join(",") + "}");
    }
    parts.push('"steps":[' + steps.join(",") + "]");
    return "{" + parts.join(",") + "}";
  }


  static function decodeWeld(rawValue:JsonValue):SceneArtifactWeld {
    function fail():Dynamic throw "Scene artifact weld is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function number(value:JsonObject, name:String):Float {
      var item = value.number(name);
      return item != null ? item : fail();
    }
    function numbers(value:Null<JsonValue>, count:Int):Array<Float> {
      var list = value == null ? null : value.asList();
      if (list == null || list.length != count) return fail();
      return [for (item in list) {
        var n = item.asNumber();
        n != null ? n : fail();
      }];
    }
    function pose(value:Null<JsonValue>):SceneArtifactTorchPose {
      var obj = object(value);
      return {
        position: numbers(obj.field("position"), 3),
        rotation: numbers(obj.field("rotation"), 4)
      };
    }
    function seamFaces(value:Null<JsonValue>):Array<SceneArtifactWeldFace> {
      var list = value == null ? null : value.asList();
      if (list == null) return fail();
      var result:Array<SceneArtifactWeldFace> = [];
      for (itemValue in list) {
        var item = object(itemValue);
        var member = item.string("member"), face = item.string("face");
        if (member == null || face == null) return fail();
        result.push({member: member, face: face});
      }
      return result;
    }
    function segment(itemValue:JsonValue):SceneArtifactWeldSegment {
      var item = object(itemValue);
      var kind = item.string("kind"), seam = item.string("seam"), joint = item.string("joint");
      var normals = item.array("normals");
      if (kind == null || seam == null || joint == null || normals == null) return fail();
      return {
        kind: kind,
        seam: seam,
        faces: seamFaces(item.field("faces")),
        joint: joint,
        start: pose(item.field("start")),
        stop: pose(item.field("stop")),
        normals: [for (normal in normals) numbers(normal, 3)]
      };
    }
    var raw = object(rawValue);
    var metal = raw.string("metal"), path = raw.array("path"), passes = raw.array("passes");
    if (metal == null || passes == null || raw.has("process")) return fail();
    if (path == null) return fail();
    var segments:Array<SceneArtifactWeldSegment> = [for (item in path) segment(item)];
    var frameValue = raw.field("frame");
    var frame:Null<String> = null;
    if (frameValue != null && frameValue != JsonValue.Null) {
      frame = frameValue.asText();
      if (frame == null) return fail();
    }
    var decodedPasses:Array<SceneArtifactWeldPass> = [for (itemValue in passes) {
      var item = object(itemValue);
      var name = item.string("name"), process = item.object("process");
      if (name == null || process == null) return fail();
      var pass:SceneArtifactWeldPass = {
        name: name,
        offset: numbers(item.field("offset"), 2),
        interpassDwell: number(item, "interpassDwell"),
        process: {
          wireSpeed: number(process, "wireSpeed"),
          voltage: number(process, "voltage"),
          travelSpeed: number(process, "travelSpeed"),
          approach: number(process, "approach"),
          startDwell: number(process, "startDwell"),
          craterDwell: number(process, "craterDwell"),
          burnback: number(process, "burnback")
        }
      };
      var weaveValue = item.field("weave");
      if (weaveValue != null && weaveValue != JsonValue.Null) {
        var weave = object(weaveValue);
        var pattern = weave.string("pattern");
        if (pattern == null) return fail();
        pass.weave = {
          pattern: pattern,
          amplitude: number(weave, "amplitude"),
          cyclesPerMetre: number(weave, "cyclesPerMetre"),
          edgeDwell: number(weave, "edgeDwell")
        };
      }
      pass;
    }];
    var weld:SceneArtifactWeld = {metal: metal, path: segments, legSize: number(raw, "legSize"), passes: decodedPasses};
    if (frame != null) weld.frame = frame;
    var trackingVal = raw.field("trackingSensor");
    if (trackingVal != null && trackingVal != JsonValue.Null) {
      var tracking = raw.string("trackingSensor");
      if (tracking == null) return fail();
      weld.trackingSensor = tracking;
    }
    return weld;
  }

  /** A mission from its JSON section, typed field by field. */
  static function decodePowerUpOffsets(decoded:JsonValue):Array<SceneArtifactPowerUpOffset> {
    var list = decoded.asList();
    if (list == null) throw "Power-up offsets require an array";
    return [for (rawValue in list) {
      var raw = rawValue.asObject();
      if (raw == null) throw "Power-up offset is null";
      for (entry in raw) if (entry.name != "joint"
        && entry.name != "offset") throw 'Unknown power-up offset field "${entry.name}"';
      var joint = raw.string("joint"), offset = raw.number("offset");
      if (joint == null || offset == null) throw "Power-up offset requires joint name and SI number";
      {
        joint:joint, offset:offset
      };
    }];
  }

  static function decodePowerUpSideOffsets(decoded:JsonValue):Array<SceneArtifactPowerUpSideOffset> {
    var list = decoded.asList();
    if (list == null) throw "Power-up side offsets require an array";
    return [for (rawValue in list) {
      var raw = rawValue.asObject();
      if (raw == null) throw "Power-up side offset is null";
      for (entry in raw) if (entry.name != "homeSwitch"
        && entry.name != "offset") throw 'Unknown power-up side offset field "${entry.name}"';
      var id = raw.string("homeSwitch"), offset = raw.number("offset");
      if (id == null || offset == null) throw "Power-up side offset requires a switch ID and SI number";
      {
        homeSwitch:id, offset:offset
      };
    }];
  }


  static function decodeScrewEntrySearch(rawValue:JsonValue):SceneArtifactScrewEntrySearch {
    function fail():Dynamic throw "Scene artifact screw entry-search profile is invalid";
    var raw = rawValue.asObject();
    if (raw == null) return fail();
    var obj = raw;
    function number(name:String):Float {
      var value = obj.number(name);
      return value != null ? value : fail();
    }
    function vector(name:String):Array<Float> {
      var value = obj.array(name);
      if (value == null || value.length != 6) return fail();
      return [for (component in value) {
        var n = component.asNumber();
        n != null ? n : fail();
      }];
    }
    var sensor = obj.string("sensor");
    var samples = obj.int("confirmationSamples");
    if (sensor == null || samples == null) return fail();
    return {
      sensor: sensor,
      maximumAgeSeconds: number("maximumAgeSeconds"),
      contactForceN: number("contactForceN"),
      contactThresholdN: number("contactThresholdN"),
      confirmationSamples: samples,
      virtualMass: vector("virtualMass"),
      damping: vector("damping"),
      maximumLinearSpeed: number("maximumLinearSpeed"),
      maximumAngularSpeed: number("maximumAngularSpeed"),
      maximumStepSeconds: number("maximumStepSeconds"),
      approachSpeed: number("approachSpeed"),
      maximumForceN: number("maximumForceN"),
      maximumTorqueNm: number("maximumTorqueNm"),
      maximumTravelMeters: number("maximumTravelMeters"),
      maximumTravelRadians: number("maximumTravelRadians"),
      maximumRunSeconds: number("maximumRunSeconds"),
      regionHalfUMeters: number("regionHalfUMeters"),
      regionHalfVMeters: number("regionHalfVMeters"),
      spiralRadiusMeters: number("spiralRadiusMeters"),
      spiralPitchMeters: number("spiralPitchMeters"),
      spiralSpeed: number("spiralSpeed"),
      spiralTrackingGainPerSecond: number("spiralTrackingGainPerSecond"),
      spiralTrackingToleranceMeters: number("spiralTrackingToleranceMeters"),
      entryAdvanceMeters: number("entryAdvanceMeters"),
      stallSeconds: number("stallSeconds")
    };
  }

  static function decodeScrewEngagement(rawValue:JsonValue):SceneArtifactScrewEngagement {
    function fail():Dynamic throw "Scene artifact screw engagement is invalid";
    var raw = rawValue.asObject();
    if (raw == null) return fail();
    var mode = raw.string("mode");
    if (mode == null) return fail();
    var result:SceneArtifactScrewEngagement = {mode: mode};
    var maximumAxialForce = raw.field("maximumAxialForceN");
    if (maximumAxialForce != null && maximumAxialForce != JsonValue.Null) {
      var n = maximumAxialForce.asNumber();
      if (n == null) return fail();
      result.maximumAxialForceN = n;
    }
    var stiffness = raw.field("threadStiffnessNPerM");
    if (stiffness != null && stiffness != JsonValue.Null) {
      var n = stiffness.asNumber();
      if (n == null) return fail();
      result.threadStiffnessNPerM = n;
    }
    return result;
  }

  static function decodeToolChanger(rawValue:JsonValue):SceneArtifactToolChanger {
    function fail():Dynamic throw "Scene artifact tool changer is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function name(value:Null<JsonValue>):String {
      var result = value == null ? null : value.asText();
      return result != null ? result : fail();
    }
    function place(value:Null<JsonValue>):SceneArtifactPlace {
      var obj = object(value);
      return {occurrence: name(obj.field("occurrence")), connector: name(obj.field("connector"))};
    }
    var raw = object(rawValue);
    var identity = raw.array("identityInputs");
    var tools = raw.array("tools");
    if (identity == null || tools == null) return fail();
    var initial = raw.string("initialToolId");
    var output = raw.string("lockOutput");
    var locked = raw.string("lockedInput");
    var age = raw.number("maximumObservationAgeSeconds");
    if (initial == null || output == null || locked == null || age == null) return fail();
    return {master: place(raw.field("master")),
      lockOutput: output,
      lockedInput: locked,
      identityInputs: [for (input in identity) name(input)],
      initialToolId: initial,
      maximumObservationAgeSeconds: age,
      tools: [for (itemValue in tools) {
        var item = object(itemValue);
        var id = item.string("id"), channel = item.string("channel");
        var occurrence = item.string("occurrence"), connector = item.string("connector");
        var code = item.int("identityCode");
        if (id == null || channel == null || occurrence == null || connector == null || code == null) return fail();
        {
          id:id,
            channel:channel,
            occurrence:occurrence,
            connector:connector,
            dock:place(item.field("dock")),
            identityCode:code
        };
      }]};
  }

  static function decodeMission(decodedValue:JsonValue):SceneArtifactMission {
    function fail():Dynamic throw "Scene artifact mission is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function number(value:JsonObject, name:String):Float {
      var item = value.number(name);
      return item != null ? item : fail();
    }
    function place(value:Null<JsonValue>):SceneArtifactPlace {
      var obj = object(value);
      var occurrence = obj.string("occurrence"), connector = obj.string("connector");
      if (occurrence == null || connector == null) return fail();
      return {occurrence: occurrence, connector: connector};
    }
    function bool(value:JsonObject, name:String):Bool {
      var item = value.bool(name);
      return item != null ? item : fail();
    }
    function missionPose(value:Null<JsonValue>):SceneArtifactTorchPose {
      var obj = object(value);
      var position = obj.array("position"), rotation = obj.array("rotation");
      if (position == null || position.length != 3 || rotation == null || rotation.length != 4) return fail();
      return {position: [for (item in position) {
        var n = item.asNumber();
        n != null ? n : fail();
      }],
        rotation: [for (item in rotation) {
        var n = item.asNumber();
        n != null ? n : fail();
      }]};
    }
    var decoded = object(decodedValue);
    var steps = decoded.array("steps");
    if (steps == null) return fail();
    var mission:SceneArtifactMission = {steps: [for (rawValue in steps) {
      var raw = object(rawValue);
      var kind = raw.string("kind");
      if (kind == null) return fail();
      var step:SceneArtifactMissionStep = {kind: kind};
      var configurationValue = raw.field("configuration");
      if (configurationValue != null && configurationValue != JsonValue.Null) {
        var configuration = object(configurationValue);
        var shoulder = configuration.string("shoulder"),
          elbow = configuration.string("elbow"),
          wrist = configuration.string("wrist");
        if (shoulder == null || elbow == null || wrist == null) return fail();
        var pin:SceneArtifactArmConfiguration = {shoulder: shoulder, elbow: elbow, wrist: wrist};
        var turnsValue = configuration.field("turns");
        if (turnsValue != null && turnsValue != JsonValue.Null) {
          var turns = turnsValue.asList();
          if (turns == null) return fail();
          pin.turns = [for (turn in turns) {
            switch turn {
              case Integer(v) if (v >= -2147483648 && v <= 2147483647): v.toInt();
              case Number(v) if (v >= -2147483648.0 && v <= 2147483647.0 && Math.floor(v) == v): v.toInt();
              case _: fail();
            }
          }];
        }
        step.configuration = pin;
      }
      var poseValue = raw.field("pose");
      if (poseValue != null && poseValue != JsonValue.Null) {
        var pose = object(poseValue);
        step.pose = {x: number(pose, "x"), y: number(pose, "y"), yaw: number(pose, "yaw")};
      }
      var atValue = raw.field("at");
      if (atValue != null && atValue != JsonValue.Null) step.at = place(atValue);
      var yawValue = raw.field("yaw");
      if (yawValue != null && yawValue != JsonValue.Null) step.yaw = number(raw, "yaw");
      var toolYawValue = raw.field("toolYaw");
      if (toolYawValue != null && toolYawValue != JsonValue.Null) step.toolYaw = number(raw, "toolYaw");
      var graspValue = raw.field("grasp");
      if (graspValue != null && graspValue != JsonValue.Null) {
        var grasp = object(graspValue);
        step.grasp = {
          x: number(grasp, "x"),
          y: number(grasp, "y"),
          z: number(grasp, "z"),
          qx: number(grasp, "qx"),
          qy: number(grasp, "qy"),
          qz: number(grasp, "qz"),
          qw: number(grasp, "qw")
        };
      }
      var targetsValue = raw.field("joints");
      if (targetsValue != null && targetsValue != JsonValue.Null) {
        var targets = targetsValue.asList();
        if (targets == null) return fail();
        step.joints = [for (targetValue in targets) {
          var target = object(targetValue);
          var joint = target.string("joint");
          if (joint == null) return fail();
          {
            joint:joint, position:number(target, "position")
          };
        }];
      }
      var weldValue = raw.field("weld");
      if (weldValue != null && weldValue != JsonValue.Null) step.weld = decodeWeld(weldValue);
      var screwValue = raw.field("screw");
      if (screwValue != null && screwValue != JsonValue.Null) {
        var invocation = SceneScrewInvocation.decode(Json.print(screwValue));
        step.screw = invocation;
      }
      var contactValue = raw.field("contactWork");
      if (contactValue != null && contactValue != JsonValue.Null) step.contactWork =
        SceneContactRegistration.decode(contactValue);
      var lookValue = raw.field("look");
      if (lookValue != null && lookValue != JsonValue.Null) {
        var look = object(lookValue);
        var camera = look.string("camera"), target = look.string("target"), purpose = look.string("purpose");
        if (camera == null || target == null || purpose == null) return fail();
        var view:SceneArtifactLook = {camera: camera, target: target, purpose: purpose};
        var markersValue = look.field("markers");
        if (markersValue != null && markersValue != JsonValue.Null) {
          var markers = markersValue.asList();
          if (markers == null) return fail();
          view.markers = [for (marker in markers) {
            var s = marker.asText();
            s != null ? s : fail();
          }];
        }
        var sitesValue = look.field("sites");
        if (sitesValue != null && sitesValue != JsonValue.Null) {
          var sites = sitesValue.asList();
          if (sites == null) return fail();
          view.sites = [for (siteValue in sites) {
            var site = object(siteValue);
            var region = site.array("regionMm");
            if (region == null) return fail();
            var checked:SceneArtifactLookSite = {at: place(site.field("at")),
              regionMm: [for (size in region) {
                var n = size.asNumber();
                n != null ? n : fail();
              }]};
            var partValue = site.field("part");
            if (partValue != null && partValue != JsonValue.Null) {
              var part = partValue.asText();
              if (part == null) return fail();
              checked.part = part;
            }
            checked;
          }];
        }
        step.look = view;
      }
      var signalValue = raw.field("signal");
      if (signalValue != null && signalValue != JsonValue.Null) {
        var signal = object(signalValue);
        var name = signal.string("name");
        if (name == null) return fail();
        step.signal = {name: name, value: bool(signal, "value")};
      }
      var waitForValue = raw.field("waitFor");
      if (waitForValue != null && waitForValue != JsonValue.Null) {
        var waitFor = object(waitForValue);
        var name = waitFor.string("name");
        if (name == null) return fail();
        var wait:SceneArtifactMissionWait = {
          name: name,
          value: bool(waitFor, "value"),
          timeout: number(waitFor, "timeout")
        };
        step.waitFor = wait;
        var retryValue = waitFor.field("retryStep");
        if (retryValue != null && retryValue != JsonValue.Null) {
          var retry = number(waitFor, "retryStep");
          if (retry < 0 || retry != retry.toInt()) return fail();
          wait.retryStep = retry.toInt();
        }
        var alarmValue = waitFor.field("alarm");
        if (alarmValue != null && alarmValue != JsonValue.Null) {
          var code = number(waitFor, "alarm");
          if (code <= 0 || code != code.toInt()) fail();
          wait.alarm = code.toInt();
        }
      }
      var posesValue = raw.field("poses");
      if (posesValue != null && posesValue != JsonValue.Null) {
        var poses = posesValue.asList();
        if (poses == null) return fail();
        step.poses = [for (waypointValue in poses) {
          var waypoint = object(waypointValue);
          var result:SceneArtifactMissionWaypoint = {};
          var waypointJointsValue = waypoint.field("joints");
          if (waypointJointsValue != null && waypointJointsValue != JsonValue.Null) {
            var waypointJoints = waypointJointsValue.asList();
            if (waypointJoints == null) return fail();
            result.joints = [for (targetValue in waypointJoints) {
              var target = object(targetValue);
              var joint = target.string("joint");
              if (joint == null) return fail();
              {
                joint:joint, position:number(target, "position")
              };
            }];
          }
          var targetPoseValue = waypoint.field("pose");
          if (targetPoseValue != null && targetPoseValue != JsonValue.Null) result.pose = missionPose(targetPoseValue);
          result;
        }];
      }
      var timeoutValue = raw.field("timeoutSeconds");
      if (timeoutValue != null && timeoutValue != JsonValue.Null) step.timeoutSeconds = number(raw, "timeoutSeconds");
      var approachValue = raw.field("approachDistance");
      if (approachValue != null && approachValue != JsonValue.Null) step.approachDistance =
        number(raw, "approachDistance");
      var toolValue = raw.field("tool");
      if (toolValue != null && toolValue != JsonValue.Null) {
        var tool = toolValue.asText();
        if (tool == null || tool.length == 0) fail();
        step.tool = tool;
      }
      var targetToolIdValue = raw.field("targetToolId");
      if (targetToolIdValue != null && targetToolIdValue != JsonValue.Null) {
        var targetToolId = targetToolIdValue.asText();
        if (targetToolId == null || targetToolId.length == 0) fail();
        step.targetToolId = targetToolId;
      }
      function floatList(value:Null<JsonValue>, count:Int):Array<Float> {
        var items = value == null ? null : value.asList();
        if (items == null || items.length != count) return fail();
        return [for (item in items) {
          var n = item.asNumber();
          n != null ? n : fail();
        }];
      }
      function intField(obj:JsonObject, name:String):Int {
        var item = obj.field(name);
        if (item == null) return fail();
        return switch item {
          case Integer(v) if (v >= -2147483648 && v <= 2147483647): v.toInt();
          case Number(v) if (v >= -2147483648.0 && v <= 2147483647.0 && Math.floor(v) == v): v.toInt();
          case _: fail();
        };
      }
      function decodeGrip(value:Null<JsonValue>):SceneArtifactSheetGrip {
        var g = object(value);
        return {
          wall: intField(g, "wall"),
          xMm: number(g, "xMm"),
          yMm: number(g, "yMm"),
          faceA: bool(g, "faceA"),
          rotation: number(g, "rotation")
        };
      }
      function decodeJointTargets(value:Null<JsonValue>):Array<SceneArtifactJointTarget> {
        var items = value == null ? null : value.asList();
        if (items == null) return fail();
        return [for (targetValue in items) {
          var target = object(targetValue);
          var joint = target.string("joint");
          if (joint == null) return fail();
          {
            joint:joint, position:number(target, "position")
          };
        }];
      }
      var toolRotationValue = raw.field("toolRotation");
      if (toolRotationValue != null && toolRotationValue != JsonValue.Null)
        step.toolRotation = floatList(toolRotationValue, 4);
      var approachAxisValue = raw.field("approachAxis");
      if (approachAxisValue != null && approachAxisValue != JsonValue.Null)
        step.approachAxis = floatList(approachAxisValue, 3);
      var bendValue = raw.field("bend");
      if (bendValue != null && bendValue != JsonValue.Null) {
        var b = object(bendValue);
        var stock = b.string("stock");
        if (stock == null) return fail();
        var orientObj = object(b.field("orientation"));
        var orientation:SceneArtifactBendOrientation = {
          faceAUp: bool(orientObj, "faceAUp"),
          reverse: bool(orientObj, "reverse"),
          bedCenterMm: number(orientObj, "bedCenterMm")
        };
        var ctrlObj = object(b.field("control"));
        var control:SceneArtifactBendControl = {
          creepSpeedMetresPerSecond: number(ctrlObj, "creepSpeedMetresPerSecond"),
          maximumCreepMetres: number(ctrlObj, "maximumCreepMetres"),
          phaseTimeoutSeconds: number(ctrlObj, "phaseTimeoutSeconds"),
          gain: number(ctrlObj, "gain"),
          maximumLinearSpeed: number(ctrlObj, "maximumLinearSpeed"),
          maximumAngularSpeed: number(ctrlObj, "maximumAngularSpeed"),
          maximumFollowDeviationMetres: number(ctrlObj, "maximumFollowDeviationMetres"),
          registrationDistanceMetres: number(ctrlObj, "registrationDistanceMetres"),
          registrationAngleRadians: number(ctrlObj, "registrationAngleRadians")
        };
        var bend:SceneArtifactBend = {
          stock: stock,
          bend: intField(b, "bend"),
          programStep: intField(b, "programStep"),
          orientation: orientation,
          grip: decodeGrip(b.field("grip")),
          registrationAxis: floatList(b.field("registrationAxis"), 3),
          control: control,
          registrationEntry: floatList(b.field("registrationEntry"), 3),
          withdrawalTranslation: floatList(b.field("withdrawalTranslation"), 3)
        };
        var clampRegripVal = b.field("clampRegrip");
        if (clampRegripVal != null && clampRegripVal != JsonValue.Null)
          bend.clampRegrip = decodeGrip(clampRegripVal);
        var clampApproachVal = b.field("clampApproach");
        if (clampApproachVal != null && clampApproachVal != JsonValue.Null)
          bend.clampApproach = decodeJointTargets(clampApproachVal);
        step.bend = bend;
      }
      var regripValue = raw.field("regrip");
      if (regripValue != null && regripValue != JsonValue.Null) {
        var r = object(regripValue);
        var stock = r.string("stock");
        if (stock == null) return fail();
        var regrip:SceneArtifactRegrip = {
          stock: stock,
          grip: decodeGrip(r.field("grip")),
          toolFrame: place(r.field("toolFrame"))
        };
        var regripApproachVal = r.field("approach");
        if (regripApproachVal != null && regripApproachVal != JsonValue.Null) {
          var waypoints = regripApproachVal.asList();
          if (waypoints == null) return fail();
          regrip.approach = [for (waypointValue in waypoints) {
            var waypoint = object(waypointValue);
            var wp:SceneArtifactMissionWaypoint = {};
            var wpJointsVal = waypoint.field("joints");
            if (wpJointsVal != null && wpJointsVal != JsonValue.Null) wp.joints = decodeJointTargets(wpJointsVal);
            var wpPoseVal = waypoint.field("pose");
            if (wpPoseVal != null && wpPoseVal != JsonValue.Null) wp.pose = missionPose(wpPoseVal);
            wp;
          }];
        }
        step.regrip = regrip;
      }
      step;
    }]};
    var loopValue = decoded.field("loop");
    if (loopValue != null && loopValue != JsonValue.Null) {
      var loop = loopValue.asBool();
      mission.loop = loop != null ? loop : fail();
    }
    var expectedDurationVal = decoded.field("expectedDurationSeconds");
    if (expectedDurationVal != null && expectedDurationVal != JsonValue.Null)
      mission.expectedDurationSeconds = number(decoded, "expectedDurationSeconds");
    var offsets = decoded.field("powerUpOffsets");
    if (offsets != null && offsets != JsonValue.Null) mission.powerUpOffsets = decodePowerUpOffsets(offsets);
    var sides = decoded.field("powerUpSideOffsets");
    if (sides != null && sides != JsonValue.Null) mission.powerUpSideOffsets = decodePowerUpSideOffsets(sides);
    var controllerIdValue = decoded.field("controllerId");
    if (controllerIdValue != null && controllerIdValue != JsonValue.Null) {
      var controllerId = controllerIdValue.asText();
      mission.controllerId = controllerId != null ? controllerId : fail();
    }
    var blow = decoded.field("blowFeeds");
    if (blow != null && blow != JsonValue.Null) mission.blowFeeds =
      materia.project.SceneBlowFeed.SceneBlowFeeds.decode(blow);
    var feeders = decoded.field("screwFeeders");
    if (feeders != null && feeders != JsonValue.Null) mission.screwFeeders =
      materia.project.SceneScrewFeeder.SceneScrewFeeders.decode(feeders);
    var search = decoded.field("screwEntrySearch");
    if (search != null && search != JsonValue.Null) mission.screwEntrySearch = decodeScrewEntrySearch(search);
    var engagement = decoded.field("screwEngagement");
    if (engagement != null && engagement != JsonValue.Null) mission.screwEngagement = decodeScrewEngagement(engagement);
    var changer = decoded.field("toolChanger");
    if (changer != null && changer != JsonValue.Null) mission.toolChanger = decodeToolChanger(changer);
    return mission;
  }


  static function decodeMobileBase(decodedValue:JsonValue):SceneArtifactMobileBase {
    function fail():Dynamic throw "Scene artifact mobile base is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    var decoded = object(decodedValue);
    function text(obj:JsonObject, name:String):String {
      var value = obj.string(name);
      return value != null ? value : fail();
    }
    function number(obj:JsonObject, name:String):Float {
      var value = obj.number(name);
      return value != null ? value : fail();
    }
    var base:SceneArtifactMobileBase = {
      leftWheel: text(decoded, "leftWheel"),
      rightWheel: text(decoded, "rightWheel"),
      wheelRadius: number(decoded, "wheelRadius"),
      trackWidth: number(decoded, "trackWidth"),
      maxLinearSpeed: number(decoded, "maxLinearSpeed"),
      maxAngularSpeed: number(decoded, "maxAngularSpeed"),
      maxLinearAcceleration: number(decoded, "maxLinearAcceleration"),
      maxAngularAcceleration: number(decoded, "maxAngularAcceleration")
    };
    var fpLen = decoded.field("footprintLength");
    if (fpLen != null && fpLen != JsonValue.Null) base.footprintLength = number(decoded, "footprintLength");
    var fpWid = decoded.field("footprintWidth");
    if (fpWid != null && fpWid != JsonValue.Null) base.footprintWidth = number(decoded, "footprintWidth");
    function floorPose(value:Null<JsonValue>):SceneArtifactFloorPose {
      var obj = object(value);
      return {x: number(obj, "x"), y: number(obj, "y"), yaw: number(obj, "yaw")};
    }
    var robotVal = decoded.field("robot");
    if (robotVal != null && robotVal != JsonValue.Null) base.robot = text(decoded, "robot");
    var origin = decoded.field("origin");
    if (origin != null && origin != JsonValue.Null) base.origin = floorPose(origin);
    var energyVal = decoded.field("energy");
    if (energyVal != null && energyVal != JsonValue.Null) {
      var energyRaw = object(energyVal);
      base.energy = {
        initialChargeFraction: number(energyRaw, "initialChargeFraction"),
        batteryOccurrence: text(energyRaw, "batteryOccurrence"),
        nominalVolts: number(energyRaw, "nominalVolts"),
        capacityWh: number(energyRaw, "capacityWh"),
        fullVoltage: number(energyRaw, "fullVoltage"),
        emptyVoltage: number(energyRaw, "emptyVoltage"),
        cutoffVoltage: number(energyRaw, "cutoffVoltage"),
        internalResistanceOhms: number(energyRaw, "internalResistanceOhms"),
        maxDischargeCurrentA: number(energyRaw, "maxDischargeCurrentA"),
        maxChargePowerW: number(energyRaw, "maxChargePowerW"),
        chargeEfficiency: number(energyRaw, "chargeEfficiency"),
        inverterContinuousWatts: number(energyRaw, "inverterContinuousWatts"),
        inverterEfficiency: number(energyRaw, "inverterEfficiency"),
        armSupplyEfficiency: number(energyRaw, "armSupplyEfficiency"),
        driveSupplyEfficiency: number(energyRaw, "driveSupplyEfficiency"),
        computerSupplyEfficiency: number(energyRaw, "computerSupplyEfficiency"),
        armDriveEfficiency: number(energyRaw, "armDriveEfficiency"),
        driveMotorEfficiency: number(energyRaw, "driveMotorEfficiency"),
        driveGearEfficiency: number(energyRaw, "driveGearEfficiency"),
        computerLoadWatts: number(energyRaw, "computerLoadWatts"),
        chargerOccurrence: text(energyRaw, "chargerOccurrence"),
        chargerPowerWatts: number(energyRaw, "chargerPowerWatts"),
        dockPose: floorPose(energyRaw.field("dockPose")),
        dockPositionToleranceMeters: number(energyRaw, "dockPositionToleranceMeters"),
        dockHeadingToleranceRadians: number(energyRaw, "dockHeadingToleranceRadians")
      };
    }
    return base;
  }


  static function decodeMachining(decodedValue:JsonValue):SceneArtifactMachining {
    function fail():Dynamic throw "Scene artifact machining job is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function text(value:Null<JsonValue>):String {
      var result = value == null ? null : value.asText();
      return result != null ? result : fail();
    }
    function number(value:Null<JsonValue>):Float {
      var result = value == null ? null : value.asNumber();
      return result != null ? result : fail();
    }
    function integer(value:Null<JsonValue>):Int {
      if (value == null) return fail();
      return switch value {
        case Integer(v) if (v >= -2147483648 && v <= 2147483647): v.toInt();
        case Number(v) if (v >= -2147483648.0 && v <= 2147483647.0 && Math.floor(v) == v): v.toInt();
        case _: fail();
      };
    }
    function list(value:Null<JsonValue>):Array<JsonValue> {
      var result = value == null ? null : value.asList();
      return result != null ? result : fail();
    }
    var decoded = object(decodedValue);
    var tools:Array<SceneArtifactTool> = [for (toolValue in list(decoded.field("tools"))) {
      var tool = object(toolValue);
      {
        number:integer(tool.field("number")),
          length:number(tool.field("length")),
          profile:[for (row in list(tool.field("profile")))[for (value in list(row)) number(value)]]
      };
    }];
    var machining:SceneArtifactMachining = {
      axes: [for (axis in list(decoded.field("axes"))) text(axis)],
      spindle: text(decoded.field("spindle")),
      channelScope: text(decoded.field("channelScope")),
      workOffset: [for (value in list(decoded.field("workOffset"))) number(value)],
      tools: tools,
      stocks: [for (stock in list(decoded.field("stocks"))) text(stock)]
    };
    var programVal = decoded.field("program");
    if (programVal != null && programVal != JsonValue.Null) machining.program = text(programVal);
    var programFileVal = decoded.field("programFile");
    if (programFileVal != null && programFileVal != JsonValue.Null) machining.programFile = text(programFileVal);
    var programShaVal = decoded.field("programSha256");
    if (programShaVal != null && programShaVal != JsonValue.Null) machining.programSha256 = text(programShaVal);
    var spacing = decoded.field("stockSpacing");
    if (spacing != null && spacing != JsonValue.Null) machining.stockSpacing = number(spacing);
    var workOffsets = decoded.field("workOffsets");
    if (workOffsets != null
      && workOffsets != JsonValue.Null) machining.workOffsets = [for (entryValue in list(workOffsets)) {
        var entry = object(entryValue);
        {
          number:integer(entry.field("number")),
            offset:[for (value in list(entry.field("offset"))) number(value)]
        };
      }];
    var targets = decoded.field("targets");
    if (targets != null && targets != JsonValue.Null) machining.targets = [for (entryValue in list(targets)) {
      var entry = object(entryValue);
      {
        id:text(entry.field("id")),
          part:text(entry.field("part")),
          stock:text(entry.field("stock")),
          position:[for (value in list(entry.field("position"))) number(value)],
          angle:number(entry.field("angle"))
      };
    }];
    var setupJoints = decoded.field("setupJoints");
    if (setupJoints != null
      && setupJoints != JsonValue.Null) machining.setupJoints = [for (conditionValue in list(setupJoints)) {
        var condition = object(conditionValue);
        {
          joint:text(condition.field("joint")),
            position:number(condition.field("position")),
            tolerance:number(condition.field("tolerance"))
        };
      }];
    var kinematicPreview = decoded.field("kinematicPreview");
    if (kinematicPreview != null && kinematicPreview != JsonValue.Null) {
      var flag = kinematicPreview.asBool();
      machining.kinematicPreview = flag != null ? flag : fail();
    }
    var missionValue = decoded.field("mission");
    if (missionValue != null && missionValue != JsonValue.Null) {
      var mission = object(missionValue);
      machining.mission = {id: text(mission.field("id")), label: text(mission.field("label"))};
    }
    var sacrificial = decoded.field("sacrificial");
    if (sacrificial != null && sacrificial != JsonValue.Null) machining.sacrificial = [
      for (id in list(sacrificial)) text(id)
    ];
    var toolPart = decoded.field("toolPart");
    if (toolPart != null && toolPart != JsonValue.Null) machining.toolPart = text(toolPart);
    var rotaryAxis = decoded.field("rotaryAxis");
    if (rotaryAxis != null && rotaryAxis != JsonValue.Null) machining.rotaryAxis = text(rotaryAxis);
    var loadedTool = decoded.field("loadedTool");
    if (loadedTool != null && loadedTool != JsonValue.Null) machining.loadedTool = integer(loadedTool);
    var target = decoded.field("target");
    if (target != null && target != JsonValue.Null) machining.target = text(target);
    var loop = decoded.field("loop");
    if (loop != null && loop != JsonValue.Null) {
      var flag = loop.asBool();
      machining.loop = flag != null ? flag : fail();
    }
    var controllerValue = decoded.field("controller");
    if (controllerValue != null && controllerValue != JsonValue.Null) {
      var controller = object(controllerValue);
      for (entry in controller) if (entry.name
        != "stepTickHz") throw 'Machining controller has an unknown field "${entry.name}"';
      machining.controller = {stepTickHz: integer(controller.field("stepTickHz"))};
    }
    var offsets = decoded.field("powerUpOffsets");
    if (offsets != null && offsets != JsonValue.Null) machining.powerUpOffsets = decodePowerUpOffsets(offsets);
    var sides = decoded.field("powerUpSideOffsets");
    if (sides != null && sides != JsonValue.Null) machining.powerUpSideOffsets = decodePowerUpSideOffsets(sides);
    var controllerId = decoded.field("controllerId");
    if (controllerId != null && controllerId != JsonValue.Null) machining.controllerId = text(controllerId);
    var loadPosition = decoded.field("loadPosition");
    if (loadPosition != null && loadPosition != JsonValue.Null) machining.loadPosition = [
      for (value in list(loadPosition)) number(value)
    ];
    return machining;
  }


  static function putInt(bytes:Bytes, offset:Int, value:Int):Int {
    bytes.set(offset, value);
    bytes.set(offset + 1, value >>> 8);
    bytes.set(offset + 2, value >>> 16);
    bytes.set(offset + 3, value >>> 24);
    return offset + 4;
  }
}

private class SceneArtifactReader {
  final source:Bytes;
  var offset:Int = 0;
  final borrowStreams:Bool;
  public function new(source:Bytes, borrowStreams:Bool = false) {
    this.source = source;
    this.borrowStreams = borrowStreams;
  }

  public function read():SceneArtifactData {
    for (expected in [77, 84, 82, 71]) if (readByte() != expected) throw "Scene artifact has an invalid signature";
    var version = readInt();
    if (version != SceneArtifact.VERSION)
      throw 'schema v$version is unsupported; expected v${SceneArtifact.VERSION}; rebuild the scene artifact from its project source';
    var metresPerUnit = readDouble();
    var lengthUnit = readText();
    var count = readInt();
    if (!Math.isFinite(metresPerUnit)
      || metresPerUnit <= 0.0 || count <= 0 || count > 1000) throw "Scene artifact has invalid units or part count";
    var ids = new Map<String, Bool>(), parts:Array<SceneArtifactPart> = [];
    for (_ in 0...count) {
      var id = readText(), name = readText();
      if (ids.exists(id)) throw 'Scene artifact has duplicate part ID "$id"';
      ids.set(id, true);
      var red = readFloat(), green = readFloat(), blue = readFloat();
      var appearance:Appearance = {finish: readText(), metallic: readFloat(), roughness: readFloat()};
      var materialId = readText();
      var density = readDouble();
      var materialSpec = readText();
      var volume = readDouble();
      var center = [for (_ in 0...3) readDouble()];
      var inertia = [for (_ in 0...9) readDouble()];
      var physicalMassKg = readDouble();
      var physicalMassDeclared = readByte();
      if (physicalMassDeclared != 0
        && physicalMassDeclared != 1) throw 'Scene artifact part "$id" has invalid physical mass provenance';
      var physicalInertiaKgM2 = [for (_ in 0...9) readDouble()];
      var closed = readByte();
      if (closed != 0 && closed != 1) throw "Invalid closed mesh declaration";
      var vertexCount = readInt(), indexCount = readInt(), rangeCount = readInt();
      var edgeByteCount = readInt();
      if (vertexCount <= 0 || vertexCount > 2000000 || indexCount <= 0 || indexCount % 3 != 0
        || indexCount / 3 > 4000000 || rangeCount < 0 || rangeCount > 100000 || edgeByteCount < 0 || edgeByteCount % 48
        != 0 || edgeByteCount > SceneArtifact.MAX_BYTES) throw 'Scene artifact part "$id" has invalid mesh counts';
      var vertices = readStream(vertexCount * 24),
        normals = readStream(vertexCount * 24),
        indices = readStream(indexCount * 4),
        edgeSegments = readStream(edgeByteCount);
      var edgeIds = readStream((edgeByteCount / 48).toInt() * 4);
      var faceRanges:Array<SceneArtifactFaceRange> = [];
      for (_ in 0...rangeCount) faceRanges.push({faceIndex: readInt(), firstIndex: readInt(), indexCount: readInt()});
      var faceDescriptors = readOpaqueText(16000000, 'part "$id" face descriptors');
      var threadText = readOpaqueText(16000000, 'part "$id" threads');
      var threads:Array<ThreadRenderData> = threadText.length == 0
        ? [] : switch JsonWire.decode<Array<ThreadRenderData>>(SceneWireJson.preserveNumbers(threadText)) {
          case Ok(value): value;
          case Err(error): throw new WireFailure(error);
        }
      var detailText = readOpaqueText(16000000, 'part "$id" surface details');
      var details:Array<SurfaceDetailRenderData> = detailText.length == 0
        ? [] : switch JsonWire.decode<Array<SurfaceDetailRenderData>>(SceneWireJson.preserveNumbers(detailText)) {
          case Ok(value): value;
          case Err(error): throw new WireFailure(error);
        }
      var part:SceneArtifactPart = {
        closed: closed == 1,
        threads: threads,
        details: details,
        id: id,
        name: name,
        red: red,
        green: green,
        blue: blue,
        appearance: appearance,
        materialId: materialId,
        materialDensity: density,
        materialSpec: materialSpec,
        volume: volume,
        centerOfMass: center,
        inertia: inertia,
        physicalMassKg: physicalMassKg,
        physicalMassDeclared: physicalMassDeclared == 1,
        physicalInertiaKgM2: physicalInertiaKgM2,
        vertexCount: vertexCount,
        indexCount: indexCount,
        vertices: vertices,
        normals: normals,
        indices: indices,
        edgeSegments: edgeSegments,
        edgeIds: edgeIds,
        faceRanges: faceRanges
      };
      if (faceDescriptors.length > 0) part.faceDescriptors = faceDescriptors;
      SceneArtifactValidator.validatePart(part, true);
      parts.push(part);
    }
    var assemblyDefinition:Null<AssemblyDefinition> = null, assemblyState:Null<AssemblyStateRecord> = null;
    var definitionLength = readInt();
    if (definitionLength < 0
      || definitionLength > SceneArtifact.MAX_ASSEMBLY_BYTES) throw "Scene artifact assembly definition is too large";
    if (definitionLength > 0) assemblyDefinition = AssemblyDefinitionCodec.decode(readString(definitionLength));
    var stateLength = readInt();
    if (stateLength < 0
      || stateLength > SceneArtifact.MAX_ASSEMBLY_BYTES) throw "Scene artifact assembly state is too large";
    if (stateLength > 0) {
      if (assemblyDefinition == null) throw "Scene artifact assembly state has no definition";
      assemblyState = AssemblyDefinitionCodec.decodeState(assemblyDefinition, readString(stateLength));
    }
    var presentation:Null<AssemblyPresentation> = null;
    var presentationLength = readInt();
    if (presentationLength < 0 || presentationLength > 2000000) throw "Scene artifact presentation is too large";
    if (presentationLength > 0) {
      if (assemblyDefinition == null) throw "Scene artifact presentation has no definition";
      presentation = PresentationCodec.decode(assemblyDefinition, readString(presentationLength));
    }
    var recipeDocument:Null<String> = null;
    var documentLength = readInt();
    if (documentLength < 0 || documentLength > 2000000) throw "Scene artifact recipe document is too large";
    if (documentLength > 0) recipeDocument = readString(documentLength);
    var recipeDiagnostics:Null<Array<String>> = null;
    var diagnosticsLength = readInt();
    if (diagnosticsLength < 0 || diagnosticsLength > 2000000) throw "Scene artifact recipe diagnostics are too large";
    if (diagnosticsLength > 0) {
      var decoded = (SceneArtifactCodec.parseJson(readString(diagnosticsLength))).asList();
      if (decoded == null) throw "Scene artifact recipe diagnostics are invalid";
      recipeDiagnostics = [for (entry in decoded) {
        var text = entry.asText();
        if (text == null) throw "Scene artifact recipe diagnostics are invalid";
        text;
      }];
    }
    var machining:Null<SceneArtifactMachining> = null;
    var machiningLength = readInt();
    if (machiningLength < 0 || machiningLength > 8000000) throw "Scene artifact machining job is too large";
    if (machiningLength > 0) {
      machining = SceneArtifactCodec.decodeMachining(SceneArtifactCodec.parseJson(readString(machiningLength)));
    }
    var mobileBase:Null<SceneArtifactMobileBase> = null;
    var mobileLength = readInt();
    if (mobileLength < 0 || mobileLength > 100000) throw "Scene artifact mobile base is too large";
    if (mobileLength > 0) mobileBase =
      SceneArtifactCodec.decodeMobileBase(SceneArtifactCodec.parseJson(readString(mobileLength)));
    var missions:Null<Array<SceneArtifactMission>> = null;
    var missionLength = readInt();
    if (missionLength < 0 || missionLength > 1000000) throw "Scene artifact mission is too large";
    if (missionLength > 0) {
      var programs = (SceneArtifactCodec.parseJson(SceneWireJson.preserveNumbers(readString(missionLength))))
        .asList();
      if (programs == null) throw "Scene artifact missions are invalid";
      missions = [for (program in programs) SceneArtifactCodec.decodeMission(program)];
    }
    var robotTools:Null<Array<SceneArtifactRobotTool>> = null;
    var toolsLength = readInt();
    if (toolsLength < 0 || toolsLength > 100000) throw "Scene artifact robot tools are too large";
    if (toolsLength > 0) robotTools =
      SceneArtifactCodec.decodeRobotTools(SceneArtifactCodec.parseJson(readString(toolsLength)));
    var robotSensors:Null<Array<SceneArtifactRobotSensor>> = null;
    var sensorsLength = readInt();
    if (sensorsLength < 0 || sensorsLength > 100000) throw "Scene artifact robot sensors are too large";
    if (sensorsLength > 0) robotSensors =
      SceneArtifactCodec.decodeRobotSensors(SceneArtifactCodec.parseJson(readString(sensorsLength)));
    var machineMotion:Null<SceneArtifactMachineMotion> = null;
    var machineLength = readInt();
    if (machineLength < 0 || machineLength > 1000000) throw "Scene artifact machine motion is too large";
    if (machineLength > 0) {
      var decodedMotion:SceneArtifactMachineMotion =
        switch JsonWire.decode<SceneArtifactMachineMotion>(readBytes(machineLength).getString(0,
        machineLength)) {
          case Ok(value): value;
          case Err(error): throw new WireFailure(error);
        };
      machineMotion = decodedMotion;
    }
    var controllers:Null<Array<SceneArtifactCellController>> = null;
    var controllerLength = readInt();
    if (controllerLength < 0 || controllerLength > 100000) throw "Scene artifact controllers are too large";
    if (controllerLength > 0) controllers =
      SceneArtifactCodec.decodeControllers(SceneArtifactCodec.parseJson(readString(controllerLength)));
    var signals:Null<Array<SceneArtifactCellSignal>> = null;
    var signalLength = readInt();
    if (signalLength < 0 || signalLength > 100000) throw "Scene artifact signals are too large";
    if (signalLength > 0) signals =
      SceneArtifactCodec.decodeSignals(SceneArtifactCodec.parseJson(readString(signalLength)));
    var project:Null<SceneArtifactProject> = null;
    var projectLength = readInt();
    if (projectLength < 0 || projectLength > 2000000) throw "Scene artifact project settings are too large";
    if (projectLength > 0) project =
      SceneArtifactCodec.decodeProjectJson(SceneArtifactCodec.parseJson(readString(projectLength)));
    var sheets:Null<Array<SceneArtifactSheet>> = null;
    var sheetLength = readInt();
    if (sheetLength < 0 || sheetLength > 2000000) throw "Scene artifact sheet stock is too large";
    if (sheetLength > 0) sheets = switch JsonWire.decode<Array<SceneArtifactSheet>>(readString(sheetLength)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    var printing:Null<SceneArtifactPrinting> = null;
    var printingLength = readInt();
    if (printingLength < 0 || printingLength > 40000000) throw "Scene artifact print job is too large";
    if (printingLength > 0) printing =
      SceneArtifactCodec.decodePrinting(SceneArtifactCodec.parseJson(readString(printingLength)));
    var wireCutting:Null<SceneWireCutting> = null;
    var wireCuttingLength = readInt();
    if (wireCuttingLength < 0 || wireCuttingLength > 8000000) throw "Scene artifact wire-cutting job is too large";
    if (wireCuttingLength > 0) wireCutting = SceneWireCuttingCodec.decode(readString(wireCuttingLength));
    if (offset != source.length) throw "Scene artifact contains trailing data";
    var result:SceneArtifactData = {
      metresPerUnit: metresPerUnit,
      lengthUnit: lengthUnit,
      parts: parts,
      assemblyDefinition: assemblyDefinition,
      assemblyState: assemblyState,
      presentation: presentation,
      recipeDocument: recipeDocument,
      recipeDiagnostics: recipeDiagnostics,
      machining: machining,
      mobileBase: mobileBase,
      missions: missions,
      robotTools: robotTools,
      robotSensors: robotSensors,
      machineMotion: machineMotion,
      controllers: controllers,
      signals: signals,
      project: project,
      sheets: sheets,
      printing: printing,
      wireCutting: wireCutting
    };
    SceneArtifactValidator.validateHeader(result);
    return result;
  }

  /** A length-prefixed text that may be empty, up to `limit` bytes. */
  function readOpaqueText(limit:Int, what:String):String {
    var length = readInt();
    if (length < 0 || length > limit) throw 'Scene artifact $what are too large';
    return length == 0 ? "" : readString(length);
  }

  function readText():String {
    var length = readInt();
    if (length <= 0 || length > 4096) throw "Scene artifact has an invalid part ID or name";
    var value = readString(length);
    if (value.trim().length == 0) throw "Scene artifact has an empty part ID or name";
    return value;
  }

  function readByte():Int {
    if (offset >= source.length) throw "Scene artifact ended unexpectedly";
    return source.get(offset++);
  }
  inline function require(length:Int):Void {
    if (length < 0 || length > source.length - offset) throw "Scene artifact has an invalid buffer length";
  }
  function readInt():Int {
    require(4);
    var value = source.getInt32(offset);
    offset += 4;
    return value;
  }
  function readDouble():Float {
    require(8);
    var value = source.getDouble(offset);
    offset += 8;
    return value;
  }
  function readFloat():Float {
    require(4);
    var value = source.getFloat(offset);
    offset += 4;
    return value;
  }
  function readString(length:Int):String {
    require(length);
    var value = source.getString(offset, length);
    offset += length;
    return value;
  }
  function readStream(length:Int):Bytes {
    if (!borrowStreams) return readBytes(length);
    require(length);
    var value = Bytes.view(source, offset, length);
    offset += length;
    return value;
  }
  function readBytes(length:Int):Bytes {
    if (length < 0 || length > source.length - offset) throw "Scene artifact has an invalid buffer length";
    var result = Bytes.alloc(length);
    result.blit(0, source, offset, length);
    offset += length;
    return result;
  }
}
