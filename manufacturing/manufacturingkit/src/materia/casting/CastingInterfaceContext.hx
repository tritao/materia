package materia.casting;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InterfaceRelationship;
import materia.casting.InterfaceRelationship.InterfaceRelationships;
import materia.casting.InterfaceRequirement.InterfaceRequirements;

/** Facts copied from the machine assembly, expressed in the casting body's
 * source coordinates. External references remain external; no target geometry,
 * tolerance, relationship or machine axis is invented by the tooling planner.
 */
typedef CastingInterfaceContext = {
  var bodyMember:String;
  var inserts:Array<{id:String, member:String}>;
  var relationships:Array<{id:String, relationship:InterfaceRelationship}>;
  var sources:Array<InterfaceContextSource>;
  var foundationJoints:Array<FoundationJointSources.FoundationJointOccurrence>;
  var jointSources:FoundationJointSources;
}

enum InterfaceContextSource {
  Precision(member:String, requirement:InterfaceRequirement, sourceToFoundation:AssemblyFrame);
  Axis(joint:String, frame:AssemblyFrame, direction:AssemblyVector);
}

class CastingInterfaceContexts {
  public static function snapshot(raw:std.json.JsonValue):CastingInterfaceContext {
    final obj = CastingRecordCodec.requireObject(raw, "interface context");
    CastingRecordCodec.jsonFields(obj,
      ["bodyMember", "inserts", "relationships", "sources", "foundationJoints", "jointSources"]);
    final body = CastingRecordCodec.jsonString(obj, "bodyMember");
    CastingRecordCodec.referencePath(body);
    final fjRaw = CastingRecordCodec.jsonField(obj, "foundationJoints");
    final jsRaw = CastingRecordCodec.jsonField(obj, "jointSources");
    final result:CastingInterfaceContext = {
      bodyMember: body,
      inserts: [],
      relationships: [],
      sources: [],
      foundationJoints: FoundationJointSources.FoundationJointSourceCodec.occurrences(fjRaw ?? std.json.JsonValue.Null),
      jointSources: FoundationJointSources.FoundationJointSourceCodec.snapshot(jsRaw ?? std.json.JsonValue.Null)
    };
    FoundationJointAnalysis.validate(result.jointSources, result.foundationJoints);
    for (instance in result.foundationJoints) {
      if (instance.joint.lowerBody != body
        && instance.joint.upperBody != body) {
        throw "Foundation joint does not concern this casting: " + instance.id;
      }
    }
    var ids:Map<String, Bool> = [];
    final members:Map<String, Bool> = [body => true];
    for (rowValue in bounded(obj, "inserts")) {
      final row = CastingRecordCodec.requireObject(rowValue, "interface context insert");
      CastingRecordCodec.jsonFields(row, ["id", "member"]);
      final id = CastingRecordCodec.jsonString(row, "id");
      final member = CastingRecordCodec.jsonString(row, "member");
      CastingFeatureCodec.identifier(id);
      CastingRecordCodec.referencePath(member);
      if (ids.exists(id) || members.exists(member)) throw "Duplicate interface context insert binding: " + id;
      ids.set(id, true);
      members.set(member, true);
      result.inserts.push({id: id, member: member});
    }
    result.inserts.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final sourceKeys:Map<String, InterfaceContextSource> = [];
    for (rowValue in bounded(obj, "sources")) {
      final source = readSource(rowValue);
      final key = sourceKey(source);
      if (sourceKeys.exists(key)) throw "Duplicate interface context source: " + key;
      sourceKeys.set(key, source);
      result.sources.push(source);
    }
    result.sources.sort((a, b) -> std.Comparison.compare(sourceKey(a), sourceKey(b)));
    ids = [];
    final used:Map<String, Bool> = [];
    for (rowValue in bounded(obj, "relationships")) {
      final row = CastingRecordCodec.requireObject(rowValue, "interface context relationship");
      CastingRecordCodec.jsonFields(row, ["id", "relationship"]);
      final id = CastingRecordCodec.jsonString(row, "id");
      CastingRecordCodec.referencePath(id);
      if (ids.exists(id)) throw "Duplicate interface relationship occurrence: " + id;
      ids.set(id, true);
      final relRaw = CastingRecordCodec.jsonField(row, "relationship");
      final relationship =
        InterfaceRelationships.snapshot(std.json.JsonValue.List([relRaw ?? std.json.JsonValue.Null]))[0];
      var local = false;
      for (reference in relationship.members) {
        final key = InterfaceRelationships.memberKey(reference);
        final source = sourceKeys.get(key);
        if (source == null) throw "Missing interface context source: " + id + ": " + key;
        used.set(key, true);
        if (source is Precision(member, requirement, _)) {
          if (!requirement.relationshipIds.contains(relationship.id)) {
            throw "Context source omits participating relationship: " + id + ": " + key;
          }
          if (members.exists(member)) local = true;
        }
      }
      if (!local) throw "Interface relationship does not concern the casting: " + id;
      result.relationships.push({id: id, relationship: relationship});
    }
    result.relationships.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (source in result.sources) {
      switch source {
        case Precision(member, requirement, _):
          if (members.exists(member)) {
            for (id in requirement.relationshipIds) {
              var found = false;
              for (instance in result.relationships) {
                if (instance.relationship.id
                  == id) {
                  for (reference in instance.relationship.members) {
                    if (InterfaceRelationships.memberKey(reference)
                      == sourceKey(source)) {
                      found = true;
                    }
                  }
                }
              }
              if (!found) throw "Missing casting relationship occurrence: " + member + "/" + requirement.id + ": " + id;
            }
          } else if (!used.exists(sourceKey(source))) throw "Unused external interface context source";
        case Axis(_, _, _):
          if (!used.exists(sourceKey(source))) throw "Unused interface context machine axis";
      }
    }
    return result;
  }

  public static function copy(context:CastingInterfaceContext):CastingInterfaceContext return snapshot(record(context));

  public static function record(context:CastingInterfaceContext):std.json.JsonValue {
    final c = context;
    return materia.project.CanonicalJson.toJsonValue({
      bodyMember: c.bodyMember,
      inserts: c.inserts,
      foundationJoints: c.foundationJoints,
      jointSources: FoundationJointSources.FoundationJointSourceCodec.record(c.jointSources),
      relationships: [for (instance in c.relationships) {
        id: instance.id, relationship: InterfaceRelationships.records([instance.relationship])[0]
      }],
      sources: [for (source in c.sources) sourceRecord(source)]
    });
  }

  public static function sourceKey(source:InterfaceContextSource):String return switch source {
    case Precision(member, requirement, _):
      InterfaceRelationships.memberKey(ComponentInterface(member, requirement.id));
    case Axis(joint, _, _):
      InterfaceRelationships.memberKey(MachineAxis(joint));
  };

  public static function sourceRecord(source:InterfaceContextSource):std.json.JsonValue return switch source {
    case Precision(member, requirement, pose):
      materia.assembly.AssemblyCodec.validateFrame(pose);
      materia.project.CanonicalJson.toJsonValue({
        kind: "precision",
        member: member,
        requirement: InterfaceRequirements.records([requirement])[0],
        pose: materia.assembly.AssemblyFrames.record(pose)
      });
    case Axis(joint, frame, direction):
      materia.assembly.AssemblyCodec.validateFrame(frame);
      materia.project.CanonicalJson.toJsonValue({
        kind: "axis",
        joint: joint,
        frame: materia.assembly.AssemblyFrames.record(frame),
        direction: {x: direction.x, y: direction.y, z: direction.z}
      });
  };

  static function readSource(raw:std.json.JsonValue):InterfaceContextSource {
    final obj = CastingRecordCodec.requireObject(raw, "interface context source");
    return switch CastingRecordCodec.jsonString(obj, "kind") {
      case "precision":
        CastingRecordCodec.jsonFields(obj, ["kind", "member", "requirement", "pose"]);
        final member = CastingRecordCodec.jsonString(obj, "member");
        CastingRecordCodec.referencePath(member);
        final reqRaw = CastingRecordCodec.jsonField(obj, "requirement");
        Precision(member,
          InterfaceRequirements.snapshot(std.json.JsonValue.List([reqRaw ?? std.json.JsonValue.Null]))[0],
          CastingRecordCodec.jsonFrame(CastingRecordCodec.jsonField(obj, "pose")));
      case "axis":
        CastingRecordCodec.jsonFields(obj, ["kind", "joint", "frame", "direction"]);
        final joint = CastingRecordCodec.jsonString(obj, "joint");
        CastingRecordCodec.referencePath(joint);
        final d = CastingRecordCodec.requireFieldObject(obj, "direction", "interface context direction");
        CastingRecordCodec.jsonFields(d, ["x", "y", "z"]);
        final direction = AssemblyVector(CastingRecordCodec.jsonNumber(d, "x"),
          CastingRecordCodec.jsonNumber(d, "y"),
          CastingRecordCodec.jsonNumber(d, "z"));
        if (Math.abs(direction.x * direction.x + direction.y * direction.y + direction.z * direction.z - 1)
          > 1e-8) {
          throw "Interface context machine axis must be unit length";
        }
        Axis(joint, CastingRecordCodec.jsonFrame(CastingRecordCodec.jsonField(obj, "frame")), direction);
      default:
        throw "Unknown interface context source kind";
    };
  }

  static function bounded(obj:std.json.JsonObject, name:String):Array<std.json.JsonValue> {
    final rows = CastingRecordCodec.jsonArray(obj, name);
    if (rows.length > 512) throw "Too many interface context records: " + name;
    return rows;
  }
}
