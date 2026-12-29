package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingInterfaceContext;
import materia.casting.InterfaceRelationship;
import materia.casting.InterfaceRelationship.InterfaceRelationships as R;
import materia.casting.InterfaceRequirement;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingDiagnostic.ToolingSeverity;
import materia.tooling.ToolingValidation;
import materia.tooling.casting.ReplicationJig;

private enum ReferenceKind {
  PlaneReference;
  LineReference;
}
private typedef Point3 = {
  var x:Float;
  var y:Float;
  var z:Float;
}
private typedef MasterReference = {
  var point:Point3;
  var direction:Point3;
  var kind:ReferenceKind;
  var radius:Float;
}

/** Nominal jig relationships. Angular limits retain the source reference span;
 * coplanarity/distance use conservative bounds over the recorded finite stock.
 * These are design prerequisites, never flatness traces or measured qualification.
 */
class ReplicationRelationships {
  static inline final DIRECTION_ROUNDOFF = 1e-10;
  public static function ruleId(instanceId:String,
      jigId:String):String return "tooling.replication.relationship-geometry."
    + std.crypto.Sha256.digest(std.bytes.Bytes.ofString(instanceId + "/" + jigId)).toHex();
  public static function check(jig:ReplicationJig,
      instanceId:String,
      authored:InterfaceRelationship,
      context:CastingInterfaceContext):ToolingValidation {
    final relationship = R.copy([authored])[0];
    final rule = ruleId(instanceId, jig.id);
    final ids = [jig.id];
    final references:Array<MasterReference> = [];
    for (member in relationship.members) {
      final key = R.memberKey(member);
      final masters = jig.masters.filter(master -> master.members.count(m -> R.memberKey(m) == key) == 1);
      final sources = context.sources.filter(source -> CastingInterfaceContexts.sourceKey(source) == key);
      if (masters.length != 1 || sources.length != 1) {
        return result(rule,
          ids,
          ToolingCheckStatus.Fail,
          "Relationship requires one master and source reference for " + key);
      }
      final master = masters[0];
      final frame = F.compose(F.compose(jig.pose, master.pose), master.reference);
      if (!ids.contains(master.id)) ids.push(master.id);
      final kind = switch sources[0] {
        case Axis(_, _, _):
          LineReference;
        case Precision(owner, requirement, _):
          for (binding in context.inserts) {
            if (binding.member == owner
              && !ids.contains(binding.id)) {
              ids.push(binding.id);
            }
          }
          switch requirement.geometry {
            case Plane(_):
              PlaneReference;
            case Line(_):
              LineReference;
          }
      };
      final direction = switch sources[0] {
        case Precision(_, requirement, _):
          switch requirement.geometry {
            case Line(_):
              F.transformVector(frame, 1, 0, 0);
            case Plane(_):
              F.transformVector(frame, 0, 0, 1);
          };
        case Axis(_, _, _):
          F.transformVector(frame, 0, 0, 1);
      };
      references.push({
        point: {x: frame.x, y: frame.y, z: frame.z},
        direction: unit(direction),
        kind: kind,
        radius: ReplicationPlacement.stockRadius(master.body, master.reference)
      });
    }
    final limit = R.maxDeviation(relationship.tolerance);
    var worst = 0.0;
    switch relationship.kind {
      case Straightness:
        return result(rule,
          ids,
          ToolingCheckStatus.Unsupported,
          "Straightness needs a finite profile or measured trace; an ideal reference line is not evidence.");
      case InPlaneParallelism, InPlaneSquareness:
        return result(rule,
          ids,
          ToolingCheckStatus.Unsupported,
          "In-plane geometry requires an explicit common reference-plane contract; it is not inferred from arbitrary line/axis frames.");
      case Coplanar:
        for (reference in references) {
          if (reference.kind != PlaneReference) {
            return result(rule,
              ids,
              ToolingCheckStatus.Unsupported,
              "Coplanarity requires plane interfaces, not a substituted axis or edge.");
          }
        }
        for (i in 0...references.length) {
          for (j in i + 1...references.length) {
            final a = references[i];
            final b = references[j];
            final delta = subtract(b.point, a.point);
            final sine = length(cross(a.direction,
              b.direction));
            final ab = Math.abs(dot(delta, a.direction)) + b.radius * sine;
            final ba = Math.abs(dot(delta, b.direction)) + a.radius * sine;
            worst = Math.max(worst, Math.max(ab, ba));
          }
        }
      case Parallel, Perpendicular:
        final span = switch relationship.tolerance {
          case PerLength(_, value):
            value;
          case Linear(_):
            throw "Angular relationship requires a declared span";
        };
        for (i in 0...references.length) {
          for (j in i + 1...references.length) {
            final sine = length(cross(references[i].direction, references[j].direction));
            final cosine = Math.abs(dot(references[i].direction, references[j].direction));
            final mixed = references[i].kind != references[j].kind;
            // Plane-line parallelism means a perpendicular normal and line direction.
            final parallelDirections = (switch (relationship.kind) {
              case Parallel: true;
              default: false;
            }) ? !mixed : mixed;
            final rise = if (parallelDirections)(if (cosine == 0) Math.POSITIVE_INFINITY else span * sine / cosine)
              else if (sine == 0) Math.POSITIVE_INFINITY else span * cosine / sine;
            worst = Math.max(worst, rise);
          }
        }
      case Distance(separation):
        final a = references[0];
        final b = references[1];
        final delta = subtract(b.point, a.point);
        if (a.kind == PlaneReference && b.kind == PlaneReference) {
          final sine = length(cross(a.direction, b.direction));
          worst = Math.max(Math.abs(Math.abs(dot(delta, a.direction)) - separation) + b.radius * sine,
            Math.abs(Math.abs(dot(delta, b.direction)) - separation) + a.radius * sine);
        } else if (a.kind == LineReference && b.kind == LineReference) {
          if (length(cross(a.direction, b.direction)) > DIRECTION_ROUNDOFF) {
            return result(rule,
              ids,
              ToolingCheckStatus.Unsupported,
              "Nonparallel axis/edge distance needs an explicit projection or gage-plane definition.");
          }
          worst = Math.abs(length(cross(delta, a.direction)) - separation);
        } else {
          return result(rule,
            ids,
            ToolingCheckStatus.Unsupported,
            "Mixed plane/axis distance needs an explicit projection or contact definition.");
        }
    }
    if (Math.isNaN(worst)) {
      return result(rule,
        ids,
        ToolingCheckStatus.Unsupported,
        "Nominal relationship bound is not numerically representable.");
    }
    return result(rule,
      ids,
      worst <= limit ? ToolingCheckStatus.Pass : ToolingCheckStatus.Fail,
      instanceId + ": nominal pairwise relationship bound " + worst + " mm; source limit "
      + limit + " mm. Finite contact coverage, uncertainty and measured alignment remain separate.");
  }

  static function dot(a:Point3, b:Point3):Float return a.x * b.x + a.y * b.y + a.z * b.z;
  static function cross(a:Point3, b:Point3):Point3 return {
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x
  };
  static function subtract(a:Point3, b:Point3):Point3 return {x: a.x - b.x, y: a.y - b.y, z: a.z - b.z};
  static function length(p:Point3):Float return Math.sqrt(dot(p, p));
  static function unit(p:Point3):Point3 {
    final n = length(p);
    return {x: p.x / n, y: p.y / n, z: p.z / n};
  }
  static function result(rule:String,
      ids:Array<String>, status:ToolingCheckStatus, message:String):ToolingValidation return {
        rule: rule,
        affectedIds: ids,
        status: status,
        severity: status == ToolingCheckStatus.Pass ? ToolingSeverity.Info : ToolingSeverity.Error,
        message: message,
        evidence: []
      };
}
