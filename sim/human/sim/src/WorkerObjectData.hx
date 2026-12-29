package materia.human.sim;

import materia.project.scene.SceneObjectData;
import materia.project.scene.SceneObjectValidator;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Authored worker content stored in `SceneObjectData.extensions["materia.human.worker"]`. */
typedef WorkerObjectData = {
  var asset:String;
  var job:String;
  var zones:Array<String>;
}

/** Codec and `SceneObjectData.extensions` helpers for `WorkerObjectData`. */
class WorkerObjectDataCodec {
  /** Scene object type string for authored human worker objects. */
  public static inline final KIND:String = "human-worker";
  /** `SceneObjectData` extension key storing serialized `WorkerObjectData` JSON. */
  public static inline final EXTENSION_KEY:String = "materia.human.worker";

  /**
   * Persistence validator for `human-worker`: migrates legacy `"worker"` JSON into
   * `extensions["materia.human.worker"]`, validates payload via `decodeObject`, normalizes
   * floor/yaw/physics constraints, and rejects worker data attached to foreign object kinds.
   */
  public static function validator():SceneObjectValidator return {kinds: [KIND],
    decode: (raw, record, _context) -> {
      final legacyField = raw.field("worker");
      if (legacyField != null && !legacyField.match(JsonValue.Null)) {
        final legacyObj = legacyField.asObject();
        if (legacyObj == null) throw "Worker data must be an object";
        final encodedLegacy = encode(decodeObject(legacyObj));
        if (record.extension(EXTENSION_KEY) == null) {
          record.setExtension(EXTENSION_KEY, encodedLegacy);
        }
      }
      final workerExt = record.extension(EXTENSION_KEY);
      if (workerExt == null) throw "Missing scene field: worker";
      decode(workerExt);
      record.z = 0.0;
      record.collisionEnabled = false;
      record.dynamicBody = false;
      record.rotation = yawRotation(record.rotation);
    },
      rejectForeign: (raw, record, _context) -> {
    final workerField = raw.field("worker");
    if ((workerField != null && !workerField.match(JsonValue.Null))
      || record.extension(EXTENSION_KEY) != null) {
      throw "Worker data belongs only to human-worker objects";
    }
  }
  };

  /** Encode `data` as deterministic JSON for `SceneObjectData.extensions`. */
  public static function encode(data:WorkerObjectData):String {
    return Json.print(JsonValue.Object(JsonObject.of([
      JsonField("asset", JsonValue.Text(data.asset)),
      JsonField("job", JsonValue.Text(data.job)),
      JsonField("zones", JsonValue.List([for (zone in data.zones) JsonValue.Text(zone)]))
    ])));
  }

  /** Parse and validate JSON stored under `EXTENSION_KEY`. */
  public static function decode(encoded:String):WorkerObjectData {
    final parsed = switch Json.parse(encoded) {
      case Ok(value): value;
      case Err(error): throw 'Invalid worker data JSON: $error';
    };
    final source = parsed.asObject();
    if (source == null) throw "Worker data must be an object";
    return decodeObject(source);
  }

  /** Validate and extract `WorkerObjectData` from a parsed JSON object. */
  public static function decodeObject(source:JsonObject):WorkerObjectData {
    final asset = stringField(source, "asset");
    final job = stringField(source, "job");
    final zonesRaw = field(source, "zones").asList();
    if (zonesRaw == null) throw "Worker zones must be an array";
    final zones:Array<String> = [];
    for (zoneValue in zonesRaw) {
      final zone = zoneValue.asText();
      if (zone == null || zone == "") throw "Worker zone needs an object ID";
      zones.push(zone);
    }
    return {asset: asset, job: job, zones: zones};
  }

  static function yawRotation(rotation:Null<Array<Float>>):Null<Array<Float>> {
    if (rotation == null) return null;
    final yaw = Math.atan2(2 * (rotation[3] * rotation[2] + rotation[0] * rotation[1]),
      1 - 2 * (rotation[1] * rotation[1] + rotation[2] * rotation[2]));
    return [0.0, 0.0, Math.sin(yaw * 0.5), Math.cos(yaw * 0.5)];
  }

  /** Read and decode worker data from an extension map, or `null` when absent. */
  public static function fromExtensions(extensions:Null<Map<String, String>>):Null<WorkerObjectData> {
    final raw = extensions?.get(EXTENSION_KEY);
    return raw == null ? null : decode(raw);
  }

  /** Read and decode worker data from `record`, or `null` when absent. */
  public static function read(record:SceneObjectData):Null<WorkerObjectData>
    return fromExtensions(record.extensions);

  /** Write encoded worker data into `record.extensions`, or remove it when `null`. */
  public static function write(record:SceneObjectData, data:Null<WorkerObjectData>):Void
    record.setExtension(EXTENSION_KEY, data == null ? null : encode(data));

  static function field(value:JsonObject, name:String):JsonValue {
    final data = value.field(name);
    if (data == null) throw "Missing scene field: " + name;
    return data;
  }

  static function stringField(value:JsonObject, name:String):String {
    final result = field(value, name).asText();
    if (result == null) throw "Scene field must be text: " + name;
    if (result.trim() == "" || containsNul(result)) {
      throw "Scene field cannot be empty or contain NUL: " + name;
    }
    return result;
  }

  static function containsNul(value:String):Bool {
    for (code in value.codePoints()) {
      if (code == 0) return true;
    }
    return false;
  }
}
