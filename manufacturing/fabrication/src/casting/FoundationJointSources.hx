package materia.casting;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingRecordCodec as C;
import materia.casting.InsertSpec.InsertSpecCodec;
import materia.casting.InterfaceRequirement.InterfaceRequirements;

/** Facts copied from source components, in the foundation snapshot's frame.
 * Each component occurs once even when several joints reference it.
 */
typedef FoundationJointBody = {
  var member:String;
  var pose:AssemblyFrame;
  var interfaces:Array<InterfaceRequirement>;
  /** Members owned by explicitly declared InsertRecess owners. */
  var insertMembers:Array<String>;
}
typedef FoundationJointInsert = {
  var member:String;
  var pose:AssemblyFrame;
  var spec:InsertSpec;
}
enum abstract FoundationJointScrewKind(String) to String {
  var Iso4762Steel88 = "iso4762-8.8";
  var Iso4026NominalSteel = "iso4026-nominal-steel";
}
typedef FoundationJointScrew = {
  var member:String;
  var kind:FoundationJointScrewKind;
  var partNumber:String;
  var thread:InsertHole.InsertThread;
  var shankLength:Float;
  var threadedLength:Float;
  /** Bearing plane with +Z pointing along the actual shank. */
  var bearingFrame:AssemblyFrame;
}
typedef FoundationJointSources = {
  var bodies:Array<FoundationJointBody>;
  var inserts:Array<FoundationJointInsert>;
  var screws:Array<FoundationJointScrew>;
}
typedef FoundationJointOccurrence = {
  var id:String;
  var joint:FoundationJoint;
}

class FoundationJointSourceCodec {
  public static function empty():FoundationJointSources return {bodies: [], inserts: [], screws: []};
  public static function snapshot(raw:std.json.JsonValue):FoundationJointSources {
    final obj = C.requireObject(raw, "foundation joint sources");
    C.jsonFields(obj, ["bodies", "inserts", "screws"]);
    final result = empty();
    final seen:Map<String, Bool> = [];
    for (rowValue in bounded(obj, "bodies")) {
      final row = C.requireObject(rowValue, "foundation joint body");
      C.jsonFields(row, ["member", "pose", "interfaces", "insertMembers"]);
      final interfacesRaw = C.jsonField(row, "interfaces");
      final body:FoundationJointBody = {
        member: member(row, seen),
        pose: C.jsonFrame(C.jsonField(row, "pose")),
        interfaces: InterfaceRequirements.snapshot(interfacesRaw ?? std.json.JsonValue.Null),
        insertMembers: []
      };
      final owners:Map<String, Bool> = [];
      for (value in bounded(row, "insertMembers")) {
        final id = value.asText();
        if (id == null) throw "Invalid foundation joint insert owner";
        C.referencePath(id);
        if (owners.exists(id)) throw "Duplicate foundation joint insert owner: " + id;
        owners.set(id, true);
        body.insertMembers.push(id);
      }
      std.Comparison.sort(body.insertMembers);
      result.bodies.push(body);
    }
    for (rowValue in bounded(obj, "inserts")) {
      final row = C.requireObject(rowValue, "foundation joint insert");
      C.jsonFields(row, ["member", "pose", "spec"]);
      final specRaw = C.jsonField(row, "spec");
      result.inserts.push({
        member: member(row, seen),
        pose: C.jsonFrame(C.jsonField(row, "pose")),
        spec: InsertSpecCodec.snapshot(specRaw ?? std.json.JsonValue.Null)
      });
    }
    for (rowValue in bounded(obj, "screws")) {
      final row = C.requireObject(rowValue, "foundation joint screw");
      C.jsonFields(row, ["member", "kind", "partNumber", "thread", "shankLength", "threadedLength", "bearingFrame"]);
      final kind:FoundationJointScrewKind = switch C.jsonString(row, "kind") {
        case "iso4762-8.8":
          FoundationJointScrewKind.Iso4762Steel88;
        case "iso4026-nominal-steel":
          FoundationJointScrewKind.Iso4026NominalSteel;
        default:
          throw "Unsupported foundation joint screw kind";
      };
      final partNumber = C.jsonString(row, "partNumber");
      if (partNumber.trim() == "" || partNumber.byteLength() > 2048
        || materia.assembly.AssemblyCodec.containsNul(partNumber)) {
        throw "Invalid foundation joint screw part number";
      }
      final threadRaw = C.jsonField(row, "thread");
      final screw:FoundationJointScrew = {
        member: member(row, seen),
        kind: kind,
        partNumber: partNumber,
        thread: InsertThreadCodec.snapshot(threadRaw ?? std.json.JsonValue.Null),
        shankLength: C.jsonNumber(row, "shankLength"),
        threadedLength: C.jsonNumber(row, "threadedLength"),
        bearingFrame: C.jsonFrame(C.jsonField(row, "bearingFrame"))
      };
      if (screw.thread.internal || screw.shankLength <= 0 || screw.threadedLength <= 0 || screw.threadedLength
        > screw.shankLength) {
        throw "Invalid foundation joint external screw geometry: " + screw.member;
      }
      result.screws.push(screw);
    }
    result.bodies.sort((a, b) -> std.Comparison.compare(a.member, b.member));
    result.inserts.sort((a, b) -> std.Comparison.compare(a.member, b.member));
    result.screws.sort((a, b) -> std.Comparison.compare(a.member, b.member));
    return result;
  }
  public static function copy(source:FoundationJointSources):FoundationJointSources return snapshot(record(source));

  public static function record(source:FoundationJointSources):std.json.JsonValue {
    final s = source;
    return materia.project.CanonicalJson.toJsonValue({
      bodies: [for (body in s.bodies) {
        member: body.member,
        pose: body.pose, interfaces: InterfaceRequirements.records(body.interfaces), insertMembers: body.insertMembers
      }],
      inserts: [for (insert in s.inserts) {
        member: insert.member, pose: insert.pose, spec: InsertSpecCodec.record(insert.spec)
      }],
      screws: s.screws
    });
  }
  public static function occurrences(raw:std.json.JsonValue):Array<FoundationJointOccurrence> {
    final rows = raw.asList();
    if (rows == null) throw "Invalid foundation joint occurrence list";
    if (rows.length > 256) throw "Too many foundation joint occurrences";
    final result:Array<FoundationJointOccurrence> = [];
    final seen:Map<String, Bool> = [];
    for (rowValue in rows) {
      final row = C.requireObject(rowValue, "foundation joint occurrence");
      C.jsonFields(row, ["id", "joint"]);
      final id = C.jsonString(row, "id");
      C.referencePath(id);
      if (seen.exists(id)) throw "Duplicate foundation joint occurrence: " + id;
      seen.set(id, true);
      final jointRaw = C.jsonField(row, "joint");
      result.push({
        id: id,
        joint: FoundationJoint.FoundationJoints.snapshot(jointRaw ?? std.json.JsonValue.Null)
      });
    }
    result.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return result;
  }
  static function member(row:std.json.JsonObject, seen:Map<String, Bool>):String {
    final value = C.jsonString(row, "member");
    C.referencePath(value);
    if (seen.exists(value)) throw "Duplicate foundation joint source member: " + value;
    seen.set(value, true);
    return value;
  }
  static function bounded(raw:std.json.JsonObject, name:String):Array<std.json.JsonValue> {
    final rows = C.jsonArray(raw, name);
    if (rows.length > 512) throw "Too many foundation joint source records";
    return rows;
  }
}
