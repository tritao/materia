package materia.project;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionError.AssemblyDefinitionErrors;
import materia.presentation.AssemblyPresentation;
import materia.presentation.PresentationCodec;
import materia.project.Appearance;
import materia.project.Appearance.Appearances;
import materia.project.MaterialLibrary;
import materia.project.MeshMassProperties;
import materia.project.SceneArtifactError.SceneArtifactErrors;
import materia.project.artifact.SceneArtifactMissionTypes;
import materia.project.artifact.SceneArtifactMotionTypes;
import materia.project.artifact.SceneArtifactProcessTypes;
import materia.project.artifact.SceneArtifactProcessTypes.SceneArtifactPrintingHeader;
import materia.project.artifact.SceneArtifactToolTypes;
import materia.project.artifact.SceneArtifactTypes;
import materia.project.artifact.SceneArtifactTypes.SceneArtifactMotionKey;
import spatialkit.LengthUnit;
import std.bytes.Bytes;
import std.json.JsonValue;
import std.wire.MessagePack;

/** Encoding, decoding, and content digesting for `SceneArtifact` v52 (`@:wire MessagePack` metadata + raw streams). */
@:allow(materia.project)
class SceneArtifactCodec {
  public static inline var MAX_VERTICES:Int = 2000000;
  public static inline var MAX_TRIANGLES:Int = 4000000;
  public static inline var MAX_FACE_RANGES:Int = 100000;

  static inline var MAX_PRESENTATION_BYTES:Int = 2000000;
  static inline var MAX_RECIPE_BYTES:Int = 2000000;
  static inline var MAX_DIAGNOSTICS_BYTES:Int = 2000000;
  static inline var MAX_MACHINING_BYTES:Int = 8000000;
  static inline var MAX_MOBILE_BYTES:Int = 100000;
  static inline var MAX_MISSION_BYTES:Int = 1000000;
  static inline var MAX_TOOLS_BYTES:Int = 100000;
  static inline var MAX_SENSORS_BYTES:Int = 100000;
  static inline var MAX_MOTION_BYTES:Int = 1000000;
  static inline var MAX_CELL_BYTES:Int = 100000;
  static inline var MAX_PROJECT_BYTES:Int = 2000000;
  static inline var MAX_SHEETS_BYTES:Int = 2000000;
  static inline var MAX_PRINTING_HEADER_BYTES:Int = 1000000;
  static inline var MAX_PRINTING_SOURCE_BYTES:Int = 40000000;
  static inline var MAX_WIRE_CUTTING_BYTES:Int = 8000000;
  static inline var MAX_OPAQUE_BYTES:Int = 16000000;

  public static function encode(data:SceneArtifactData):Bytes return write(data, false);

  /**
   * The artifact's content identity: the lowercase hex SHA-256 of its encoding with every text JSON document
   * (`assemblyDefinition`, `assemblyState`, `presentation`, `recipeDocument`, `faceDescriptors`, and
   * `project.histories[*].document`) in canonical form (`CanonicalJson`). All `@:wire MessagePack` sections are
   * already canonical.
   */
  public static function digest(data:SceneArtifactData):String
    return std.crypto.Sha256.digest(write(data, true)).toHex();

  public static function tryDecode(source:Bytes):Result<SceneArtifactData, SceneArtifactError> {
    if (source == null) return Err(InvalidHeader("Scene artifact is missing or too large"));
    if (source.length > SceneArtifact.MAX_BYTES) return Err(SizeLimitExceeded("artifact", SceneArtifact.MAX_BYTES));
    return new SceneArtifactReader(source).read();
  }

  public static function tryDecodeView(source:Bytes):Result<SceneArtifactData, SceneArtifactError> {
    if (source == null) return Err(InvalidHeader("Scene artifact is missing or too large"));
    if (source.length > SceneArtifact.MAX_BYTES) return Err(SizeLimitExceeded("artifact", SceneArtifact.MAX_BYTES));
    return new SceneArtifactReader(source, true).read();
  }

  public static function decode(source:Bytes):SceneArtifactData return switch tryDecode(source) {
    case Ok(data): data;
    case Err(error): throw SceneArtifactErrors.format(error);
  };

  /** Decode while borrowing mesh buffers from source. Keep source immutable while using the result.
   * Views retain the source buffer; decode() still returns independent mesh buffers. */
  public static function decodeView(source:Bytes):SceneArtifactData return switch tryDecodeView(source) {
    case Ok(data): data;
    case Err(error): throw SceneArtifactErrors.format(error);
  };

  static function write(data:SceneArtifactData, canonical:Bool):Bytes {
    SceneArtifactValidator.validateHeader(data);
    function text(value:String):Bytes
      return Bytes.ofString(canonical && value.length > 0 ? CanonicalJson.encodeText(value) : value);
    function requireSize(bytes:Bytes, limit:Int, message:String):Bytes {
      if (bytes.length > limit) throw message;
      return bytes;
    }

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
    var assemblyDefinition = requireSize(assemblyDef == null
      ? Bytes.alloc(0) : text(AssemblyDefinitionCodec.encode(assemblyDef)),
      SceneArtifact.MAX_ASSEMBLY_BYTES,
      "Scene artifact assembly metadata is too large");
    var assemblyState = requireSize(data.assemblyState == null || assemblyDef == null
      ? Bytes.alloc(0)
      : text(AssemblyDefinitionCodec.encodeState(assemblyDef, data.assemblyState)),
      SceneArtifact.MAX_ASSEMBLY_BYTES,
      "Scene artifact assembly metadata is too large");
    var presentation = requireSize(data.presentation == null || assemblyDef == null
      ? Bytes.alloc(0)
      : text(PresentationCodec.encode(assemblyDef, data.presentation)),
      MAX_PRESENTATION_BYTES,
      "Scene artifact presentation is too large");
    var recipeDocument = requireSize(data.recipeDocument == null ? Bytes.alloc(0) : text(data.recipeDocument),
      MAX_RECIPE_BYTES,
      "Scene artifact recipe document is too large");
    var recipeDiagnostics = requireSize(data.recipeDiagnostics == null
      ? Bytes.alloc(0) : MessagePack.encode(data.recipeDiagnostics),
      MAX_DIAGNOSTICS_BYTES,
      "Scene artifact recipe diagnostics are too large");
    var machining = requireSize(data.machining == null ? Bytes.alloc(0) : MessagePack.encode(data.machining),
      MAX_MACHINING_BYTES,
      "Scene artifact machining job is too large");
    var mobileBase = requireSize(data.mobileBase == null ? Bytes.alloc(0) : MessagePack.encode(data.mobileBase),
      MAX_MOBILE_BYTES,
      "Scene artifact mobile base is too large");
    var missions = requireSize(data.missions == null ? Bytes.alloc(0) : MessagePack.encode(data.missions),
      MAX_MISSION_BYTES,
      "Scene artifact mission is too large");
    var robotTools = requireSize(data.robotTools == null ? Bytes.alloc(0) : MessagePack.encode(data.robotTools),
      MAX_TOOLS_BYTES,
      "Scene artifact robot tools are too large");
    var robotSensors = requireSize(data.robotSensors == null ? Bytes.alloc(0) : MessagePack.encode(data.robotSensors),
      MAX_SENSORS_BYTES,
      "Scene artifact robot sensors are too large");
    var machineMotion = requireSize(data.machineMotion == null
      ? Bytes.alloc(0) : MessagePack.encode(data.machineMotion),
      MAX_MOTION_BYTES,
      "Scene artifact machine motion is too large");
    var controllers = requireSize(data.controllers == null ? Bytes.alloc(0) : MessagePack.encode(data.controllers),
      MAX_CELL_BYTES,
      "Scene artifact cell wiring is too large");
    var signals = requireSize(data.signals == null ? Bytes.alloc(0) : MessagePack.encode(data.signals),
      MAX_CELL_BYTES,
      "Scene artifact cell wiring is too large");
    var projectValue = data.project;
    var project = requireSize(projectValue == null
      ? Bytes.alloc(0)
      : MessagePack.encode(canonical ? canonicalizeProject(projectValue) : projectValue),
      MAX_PROJECT_BYTES,
      "Scene artifact project settings are too large");
    var sheets = requireSize(data.sheets == null ? Bytes.alloc(0) : MessagePack.encode(data.sheets),
      MAX_SHEETS_BYTES,
      "Scene artifact sheet stock is too large");
    var printing = data.printing;
    var printingHeader = requireSize(printing == null ? Bytes.alloc(0) : MessagePack.encode(printingHeaderOf(printing)),
      MAX_PRINTING_HEADER_BYTES,
      "Scene artifact print job header is too large");
    var printingSource = requireSize(printing == null ? Bytes.alloc(0) : Bytes.ofString(printing.source),
      MAX_PRINTING_SOURCE_BYTES,
      "Scene artifact print job is too large");
    var wireCutting = requireSize(data.wireCutting == null ? Bytes.alloc(0) : MessagePack.encode(data.wireCutting),
      MAX_WIRE_CUTTING_BYTES,
      "Scene artifact wire-cutting job is too large");

    var sections:Array<Bytes> = [
      assemblyDefinition,
      assemblyState,
      presentation,
      recipeDocument,
      recipeDiagnostics,
      machining,
      mobileBase,
      missions,
      robotTools,
      robotSensors,
      machineMotion,
      controllers,
      signals,
      project,
      sheets,
      printingHeader,
      printingSource,
      wireCutting
    ];
    var length = 24 + unitText.length;
    for (section in sections) length += 4 + section.length;

    for (part in data.parts) {
      SceneArtifactValidator.validatePart(part, true);
      var id = Bytes.ofString(part.id), name = Bytes.ofString(part.name);
      if (id.length == 0 || id.length > 4096 || name.length == 0 || name.length > 4096)
        throw "Scene artifact has an invalid part ID or name";
      var finish = Bytes.ofString(part.appearance == null ? "neutral" : part.appearance.finish);
      var idValue = part.materialId == null ? "neutral" : part.materialId;
      var materialId = Bytes.ofString(idValue);
      var spec = part.materialSpec == null ? MaterialLibrary.require(idValue).physical.spec : part.materialSpec;
      var materialSpec = Bytes.ofString(spec);
      var density = part.materialDensity == null
        ? MaterialLibrary.require(idValue).physical.density
        : part.materialDensity;
      var meshProperties = MeshMassProperties.compute(part.vertices, part.indices);
      var volume = part.volume == null ? meshProperties.volume : part.volume;
      var physicalMass = part.physicalMassKg == null
        ? volume * density * Math.pow(data.metresPerUnit, 3)
        : cast part.physicalMassKg;
      var physicalInertia = part.physicalInertiaKgM2 == null
        ? [
          for (value in (part.inertia == null ? meshProperties.inertia : part.inertia))
            value * density * Math.pow(data.metresPerUnit, 5)
            * (physicalMass / (volume * density * Math.pow(data.metresPerUnit, 3)))
        ]
        : part.physicalInertiaKgM2.copy();
      var faceDescriptors = part.faceDescriptors;
      var faces = requireSize(faceDescriptors == null ? Bytes.alloc(0) : text(faceDescriptors),
        MAX_OPAQUE_BYTES,
        'Scene artifact part "${part.id}" face descriptors are too large');
      var threads = requireSize(part.threads == null
        || part.threads.length == 0 ? Bytes.alloc(0) : MessagePack.encode(part.threads),
        MAX_OPAQUE_BYTES,
        'Scene artifact part "${part.id}" threads are too large');
      var details = requireSize(part.details == null
        || part.details.length == 0 ? Bytes.alloc(0) : MessagePack.encode(part.details),
        MAX_OPAQUE_BYTES,
        'Scene artifact part "${part.id}" surface details are too large');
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
      length += 250 + finish.length + materialId.length + materialSpec.length + id.length + name.length
        + part.vertices.length + part.normals.length + part.indices.length
        + (part.edgeSegments == null ? 0 : part.edgeSegments.length)
        + (part.edgeIds == null ? 0 : part.edgeIds.length)
        + part.faceRanges.length * 12 + 4 + faces.length + 4 + threads.length + 4 + details.length;
      if (length > SceneArtifact.MAX_BYTES) throw "Scene artifact exceeds the 150 MB limit";
    }

    var result = Bytes.alloc(length), offset = 0;
    for (byte in [77, 84, 82, 71]) result.set(offset++, byte); // MTRG.
    offset = putInt(result, offset, SceneArtifact.VERSION);
    result.setDouble(offset, data.metresPerUnit);
    offset += 8;
    offset = putChunk(result, offset, unitText);
    offset = putInt(result, offset, data.parts.length);
    for (index in 0...data.parts.length) {
      var part = data.parts[index], info = names[index];
      offset = putChunk(result, offset, info.id);
      offset = putChunk(result, offset, info.name);
      for (color in [part.red, part.green, part.blue]) {
        result.setFloat(offset, color);
        offset += 4;
      }
      offset = putChunk(result, offset, info.finish);
      var appearance = part.appearance == null ? Appearances.neutral() : part.appearance;
      result.setFloat(offset, appearance.metallic);
      offset += 4;
      result.setFloat(offset, appearance.roughness);
      offset += 4;
      offset = putChunk(result, offset, info.materialId);
      result.setDouble(offset, info.density);
      offset += 8;
      offset = putChunk(result, offset, info.materialSpec);
      result.setDouble(offset, info.volume);
      offset += 8;
      for (coordinate in info.center) {
        result.setDouble(offset, coordinate);
        offset += 8;
      }
      for (component in info.inertia) {
        result.setDouble(offset, component);
        offset += 8;
      }
      result.setDouble(offset, info.physicalMass);
      offset += 8;
      result.set(offset++, info.physicalMassDeclared ? 1 : 0);
      for (component in info.physicalInertia) {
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
      offset = putChunk(result, offset, info.faces);
      offset = putChunk(result, offset, info.threads);
      offset = putChunk(result, offset, info.details);
    }
    for (section in sections) offset = putChunk(result, offset, section);
    if (offset != result.length) throw "Scene artifact size mismatch";
    return result;
  }

  static function printingHeaderOf(printing:SceneArtifactPrinting):SceneArtifactPrintingHeader return {
    axes: printing.axes,
    extruder: printing.extruder,
    filamentDiameter: printing.filamentDiameter,
    gearRadius: printing.gearRadius,
    maxFlow: printing.maxFlow,
    pressureAdvance: printing.pressureAdvance,
    pressureAdvanceWindow: printing.pressureAdvanceWindow,
    meltLag: printing.meltLag,
    rampLength: printing.rampLength,
    heaters: printing.heaters,
    controller: printing.controller,
    minExtrusionTemperature: printing.minExtrusionTemperature,
    deposit: printing.deposit,
    shaping: printing.shaping
  };

  static function canonicalizeProject(project:SceneArtifactProject):SceneArtifactProject {
    var histories = project.histories;
    if (histories == null) return project;
    return {
      sources: project.sources,
      histories: [for (h in histories) {occurrence: h.occurrence, document: CanonicalJson.encodeText(h.document)}],
      navigation: project.navigation,
      variant: project.variant,
      dynamicParts: project.dynamicParts,
      motions: project.motions
    };
  }

  static function encodeMission(mission:SceneArtifactMission):Bytes
    return MessagePack.encode(mission);

  static function decodeMission(bytes:Bytes):SceneArtifactMission return switch MessagePack.decode<SceneArtifactMission>(bytes) {
    case Ok(value): value;
    case Err(error): throw SceneArtifactErrors.format(CorruptWire("mission", error));
  };

  /** Decode the portable project settings from JSON without retaining dynamic object graphs. */
  public static function decodeProject(raw:Dynamic):SceneArtifactProject
    return decodeProjectJson((raw is JsonValue) ? cast raw : CanonicalJson.toJsonValue(raw));

  static function decodeProjectJson(raw:JsonValue):SceneArtifactProject {
    var obj = raw.asObject();
    if (obj == null) throw "Invalid artifact project settings";
    var variant:Null<String> = null;
    var variantValue = obj.field("variant");
    if (variantValue != null && variantValue != JsonValue.Null) {
      variant = variantValue.asText();
      if (variant == null || variant.trim().length == 0 || variant.length > 500)
        throw "Invalid artifact project variant";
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
      var keys:Array<SceneArtifactMotionKey> = [];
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
    var sources:Null<SceneSourceMap> = sourcesValue == null || sourcesValue == JsonValue.Null
      ? null
      : SceneSourceMap.SceneSourceMaps.decodeJson(sourcesValue);
    var navValue = obj.field("navigation");
    var navigation:Null<Array<SceneSourceMap.SceneNavigation>> = navValue == null || navValue == JsonValue.Null
      ? null
      : SceneSourceMap.SceneSourceMaps.decodeNavigationJson(navValue);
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

  static function putInt(bytes:Bytes, offset:Int, value:Int):Int {
    bytes.set(offset, value);
    bytes.set(offset + 1, value >>> 8);
    bytes.set(offset + 2, value >>> 16);
    bytes.set(offset + 3, value >>> 24);
    return offset + 4;
  }

  static function putChunk(bytes:Bytes, offset:Int, chunk:Bytes):Int {
    offset = putInt(bytes, offset, chunk.length);
    if (chunk.length > 0) {
      bytes.blit(offset, chunk, 0, chunk.length);
      offset += chunk.length;
    }
    return offset;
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

  public function read():Result<SceneArtifactData, SceneArtifactError> {
    for (expected in [77, 84, 82, 71]) {
      if (offset >= source.length) return Err(InvalidHeader("Scene artifact ended unexpectedly"));
      if (source.get(offset++) != expected) return Err(InvalidHeader("Scene artifact has an invalid signature"));
    }
    if (!has(4)) return Err(InvalidHeader("Scene artifact has an invalid buffer length"));
    var version = readIntUnchecked();
    if (version != SceneArtifact.VERSION) return Err(UnsupportedVersion(version, SceneArtifact.VERSION));
    if (!has(8)) return Err(InvalidHeader("Scene artifact has an invalid buffer length"));
    var metresPerUnit = readDoubleUnchecked();
    var lengthUnit = switch readText() {
      case Ok(value): value;
      case Err(error): return Err(error);
    };
    if (!has(4)) return Err(InvalidHeader("Scene artifact has an invalid buffer length"));
    var count = readIntUnchecked();
    if (!Math.isFinite(metresPerUnit) || metresPerUnit <= 0.0 || count <= 0 || count > 1000)
      return Err(InvalidHeader("Scene artifact has invalid units or part count"));

    var ids = new Map<String, Bool>(), parts:Array<SceneArtifactPart> = [];
    for (_ in 0...count) {
      var id = switch readText() {
        case Ok(value): value;
        case Err(error): return Err(error);
      };
      var name = switch readText() {
        case Ok(value): value;
        case Err(error): return Err(error);
      };
      if (ids.exists(id)) return Err(MalformedData('Scene artifact has duplicate part ID "$id"'));
      ids.set(id, true);
      if (!has(12)) return Err(MalformedData("Scene artifact has an invalid buffer length"));
      var red = readFloatUnchecked(), green = readFloatUnchecked(), blue = readFloatUnchecked();
      var finish = switch readText() {
        case Ok(value): value;
        case Err(error): return Err(error);
      };
      if (!has(8)) return Err(MalformedData("Scene artifact has an invalid buffer length"));
      var appearance:Appearance = {finish: finish, metallic: readFloatUnchecked(), roughness: readFloatUnchecked()};
      var materialId = switch readText() {
        case Ok(value): value;
        case Err(error): return Err(error);
      };
      if (!has(8)) return Err(MalformedData("Scene artifact has an invalid buffer length"));
      var density = readDoubleUnchecked();
      var materialSpec = switch readText() {
        case Ok(value): value;
        case Err(error): return Err(error);
      };
      if (!has(8 + 24 + 72 + 8 + 1 + 72 + 1 + 16))
        return Err(MalformedData("Scene artifact has an invalid buffer length"));
      var volume = readDoubleUnchecked();
      var center = [for (_ in 0...3) readDoubleUnchecked()];
      var inertia = [for (_ in 0...9) readDoubleUnchecked()];
      var physicalMassKg = readDoubleUnchecked();
      var physicalMassDeclared = source.get(offset++);
      if (physicalMassDeclared != 0 && physicalMassDeclared != 1)
        return Err(MalformedData('Scene artifact part "$id" has invalid physical mass provenance'));
      var physicalInertiaKgM2 = [for (_ in 0...9) readDoubleUnchecked()];
      var closed = source.get(offset++);
      if (closed != 0 && closed != 1) return Err(MalformedData("Invalid closed mesh declaration"));
      var vertexCount = readIntUnchecked(), indexCount = readIntUnchecked(), rangeCount = readIntUnchecked();
      var edgeByteCount = readIntUnchecked();
      if (vertexCount <= 0 || vertexCount > SceneArtifactCodec.MAX_VERTICES || indexCount <= 0
        || indexCount % 3 != 0 || indexCount / 3 > SceneArtifactCodec.MAX_TRIANGLES
        || rangeCount < 0 || rangeCount > SceneArtifactCodec.MAX_FACE_RANGES
        || edgeByteCount < 0 || edgeByteCount % 48 != 0 || edgeByteCount > SceneArtifact.MAX_BYTES)
        return Err(MalformedData('Scene artifact part "$id" has invalid mesh counts'));
      var vertices = switch readStream(vertexCount * 24) {
        case Ok(b): b;
        case Err(e): return Err(e);
      };
      var normals = switch readStream(vertexCount * 24) {
        case Ok(b): b;
        case Err(e): return Err(e);
      };
      var indices = switch readStream(indexCount * 4) {
        case Ok(b): b;
        case Err(e): return Err(e);
      };
      var edgeSegments = switch readStream(edgeByteCount) {
        case Ok(b): b;
        case Err(e): return Err(e);
      };
      var edgeIds = switch readStream((edgeByteCount / 48).toInt() * 4) {
        case Ok(b): b;
        case Err(e): return Err(e);
      };
      if (!has(rangeCount * 12)) return Err(MalformedData("Scene artifact has an invalid buffer length"));
      var faceRanges:Array<SceneArtifactFaceRange> = [];
      for (_ in 0...rangeCount) faceRanges.push({
        faceIndex: readIntUnchecked(),
        firstIndex: readIntUnchecked(),
        indexCount: readIntUnchecked()
      });
      var faceDescriptors = switch readChunk(SceneArtifactCodec.MAX_OPAQUE_BYTES, 'part "$id" face descriptors') {
        case Ok(b): b.length == 0 ? "" : b.getString(0, b.length);
        case Err(e): return Err(e);
      };
      var threadBytes = switch readChunk(SceneArtifactCodec.MAX_OPAQUE_BYTES, 'part "$id" threads') {
        case Ok(b): b;
        case Err(e): return Err(e);
      };
      var threads:Array<ThreadRenderData> = threadBytes.length == 0
        ? []
        : switch MessagePack.decode<Array<ThreadRenderData>>(threadBytes) {
          case Ok(value): value;
          case Err(error): return Err(CorruptWire('part "$id" threads', error));
        };
      var detailBytes = switch readChunk(SceneArtifactCodec.MAX_OPAQUE_BYTES, 'part "$id" surface details') {
        case Ok(b): b;
        case Err(e): return Err(e);
      };
      var details:Array<SurfaceDetailRenderData> = detailBytes.length == 0
        ? []
        : switch MessagePack.decode<Array<SurfaceDetailRenderData>>(detailBytes) {
          case Ok(value): value;
          case Err(error): return Err(CorruptWire('part "$id" surface details', error));
        };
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
      try {
        SceneArtifactValidator.validatePart(part, true);
      } catch (error:Exception) {
        return Err(ValidationFailed(error.message));
      }
      parts.push(part);
    }

    var assemblyDefinition:Null<AssemblyDefinition> = null;
    var assemblyState:Null<AssemblyStateRecord> = null;
    var defBytes = switch readChunk(SceneArtifact.MAX_ASSEMBLY_BYTES, "assembly definition") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    if (defBytes.length > 0) {
      switch AssemblyDefinitionCodec.tryDecode(defBytes.getString(0, defBytes.length)) {
        case Ok(value): assemblyDefinition = value;
        case Err(error): return Err(MalformedData(AssemblyDefinitionErrors.format(error)));
      }
    }
    var stateBytes = switch readChunk(SceneArtifact.MAX_ASSEMBLY_BYTES, "assembly state") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    if (stateBytes.length > 0) {
      if (assemblyDefinition == null) return Err(MalformedData("Scene artifact assembly state has no definition"));
      switch AssemblyDefinitionCodec.tryDecodeState(assemblyDefinition,
        stateBytes.getString(0, stateBytes.length)) {
        case Ok(value): assemblyState = value;
        case Err(error): return Err(MalformedData(AssemblyDefinitionErrors.format(error)));
      }
    }
    var presentation:Null<AssemblyPresentation> = null;
    var presBytes = switch readChunk(SceneArtifactCodec.MAX_PRESENTATION_BYTES, "presentation") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    if (presBytes.length > 0) {
      if (assemblyDefinition == null) return Err(MalformedData("Scene artifact presentation has no definition"));
      try {
        presentation = PresentationCodec.decode(assemblyDefinition, presBytes.getString(0, presBytes.length));
      } catch (error:Exception) {
        return Err(MalformedData(error.message));
      }
    }
    var recipeDocBytes = switch readChunk(SceneArtifactCodec.MAX_RECIPE_BYTES, "recipe document") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var recipeDocument:Null<String> = recipeDocBytes.length == 0 ? null : recipeDocBytes.getString(0,
      recipeDocBytes.length);

    var diagBytes = switch readChunk(SceneArtifactCodec.MAX_DIAGNOSTICS_BYTES, "recipe diagnostics") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var recipeDiagnostics:Null<Array<String>> = diagBytes.length == 0
      ? null
      : switch MessagePack.decode<Array<String>>(diagBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("recipe diagnostics", error));
      };

    var machiningBytes = switch readChunk(SceneArtifactCodec.MAX_MACHINING_BYTES, "machining job") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var machining:Null<SceneArtifactMachining> = machiningBytes.length == 0
      ? null
      : switch MessagePack.decode<SceneArtifactMachining>(machiningBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("machining job", error));
      };

    var mobileBytes = switch readChunk(SceneArtifactCodec.MAX_MOBILE_BYTES, "mobile base") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var mobileBase:Null<SceneArtifactMobileBase> = mobileBytes.length == 0
      ? null
      : switch MessagePack.decode<SceneArtifactMobileBase>(mobileBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("mobile base", error));
      };

    var missionBytes = switch readChunk(SceneArtifactCodec.MAX_MISSION_BYTES, "missions") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var missions:Null<Array<SceneArtifactMission>> = missionBytes.length == 0
      ? null
      : switch MessagePack.decode<Array<SceneArtifactMission>>(missionBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("missions", error));
      };

    var toolBytes = switch readChunk(SceneArtifactCodec.MAX_TOOLS_BYTES, "robot tools") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var robotTools:Null<Array<SceneArtifactRobotTool>> = toolBytes.length == 0
      ? null
      : switch MessagePack.decode<Array<SceneArtifactRobotTool>>(toolBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("robot tools", error));
      };

    var sensorBytes = switch readChunk(SceneArtifactCodec.MAX_SENSORS_BYTES, "robot sensors") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var robotSensors:Null<Array<SceneArtifactRobotSensor>> = sensorBytes.length == 0
      ? null
      : switch MessagePack.decode<Array<SceneArtifactRobotSensor>>(sensorBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("robot sensors", error));
      };

    var motionBytes = switch readChunk(SceneArtifactCodec.MAX_MOTION_BYTES, "machine motion") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var machineMotion:Null<SceneArtifactMachineMotion> = motionBytes.length == 0
      ? null
      : switch MessagePack.decode<SceneArtifactMachineMotion>(motionBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("machine motion", error));
      };

    var ctrlBytes = switch readChunk(SceneArtifactCodec.MAX_CELL_BYTES, "controllers") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var controllers:Null<Array<SceneArtifactCellController>> = ctrlBytes.length == 0
      ? null
      : switch MessagePack.decode<Array<SceneArtifactCellController>>(ctrlBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("controllers", error));
      };

    var sigBytes = switch readChunk(SceneArtifactCodec.MAX_CELL_BYTES, "signals") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var signals:Null<Array<SceneArtifactCellSignal>> = sigBytes.length == 0
      ? null
      : switch MessagePack.decode<Array<SceneArtifactCellSignal>>(sigBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("signals", error));
      };

    var projBytes = switch readChunk(SceneArtifactCodec.MAX_PROJECT_BYTES, "project settings") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var project:Null<SceneArtifactProject> = projBytes.length == 0
      ? null
      : switch MessagePack.decode<SceneArtifactProject>(projBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("project settings", error));
      };

    var sheetBytes = switch readChunk(SceneArtifactCodec.MAX_SHEETS_BYTES, "sheet stock") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var sheets:Null<Array<SceneArtifactSheet>> = sheetBytes.length == 0
      ? null
      : switch MessagePack.decode<Array<SceneArtifactSheet>>(sheetBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("sheet stock", error));
      };

    var printHeaderBytes = switch readChunk(SceneArtifactCodec.MAX_PRINTING_HEADER_BYTES, "print job header") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var printSourceBytes = switch readChunk(SceneArtifactCodec.MAX_PRINTING_SOURCE_BYTES, "print job") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var printing:Null<SceneArtifactPrinting> = null;
    if (printHeaderBytes.length == 0) {
      if (printSourceBytes.length > 0) return Err(MalformedData("Scene artifact print job source has no header"));
    } else {
      var header:SceneArtifactPrintingHeader =
        switch MessagePack.decode<SceneArtifactPrintingHeader>(printHeaderBytes) {
          case Ok(value): value;
          case Err(error): return Err(CorruptWire("print job header", error));
        };
      printing = {
        source: printSourceBytes.getString(0, printSourceBytes.length),
        axes: header.axes,
        extruder: header.extruder,
        filamentDiameter: header.filamentDiameter,
        gearRadius: header.gearRadius,
        maxFlow: header.maxFlow,
        pressureAdvance: header.pressureAdvance,
        pressureAdvanceWindow: header.pressureAdvanceWindow,
        meltLag: header.meltLag,
        rampLength: header.rampLength,
        heaters: header.heaters,
        controller: header.controller,
        minExtrusionTemperature: header.minExtrusionTemperature,
        deposit: header.deposit,
        shaping: header.shaping
      };
    }

    var wireBytes = switch readChunk(SceneArtifactCodec.MAX_WIRE_CUTTING_BYTES, "wire-cutting job") {
      case Ok(b): b;
      case Err(e): return Err(e);
    };
    var wireCutting:Null<SceneWireCutting> = wireBytes.length == 0
      ? null
      : switch MessagePack.decode<SceneWireCutting>(wireBytes) {
        case Ok(value): value;
        case Err(error): return Err(CorruptWire("wire-cutting job", error));
      };

    if (offset != source.length) return Err(MalformedData("Scene artifact contains trailing data"));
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
    try {
      SceneArtifactValidator.validateHeader(result);
    } catch (error:Exception) {
      return Err(ValidationFailed(error.message));
    }
    return Ok(result);
  }

  inline function has(length:Int):Bool return length >= 0 && length <= source.length - offset;

  function readChunk(limit:Int, section:String):Result<Bytes, SceneArtifactError> {
    if (!has(4)) return Err(MalformedData("Scene artifact has an invalid buffer length"));
    var length = readIntUnchecked();
    if (length < 0 || length > limit) return Err(SizeLimitExceeded(section, limit));
    if (length == 0) return Ok(Bytes.alloc(0));
    return readBytes(length);
  }

  function readText():Result<String, SceneArtifactError> {
    if (!has(4)) return Err(MalformedData("Scene artifact has an invalid buffer length"));
    var length = readIntUnchecked();
    if (length <= 0 || length > 4096) return Err(MalformedData("Scene artifact has an invalid part ID or name"));
    if (!has(length)) return Err(MalformedData("Scene artifact has an invalid buffer length"));
    var value = source.getString(offset, length);
    offset += length;
    if (value.trim().length == 0) return Err(MalformedData("Scene artifact has an empty part ID or name"));
    return Ok(value);
  }

  function readIntUnchecked():Int {
    var value = source.getInt32(offset);
    offset += 4;
    return value;
  }

  function readDoubleUnchecked():Float {
    var value = source.getDouble(offset);
    offset += 8;
    return value;
  }

  function readFloatUnchecked():Float {
    var value = source.getFloat(offset);
    offset += 4;
    return value;
  }

  function readStream(length:Int):Result<Bytes, SceneArtifactError> {
    if (!borrowStreams) return readBytes(length);
    if (!has(length)) return Err(MalformedData("Scene artifact has an invalid buffer length"));
    var value = Bytes.view(source, offset, length);
    offset += length;
    return Ok(value);
  }

  function readBytes(length:Int):Result<Bytes, SceneArtifactError> {
    if (!has(length)) return Err(MalformedData("Scene artifact has an invalid buffer length"));
    var result = Bytes.alloc(length);
    result.blit(0, source, offset, length);
    offset += length;
    return Ok(result);
  }
}
