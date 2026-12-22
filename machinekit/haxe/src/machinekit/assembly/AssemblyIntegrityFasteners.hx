package machinekit.assembly;

import cadkit.modeling.Part;
import machinekit.assembly.PosedParts.PartBox;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Derived fastener and dowel-pin fit checks for `AssemblyIntegrity`. */
@:allow(machinekit.assembly.AssemblyIntegrity)
class AssemblyIntegrityFasteners {
  static function checkFasteners(c:AssemblyIntegrity,
      parts:Map<String, Part>,
      boxes:Map<String, PartBox>,
      poses:Map<String, AssemblyFrame>):Void {
    var derivation = c.assembly.derivedFasteners();
    if (derivation == null) return;
    var group = JointFasteners.rigidGroups(c.assembly);
    // A part cannot be installed after the joint it is a member of: it is part of what the screw clamps or threads into.
    for (joint in derivation.joints) for (rule in c.fittedBefore) for (member in [
      joint.clampedMember,
      joint.receivingMember
    ]) {
      if (rule.faces != null && rule.faces.indexOf(joint.clampedFace) < 0
        && rule.faces.indexOf(joint.receivingFace) < 0) continue;
      var matches = rule.member.endsWith("/") ? member.startsWith(rule.member) : member
        == rule.member;
      if (matches && (rule.fastened.indexOf(joint.clampedMember) >= 0
        || rule.fastened.indexOf(joint.receivingMember) >= 0)) c.diagnostics.error("fasteners.order",
        joint.id,
        '${joint.id}: $member is a member of the joint but is declared installed after its fasteners are fitted');
    }
    var faces = new Map<String, machinekit.component.BoltedFace>();
    for (joint in derivation.joints) {
      var key = joint.receivingMember + "#" + joint.receivingFace;
      if (!faces.exists(key)) for (face in c.flat.member(joint.receivingMember).fasteningFaces()) if (face.id
        == joint.receivingFace)
        faces.set(key, face);
      var face = faces.get(key);
      if (face == null) throw 'Assembly integrity lost the face "$key" of joint ${joint.id}';
      var frame = AssemblyFrames.compose(AssemblyIntegrity.need(poses, joint.receivingMember), face.frame);
      JointFasteners.checkEdgeSupport(joint, face, frame, c.flat.member(joint.clampedMember),
        c.flat.member(joint.receivingMember), parts, c.diagnostics);
      var reported = new Map<String, Bool>();
      for (volume in joint.volumes) for (point in joint.hostHoles) {
        var local = Part.cylinderSpan(volume.diameter / 2, volume.from, volume.to, point.x, point.y);
        var tool = PosedParts.moved(local, frame);
        local.close();
        var box = PosedParts.boxOf(tool);
        defer tool.close();
        for (id => part in parts) {
          if (reported.exists(volume.name + "|" + id)) continue;
          if (volume.access && (group.get(id) != group.get(joint.clampedMember) || c.removable.exists(id)
            || installedLater(c, id, joint))) continue;
          var shared = PosedParts.commonVolume(part, AssemblyIntegrity.need(boxes, id), tool, box);
          if (shared <= c.overlapLimit) continue;
          reported.set(volume.name + "|" + id, true);
          c.diagnostics.error(volume.code,
            joint.id,
            '${joint.id}: the ${joint.size} x ${Math.round(joint.length)} fastener\'s ${volume.name} '
            + (volume.access
            ? 'cannot be reached: $id stands in its ${Math.round(volume.to - volume.from)} mm access' : 'meets $id')
            + ' (${AssemblyIntegrity.round(shared)} mm³ at (${AssemblyIntegrity.round(point.x)}, ${AssemblyIntegrity.round(point.y)}))');
        }
      }
    }
  }

  static function installedLater(c:AssemblyIntegrity, id:String, joint:JointFasteners.FastenedJoint):Bool {
    for (rule in c.fittedBefore) {
      if (rule.faces != null && rule.faces.indexOf(joint.clampedFace) < 0
        && rule.faces.indexOf(joint.receivingFace) < 0) continue;
      var matches = rule.member.endsWith("/") ? id.startsWith(rule.member) : id
        == rule.member;
      if (matches && (rule.fastened.indexOf(joint.clampedMember) >= 0
        || rule.fastened.indexOf(joint.receivingMember) >= 0)) return true;
    }
    return false;
  }

  static function checkDowels(c:AssemblyIntegrity,
      parts:Map<String, Part>,
      boxes:Map<String, PartBox>,
      poses:Map<String, AssemblyFrame>):Void {
    var derivation = c.assembly.derivedFasteners();
    if (derivation == null) return;
    for (joint in derivation.dowels) {
      var face:Null<machinekit.component.BoltedFace.PinnedFace> = null;
      for (candidate in c.flat.member(joint.memberB).pinnedFaces()) if (candidate.id == joint.faceB) face = candidate;
      if (face == null)
        throw 'Assembly integrity lost the pinned face "${joint.memberB}#${joint.faceB}" of joint ${joint.id}';
      var frame = AssemblyFrames.compose(AssemblyIntegrity.need(poses, joint.memberB), face.frame);
      for (volume in joint.volumes) for (point in joint.hostHoles) {
        var local = Part.cylinderSpan(volume.diameter / 2, volume.from, volume.to, point.x, point.y);
        var tool = PosedParts.moved(local, frame);
        local.close();
        var box = PosedParts.boxOf(tool);
        defer tool.close();
        for (id => part in parts) {
          // The two parts the pin joins hold it in their own holes (a catalogue foot's is reamed at assembly and not modelled).
          if (id == joint.memberA || id == joint.memberB) continue;
          var shared = PosedParts.commonVolume(part, AssemblyIntegrity.need(boxes, id), tool, box);
          if (shared <= c.overlapLimit) continue;
          c.diagnostics.error(volume.code,
            joint.id,
            '${joint.id}: the ${joint.diameter} x ${Math.round(joint.length)} dowel pin\'s ${volume.name} meets $id (${AssemblyIntegrity.round(shared)} mm³ at (${AssemblyIntegrity.round(point.x)}, ${AssemblyIntegrity.round(point.y)}))');
        }
      }
    }
  }
}
