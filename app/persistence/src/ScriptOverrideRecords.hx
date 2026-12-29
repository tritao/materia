package app.persistence;

import materia.project.CanonicalJson;
import materia.project.scene.ScriptOverrideRecord;
import std.json.Json;

/** Pure JSON encoding and decoding helpers for persisted script-owned scene override records. */
class ScriptOverrideRecords {
  /** Version of the override records in a saved scene. */
  public static inline final VERSION:Int = 2;

  /** An override record holding `value` as canonical JSON. */
  public static function record(targetId:String,
      property:String, kind:String, value:Null<Any>):ScriptOverrideRecord {
    return {
      targetId: targetId,
      property: property,
      kind: kind,
      encodedValue: Json.print(CanonicalJson.toJsonValue(value))
    };
  }
}
