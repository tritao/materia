package materia.human.sim;

import materia.project.scene.SceneObjectData;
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
  /** `SceneObjectData` extension key storing serialized `WorkerObjectData` JSON. */
  public static inline final EXTENSION_KEY:String = "materia.human.worker";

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
