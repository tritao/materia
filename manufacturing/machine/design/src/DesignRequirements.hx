package materia.machine.design;

import materia.machine.design.DesignRequirement;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Copies portable data and remaps every reference when nesting an assembly. */
class DesignRequirements {
  public static function copy(requirement:DesignRequirement, map:(String) -> String,
      ?frame:materia.assembly.AssemblyRecord.AssemblyFrame):DesignRequirement {
    final r:DesignRequirement = switch JsonWire.decode<DesignRequirement>(JsonWire.encode(requirement)) {
      case Ok(copied): copied;
      case Err(error): throw WireFailure(error);
    };
    return switch (r) {
      case FastenerJoint(id, screw, target, through):
        FastenerJoint(map(id),
          map(screw),
          {member: map(target.member), feature: target.feature},
          [for (ref in through) {member: map(ref.member), feature: ref.feature}]);
      case AccessPath(id, anchor, envelopes, pose, obstacles):
        final selection = switch (obstacles) {
          case WholeAssembly:
            WholeAssembly;
          case InstalledMembers(m):
            InstalledMembers(m.map(map));
        };
        AccessPath(map(id),
          {member: map(anchor.member), feature: anchor.feature},
          envelopes,
          [for (j in pose) {joint: map(j.joint), value: j.value}],
          selection);
      case InterfaceAlignment(id, relationship):
        InterfaceAlignment(map(id),
          materia.casting.InterfaceRelationship.InterfaceRelationships.remapMembers(relationship, map));
      case Coaxial(id, first, second, tolerance):
        Coaxial(map(id),
          {member: map(first.member), feature: first.feature},
          {member: map(second.member), feature: second.feature},
          tolerance);
      case FoundationConnection(id, joint):
        FoundationConnection(map(id), materia.casting.FoundationJoint.FoundationJoints.remap(joint, map));
      case ServiceRemoval(id, members, steps, prerequisites, pose):
        final mappedSteps = frame == null ? steps : [for (step in steps) {
          final v = materia.assembly.AssemblyFrames.transformVector(frame, step.direction[0], step.direction[1],
            step.direction[2]);
          {
            direction: [v.x, v.y, v.z], distance: step.distance
          };
        }];
        ServiceRemoval(map(id),
          members.map(map),
          mappedSteps,
          prerequisites.map(map),
          [for (j in pose) {joint: map(j.joint), value: j.value}]);
      case GuardedChannel(id, channel, covers, drain):
        GuardedChannel(map(id),
          map(channel),
          covers.map(map),
          [for (d in drain) {
            high: d.high,
            low: d.low,
            drain: map(d.drain),
            diameter: d.diameter,
            outletZ: d.outletZ
          }]);
    };
  }
  public static function id(r:DesignRequirement):String return switch (r) {
    case FastenerJoint(id,
      _, _, _), AccessPath(id, _, _, _, _), InterfaceAlignment(id, _), FoundationConnection(id, _), Coaxial(id,
      _,
      _,
      _), ServiceRemoval(id, _, _, _, _), GuardedChannel(id, _, _, _):
      id;
  };
}
