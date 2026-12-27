package materia.tooling.casting;

import materia.tooling.casting.ReplicationJig;
import materia.tooling.casting.ReplicationJig.ReplicationJigCodec;
import materia.tooling.ToolingValidation;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingDiagnostic.ToolingSeverity;
import materia.casting.InterfaceRelationship;
import materia.casting.InterfaceRelationship.InterfaceRelationships as R;
import materia.casting.CastingInterfaceContext.InterfaceContextSource;
import materia.casting.CastingInterfaceContext.CastingInterfaceContexts;
import materia.casting.InterfaceRequirement;
import materia.tooling.casting.ReplicationJig.ReplicationMaster;
import materia.tooling.casting.ReplicationJig.ReplicationMasterKind;
import materia.tooling.ToolingValidation.ToolingReadiness;

/** Explicit jig inventory and prerequisites. Numeric support and reference checks
 * never stand in for rigidity, contact coverage or measured relationship evidence.
 */
class ReplicationJigs {
  public static function analyze(input:CastingToolingInput,
      authored:Array<ReplicationJig>,
      process:Array<CastingMoldPlan.PrecisionInterface>):Array<ToolingValidation> {
    final jigs = ReplicationJigCodec.copy(authored);
    final result:Array<ToolingValidation> = [];
    final context = input.interfaceContext;
    final coverage:Map<String, Array<String>> = [];
    final sources:Map<String, InterfaceContextSource> = [];
    if (context != null) {
      for (source in context.sources) {
        sources.set(CastingInterfaceContexts.sourceKey(source),
          source);
      }
    }
    for (jig in jigs) {
      final prefix = "tooling.replication.jig." + jig.id;
      final affected = [input.id, jig.id];
      final scheme = input.datumScheme;
      result.push(check(prefix + ".datum",
        affected,
        if (scheme == null) ToolingCheckStatus.Pending else if (scheme.id == jig.datumSchemeId) ToolingCheckStatus.Pass
        else ToolingCheckStatus.Fail,
        if (scheme == null) "Declare the source foundation datum scheme before locating this jig." else if (scheme.id
        == jig.datumSchemeId) "Jig references the source datum scheme; actual contacts remain unqualified."
        else "Jig names a different foundation datum scheme: " + jig.datumSchemeId));
      result.push(ToolingReadiness.pending(prefix + ".rigidity",
        affected,
        "Qualify the common frame, support hardware, locks, stability and measured master relationships: "
        + jig.frameReference));
      result.push(check(prefix + ".contact-geometry",
        affected,
        ToolingCheckStatus.Unsupported,
        "Master stock is recorded; jack contact geometry and full removal/collision qualification are not implemented. Native planar coverage is reported separately."));
      final keys:Array<String> = [];
      for (master in jig.masters) {
        final id = prefix + ".master." + master.id;
        final ids = affected.concat([master.id]);
        result.push(supports(id, ids, master));
        result.push(supportContacts(id, ids, master));
        final missing:Array<String> = [];
        final invalid:Array<String> = [];
        for (member in master.members) {
          final key = R.memberKey(member);
          keys.push(key);
          final source = sources.get(key);
          if (source == null || context == null) {
            if (context == null) missing.push(key);
            else invalid.push("Unknown source member " + key);
            continue;
          }
          result.push(ReplicationPlacement.check(jig, master, source, context));
          switch source {
            case Precision(_, requirement, _):
              if (requirement.route == InterfaceRoute.Replicated
                && !requirement.permittedFinishes.contains(master.finish)) {
                invalid.push("Source interface " + key + " does not permit " + master.finish);
              }
            case Axis(_, _, _):
              if (master.kind
                != ReplicationMasterKind.AxisMaster) {
                invalid.push("Machine axis requires an axis master: " + key);
              }
          }
        }
        result.push(check(id + ".source-members",
          ids,
          if (invalid.length
          > 0) ToolingCheckStatus.Fail else if (missing.length > 0) ToolingCheckStatus.Pending
          else ToolingCheckStatus.Pass,
          if (invalid.length > 0) invalid.join("; ") else if (missing.length > 0)
          "Assembly context is needed to resolve "
          + missing.join(", ") else "Master source members resolve and respect the source's permitted finishes."));
        if (master.releaseSpec == null
          || master.flatnessMm == null
          || master.inspectionReference == null) {
          result.push(ToolingReadiness.pending(id + ".inspection",
            ids,
            "Master release, measured flatness and inspection evidence must be declared; no flatness is assumed."));
        }
        else {
          result.push(ToolingReadiness.pending(id + ".inspection",
            ids,
            "Bind master inspection and release evidence to its realized geometry before qualification: "
            + master.inspectionReference));
        }
      }
      coverage.set(jig.id, keys);
    }
    for (choice in process) {
      if (choice.jigReference != null) {
        final found = jigs.filter(jig -> jig.id == choice.jigReference);
        if (found.length == 0) {
          result.push(ToolingReadiness.pending("tooling.replication.jig-reference." + choice.insertId,
            [choice.insertId],
            "Process references a jig whose authored inventory is missing: " + choice.jigReference));
        }
        else if (context != null) {
          final bindings = context.inserts.filter(binding -> binding.id == choice.insertId);
          final keys = coverage.get(found[0].id) ?? [];
          final insert = input.inserts.filter(insert -> insert.id == choice.insertId);
          if (bindings.length != 1 || insert.length != 1)
            throw "Replication jig requires a unique source insert binding";
          for (requirement in insert[0].interfaces) {
            if (requirement.route == InterfaceRoute.Replicated
              && !keys.contains(R.memberKey(ComponentInterface(bindings[0].member,
              requirement.id)))) {
              result.push(check("tooling.replication.jig-reference." + choice.insertId + "." + requirement.id,
                [choice.insertId, requirement.id],
                ToolingCheckStatus.Fail,
                "Selected jig does not carry the source replication interface: " + requirement.id));
            }
          }
        }
      }
    }
    if (context != null) {
      for (instance in context.relationships) {
        var needsReplication = false;
        for (member in instance.relationship.members) {
          final source = sources.get(R.memberKey(member));
          if (source != null) {
            if (source is Precision(_, requirement, _)) {
              if (requirement.route == InterfaceRoute.Replicated) needsReplication = true;
            }
          }
        }
        final common:Array<String> = [];
        for (jig in jigs) {
          final keys = coverage.get(jig.id) ?? [];
          var complete = true;
          for (member in instance.relationship.members) {
            if (!keys.contains(R.memberKey(member))) complete = false;
            final source = sources.get(R.memberKey(member));
            if (source != null) {
              if (source is Precision(owner, requirement, _)) {
                if (requirement.route
                  == InterfaceRoute.Replicated) {
                  for (binding in context.inserts) {
                    if (binding.member == owner) {
                      final choices = process.filter(choice -> choice.insertId == binding.id);
                      if (choices.length != 1 || choices[0].jigReference != jig.id) complete = false;
                    }
                  }
                }
              }
            }
          }
          if (complete) common.push(jig.id);
        }
        if (!needsReplication && common.length == 0) continue;
        for (id in common) {
          final jig = jigs.filter(jig -> jig.id == id)[0];
          result.push(ReplicationRelationships.check(jig, instance.id, instance.relationship, context));
        }
        final rule = "tooling.replication.relationship-frame."
          + std.crypto.Sha256.digest(std.bytes.Bytes.ofString(instance.id)).toHex();
        result.push(common.length == 0 ? ToolingReadiness.pending(rule,
          [input.id],
          instance.id + ": declare one common jig frame carrying every interface and axis master in the relationship.")
          : check(rule,
          [input.id],
          ToolingCheckStatus.Pass,
          instance.id + ": source members share jig frame "
          + common.join(", ") + "; relationship geometry and measured alignment are checked separately."));
      }
    }
    result.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    return result;
  }

  public static function validate(input:CastingToolingInput,
      jigs:Array<ReplicationJig>,
      process:Array<CastingMoldPlan.PrecisionInterface>,
      actual:Array<ToolingValidation>):Void {
    final expected = analyze(input, jigs, process);
    final stored = actual.filter(check -> check.rule.startsWith("tooling.replication."));
    stored.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    if (materia.tooling.ToolingCodec.canonical(expected) != materia.tooling.ToolingCodec
      .canonical(stored)) {
      throw "Replication jig validation differs from source and authored jig inventory";
    }
  }

  /** Numerical coincidence only; this is not a fabrication tolerance or a load check.
   * Positions are already in master-blank coordinates, so this prerequisite is
   * invariant under placement of the jig and master. Contact normals and the
   * actual screw/pad geometry must be qualified separately.
   */
  static function supportContacts(rule:String, ids:Array<String>, master:ReplicationMaster):ToolingValidation {
    final invalid:Array<String> = [];
    for (jack in master.jacks) {
      if (!onBoundary(master.body, jack.position)) invalid.push(jack.id);
    }
    if (master.jacks.length == 0) {
      return ToolingReadiness.pending(rule + ".support-contact",
        ids,
        "Declare jack contacts before checking their location on the master stock.");
    }
    return check(rule + ".support-contact",
      ids.concat(invalid),
      invalid.length == 0 ? ToolingCheckStatus.Pass : ToolingCheckStatus.Fail,
      invalid.length == 0
      ? "Declared jack points lie on the primitive master boundary; contact direction, hardware, stability and loads remain unqualified."
      : "Jack contact points must lie on the master boundary, not inside or outside its stock: " + invalid.join(", "));
  }

  static function onBoundary(body:materia.casting.CastingSolid, p:{x:Float, y:Float, z:Float}):Bool {
    final epsilon = 1e-8;
    return switch body {
      case Box(width, depth, height):
        final dx = width / 2 - Math.abs(p.x), dy = depth / 2 - Math.abs(p.y);
        final bottom = p.z, top = height - p.z;
        dx >= -epsilon && dy >= -epsilon && bottom >= -epsilon && top >= -epsilon && Math.min(Math.min(dx, dy),
          Math.min(bottom, top)) <= epsilon;
      case Cylinder(diameter, height):
        final radial = diameter / 2 - Math.sqrt(p.x * p.x + p.y * p.y), bottom = p.z, top = height - p.z;
        radial >= -epsilon && bottom >= -epsilon && top >= -epsilon && Math.min(radial,
          Math.min(bottom, top)) <= epsilon;
    };
  }

  static function supports(rule:String, ids:Array<String>, master:ReplicationMaster):ToolingValidation {
    if (master.jacks.length != 3) {
      return check(rule + ".supports",
        ids,
        ToolingCheckStatus.Fail,
        "Each master requires exactly three declared jack contacts.");
    }
    final p = master.jacks[0].position;
    final q = master.jacks[1].position;
    final r = master.jacks[2].position;
    final ax = q.x - p.x;
    final ay = q.y - p.y;
    final az = q.z - p.z;
    final bx = r.x - p.x;
    final by = r.y - p.y;
    final bz = r.z - p.z;
    final cross = {x: ay * bz - az * by, y: az * bx - ax * bz, z: ax * by - ay * bx};
    final aa = ax * ax + ay * ay + az * az;
    final bb = bx * bx + by * by + bz * bz;
    if (aa == 0
      || bb == 0
      || cross.x * cross.x + cross.y * cross.y + cross.z * cross.z <= 1e-16 * aa * bb) {
      return check(rule + ".supports",
        ids,
        ToolingCheckStatus.Fail,
        "Master jack contacts must be distinct and non-collinear.");
    }
    for (jack in master.jacks) {
      if (jack.lockReference == null) {
        return ToolingReadiness.pending(rule + ".supports",
          ids,
          "Every jack requires an identified lock; actual support hardware remains unqualified.");
      }
    }
    return check(rule + ".supports",
      ids,
      ToolingCheckStatus.Pass,
      "Three non-collinear jack contacts and lock references are declared; actual contacts and hardware remain unqualified.");
  }

  static function check(rule:String,
      ids:Array<String>, status:ToolingCheckStatus, message:String):ToolingValidation return {
        rule: rule,
        affectedIds: ids,
        status: status,
        severity: if (status == ToolingCheckStatus.Pass) ToolingSeverity.Info
          else if (status == ToolingCheckStatus.Pending) ToolingSeverity.Warning else ToolingSeverity.Error,
        message: message,
        evidence: []
      };
}
