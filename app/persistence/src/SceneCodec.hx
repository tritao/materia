package app.persistence;

import app.persistence.ProjectSceneRecord.ProjectFieldOverride;
import app.persistence.ProjectSceneRecord.ProjectSceneInstance;
import materia.cad.scene.SketchDraftCodec;
import materia.project.Appearance;
import materia.project.Appearance.Appearances;
import materia.project.CanonicalJson;
import materia.project.JsonText;
import materia.project.RobotMotionTrack;
import materia.material.MaterialDef;
import materia.material.MaterialLibrary;
import materia.project.scene.SceneObjectData;
import materia.project.scene.ScriptOverrideRecord;
import materia.project.scene.ScriptOwnershipRecord;
import materia.project.scene.Sha256Digest;
import materia.project.scene.WorkerObjectData;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** A scene that can be saved: the editor's live one, or records a tool holds. */
typedef SceneRecordSource = {
  function recordsForSave():Array<SceneObjectData>;
}

/** The robots and sensors configured beside a scene, as they are saved. */
typedef SensorRecordSource = {
  function records():JsonValue;
}

/** Optional ownership, materials, recipe, and motion data serialized alongside a scene. */
typedef SceneEncodeOptions = {
  ?script:ScriptOwnershipRecord,
  ?project:ProjectSceneRecord,
  ?authoredObjects:Array<SceneObjectData>,
  ?customMaterials:Array<MaterialDef>,
  ?recipeDocument:String,
  ?robotMotions:Array<RobotMotionTrack>
}

class SceneCodec {
  public static inline final FORMAT:String = "materia.scene";
  public static inline final VERSION:Int = 2;
  static inline final STOCK_SIMULATION_KIND:String = "stock-simulation";
  static inline final STOCK_SOURCE_EXTENSION_KEY:String = "materia.stock.source";
  static inline final EXTRUSION_LIBRARY_KIND:String = "cad-extrusion-library";

  public static function encode(scene:SceneRecordSource,
      ?sensors:SensorRecordSource,
      ?options:SceneEncodeOptions):String {
    final script = options?.script;
    final project = options?.project;
    final authoredObjects = options?.authoredObjects;
    final recipeDocument = options?.recipeDocument;
    final robotMotions = options?.robotMotions;
    final custom = options?.customMaterials ?? [];
    MaterialLibrary.validateCustom(custom);
    final objects = script == null ? (authoredObjects ?? scene.recordsForSave()) : [];
    final encodedObjects:Array<JsonValue> = [for (object in objects) encodeObject(object, custom)];
    return Json.print(CanonicalJson.toJsonValue({
      format: FORMAT,
      version: VERSION,
      objects: encodedObjects,
      sensors: script == null && sensors != null ? sensors.records() : null,
      script: script,
      project: project,
      materials: JsonText.parse(JsonWire.encode(MaterialLibrary.all().concat(custom)), "the material library"),
      recipeDocument: recipeDocument,
      robotMotions: (robotMotions == null
        || robotMotions.length == 0) ? null : [for (track in robotMotions) track.record()]
    }),
      "  ") + "\n";
  }

  /** Serialize editor color fields as sparse material visuals. */
  public static function encodeObject(object:SceneObjectData, ?customMaterials:Array<MaterialDef>):JsonValue {
    final custom = customMaterials ?? [];
    final finish = object.appearance == null ? "neutral" : object.appearance.finish;
    final id = object.materialId ?? (if (hasMaterial(finish, custom)) finish else "neutral");
    final material = resolveMaterial(id, custom);
    final fields:Array<JsonField> = [
      JsonField("id", JsonValue.Text(object.id)),
      JsonField("label", JsonValue.Text(object.label)),
      JsonField("type", JsonValue.Text(object.type)),
      JsonField("x", JsonValue.Number(object.x)),
      JsonField("y", JsonValue.Number(object.y)),
      JsonField("z", JsonValue.Number(object.z)),
      JsonField("width", JsonValue.Number(object.width)),
      JsonField("height", JsonValue.Number(object.height)),
      JsonField("depth", JsonValue.Number(object.depth)),
      JsonField("collisionEnabled", JsonValue.Bool(object.collisionEnabled)),
      JsonField("dynamicBody", JsonValue.Bool(object.dynamicBody)),
      JsonField("mass", JsonValue.Number(object.mass)),
      JsonField("visible", JsonValue.Bool(object.visible))
    ];
    final hiddenBy = object.hiddenBy;
    if (hiddenBy != null)
      fields.push(JsonField("hiddenBy", JsonValue.List([for (item in hiddenBy) JsonValue.Text(item)])));
    final rotation = object.rotation;
    if (rotation != null)
      fields.push(JsonField("rotation", JsonValue.List([for (item in rotation) JsonValue.Number(item)])));
    final cadGraph = object.cadGraph;
    if (cadGraph != null) fields.push(JsonField("cadGraph", JsonValue.Text(cadGraph)));
    final meshSnapshot = object.meshSnapshot;
    if (meshSnapshot != null) fields.push(JsonField("meshSnapshot", JsonValue.Text(meshSnapshot)));
    final sketchDraft = object.sketchDraft;
    if (sketchDraft != null) fields.push(JsonField("sketchDraft", JsonValue.Text(sketchDraft)));
    final worker = object.worker;
    if (worker != null) {
      fields.push(JsonField("worker", JsonValue.Object(JsonObject.of([
        JsonField("asset", JsonValue.Text(worker.asset)),
        JsonField("job", JsonValue.Text(worker.job)),
        JsonField("zones", JsonValue.List([for (zone in worker.zones) JsonValue.Text(zone)]))
      ]))));
    }
    final extensions = object.extensions;
    if (extensions != null) {
      final keys = [for (key in extensions.keys()) key];
      if (keys.length > 0) {
        std.Comparison.sort(keys);
        final extFields:Array<JsonField> = [];
        for (key in keys) {
          final extValue = extensions.get(key);
          if (extValue != null) extFields.push(JsonField(key, JsonValue.Text(extValue)));
        }
        if (extFields.length > 0)
          fields.push(JsonField("extensions", JsonValue.Object(JsonObject.of(extFields))));
      }
    }
    fields.push(JsonField("materialId", JsonValue.Text(id)));
    final visualFields:Array<JsonField> = [];
    final color = material.visual.baseColor;
    if (Math.abs(object.red - color[0]) > 1e-6
      || Math.abs(object.green - color[1]) > 1e-6 || Math.abs(object.blue - color[2]) > 1e-6) {
      visualFields.push(JsonField("baseColor", JsonValue.List([
        JsonValue.Number(object.red),
        JsonValue.Number(object.green),
        JsonValue.Number(object.blue)
      ])));
    }
    final appearance = object.appearance ?? Appearances.neutral();
    if (appearance.finish != id) visualFields.push(JsonField("finish", JsonValue.Text(appearance.finish)));
    if (Math.abs(appearance.metallic - material.visual.metallic) > 1e-6)
      visualFields.push(JsonField("metallic", JsonValue.Number(appearance.metallic)));
    if (Math.abs(appearance.roughness - material.visual.roughness) > 1e-6)
      visualFields.push(JsonField("roughness", JsonValue.Number(appearance.roughness)));
    if (visualFields.length > 0)
      fields.push(JsonField("visualOverrides", JsonValue.Object(JsonObject.of(visualFields))));
    return JsonValue.Object(JsonObject.of(fields));
  }

  static function resolveMaterial(id:String, custom:Array<MaterialDef>):MaterialDef {
    final builtIn = MaterialLibrary.get(id);
    if (builtIn != null) return builtIn;
    for (item in custom) {
      if (item.id == id) return item;
    }
    throw 'Unknown scene material "$id"';
  }

  static function hasMaterial(id:String, custom:Array<MaterialDef>):Bool {
    if (MaterialLibrary.get(id) != null) return true;
    for (item in custom) {
      if (item.id == id) return true;
    }
    return false;
  }

  static function asObject(value:Null<Any>):Null<JsonObject> {
    if (value == null) return null;
    if (value is JsonObject) return value;
    if (value is JsonValue) return value.asObject();
    return CanonicalJson.toJsonValue(value).asObject();
  }

  /** Parse once before decoding independently validated sections. */
  public static function parse(text:String):JsonObject {
    final root = JsonText.parse(text, "the scene").asObject();
    if (root == null || stringField(root,
      "format") != FORMAT || numberField(root, "version") != VERSION) {
      throw "Unsupported scene document";
    }
    return root;
  }

  public static function decodeProject(text:String):Null<ProjectSceneRecord> return decodeProjectRoot(parse(text));

  public static function decodeCustomMaterialsRoot(root:Null<Any>):Array<MaterialDef> {
    final obj = asObject(root);
    final raw = obj?.field("materials");
    if (raw == null || raw.match(JsonValue.Null)) return [];
    final custom:Array<MaterialDef> = [];
    final seen = Map<String, Bool>();
    final materials:Array<MaterialDef> = switch JsonWire.decode<Array<MaterialDef>>(wireEnvelopeText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    for (material in materials) {
      final id = material.id;
      if (seen.exists(id)) throw "Duplicate scene material";
      seen.set(id, true);
      if (MaterialLibrary.get(id) != null) continue;
      custom.push(material);
    }
    MaterialLibrary.validateCustom(custom);
    return custom;
  }

  public static function decodeProjectRoot(root:Null<Any>):Null<ProjectSceneRecord> {
    final rootObj = asObject(root);
    final valueField = rootObj?.field("project");
    if (valueField == null || valueField.match(JsonValue.Null)) return null;
    final scriptField = rootObj?.field("script");
    if (scriptField != null && !scriptField.match(JsonValue.Null))
      throw "A scene cannot have both script and project owners";
    final value = valueField.asObject();
    if (value == null) throw "Invalid generated project record";
    final version = numberField(value, "version");
    if (version != 2) throw "Unsupported generated project record version";
    final reference = stringField(value, "reference");
    final variantId = optionalText(value, "variantId");
    if (variantId != null && (variantId.trim() == ""
      || variantId.byteLength() > 500 || containsNul(variantId))) {
      throw "Invalid project variant ID";
    }
    if (value.has("jobId")) throw 'Removed project field "jobId"; select a variant with "variantId"';
    for (name in ["initialView", "inspectionCameras",
      "hiddenPrefixes"]) {
      if (value.has(name)) throw 'Removed project presentation field "$name"';
    }
    final presentation = optionalText(value, "presentation");
    if (presentation != null) {
      if (presentation.byteLength() > 2000000) throw "Authored presentation is too large";
      materia.project.presentation.PresentationEdits.decode(presentation);
    }
    final assemblyState = optionalText(value, "assemblyState");
    if (assemblyState != null
      && assemblyState.byteLength() > 2000000) {
      throw "Generated project assembly state is too large";
    }
    final assemblyDependentJoints = optionalTextArray(value, "assemblyDependentJoints", 4000);
    final overrideValues = field(value, "overrides").asList();
    final removedValues = field(value, "removed").asList();
    final instanceValues = field(value, "instances").asList();
    if (overrideValues == null || removedValues == null || instanceValues == null)
      throw "Invalid generated project edits";
    if (overrideValues.length > 10000
      || removedValues.length > 10000 || instanceValues.length > 10000) {
      throw "Generated project has too many edits";
    }
    final seen = Map<String, Bool>();
    final overrideRecords:Array<ProjectFieldOverride> = [];
    for (entry in overrideValues) {
      final item = requireObject(entry, "overrides");
      final id = stringField(item, "targetId");
      final editKey = id + ":" + stringField(item, "property");
      if (seen.exists(editKey) || item.has("meshSnapshot") || item.has("cadGraph"))
        throw "Invalid generated project override";
      final kind = stringField(item, "kind");
      if ((switch kind {
        case "number" | "boolean" | "text" | "vector" | "text-list" | "appearance": false;
        default: true;
      })
        || !item.has("value")) {
        throw "Invalid generated project field edit";
      }
      seen.set(editKey, true);
      final editVal = item.field("value");
      overrideRecords.push({
        targetId: id,
        property: stringField(item, "property"),
        kind: kind,
        value: editVal == null ? null : CanonicalJson.fromJson(editVal)
      });
    }
    final removedIds:Array<String> = [];
    for (entry in removedValues) {
      final id = entry.asText();
      if (id == null || id.trim() == "" || containsNul(id)) throw "Invalid generated project removal ID";
      if (seen.exists(id)) throw "Duplicate generated project edit ID";
      seen.set(id, true);
      removedIds.push(id);
    }
    final instanceRecords:Array<ProjectSceneInstance> = [];
    for (entry in instanceValues) {
      final item = requireObject(entry, "instances");
      final sourceId = stringField(item, "sourceId");
      final id = stringField(item, "id");
      final rawEdits = field(item, "overrides").asList();
      if (rawEdits == null || seen.exists(id)) throw "Invalid generated project instance";
      seen.set(id, true);
      final instanceEdits:Array<ProjectFieldOverride> = [];
      for (rawEdit in rawEdits) {
        final edit = requireObject(rawEdit, "overrides");
        final editKind = stringField(edit, "kind");
        if ((switch editKind {
          case "number" | "boolean" | "text" | "vector" | "text-list" | "appearance": false;
          default: true;
        }) || !edit.has("value")) {
          throw "Invalid generated project instance edit";
        }
        final editVal = edit.field("value");
        instanceEdits.push({
          targetId: stringField(edit, "targetId"),
          property: stringField(edit, "property"),
          kind: editKind,
          value: editVal == null ? null : CanonicalJson.fromJson(editVal)
        });
      }
      instanceRecords.push({sourceId: sourceId, id: id, overrides: instanceEdits});
    }
    final record:ProjectSceneRecord = {
      version: version.toInt(),
      reference: reference,
      variantId: variantId,
      overrides: overrideRecords,
      removed: removedIds,
      instances: instanceRecords,
      assemblyState: assemblyState,
      presentation: presentation,
      assemblyDependentJoints: assemblyDependentJoints
    };
    return record;
  }

  public static function decodeScript(text:String):Null<ScriptOwnershipRecord> return decodeScriptRoot(parse(text));

  public static function decodeScriptRoot(root:Null<Any>):Null<ScriptOwnershipRecord> {
    final rootObj = asObject(root);
    final valueField = rootObj?.field("script");
    if (valueField == null || valueField.match(JsonValue.Null)) return null;
    final value = valueField.asObject();
    if (value == null) throw "Invalid script record";
    final reference = stringField(value, "reference");
    final version = numberField(value, "version").toInt();
    final enabled = field(value, "overridesEnabled").asBool();
    if (enabled == null) throw "Invalid script override mode";
    final overridesEnabled:Bool = enabled;
    final items = field(value, "overrides").asList();
    if (items == null) throw "Invalid script overrides";
    final overrideVersion = value.has("overrideVersion") ? numberField(value, "overrideVersion").toInt() : 1;
    if (overrideVersion < 1
      || overrideVersion > ScriptOverrideRecords.VERSION) {
      throw "Unsupported script override version";
    }
    final overrides:Array<ScriptOverrideRecord> = [];
    for (entry in items) {
      final item = requireObject(entry, "overrides");
      final kind = overrideVersion == 1 ? "number" : stringField(item, "kind");
      var overrideValue:Null<Any>;
      if (overrideVersion == 1) {
        overrideValue = CanonicalJson.fromJson(field(item, "value"));
      }
      else {
        final encoded = stringField(item, "encodedValue");
        try overrideValue = CanonicalJson.parseJson(encoded) catch (_:Exception)
          throw "Invalid encoded script override";
      }
      validateOverrideValue(kind, overrideValue);
      overrides.push(ScriptOverrideRecords.record(stringField(item, "targetId"),
        stringField(item, "property"),
        kind,
        overrideValue));
    }
    final identityFields = ["identityVersion", "packageId", "packageVersion", "sourceSha256", "configurationSha256"];
    var identityCount = 0;
    for (name in identityFields) {
      if (value.has(name)) identityCount++;
    }
    if (identityCount != 0 && identityCount != identityFields.length) throw "Incomplete setup script identity";
    var packageId:Null<String> = null;
    var packageVersion:Null<String> = null;
    var sourceSha256:Null<String> = null;
    var configurationSha256:Null<String> = null;
    var identityVersion:Null<Int> = null;
    if (identityCount != 0) {
      identityVersion = numberField(value, "identityVersion").toInt();
      if (identityVersion != 1) throw "Unsupported setup script identity version";
      packageId = stringField(value, "packageId");
      packageVersion = stringField(value, "packageVersion");
      sourceSha256 = stringField(value, "sourceSha256");
      configurationSha256 = stringField(value, "configurationSha256");
      if (!Sha256Digest.isHex(sourceSha256)
        || !Sha256Digest.isHex(configurationSha256)) {
        throw "Invalid setup script digest";
      }
    }
    return {
      reference: reference,
      version: version,
      identityVersion: identityVersion,
      packageId: packageId,
      packageVersion: packageVersion,
      sourceSha256: sourceSha256,
      configurationSha256: configurationSha256,
      overrideVersion: ScriptOverrideRecords.VERSION,
      overridesEnabled: overridesEnabled,
      overrides: overrides
    };
  }

  static function wireEnvelopeText(raw:JsonValue):String {
    final obj = raw.asObject();
    if (obj != null && obj.length == 2 && obj.has("version") && obj.has("value")) {
      final versionField = obj.field("version");
      final valueField = obj.field("value");
      if (versionField != null && valueField != null) {
        return Json.print(JsonValue.Object(JsonObject.of([
          JsonField("version", versionField),
          JsonField("value", valueField)
        ])));
      }
    }
    return Json.print(raw);
  }

  static function validateOverrideValue(kind:String, value:Null<Any>):Void switch kind {
    case "number":
      if (value == null || !(value is Float)
        || !Math.isFinite(value)) {
        throw "Invalid numeric script override";
      }
    case "integer":
      if (!(value is Int)) throw "Invalid integer script override";
    case "boolean":
      if (!(value is Bool)) throw "Invalid boolean script override";
    case "text":
      if (value == null || !(value is String) || containsNul(value)) throw "Invalid text script override";
    case "vector":
      final values = value as? Array;
      if (values == null || values.length < 2 || values.length > 4) throw "Invalid vector script override";
      for (item in values) {
        if (item == null || !(item is Float)
          || !Math.isFinite(item)) {
          throw "Invalid vector script override";
        }
      }
    default:
      throw "Unsupported script override type";
  }

  public static function decodeSensors(text:String):Null<JsonValue> return decodeSensorsRoot(parse(text));

  public static function decodeSensorsRoot(root:Null<Any>):Null<JsonValue> {
    final rootObj = asObject(root);
    final value = rootObj?.field("sensors");
    return value == null || value.match(JsonValue.Null) ? null : value;
  }

  /** Validate the entire file before allocating native scene resources. */
  public static function decode(text:String):Array<SceneObjectData> return decodeRoot(parse(text));

  public static function decodeRoot(root:Null<Any>):Array<SceneObjectData> {
    final rootObj = asObject(root);
    if (rootObj == null) throw "Scene document must be an object";
    final values = field(rootObj, "objects").asList();
    if (values == null) throw "Scene objects must be an array";
    if (values.length > 10000) throw "Scene documents support at most 10000 objects";
    final result:Array<SceneObjectData> = [];
    final ids:Map<String, Bool> = Map();
    var sketchDraftCount = 0;
    final custom = decodeCustomMaterialsRoot(rootObj);
    for (entry in values) {
      final value = requireObject(entry, "objects");
      final id = stringField(value, "id");
      if (id == "scene" || ids.exists(id)) throw "Duplicate or reserved object ID: " + id;
      ids.set(id, true);
      final kind = stringField(value, "type");
      if (kind != "rectangle" && kind != "cad-plate" && kind != "cad-bracket"
        && kind != "cad-step" && kind != "cad-part" && kind != "cad-preview" && kind != STOCK_SIMULATION_KIND
        && kind != "human-worker" && kind != EXTRUSION_LIBRARY_KIND) {
        throw "Unsupported scene object type: " + kind;
      }
      final materialId = stringField(value, "materialId");
      final material = resolveMaterial(materialId, custom);
      final visualField = value.field("visualOverrides");
      final visual = visualField == null || visualField.match(JsonValue.Null) ? null : visualField.asObject();
      var color = material.visual.baseColor;
      if (visual != null && visual.has("baseColor")) {
        final rawColor = visual.array("baseColor");
        if (rawColor == null || rawColor.length != 3) throw "Invalid scene material color";
        color = [];
        for (channelValue in rawColor) {
          final channel = channelValue.asNumber();
          if (channel == null || !Math.isFinite(channel) || channel < 0 || channel > 1)
            throw "Invalid scene material color";
          color.push(channel);
        }
      }
      final appearance:Appearance = {
        finish: visual == null || !visual.has("finish") ? materialId : stringField(visual, "finish"),
        metallic: visual == null ? material.visual.metallic : optionalBounded(visual,
          "metallic",
          0,
          1,
          material.visual.metallic),
        roughness: visual == null ? material.visual.roughness : optionalBounded(visual,
          "roughness",
          0,
          1,
          material.visual.roughness)
      };
      final visible = field(value, "visible").asBool();
      if (visible == null) throw "Object visibility must be a boolean";
      final visibleValue:Bool = visible;
      final collisionEnabled = optionalBool(value, "collisionEnabled", visibleValue);
      final dynamicBody = optionalBool(value, "dynamicBody", false);
      final cadGraph = optionalText(value, "cadGraph");
      final meshSnapshot = optionalText(value, "meshSnapshot");
      final sketchDraft = optionalText(value, "sketchDraft");
      var extensions = optionalExtensions(value);
      final legacyJobPath = optionalText(value, "job_path");
      if (legacyJobPath != null) {
        if (kind != STOCK_SIMULATION_KIND || legacyJobPath.trim() == "" || containsNul(legacyJobPath))
          throw "Invalid stock simulation job path";
        final target = extensions ?? {
          final created = Map<String, String>();
          extensions = created;
          created;
        };
        if (!target.exists(STOCK_SOURCE_EXTENSION_KEY)) target.set(STOCK_SOURCE_EXTENSION_KEY, legacyJobPath);
      }
      final stockSource = extensions?.get(STOCK_SOURCE_EXTENSION_KEY);
      if (stockSource != null && (kind != STOCK_SIMULATION_KIND || stockSource.trim() == ""))
        throw "Invalid stock simulation source";
      var worker:Null<WorkerObjectData> = null;
      if (kind == "human-worker") {
        final source = field(value, "worker").asObject();
        if (source == null) throw "Worker data must be an object";
        final zonesRaw = field(source, "zones").asList();
        if (zonesRaw == null) throw "Worker zones must be an array";
        final zones:Array<String> = [];
        for (zoneValue in zonesRaw) {
          final zone = zoneValue.asText();
          if (zone == null || zone == "") throw "Worker zone needs an object ID";
          zones.push(zone);
        }
        worker = {asset: stringField(source, "asset"), job: stringField(source, "job"), zones: zones};
      } else {
        final workerField = value.field("worker");
        if (workerField != null && !workerField.match(JsonValue.Null))
          throw "Worker data belongs only to human-worker objects";
      }
      if ((kind == "cad-plate" || kind == "cad-bracket" || kind == "cad-step" || kind == "cad-part"
        || kind == EXTRUSION_LIBRARY_KIND)
        && cadGraph != null && cadGraph.byteLength() > 10000000) {
        throw "CAD feature graph is too large";
      }
      if (kind == EXTRUSION_LIBRARY_KIND && cadGraph == null)
        throw "Library part requires a recipe graph";
      if (kind == "cad-preview" && (meshSnapshot == null
        || meshSnapshot.byteLength() > 50000000)) {
        throw "CAD preview object requires a bounded mesh snapshot";
      }
      if (kind != "cad-preview" && meshSnapshot != null) throw "Mesh snapshots are only valid on CAD preview objects";
      if (sketchDraft != null) {
        sketchDraftCount++;
        if (sketchDraftCount > 1) throw "Scene documents can contain only one active sketch draft";
        if (sketchDraft.byteLength() > 10000000 || (kind != "cad-plate"
          && kind != "cad-bracket" && kind != "cad-step" && kind != "cad-part")) {
          throw "Invalid sketch draft owner";
        }
        final draft = SketchDraftCodec.decode(sketchDraft);
        if (draft.featureIndex < 0 && kind != "cad-part") throw "new sketch drafts require a generic CAD part";
      }
      result.push(SceneObjectData {
        id,
        label = stringField(value, "label"),
        type = kind,
        x = bounded(value, "x", -1000000, 1000000),
        y = bounded(value, "y", -1000000, 1000000),
        z = kind == "human-worker" ? 0.0 : bounded(value, "z", -1000000, 1000000),
        width = bounded(value, "width", 0.000001, 1000000),
        height = bounded(value, "height", 0.000001, 1000000),
        depth = optionalBounded(value, "depth", 0.000001, 1000000, 0.1),
        collisionEnabled = kind == "human-worker" ? false : collisionEnabled,
        dynamicBody = kind == "human-worker" ? false : dynamicBody,
        mass = optionalBounded(value, "mass", 0.000001, 1000000, 1.0),
        red = color[0],
        green = color[1],
        blue = color[2],
        appearance,
        materialId,
        visible = visibleValue,
        hiddenBy = optionalTextArray(value, "hiddenBy", 256),
        rotation = kind == "human-worker" ? workerYawRotation(optionalRotation(value)) : optionalRotation(value),
        cadGraph,
        meshSnapshot,
        sketchDraft,
        worker,
        extensions
      });
    }
    return result;
  }

  static function workerYawRotation(rotation:Null<Array<Float>>):Null<Array<Float>> {
    if (rotation == null) return null;
    final yaw = Math.atan2(2 * (rotation[3] * rotation[2] + rotation[0] * rotation[1]),
      1 - 2 * (rotation[1] * rotation[1] + rotation[2] * rotation[2]));
    return [0.0, 0.0, Math.sin(yaw * 0.5), Math.cos(yaw * 0.5)];
  }

  static function requireObject(value:JsonValue, name:String):JsonObject {
    final obj = value.asObject();
    if (obj == null) throw "Scene entry must be an object: " + name;
    return obj;
  }

  static function field(value:JsonObject, name:String):JsonValue {
    final data = value.field(name);
    if (data == null) throw "Missing scene field: " + name;
    return data;
  }
  static function stringField(value:JsonObject, name:String):String {
    final result = field(value, name).asText();
    if (result == null) throw "Scene field must be text: " + name;
    if (result.trim() == ""
      || containsNul(result)) {
      throw "Scene field cannot be empty or contain NUL: " + name;
    }
    return result;
  }
  public static function containsNul(value:String):Bool {
    for (code in value.codePoints()) {
      if (code == 0) return true;
    }
    return false;
  }
  static function numberField(value:JsonObject, name:String):Float {
    final result = field(value, name).asNumber();
    if (result == null) throw "Scene field must be numeric: " + name;
    if (!Math.isFinite(result)) throw "Scene field must be finite: " + name;
    return result;
  }
  static function bounded(value:JsonObject, name:String, minimum:Float, maximum:Float):Float {
    final result = numberField(value, name);
    if (result < minimum || result > maximum) throw "Scene field is out of range: " + name;
    return result;
  }
  static function optionalBounded(value:JsonObject,
      name:String, minimum:Float, maximum:Float, fallback:Float):Float return value.has(name) ? bounded(value,
    name,
    minimum,
    maximum) : fallback;
  static function optionalBool(value:JsonObject, name:String, fallback:Bool):Bool {
    if (!value.has(name)) return fallback;
    final result = value.bool(name);
    if (result == null) throw 'Scene field must be boolean: $name';
    return result;
  }
  static function optionalText(value:JsonObject, name:String):Null<String> {
    final raw = value.field(name);
    if (raw == null || raw.match(JsonValue.Null)) return null;
    final result = raw.asText();
    if (result == null) throw 'Scene field must be text: $name';
    return result;
  }

  static function optionalExtensions(value:JsonObject):Null<Map<String, String>> {
    final rawField = value.field("extensions");
    if (rawField == null || rawField.match(JsonValue.Null)) return null;
    final obj = rawField.asObject();
    if (obj == null) throw "Scene object extensions must be an object";
    if (obj.length > 256) throw "Scene object has too many extensions";
    var result:Null<Map<String, String>> = null;
    for (entry in obj) {
      final key = entry.name;
      if (key.trim() == "" || containsNul(key))
        throw "Scene object extension key cannot be empty or contain NUL";
      final extValue = entry.value.asText();
      if (extValue == null) throw 'Scene object extension "$key" must be text';
      if (containsNul(extValue)) throw 'Scene object extension "$key" cannot contain NUL';
      if (extValue.byteLength() > 1000000) throw 'Scene object extension "$key" is too large';
      final target = result ?? {
        final created = Map<String, String>();
        result = created;
        created;
      };
      target.set(key, extValue);
    }
    return result;
  }

  static function optionalTextArray(value:JsonObject, name:String, maximum:Int):Null<Array<String>> {
    final rawField = value.field(name);
    if (rawField == null || rawField.match(JsonValue.Null)) return null;
    final items = rawField.asList();
    if (items == null) throw 'Scene field must be an array: $name';
    if (items.length > maximum) throw 'Scene field has too many entries: $name';
    final result:Array<String> = [];
    final seen = Map<String, Bool>();
    for (item in items) {
      final id = item.asText();
      if (id == null) throw 'Scene field entries must be text: $name';
      if (id.trim() == ""
        || containsNul(id) || seen.exists(id)) {
        throw 'Scene field contains an invalid or duplicate entry: $name';
      }
      seen.set(id, true);
      result.push(id);
    }
    return result;
  }

  static function optionalRotation(value:JsonObject):Null<Array<Float>> {
    final rawField = value.field("rotation");
    if (rawField == null || rawField.match(JsonValue.Null)) return null;
    final items = rawField.asList();
    if (items == null) throw "Object rotation must be a quaternion";
    if (items.length != 4) throw "Object rotation must have four components";
    final result:Array<Float> = [];
    for (item in items) {
      final number = item.asNumber();
      if (number == null || !Math.isFinite(number)) throw "Object rotation must be finite";
      result.push(number);
    }
    final length = result[0] * result[0] + result[1] * result[1] + result[2] * result[2] + result[3] * result[3];
    if (Math.abs(length - 1) > 1e-4) throw "Object rotation must be normalized";
    return result;
  }
}
