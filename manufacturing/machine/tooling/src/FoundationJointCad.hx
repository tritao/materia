package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.casting.FoundationJoint;
import materia.casting.FoundationJointAnalysis as J;
import materia.casting.FoundationJointSources;
import materia.machine.structural.FoundationJointContacts;
import materia.machine.structural.PlanarContactCad;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingDiagnostic.ToolingSeverity;
import materia.tooling.ToolingValidation;

/** Finite tip-bearing coverage from actual source components. This checks nominal
 * contact only: stability, strength, tightening and measured fit remain separate.
 */
class FoundationJointCad {
  public static function contacts(source:FoundationJointSources,
      joint:FoundationJoint,
      local:(String) -> Part,
      pose:(String) -> AssemblyFrame):Array<{
        id:String,
        report:PlanarContactCad.PlanarCoverage
      }> return FoundationJointContacts.contacts(source, joint, local, pose);

  /** Reconstruct only standard/source geometry recorded in the fingerprint. */
  public static function review(input:materia.tooling.casting.CastingToolingInput):Array<ToolingValidation> {
    final result:Array<ToolingValidation> = [];
    final context = input.interfaceContext;
    if (context == null) return result;
    final source = context.jointSources;
    final screws:Map<String, materia.machine.component.MachineComponent> = [];
    final poses:Map<String, AssemblyFrame> = [];
    for (row in source.inserts) poses.set(row.member, row.pose);
    for (row in source.screws) {
      var screw:materia.machine.component.MachineComponent;
      var bearing:AssemblyFrame;
      var thread:materia.cad.threads.ThreadSpec;
      var threadedLength:Float;
      switch row.kind {
        case Iso4762Steel88:
          final selected = materia.machine.standard.SocketHeadCapScrew.metric(row.thread.designation,
            row.shankLength,
            materia.machine.standard.PropertyClass.Steel88);
          screw = selected;
          bearing = selected.bearingFrame();
          thread = selected.threadSpec();
          threadedLength = selected.threadedLength();
        case Iso4026NominalSteel:
          final selected =
            materia.machine.standard.SocketSetScrew
            .forThread(materia.machine.structural.InsertHoles.threadSpec(row.thread),
            row.shankLength);
          screw = selected;
          bearing = materia.machine.standard.SocketSetScrew.boreSeat();
          thread = selected.thread;
          threadedLength = selected.length;
        default:
          throw "Unsupported source joint screw: " + row.member;
      }
      if (screw.bom.partNumber != row.partNumber || Math.abs(threadedLength - row.threadedLength) > 1e-8
        || materia.tooling.ToolingCodec.canonical(materia.machine.structural.InsertHoles.threadRecord(thread))
        != materia.tooling.ToolingCodec
        .canonical(row.thread)) {
        throw "Joint hardware differs from source standard component: " + row.member;
      }
      screws.set(row.member, screw);
      poses.set(row.member, F.compose(row.bearingFrame, F.inverse(bearing)));
    }
    for (instance in context.foundationJoints) {
      final prefix = "tooling.foundation-joint.cad."
        + std.crypto.Sha256.digest(std.bytes.Bytes.ofString(instance.id)).toHex();
      for (contact in contacts(source, instance.joint, id -> {
        final screw = screws.get(id);
        if (screw != null) return screw.geometry();
        return materia.machine.structural.InsertGeometry.part(J.insert(source, id).spec,
          materia.casting.InsertStages.InsertStage.Service);
      }, id -> {
        final pose = poses.get(id);
        if (pose == null) throw "Missing source joint pose: " + id;
        return pose;
      })) {
        result.push(check(prefix + ".jack-contact." + contact.id,
          input.id,
          contact.report.status,
          instance.id + "/" + contact.id + ": " + contact.report.message));
      }
    }
    result.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    return result;
  }

  static function check(rule:String, id:String, status:ToolingCheckStatus, message:String):ToolingValidation return {
    rule: rule,
    affectedIds: [id],
    status: status,
    severity: status == ToolingCheckStatus.Pass ? ToolingSeverity.Info : ToolingSeverity.Error,
    message: message,
    evidence: []
  };
}
