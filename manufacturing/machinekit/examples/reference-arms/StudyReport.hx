import materia.project.CanonicalJson;
import std.json.JsonField;
import std.json.JsonObject;

/** Records a reference-arm study writes to its JSON reports. */
class StudyReport {
  /** A record whose fields are written in the order given, which an anonymous object does not keep. */
  public static function row(fields:Map<String, Null<Any>>):JsonObject
    return JsonObject.of([for (name => value in fields) new JsonField(name, CanonicalJson.toJsonValue(value))]);
}
