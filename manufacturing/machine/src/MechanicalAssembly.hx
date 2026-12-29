package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointCoupling;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly.MachineSubassembly;
import materia.machine.assembly.MachineAssemblyDescription.ConnectorExposureRecord;
import materia.machine.assembly.MachineAssemblyDescription.MemberConnectorRecord;
import materia.machine.component.MachineComponent;

typedef LevelMember = {
  var id:String;
  var component:MachineComponent;
  var pose:AssemblyFrame;
}

/**
 * One level's parts and how they are put together: its own members, the subassemblies it includes,
 * connectors it adds or publishes, and its joints and couplings. A reference to a member is a path
 * below this level, so a joint may attach a member of a subassembly (`arm/link1`).
 */
class MechanicalAssembly {
  /**
    Grounds each component occurrence that no tree joint carries. A placed member stays where its assembly puts it
    (the simulation bolts it to the world), so the editor's mates never move it; without the flag the mate solver
    grounds only the first root and floats every other placed member.
   */
  public static function groundPlaced(occurrences:Array<AssemblyComponentOccurrence>,
      joints:Array<KinematicJoint>):Void {
    final carried = Map<String, Bool>();
    for (joint in joints) {
      if (joint.role == AssemblyJointRole.Tree) carried.set(joint.child, true);
    }
    for (i in 0...occurrences.length) {
      final occurrence = occurrences[i];
      if (occurrence.assembly == null && !carried.exists(occurrence.id)) {
        occurrences[i] = {
          id: occurrence.id,
          definition: occurrence.definition,
          initialPose: occurrence.initialPose,
          assembly: occurrence.assembly,
          grounded: true,
          includePath: occurrence.includePath,
          visible: occurrence.visible,
          groupPath: occurrence.groupPath,
          selectionKinds: occurrence.selectionKinds,
          includeFolder: occurrence.includeFolder
        };
      }
    }
  }

  public final members:Array<LevelMember> = [];
  public final subassemblies:Array<MachineSubassembly> = [];
  /** Members and subassemblies by local id, in the order they were added. */
  public final order:Array<String> = [];
  public final memberConnectors:Array<MemberConnectorRecord> = [];
  public final connectorExposures:Array<ConnectorExposureRecord> = [];
  public final joints:Array<KinematicJoint> = [];
  public final couplings:Array<AssemblyJointCoupling> = [];
  final memberById:Map<String, LevelMember> = [];
  final subassemblyById:Map<String, MachineSubassembly> = [];

  public function new() {}

  public function addMember(id:String, component:MachineComponent, pose:AssemblyFrame):Void {
    requireFreeName(id);
    final member = {id: id, component: component, pose: pose};
    members.push(member);
    memberById.set(id, member);
    order.push(id);
  }

  public function addSubassembly(entry:MachineSubassembly):Void {
    requireFreeName(entry.id);
    subassemblies.push(entry);
    subassemblyById.set(entry.id, entry);
    order.push(entry.id);
  }

  function requireFreeName(id:String):Void {
    if (memberById.exists(id)) throw 'Duplicate assembly component "$id"';
    if (subassemblyById.exists(id)) throw 'Duplicate included assembly "$id"';
  }

  public function member(id:String):Null<LevelMember> return memberById.get(id);

  public function replaceMember(id:String, component:MachineComponent):Void {
    final existing = memberById.get(id);
    if (existing == null) throw 'Cannot replace unknown local member "$id"';
    final updated:LevelMember = {id: existing.id, component: component, pose: existing.pose};
    memberById.set(id, updated);
    for (i in 0...members.length) {
      if (members[i].id == id) {
        members[i] = updated;
        return;
      }
    }
  }

  public function subassembly(id:String):Null<MachineSubassembly> return subassemblyById.get(id);

  public function requireSubassembly(id:String):MachineSubassembly {
    final entry = subassemblyById.get(id);
    if (entry == null) throw 'Missing included assembly "$id"';
    return entry;
  }

  public function coupling(id:String):Null<AssemblyJointCoupling> {
    for (entry in couplings) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  /** Mate-tree faults: two parents, cycles, and couplings between missing joints. */
  public static function checkStructure(flat:FlatAssembly, result:Diagnostics):Void {
    final parents:Map<String, String> = [];
    final joints:Map<String, Bool> = [];
    for (joint in flat.definition.joints) {
      if (joint.role == AssemblyJointRole.Tree) {
        if (parents.exists(joint.child)) {
          result.error("assembly.multiple-parents",
            joint.child,
            'Assembly member "${joint.child}" has two parent joints');
        }
        else {
          parents.set(joint.child, joint.parent);
        }
      }
      joints.set(joint.id, true);
    }
    final cycles:Map<String, Bool> = [];
    for (member in flat.members) {
      final seen:Map<String, Bool> = [];
      var current = member.id;
      while (parents.exists(current)) {
        if (seen.exists(current)) {
          if (!cycles.exists(current)) {
            result.error("assembly.mate-cycle",
              current, 'Assembly mate cycle at "$current"');
          }
          cycles.set(current, true);
          break;
        }
        seen.set(current, true);
        current = parents.get(current);
      }
    }
    if (flat.definition.couplings
      != null) {
      for (coupling in flat.definition.couplings) {
        if (!joints.exists(coupling.source)
          || !joints.exists(coupling.target)) {
          result.error("assembly.missing-coupling-joint",
            coupling.id,
            'Assembly coupling "${coupling.id}" refers to a missing joint');
        }
      }
    }
    var cyclic = false;
    for (_ in cycles) cyclic = true;
    if (!cyclic) checkSpinAxes(flat, result);
  }

  /**
    A part with a spin axis (`MachineComponent.spinAxis`: a shaft, screw, coupling, pulley or gear) turns about it. The
    joint that spins it, the nearest movable joint above it through fixed joints, must run along that axis and through
    it; otherwise the part whirls about another line as it turns. The joint counts when it is continuous, or, for a lead
    screw, revolute too (a limited arm swing carries a pulley about the arm's pivot, not its own). Worked in that joint's
    child frame from connector frames alone: at zero the child's connector meets the parent's, so the joint's axis and
    origin are the child connector's.
   **/
  static function checkSpinAxes(flat:FlatAssembly, result:Diagnostics):Void {
    final byChild:Map<String, KinematicJoint> = [];
    for (joint in flat.definition.joints) {
      if (joint.role == AssemblyJointRole.Tree) byChild.set(joint.child, joint);
    }
    function connector(member:String, name:String):Null<AssemblyFrame> {
      for (c in flat.requireDefinition(member).connectors) {
        if (c.name == name) return c.frame;
      }
      return null;
    }
    for (member in flat.members) {
      final spin = member.component.spinAxis();
      if (spin == null) continue;
      final screw = (member.component is materia.machine.motion.LeadScrew);
      // The spin axis's frame in the frame of each member above it, up to the joint that moves it.
      var spinIn:AssemblyFrame = spin;
      var current = member.id;
      var spinning:Null<KinematicJoint> = null;
      for (_ in 0...flat.definition.joints.length) {
        final joint = byChild.get(current);
        if (joint == null) break;
        if (joint.type != AssemblyJointType.Fixed) {
          spinning = joint;
          break;
        }
        final up = connector(joint.parent, joint.parentConnector);
        final down = connector(current, joint.childConnector);
        if (up == null || down == null) break;
        spinIn = AssemblyFrames.compose(AssemblyFrames.compose(up, AssemblyFrames.inverse(down)), spinIn);
        current = joint.parent;
      }
      final joint = spinning;
      if (joint == null || !(joint.type == AssemblyJointType.Continuous || (screw
        && joint.type == AssemblyJointType.Revolute))) {
        continue;
      }
      final seat = connector(joint.child, joint.childConnector);
      if (seat == null) continue;
      // Joint axis and origin, and the part's spin axis and origin, all in the joint child's frame.
      final axis = AssemblyFrames.transformVector(seat, joint.axis.x, joint.axis.y, joint.axis.z);
      final length = Math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
      if (!(length > 0)) continue;
      final ax = axis.x / length;
      final ay = axis.y / length;
      final az = axis.z / length;
      final along = AssemblyFrames.transformVector(spinIn, 0, 0, 1);
      final origin = AssemblyFrames.transformPoint(spinIn, 0, 0,
        0);
      final cx = ay * along.z - az * along.y;
      final cy = az * along.x - ax * along.z;
      final cz = ax * along.y - ay * along.x;
      final tilt = Math.asin(Math.min(1, Math.sqrt(cx * cx + cy * cy + cz * cz))) * 180 / Math.PI;
      final dx = origin.x - seat.x;
      final dy = origin.y - seat.y;
      final dz = origin.z - seat.z;
      final t = dx * ax + dy * ay + dz * az;
      final off = Math.sqrt(Math.pow(dx - t * ax, 2) + Math.pow(dy - t * ay, 2) + Math.pow(dz - t * az, 2));
      if (tilt > 1e-4 || off > 1e-3) {
        result.error("assembly.spin-axis", member.id, '"${member.id}" turns on joint "${joint.id}" about a line '
          + '${tilt.roundTo(3)}° off its own axis and ${off.roundTo(3)} mm from it');
      }
    }
  }

  public static function copyJoint(joint:KinematicJoint, map:(String) -> String):KinematicJoint {
    final jerk = joint.limits.jerk;
    final limits:materia.assembly.AssemblyDefinition.AssemblyJointLimits = {
      lower: joint.limits.lower,
      upper: joint.limits.upper,
      velocity: joint.limits.velocity,
      effort: joint.limits.effort,
      overtravel: joint.limits.overtravel,
      acceleration: joint.limits.acceleration,
      rackingTolerance: joint.limits.rackingTolerance,
      jerk: jerk == null ? null : {maximum: jerk.maximum, source: jerk.source},
      detents: joint.limits.detents == null ? null : [for (value in joint.limits.detents) value],
      rest: joint.limits.rest,
      assumptions: joint.limits.assumptions != null && joint.limits.assumptions.length > 0
        ? [for (value in joint.limits.assumptions) {quantity: value.quantity, label: value.label}]
        : null
    };
    return {
      id: map(joint.id),
      type: joint.type,
      role: joint.role,
      parent: map(joint.parent),
      parentConnector: joint.parentConnector,
      child: map(joint.child),
      childConnector: joint.childConnector,
      axis: joint.axis,
      limits: limits,
      defaultValue: joint.defaultValue,
      closureTolerance: joint.closureTolerance,
      includePath: joint.includePath,
      passive: joint.passive == true ? true : null,
      stop: joint.stop == null ? null : {
        timeConstantSec: joint.stop.timeConstantSec,
        dampingRatio: joint.stop.dampingRatio
      },
      biasForce: joint.biasForce
    };
  }

  public static function copyCoupling(coupling:AssemblyJointCoupling, map:(String) -> String):AssemblyJointCoupling {
    return {
      id: map(coupling.id),
      source: map(coupling.source),
      target: map(coupling.target),
      ratio: coupling.ratio,
      offset: coupling.offset,
      efficiency: coupling.efficiency,
      stiffness: coupling.stiffness,
      calibration: coupling.calibration == null ? null
        : materia.assembly.BeltCalibration.BeltCalibrations.copy(coupling.calibration, map),
      stiffnessLaw: coupling.stiffnessLaw == null ? null
        : materia.assembly.AssemblyDefinitionFlattener.copyComplianceLaw(coupling.stiffnessLaw, map),
      dampingRatio: coupling.dampingRatio,
      backlash: coupling.backlash,
      drag: coupling.drag,
      assumptions: coupling.assumptions != null && coupling.assumptions.length > 0
        ? [for (value in coupling.assumptions) {quantity: value.quantity, label: value.label}]
        : null,
      assumed: coupling.assumed != null && coupling.assumed.length > 0
        ? [for (label in coupling.assumed) label]
        : null
    };
  }
}
