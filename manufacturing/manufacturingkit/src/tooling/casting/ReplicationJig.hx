package materia.tooling.casting;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingSolid;
import materia.casting.CastingSolid.CastingSolidCodec;
import materia.casting.CastingRecordCodec as C;
import materia.casting.CastingFeatureCodec as Fields;
import materia.casting.InterfaceRelationship;
import materia.casting.InterfaceRelationship.InterfaceRelationships as Relationships;
import materia.casting.InterfaceRequirement;
import materia.casting.InterfaceRequirement.InterfaceRequirements;

enum abstract ReplicationMasterKind(String) to String {
  var GroundBar = "ground-bar";
  var GroundPlate = "ground-plate";
  var GraniteSquare = "granite-square";
  var AxisMaster = "axis-master";
  var Rail = "rail";
  var SurfacePlate = "surface-plate";
}

typedef ReplicationJack = {
  var id:String;
  /** Contact position in the master's blank coordinates. */
  var position:{x:Float, y:Float, z:Float};
  var lockReference:Null<String>;
}

typedef ReplicationMaster = {
  var id:String;
  var kind:ReplicationMasterKind;
  var body:CastingSolid;
  /** Blank placement on the common jig frame. */
  var pose:AssemblyFrame;
  /** Contact plane (+Z normal), reference edge (+X), or axis (+Z) in the blank. */
  var reference:AssemblyFrame;
  var members:Array<InterfaceMember>;
  var finish:InterfaceFinish;
  var jacks:Array<ReplicationJack>;
  var releaseSpec:Null<String>;
  var flatnessMm:Null<Float>;
  var inspectionReference:Null<String>;
}

typedef ReplicationJig = {
  var id:String;
  var datumSchemeId:String;
  var frameReference:String;
  /** Common rigid frame in the foundation's source coordinates. */
  var pose:AssemblyFrame;
  var masters:Array<ReplicationMaster>;
}

/** Authored process geometry, never a second design interface or tolerance.
 * Records alone do not qualify rigidity, support hardware or measured alignment.
 */
class ReplicationJigCodec {
  public static function snapshot(raw:std.json.JsonValue):Array<ReplicationJig> {
    final rows = raw.asList();
    if (rows == null) throw "Invalid replication jig list";
    if (rows.length > 128) throw "Too many replication jigs";
    final result:Array<ReplicationJig> = [];
    final ids:Map<String, Bool> = [];
    for (rowValue in rows) {
      final row = C.requireObject(rowValue, "replication jig");
      C.jsonFields(row, ["id", "datumSchemeId", "frameReference", "pose", "masters"]);
      final jig:ReplicationJig = {
        id: id(row, "id"),
        datumSchemeId: id(row, "datumSchemeId"),
        frameReference: reference(row, "frameReference"),
        pose: C.jsonFrame(C.jsonField(row, "pose")),
        masters: []
      };
      if (ids.exists(jig.id)) throw "Duplicate replication jig: " + jig.id;
      ids.set(jig.id, true);
      final masterIds:Map<String, Bool> = [];
      final members:Map<String, Bool> = [];
      for (mValue in bounded(row, "masters", 128)) {
        final m = C.requireObject(mValue, "replication master");
        C.jsonFields(m,
          [
            "id",
            "kind",
            "body",
            "pose",
            "reference",
            "members",
            "finish",
            "jacks",
            "releaseSpec",
            "flatnessMm",
            "inspectionReference"
          ]);
        final masterId = id(m, "id");
        var flatnessMm:Null<Float> = null;
        if (C.jsonField(m, "flatnessMm") != null) {
          final value = C.jsonNumber(m, "flatnessMm");
          if (value < 0) throw "Negative master flatness: " + masterId;
          flatnessMm = value;
        }
        final bodyRaw = C.jsonField(m, "body");
        final master:ReplicationMaster = {
          id: masterId,
          kind: kind(C.jsonString(m, "kind")),
          body: CastingSolidCodec.snapshot(bodyRaw ?? std.json.JsonValue.Null),
          pose: C.jsonFrame(C.jsonField(m, "pose")),
          reference: C.jsonFrame(C.jsonField(m, "reference")),
          members: [],
          finish: InterfaceRequirements.readFinish(C.jsonString(m, "finish")),
          jacks: [],
          releaseSpec: optionalReference(m, "releaseSpec"),
          flatnessMm: flatnessMm,
          inspectionReference: optionalReference(m, "inspectionReference")
        };
        if (masterIds.exists(master.id)) throw "Duplicate replication master: " + master.id;
        masterIds.set(master.id, true);
        if (master.finish != InterfaceFinish.JigMaster && master.finish != InterfaceFinish.RailMaster && master.finish
          != InterfaceFinish.SurfacePlateMaster) {
          throw "Replication master requires a physical master finish: "
            + master.id;
        }
        if ((master.kind == ReplicationMasterKind.Rail && master.finish != InterfaceFinish.RailMaster) || (master.kind
          == ReplicationMasterKind.SurfacePlate && master.finish != InterfaceFinish.SurfacePlateMaster) || (master.kind
          != ReplicationMasterKind.Rail && master.kind != ReplicationMasterKind.SurfacePlate && master.finish
          != InterfaceFinish.JigMaster)) {
          throw "Replication master kind conflicts with its finish: " + master.id;
        }
        for (value in bounded(m, "members", 512)) {
          final member = Relationships.readMember(value);
          final key = Relationships.memberKey(member);
          if (members.exists(key)) throw "Ambiguous replication jig member: " + key;
          members.set(key, true);
          master.members.push(member);
        }
        if (master.members.length == 0) throw "Replication master requires source members: " + master.id;
        master.members.sort((a, b) -> std.Comparison.compare(Relationships.memberKey(a), Relationships.memberKey(b)));
        final jackIds:Map<String, Bool> = [];
        for (value in bounded(m, "jacks", 16)) {
          final jackObj = C.requireObject(value, "replication jack");
          C.jsonFields(jackObj, ["id", "position", "lockReference"]);
          final position = C.requireFieldObject(jackObj, "position", "replication jack position");
          C.jsonFields(position, ["x", "y", "z"]);
          final jack:ReplicationJack = {
            id: id(jackObj, "id"),
            position: {x: C.jsonNumber(position, "x"), y: C.jsonNumber(position, "y"), z: C.jsonNumber(position, "z")},
            lockReference: optionalReference(jackObj, "lockReference")
          };
          if (jackIds.exists(jack.id)) throw "Duplicate replication jack: " + jack.id;
          jackIds.set(jack.id, true);
          master.jacks.push(jack);
        }
        master.jacks.sort((a, b) -> std.Comparison.compare(a.id, b.id));
        jig.masters.push(master);
      }
      if (jig.masters.length == 0) throw "Replication jig requires masters: " + jig.id;
      jig.masters.sort((a, b) -> std.Comparison.compare(a.id, b.id));
      result.push(jig);
    }
    result.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return result;
  }

  public static function copy(jigs:Array<ReplicationJig>):Array<ReplicationJig>
    return snapshot(std.json.JsonValue.List(rawRecords(jigs)));

  public static function records(jigs:Array<ReplicationJig>):Array<std.json.JsonValue>
    return rawRecords(copy(jigs));

  static function rawRecords(jigs:Array<ReplicationJig>):Array<std.json.JsonValue>
    return [for (jig in jigs) materia.project.CanonicalJson.toJsonValue({
      id: jig.id, datumSchemeId: jig.datumSchemeId,
      frameReference: jig.frameReference, pose: materia.assembly.AssemblyFrames.record(jig.pose),
      masters: [for (m in jig.masters) {
        id: m.id, kind: (m.kind: String), body: CastingSolidCodec.record(m.body),
        pose: materia.assembly.AssemblyFrames.record(m.pose), reference: m.reference,
        members: [for (member in m.members) Relationships.memberRecord(member)], finish: (m.finish: String),
        jacks: m.jacks, releaseSpec: m.releaseSpec, flatnessMm: m.flatnessMm, inspectionReference: m.inspectionReference
      }]
    })];

  static function bounded(row:std.json.JsonObject, name:String, maximum:Int):Array<std.json.JsonValue> {
    final values = C.jsonArray(row, name);
    if (values.length > maximum) throw "Too many replication jig records: " + name;
    return values;
  }
  static function id(row:std.json.JsonObject, name:String):String {
    final result = C.jsonString(row, name);
    Fields.identifier(result);
    return result;
  }
  static function reference(row:std.json.JsonObject, name:String):String {
    final result = C.jsonString(row, name);
    if (result.trim() == "" || result.byteLength() > 2048
      || materia.assembly.AssemblyCodec.containsNul(result)) {
      throw "Invalid replication reference: " + name;
    }
    return result;
  }
  static function optionalReference(row:std.json.JsonObject,
      name:String):Null<String> return C.jsonField(row, name) == null ? null : reference(row, name);
  static function kind(token:String):ReplicationMasterKind return switch token {
    case "ground-bar":
      ReplicationMasterKind.GroundBar;
    case "ground-plate":
      ReplicationMasterKind.GroundPlate;
    case "granite-square":
      ReplicationMasterKind.GraniteSquare;
    case "axis-master":
      ReplicationMasterKind.AxisMaster;
    case "rail":
      ReplicationMasterKind.Rail;
    case "surface-plate":
      ReplicationMasterKind.SurfacePlate;
    default:
      throw "Unknown replication master kind";
  };
}
