package materia.machine.milling;

import materia.cad.modeling.Part;
import materia.machine.assembly.Diagnostics;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.PosedParts.PartBox;
import materia.assembly.AssemblyRecord.AssemblyFrame;

typedef MillSpindleXYEnvelope = {
  final xHalfTravel:Float;
  final yHalfTravel:Float;
  final member:(String) -> Bool;
  final table:(String) -> Bool;
  final fixed:(String) -> Bool;
  /** Payload members (spindle-local ids) whose clearance to `work` belongs to the toolpath, not the structure. */
  final tooling:Array<String>;
  /** Workholding and workpiece members on the table. */
  final work:(String) -> Bool;
}

private typedef SpindleAuditSolid = {id:String, part:Part, bounds:PartBox};

/** Actual payload geometry and continuous fixed-structure sweeps. Nominal
 * threads and intended belt/tooth contact are named exclusions, not global skips. */
class MillSpindleIntegrity {
  public static function checkPayload(assembly:MachineAssembly,
      layout:MillZAxisLayout,
      ?xyEnvelope:MillSpindleXYEnvelope):Diagnostics {
    final cache = PosedParts();
    final owned:Array<Part> = [];
    var result:Diagnostics;
    try result = run(assembly, layout, cache, owned, xyEnvelope) catch (error:Exception) {
      for (part in owned) {
        if (!part.shape.isClosed()) part.close();
      }
      cache.close();
      throw error;
    }
    for (part in owned) part.close();
    cache.close();
    return result;
  }

  /** Motor withdrawal along its axis after taking off `removed` (spindle-local ids, trailing `*` for a prefix):
   * the installed package's `motorRemoval()`. */
  public static function checkMotorRemoval(assembly:MachineAssembly, removed:Array<String>):Diagnostics {
    final out = Diagnostics();
    final cache = PosedParts();
    final poses = assembly.solvedPoses();
    final motor =
      assembly.components().filter(m -> m.id == "spindle/motor")[0].component as? materia.machine.motion.ServoMotor
      ?? throw Exception('Expected ServoMotor for "spindle/motor"');
    final motorPose = poses.get("spindle/motor");
    if (motorPose == null) throw 'Missing solved pose for "spindle/motor"';
    final local = motor.axialEnvelope(-50, 0, true);
    final envelope = PosedParts.moved(local, motorPose);
    local.close();
    final sweep:SpindleAuditSolid = {id: "motor removal", part: envelope, bounds: PosedParts.boxOf(envelope)};
    {
      defer {
        envelope.close();
        cache.close();
      }
      for (member in assembly.components()) {
        final id = member.id;
        if (id.startsWith("spindle/") && removedMember(id.removePrefix("spindle/"), removed)) continue;
        final pose = poses.get(id);
        if (pose == null) throw 'Missing solved pose for "$id"';
        final part = cache.posed(member.component, pose);
        defer part.close();
        noOverlap(out,
          sweep, {id: id, part: part, bounds: PosedParts.boxOf(part)}, 'motor withdrawal/$id');
      }
    }
    return out;
  }

  static function run(assembly:MachineAssembly,
      l:MillZAxisLayout,
      cache:PosedParts,
      owned:Array<Part>,
      xyEnvelope:Null<MillSpindleXYEnvelope>):Diagnostics {
    final out = Diagnostics();
    final poses:Map<String, AssemblyFrame> = assembly.solvedPoses();
    if (xyEnvelope == null) {
      final xyLayout = MillXYStageLayout(l.frame, l.spindleY, l.profile);
      xyEnvelope = {
        xHalfTravel: xyLayout.xHalfTravel,
        yHalfTravel: xyLayout.yHalfTravel,
        member: id -> id.startsWith("xyStage/"),
        table: id -> MillXYStageIntegrity.tableMember(id.removePrefix("xyStage/")),
        fixed: id -> MillXYStageIntegrity.yFixed(id.removePrefix("xyStage/")),
        tooling: [],
        work: id -> false
      };
    }
    final payload:Array<SpindleAuditSolid> = [];
    final fixed:Array<SpindleAuditSolid> = [];
    final head:Array<SpindleAuditSolid> = [];
    final xy:Array<SpindleAuditSolid> = [];
    function keep(id:String, part:Part):SpindleAuditSolid {
      owned.push(part);
      return {id: id, part: part, bounds: PosedParts.boxOf(part)};
    }
    // Build and pose each solid once. Most pairs separate at their cached boxes.
    for (member in assembly.components()) {
      final id = member.id;
      final pose = poses.get(id);
      if (pose == null) throw 'Missing solved pose for "$id"';
      if (id.startsWith("spindle/")) {
        payload.push(keep(id.removePrefix("spindle/"),
          cache.posed(member.component, pose)));
      }
      else if (id.startsWith("frame/")) fixed.push(keep(id, cache.posed(member.component, pose)));
      else if (id.startsWith("zAxis/")) {
        final row = keep(id, cache.posed(member.component, pose));
        if (MillZAxis.isTranslating(id.removePrefix("zAxis/"))) head.push(row);
        else fixed.push(row);
      } else if (xyEnvelope.member(id)) {
        final b = cache.box(member.component, pose);
        final dx = xyEnvelope.table(id) ? 2 * xyEnvelope.xHalfTravel : 0.0;
        final dy = xyEnvelope.fixed(id) ? 0.0 : 2 * xyEnvelope.yHalfTravel;
        xy.push(keep(id, materia.machine.component.PartRecordings.evaluate(doc -> doc.boxBetween(b.minX - dx / 2,
          b.maxX + dx / 2, b.minY - dy / 2, b.maxY + dy / 2, b.minZ, b.maxZ))));
      }
    }
    for (i in 0...payload.length) {
      for (j in i + 1...payload.length) {
        final a = payload[i];
        final b = payload[j];
        if (!engagement(a.id, b.id) && !engagement(b.id, a.id)) noOverlap(out, a, b, 'payload ${a.id}/${b.id}');
      }
    }
    for (member in payload) {
      for (other in head) {
        if ((member.id.startsWith("carrierBolt") || member.id.startsWith("collarBolt"))
          && other.id == "zAxis/head") {
          continue;
        }
        noOverlap(out, member, other, 'head attachment ${member.id}/${other.id}');
      }
      // The extruded bounding box contains this part throughout its Z stroke.
      final b = member.bounds;
      var swept:Part;
      var actualMotor:Null<materia.machine.component.MachineComponent> = null;
      if (member.id == "motor") {
        for (m in assembly.components()) {
          if (m.id == "spindle/motor") actualMotor = m.component;
        }
      }
      if (actualMotor != null) {
        final motor = actualMotor as? materia.machine.motion.ServoMotor
          ?? throw Exception('Expected ServoMotor for "spindle/motor"');
        final motorPose = poses.get("spindle/motor");
        if (motorPose == null) throw 'Missing solved pose for "spindle/motor"';
        final local = motor.axialEnvelope(0, -l.lower);
        swept = PosedParts.moved(local, motorPose);
        local.close();
      } else {
        swept = materia.machine.component.PartRecordings.evaluate(doc -> doc.boxBetween(b.minX, b.maxX, b.minY,
          b.maxY, b.minZ + l.lower, b.maxZ));
      }
      final sweep = keep(member.id, swept);
      for (other in fixed) noOverlap(out, sweep, other, 'spindle sweep ${member.id}/${other.id}');
      for (other in xy) {
        if (!xyEnvelope.tooling.contains(member.id) || !xyEnvelope.work(other.id)) {
          noOverlap(out,
            sweep,
            other,
            'XYZ payload sweep ${member.id}/${other.id}');
        }
      }
    }
    return out;
  }

  static function removedMember(id:String, removed:Array<String>):Bool {
    for (entry in removed) {
      if (entry.endsWith("*") ? id.startsWith(entry.removeSuffix("*")) : id == entry) return true;
    }
    return false;
  }

  static function engagement(a:String,
      b:String):Bool return (a == "belt" && (b == "spindlePulley" || b == "motorPulley"))
    || (a.startsWith("motorBolt") && b == "motor") || (a == "tensionScrew" && b == "motorCarrier")
    || (a.startsWith("guardBolt") && b == "motorCarrier") || (a.startsWith("reactionBolt") && b == "spindle")
    || (a.startsWith("cylinderBolt") && b == "cylinder") || (a.startsWith("adapterBolt") && b == "spindle")
    || (a.startsWith("motorBolt") && b == "adapter");

  static function noOverlap(out:Diagnostics, a:SpindleAuditSolid, b:SpindleAuditSolid, label:String):Void {
    final x = a.bounds;
    final y = b.bounds;
    if (x.maxX <= y.minX
      || y.maxX <= x.minX || x.maxY <= y.minY || y.maxY <= x.minY || x.maxZ <= y.minZ || y.maxZ <= x.minZ) {
      return;
    }
    final common = a.part.intersect(b.part);
    var volume:Float;
    {
      defer common.close();
      volume = common.volume();
    }
    if (volume > 1e-5) out.error("mill-spindle.interference", label, '$label intersects ($volume mm3)');
  }
}
