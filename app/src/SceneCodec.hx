package app;

import bimkit.BimCodec;
import bimkit.BimDocument;
import cadkit.parametric.DocumentCodec;
import humankit.job.HumanJobSpec;
import materia.project.Appearance.Appearances;
import materia.project.Appearance;
import materia.project.JsonText;
import materia.project.MaterialDef;
import materia.project.MaterialLibrary;
import processkit.session.RobotMotionTrack;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;
import std.wire.WireFailure;

class SceneCodec {
  public static inline var FORMAT:String = "materia.scene";
  public static inline var VERSION:Int = 2;

  public static function encode(scene:EditorScene,
      ?sensors:SensorConfiguration,
      ?script:ScriptOwnershipRecord,
      ?bim:BimDocument,
      ?project:ProjectSceneRecord,
      ?authoredObjects:Array<SceneObjectData>,
      ?customMaterials:Array<MaterialDef>,
      ?recipeDocument:String,
      ?robotMotions:Array<RobotMotionTrack>):String {
    var custom = customMaterials == null ? [] : customMaterials;
    MaterialLibrary.validateCustom(custom);
    var objects = script == null ? (authoredObjects == null ? scene.recordsForSave() : authoredObjects) : [];
    var encodedObjects:Array<JsonValue> = [for (object in objects) encodeObject(object, custom)];
    return Json.print(DocumentCodec.toJsonValue({
      format: FORMAT,
      version: VERSION,
      objects: encodedObjects,
      sensors: script == null && sensors != null ? sensors.records() : null,
      script: script,
      project: project,
      materials: JsonText.parse(JsonWire.encode(MaterialLibrary.all().concat(custom)), "the material library"),
      bim: bim == null ? null : JsonText.parse(BimCodec.encode(bim), "the BIM document"),
      recipeDocument: recipeDocument,
      robotMotions: robotMotions == null
        || robotMotions.length == 0 ? null : [for (track in robotMotions) track.record()]
    }),
      "  ") + "\n";
  }

  /** Serialize editor color fields as sparse material visuals. */
  public static function encodeObject(object:SceneObjectData, ?customMaterials:Array<MaterialDef>):JsonValue {
    var custom = customMaterials == null ? [] : customMaterials;
    var finish = object.appearance == null ? "neutral" : object.appearance.finish;
    var id = object.materialId == null ? (hasMaterial(finish, custom) ? finish : "neutral") : object.materialId;
    var material = resolveMaterial(id, custom);
    var fields:Array<JsonField> = [
      new JsonField("id", JsonValue.Text(object.id)),
      new JsonField("label", JsonValue.Text(object.label)),
      new JsonField("type", JsonValue.Text(object.type)),
      new JsonField("x", JsonValue.Number(object.x)),
      new JsonField("y", JsonValue.Number(object.y)),
      new JsonField("z", JsonValue.Number(object.z)),
      new JsonField("width", JsonValue.Number(object.width)),
      new JsonField("height", JsonValue.Number(object.height)),
      new JsonField("depth", JsonValue.Number(object.depth)),
      new JsonField("collisionEnabled", JsonValue.Bool(object.collisionEnabled)),
      new JsonField("dynamicBody", JsonValue.Bool(object.dynamicBody)),
      new JsonField("mass", JsonValue.Number(object.mass)),
      new JsonField("visible", JsonValue.Bool(object.visible))
    ];
    var hiddenBy = object.hiddenBy;
    if (hiddenBy != null)
      fields.push(new JsonField("hiddenBy", JsonValue.List([for (item in hiddenBy) JsonValue.Text(item)])));
    var rotation = object.rotation;
    if (rotation != null)
      fields.push(new JsonField("rotation", JsonValue.List([for (item in rotation) JsonValue.Number(item)])));
    var cadGraph = object.cadGraph;
    if (cadGraph != null) fields.push(new JsonField("cadGraph", JsonValue.Text(cadGraph)));
    var meshSnapshot = object.meshSnapshot;
    if (meshSnapshot != null) fields.push(new JsonField("meshSnapshot", JsonValue.Text(meshSnapshot)));
    var sketchDraft = object.sketchDraft;
    if (sketchDraft != null) fields.push(new JsonField("sketchDraft", JsonValue.Text(sketchDraft)));
    var worker = object.worker;
    if (worker != null) fields.push(new JsonField("worker", JsonValue.Object(JsonObject.of([
      new JsonField("asset", JsonValue.Text(worker.asset)),
      new JsonField("job", JsonValue.Text(worker.job)),
      new JsonField("zones", JsonValue.List([for (zone in worker.zones) JsonValue.Text(zone)]))
    ]))));
    fields.push(new JsonField("materialId", JsonValue.Text(id)));
    var visualFields:Array<JsonField> = [];
    var color = material.visual.baseColor;
    if (Math.abs(object.red - color[0]) > 1e-6
      || Math.abs(object.green - color[1]) > 1e-6 || Math.abs(object.blue - color[2]) > 1e-6)
      visualFields.push(new JsonField("baseColor", JsonValue.List([
        JsonValue.Number(object.red),
        JsonValue.Number(object.green),
        JsonValue.Number(object.blue)
      ])));
    var appearance = object.appearance == null ? Appearances.neutral() : object.appearance;
    if (appearance.finish != id) visualFields.push(new JsonField("finish", JsonValue.Text(appearance.finish)));
    if (Math.abs(appearance.metallic - material.visual.metallic) > 1e-6)
      visualFields.push(new JsonField("metallic", JsonValue.Number(appearance.metallic)));
    if (Math.abs(appearance.roughness - material.visual.roughness) > 1e-6)
      visualFields.push(new JsonField("roughness", JsonValue.Number(appearance.roughness)));
    if (visualFields.length > 0)
      fields.push(new JsonField("visualOverrides", JsonValue.Object(JsonObject.of(visualFields))));
    return JsonValue.Object(JsonObject.of(fields));
  }

  static function resolveMaterial(id:String, custom:Array<MaterialDef>):MaterialDef {
    var builtIn = MaterialLibrary.get(id);
    if (builtIn != null) return builtIn;
    for (item in custom) if (item.id == id) return item;
    throw 'Unknown scene material "$id"';
  }

  static function hasMaterial(id:String, custom:Array<MaterialDef>):Bool {
    if (MaterialLibrary.get(id) != null) return true;
    for (item in custom) if (item.id == id) return true;
    return false;
  }

  static function asObject(value:Null<Any>):Null<JsonObject> {
    if (value == null) return null;
    if ((value is JsonObject)) return cast(value, JsonObject);
    if ((value is JsonValue)) return cast(value, JsonValue).asObject();
    return DocumentCodec.toJsonValue(value).asObject();
  }

  /** Parse once before decoding independently validated sections. */
  public static function parse(text:String):JsonObject {
    var root = JsonText.parse(text, "the scene").asObject();
    if (root == null || stringField(root,
      "format") != FORMAT || numberField(root, "version") != VERSION) throw "Unsupported scene document";
    return root;
  }

  public static function decodeProject(text:String):Null<ProjectSceneRecord> return decodeProjectRoot(parse(text));

  public static function decodeCustomMaterialsRoot(root:Null<Any>):Array<MaterialDef> {
    var obj = asObject(root);
    var raw = obj == null ? null : obj.field("materials");
    if (raw == null || raw.match(JsonValue.Null)) return [];
    var custom:Array<MaterialDef> = [];
    var seen = new Map<String, Bool>();
    var materials:Array<MaterialDef> = switch JsonWire.decode<Array<MaterialDef>>(wireEnvelopeText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    for (material in materials) {
      var id = material.id;
      if (seen.exists(id)) throw "Duplicate scene material";
      seen.set(id, true);
      if (MaterialLibrary.get(id) != null) continue;
      custom.push(material);
    }
    MaterialLibrary.validateCustom(custom);
    return custom;
  }

  public static function decodeProjectRoot(root:Null<Any>):Null<ProjectSceneRecord> {
    var rootObj = asObject(root);
    var valueField = rootObj == null ? null : rootObj.field("project");
    if (valueField == null || valueField.match(JsonValue.Null)) return null;
    var scriptField = rootObj == null ? null : rootObj.field("script");
    if (scriptField != null && !scriptField.match(JsonValue.Null))
      throw "A scene cannot have both script and project owners";
    var value = valueField.asObject();
    if (value == null) throw "Invalid generated project record";
    var version = numberField(value, "version");
    if (version != 2) throw "Unsupported generated project record version";
    var reference = stringField(value, "reference");
    var variantId = optionalText(value, "variantId");
    if (variantId != null && (variantId.trim().length == 0
      || variantId.length > 500 || containsNul(variantId))) throw "Invalid project variant ID";
    if (value.has("jobId")) throw 'Removed project field "jobId"; select a variant with "variantId"';
    for (name in ["initialView", "inspectionCameras",
      "hiddenPrefixes"]) if (value.has(name)) throw 'Removed project presentation field "$name"';
    var presentation = optionalText(value, "presentation");
    if (presentation != null) {
      if (presentation.length > 2000000) throw "Authored presentation is too large";
      materia.presentation.PresentationEdits.decode(presentation);
    }
    var assemblyState = optionalText(value, "assemblyState");
    if (assemblyState != null && assemblyState.length > 2000000) throw "Generated project assembly state is too large";
    var assemblyDependentJoints = optionalTextArray(value, "assemblyDependentJoints", 4000);
    var assemblyMates = optionalText(value, "assemblyMates");
    if (assemblyMates != null && assemblyMates.length > 2000000) throw "Generated project mates are too large";
    var overrideValues = field(value, "overrides").asList();
    var removedValues = field(value, "removed").asList();
    var instanceValues = field(value, "instances").asList();
    if (overrideValues == null || removedValues == null || instanceValues == null)
      throw "Invalid generated project edits";
    if (overrideValues.length > 10000
      || removedValues.length > 10000 || instanceValues.length > 10000) throw "Generated project has too many edits";
    var seen = new Map<String, Bool>();
    var overrideRecords:Array<app.ProjectSceneRecord.ProjectFieldOverride> = [];
    for (entry in overrideValues) {
      var item = requireObject(entry, "overrides");
      var id = stringField(item, "targetId");
      var editKey = id + ":" + stringField(item, "property");
      if (seen.exists(editKey) || item.has("meshSnapshot") || item.has("cadGraph"))
        throw "Invalid generated project override";
      var kind = stringField(item, "kind");
      if (["number", "boolean", "text", "vector", "text-list", "appearance"].indexOf(kind) < 0
        || !item.has("value")) throw "Invalid generated project field edit";
      seen.set(editKey, true);
      var editVal = item.field("value");
      overrideRecords.push({
        targetId: id,
        property: stringField(item, "property"),
        kind: kind,
        value: editVal == null ? null : DocumentCodec.fromJson(editVal)
      });
    }
    var removedIds:Array<String> = [];
    for (entry in removedValues) {
      var id = entry.asText();
      if (id == null || id.trim().length == 0 || containsNul(id)) throw "Invalid generated project removal ID";
      if (seen.exists(id)) throw "Duplicate generated project edit ID";
      seen.set(id, true);
      removedIds.push(id);
    }
    var instanceRecords:Array<app.ProjectSceneRecord.ProjectSceneInstance> = [];
    for (entry in instanceValues) {
      var item = requireObject(entry, "instances");
      var sourceId = stringField(item, "sourceId");
      var id = stringField(item, "id");
      var rawEdits = field(item, "overrides").asList();
      if (rawEdits == null || seen.exists(id)) throw "Invalid generated project instance";
      seen.set(id, true);
      var instanceEdits:Array<app.ProjectSceneRecord.ProjectFieldOverride> = [];
      for (rawEdit in rawEdits) {
        var edit = requireObject(rawEdit, "overrides");
        var editKind = stringField(edit, "kind");
        if (["number",
          "boolean", "text", "vector", "text-list", "appearance"].indexOf(editKind) < 0 || !edit.has("value"))
          throw "Invalid generated project instance edit";
        var editVal = edit.field("value");
        instanceEdits.push({
          targetId: stringField(edit, "targetId"),
          property: stringField(edit, "property"),
          kind: editKind,
          value: editVal == null ? null : DocumentCodec.fromJson(editVal)
        });
      }
      instanceRecords.push({sourceId: sourceId, id: id, overrides: instanceEdits});
    }
    var record:ProjectSceneRecord = {
      version: version.toInt(),
      reference: reference,
      overrides: overrideRecords,
      removed: removedIds,
      instances: instanceRecords,
      assemblyState: assemblyState,
      assemblyDependentJoints: assemblyDependentJoints
    };
    if (variantId != null) record.variantId = variantId;
    if (assemblyMates != null) record.assemblyMates = assemblyMates;
    if (presentation != null) record.presentation = presentation;
    return record;
  }

  public static function decodeScript(text:String):Null<ScriptOwnershipRecord> return decodeScriptRoot(parse(text));

  public static function decodeScriptRoot(root:Null<Any>):Null<ScriptOwnershipRecord> {
    var rootObj = asObject(root);
    var valueField = rootObj == null ? null : rootObj.field("script");
    if (valueField == null || valueField.match(JsonValue.Null)) return null;
    var value = valueField.asObject();
    if (value == null) throw "Invalid script record";
    var reference = stringField(value, "reference"), version = numberField(value, "version").toInt();
    var enabled = field(value, "overridesEnabled").asBool();
    if (enabled == null) throw "Invalid script override mode";
    var overridesEnabled:Bool = enabled;
    var items = field(value, "overrides").asList();
    if (items == null) throw "Invalid script overrides";
    var overrideVersion = value.has("overrideVersion") ? numberField(value, "overrideVersion").toInt() : 1;
    if (overrideVersion < 1
      || overrideVersion > ScriptOwnership.OVERRIDE_VERSION) throw "Unsupported script override version";
    var overrides:Array<ScriptOverrideRecord> = [];
    for (entry in items) {
      var item = requireObject(entry, "overrides");
      var kind = overrideVersion == 1 ? "number" : stringField(item, "kind");
      var overrideValue:Null<Any>;
      if (overrideVersion == 1) overrideValue = DocumentCodec.fromJson(field(item, "value"));
      else {
        var encoded = stringField(item, "encodedValue");
        try overrideValue = DocumentCodec.parseJson(encoded) catch (_:Exception)
          throw "Invalid encoded script override";
      }
      validateOverrideValue(kind, overrideValue);
      overrides.push(ScriptOwnership.overrideRecord(stringField(item, "targetId"),
        stringField(item, "property"),
        kind,
        overrideValue));
    }
    var identityFields = ["identityVersion", "packageId", "packageVersion", "sourceSha256", "configurationSha256"];
    var identityCount = 0;
    for (name in identityFields) if (value.has(name)) identityCount++;
    if (identityCount != 0 && identityCount != identityFields.length) throw "Incomplete setup script identity";
    var packageId:Null<String> = null, packageVersion:Null<String> = null;
    var sourceSha256:Null<String> = null, configurationSha256:Null<String> = null;
    var identityVersion:Null<Int> = null;
    if (identityCount != 0) {
      identityVersion = numberField(value, "identityVersion").toInt();
      if (identityVersion != 1) throw "Unsupported setup script identity version";
      packageId = stringField(value, "packageId");
      packageVersion = stringField(value, "packageVersion");
      sourceSha256 = stringField(value, "sourceSha256");
      configurationSha256 = stringField(value, "configurationSha256");
      if (!Sha256Digest.isHex(sourceSha256)
        || !Sha256Digest.isHex(configurationSha256)) throw "Invalid setup script digest";
    }
    return {
      reference: reference,
      version: version,
      identityVersion: identityVersion,
      packageId: packageId,
      packageVersion: packageVersion,
      sourceSha256: sourceSha256,
      configurationSha256: configurationSha256,
      overrideVersion: ScriptOwnership.OVERRIDE_VERSION,
      overridesEnabled: overridesEnabled,
      overrides: overrides
    };
  }

  /** Optional versioned BimKit section; absent sections migrate to an empty BIM model. */
  public static function decodeBim(text:String):BimDocument return decodeBimRoot(parse(text));

  public static function decodeBimRoot(root:Null<Any>):BimDocument {
    var rootObj = asObject(root);
    var value = rootObj == null ? null : rootObj.field("bim");
    return value == null || value.match(JsonValue.Null) ? new BimDocument() : BimCodec.decode(Json.print(value));
  }

  static function wireEnvelopeText(raw:JsonValue):String {
    var obj = raw.asObject();
    if (obj != null && obj.length == 2 && obj.has("version") && obj.has("value")) {
      var versionField = obj.field("version"), valueField = obj.field("value");
      if (versionField != null && valueField != null)
        return Json.print(JsonValue.Object(JsonObject.of([
          new JsonField("version", versionField),
          new JsonField("value", valueField)
        ])));
    }
    return Json.print(raw);
  }

  static function validateOverrideValue(kind:String, value:Null<Any>):Void switch kind {
    case "number":
      if (value == null || !(value is Float)
        || !Math.isFinite(cast(value, Float))) throw "Invalid numeric script override";
    case "integer":
      if (!(value is Int)) throw "Invalid integer script override";
    case "boolean":
      if (!(value is Bool)) throw "Invalid boolean script override";
    case "text":
      if (value == null || !(value is String) || containsNul(cast(value, String))) throw "Invalid text script override";
    case "vector":
      if (value == null || !(value is Array)) throw "Invalid vector script override";
      var values = cast(value, Array<Null<Any>>);
      if (values.length < 2 || values.length > 4) throw "Invalid vector script override";
      for (item in values) if (item == null || !(item is Float)
        || !Math.isFinite(cast(item, Float))) throw "Invalid vector script override";
    default:
      throw "Unsupported script override type";
  }

  public static function decodeSensors(text:String):Null<JsonValue> return decodeSensorsRoot(parse(text));

  public static function decodeSensorsRoot(root:Null<Any>):Null<JsonValue> {
    var rootObj = asObject(root);
    var value = rootObj == null ? null : rootObj.field("sensors");
    return value == null || value.match(JsonValue.Null) ? null : value;
  }

  /** Validate the entire file before allocating native scene resources. */
  public static function decode(text:String):Array<SceneObjectData> return decodeRoot(parse(text));

  public static function decodeRoot(root:Null<Any>):Array<SceneObjectData> {
    var rootObj = asObject(root);
    if (rootObj == null) throw "Scene document must be an object";
    var values = field(rootObj, "objects").asList();
    if (values == null) throw "Scene objects must be an array";
    if (values.length > 10000) throw "Scene documents support at most 10000 objects";
    var result:Array<SceneObjectData> = [];
    var ids:Map<String, Bool> = new Map();
    var sketchDraftCount = 0;
    var custom = decodeCustomMaterialsRoot(rootObj);
    for (entry in values) {
      var value = requireObject(entry, "objects");
      var id = stringField(value, "id");
      if (id == "scene" || ids.exists(id)) throw "Duplicate or reserved object ID: " + id;
      ids.set(id, true);
      var kind = stringField(value, "type");
      if (kind != "rectangle" && kind != "cad-plate" && kind != "cad-bracket"
        && kind != "cad-step" && kind != "cad-part" && kind != "cad-preview" && kind != StockSimulationSession.KIND
        && kind != "human-worker" && kind != app.editor.ExtrusionObjectKind.KIND)
        throw "Unsupported scene object type: " + kind;
      var materialId = stringField(value, "materialId");
      var material = resolveMaterial(materialId, custom);
      var visualField = value.field("visualOverrides");
      var visual = visualField == null || visualField.match(JsonValue.Null) ? null : visualField.asObject();
      var color = material.visual.baseColor;
      if (visual != null && visual.has("baseColor")) {
        var rawColor = visual.array("baseColor");
        if (rawColor == null || rawColor.length != 3) throw "Invalid scene material color";
        color = [];
        for (channelValue in rawColor) {
          var channel = channelValue.asNumber();
          if (channel == null || !Math.isFinite(channel) || channel < 0 || channel > 1)
            throw "Invalid scene material color";
          color.push(channel);
        }
      }
      var appearance:Appearance = {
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
      var visible = field(value, "visible").asBool();
      if (visible == null) throw "Object visibility must be a boolean";
      var visibleValue:Bool = visible;
      var collisionEnabled = optionalBool(value, "collisionEnabled", visibleValue);
      var dynamicBody = optionalBool(value, "dynamicBody", false);
      var cadGraph = optionalText(value, "cadGraph");
      var meshSnapshot = optionalText(value, "meshSnapshot");
      var sketchDraft = optionalText(value, "sketchDraft");
      var worker:Null<WorkerObjectData> = null;
      if (kind == "human-worker") {
        var source = field(value, "worker").asObject();
        if (source == null) throw "Worker data must be an object";
        var zonesRaw = field(source, "zones").asList();
        if (zonesRaw == null) throw "Worker zones must be an array";
        var zones:Array<String> = [];
        for (zoneValue in zonesRaw) {
          var zone = zoneValue.asText();
          if (zone == null || zone == "") throw "Worker zone needs an object ID";
          zones.push(zone);
        }
        worker = {asset: stringField(source, "asset"), job: stringField(source, "job"), zones: zones};
        // A malformed job remains editable and is reported by the worker inspector.
        try HumanJobSpec.parse(worker.job) catch (error:Exception) {
          _ = std.io.Stdio.stderr()
            .writeText('SceneCodec: deferred malformed worker job "${worker.job}": ${error.message}\n');
        }
      } else {
        var workerField = value.field("worker");
        if (workerField != null && !workerField.match(JsonValue.Null))
          throw "Worker data belongs only to human-worker objects";
      }
      if ((kind == "cad-plate" || kind == "cad-bracket" || kind == "cad-step" || kind == "cad-part"
        || kind == app.editor.ExtrusionObjectKind.KIND)
        && cadGraph != null && cadGraph.length > 10000000) throw "CAD feature graph is too large";
      if (kind == app.editor.ExtrusionObjectKind.KIND && cadGraph == null)
        throw "Library part requires a recipe graph";
      if (kind == "cad-preview" && (meshSnapshot == null
        || meshSnapshot.length > 50000000)) throw "CAD preview object requires a bounded mesh snapshot";
      if (kind != "cad-preview" && meshSnapshot != null) throw "Mesh snapshots are only valid on CAD preview objects";
      if (sketchDraft != null) {
        sketchDraftCount++;
        if (sketchDraftCount > 1) throw "Scene documents can contain only one active sketch draft";
        if (sketchDraft.length > 10000000 || (kind != "cad-plate"
          && kind != "cad-bracket" && kind != "cad-step" && kind != "cad-part")) throw "Invalid sketch draft owner";
        var draft = SketchDraftCodec.decode(sketchDraft);
        if (draft.featureIndex < 0 && kind != "cad-part") throw "new sketch drafts require a generic CAD part";
      }
      result.push({
        id: id,
        label: stringField(value, "label"),
        type: kind,
        x: bounded(value, "x", -1000000, 1000000),
        y: bounded(value, "y", -1000000, 1000000),
        z: kind == "human-worker" ? 0.0 : bounded(value, "z", -1000000, 1000000),
        width: bounded(value, "width", 0.000001, 1000000),
        height: bounded(value, "height", 0.000001, 1000000),
        depth: optionalBounded(value, "depth", 0.000001, 1000000, 0.1),
        collisionEnabled: kind == "human-worker" ? false : collisionEnabled,
        dynamicBody: kind == "human-worker" ? false : dynamicBody,
        mass: optionalBounded(value, "mass", 0.000001, 1000000, 1.0),
        red: color[0],
        green: color[1],
        blue: color[2],
        appearance: appearance,
        materialId: materialId,
        visible: visibleValue,
        hiddenBy: optionalTextArray(value, "hiddenBy", 256),
        rotation: kind == "human-worker" ? workerYawRotation(optionalRotation(value)) : optionalRotation(value),
        cadGraph: cadGraph,
        meshSnapshot: meshSnapshot,
        sketchDraft: sketchDraft,
        worker: worker
      });
    }
    return result;
  }

  static function workerYawRotation(rotation:Null<Array<Float>>):Null<Array<Float>> {
    if (rotation == null) return null;
    var yaw = Math.atan2(2 * (rotation[3] * rotation[2] + rotation[0] * rotation[1]),
      1 - 2 * (rotation[1] * rotation[1] + rotation[2] * rotation[2]));
    return [0.0, 0.0, Math.sin(yaw * 0.5), Math.cos(yaw * 0.5)];
  }

  static function requireObject(value:JsonValue, name:String):JsonObject {
    var obj = value.asObject();
    if (obj == null) throw "Scene entry must be an object: " + name;
    return obj;
  }

  static function field(value:JsonObject, name:String):JsonValue {
    var data = value.field(name);
    if (data == null) throw "Missing scene field: " + name;
    return data;
  }
  static function stringField(value:JsonObject, name:String):String {
    var result = field(value, name).asText();
    if (result == null) throw "Scene field must be text: " + name;
    if (result.trim().length == 0
      || containsNul(result)) throw "Scene field cannot be empty or contain NUL: " + name;
    return result;
  }
  public static function containsNul(value:String):Bool {
    for (index in 0...value.length) if (value.charCodeAt(index) == 0) return true;
    return false;
  }
  static function numberField(value:JsonObject, name:String):Float {
    var result = field(value, name).asNumber();
    if (result == null) throw "Scene field must be numeric: " + name;
    if (result != result || result - result != 0) throw "Scene field must be finite: " + name;
    return result;
  }
  static function bounded(value:JsonObject, name:String, minimum:Float, maximum:Float):Float {
    var result = numberField(value, name);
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
    var result = value.bool(name);
    if (result == null) throw 'Scene field must be boolean: $name';
    return result;
  }
  static function optionalText(value:JsonObject, name:String):Null<String> {
    var raw = value.field(name);
    if (raw == null || raw.match(JsonValue.Null)) return null;
    var result = raw.asText();
    if (result == null) throw 'Scene field must be text: $name';
    return result;
  }

  static function optionalTextArray(value:JsonObject, name:String, maximum:Int):Null<Array<String>> {
    var rawField = value.field(name);
    if (rawField == null || rawField.match(JsonValue.Null)) return null;
    var items = rawField.asList();
    if (items == null) throw 'Scene field must be an array: $name';
    if (items.length > maximum) throw 'Scene field has too many entries: $name';
    var result:Array<String> = [];
    var seen = new Map<String, Bool>();
    for (item in items) {
      var id = item.asText();
      if (id == null) throw 'Scene field entries must be text: $name';
      if (id.trim().length == 0
        || containsNul(id) || seen.exists(id)) throw 'Scene field contains an invalid or duplicate entry: $name';
      seen.set(id, true);
      result.push(id);
    }
    return result;
  }

  static function optionalRotation(value:JsonObject):Null<Array<Float>> {
    var rawField = value.field("rotation");
    if (rawField == null || rawField.match(JsonValue.Null)) return null;
    var items = rawField.asList();
    if (items == null) throw "Object rotation must be a quaternion";
    if (items.length != 4) throw "Object rotation must have four components";
    var result:Array<Float> = [];
    for (item in items) {
      var number = item.asNumber();
      if (number == null || !Math.isFinite(number)) throw "Object rotation must be finite";
      result.push(number);
    }
    var length = result[0] * result[0] + result[1] * result[1] + result[2] * result[2] + result[3] * result[3];
    if (Math.abs(length - 1) > 1e-4) throw "Object rotation must be normalized";
    return result;
  }
}
