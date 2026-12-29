package materia.machine.structural;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.casting.FoundationJointAnalysis;
import materia.casting.FoundationJointSources;
import materia.casting.FoundationJointSources.FoundationJointSourceCodec;
import materia.machine.component.MachineComponent;
import materia.machine.standard.SocketHeadCapScrew;

/** Copy source components, never infer hole patterns or support dimensions. */
class FoundationJointSourceSupport {
  public static function capture(instances:Array<FoundationJointOccurrence>,
      members:Map<String, MachineComponent>,
      state:AssemblyState,
      worldToFoundation:AssemblyFrame):FoundationJointSources {
    final result = FoundationJointSourceCodec.empty();
    final seen:Map<String, Bool> = [];
    function pose(member:String):AssemblyFrame return F.compose(worldToFoundation, state.worldPose(member));
    function body(member:String):Void {
      if (seen.exists(member)) return;
      final part = members.get(member);
      final casting = part as? MineralCasting ?? throw "Foundation joint body is not a source casting: " + member;
      final parent = member.splitOnceLast("/")?.before;
      final prefix = parent == null ? "" : parent + "/";
      final owners:Array<String> = [];
      for (feature in casting.castingFeatures()) {
        if (feature.kind
          == materia.casting.CastingFeature.CastingFeatureKind.InsertRecess
          && feature.owner != null && !owners.contains(prefix + feature.owner)) {
          owners.push(prefix + feature.owner);
        }
      }
      seen.set(member, true);
      result.bodies.push({
        member: member,
        pose: pose(member),
        interfaces: casting.precisionRequirements(),
        insertMembers: owners
      });
    }
    function insert(member:String):Void {
      if (seen.exists(member)) return;
      final part = members.get(member);
      final casting = part as? CastInsert ?? throw "Foundation joint hole/seat requires a source insert: " + member;
      if (casting.buildStage() != materia.casting.InsertStages.InsertStage.Service) {
        throw "Foundation joint design requires a service-stage source insert: " + member;
      }
      seen.set(member, true);
      result.inserts.push({member: member, pose: pose(member), spec: casting.insertSpec()});
    }
    function screw(member:String):Void {
      if (seen.exists(member)) return;
      final part = members.get(member);
      switch part {
        case fastener is SocketHeadCapScrew:
          if (fastener.componentType() == null
            || fastener.propertyClass != materia.machine.standard.PropertyClass.Steel88) {
            throw "Foundation joint source policy requires standard ISO 4762 class 8.8: " + member;
          }
          result.screws.push({
            member: member,
            kind: FoundationJointScrewKind.Iso4762Steel88,
            partNumber: fastener.bom.partNumber,
            thread: materia.machine.structural.InsertHoles.threadRecord(fastener.threadSpec()),
            shankLength: fastener.shankLength(),
            threadedLength: fastener.threadedLength(),
            bearingFrame: F.compose(pose(member), fastener.bearingFrame())
          });
        case fastener is materia.machine.standard.SocketSetScrew:
          result.screws.push({
            member: member,
            kind: FoundationJointScrewKind.Iso4026NominalSteel,
            partNumber: fastener.bom.partNumber,
            thread: materia.machine.structural.InsertHoles.threadRecord(fastener.thread),
            shankLength: fastener.length,
            threadedLength: fastener.length,
            bearingFrame: F.compose(pose(member), materia.machine.standard.SocketSetScrew.boreSeat())
          });
        case _:
          throw "Foundation joint screw is not an actual fastener: " + member;
      }
      seen.set(member, true);
    }
    for (instance in instances) {
      body(instance.joint.lowerBody);
      body(instance.joint.upperBody);
    }
    for (instance in instances) {
      for (seat in instance.joint.seats) {
        insert(seat.lower.member);
        insert(seat.upper.member);
      }
      for (jack in instance.joint.jacks) {
        screw(jack.screw);
        insert(jack.receiver.member);
        insert(jack.bearing.member);
      }
      for (anchor in instance.joint.anchors) {
        screw(anchor.screw);
        insert(anchor.target.member);
        for (hole in anchor.through) insert(hole.member);
      }
    }
    final snapshot = FoundationJointSourceCodec.copy(result);
    FoundationJointAnalysis.validate(snapshot, instances);
    return snapshot;
  }
}
