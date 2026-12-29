package materia.machine.welding;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.assembly.Diagnostics;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.welding.WeldSeam;
import materia.machine.welding.WeldSeams;

/** A joint the weldment says is welded: two members, and how the weld is to be made. */
typedef WeldJoint = {
  var a:String;
  var b:String;
  /** Leg size in millimetres. */
  var legSize:Float;
  var passes:Int;
  var travelAngle:Float;
  var workAngle:Float;
}

/** What `Weldment.find` found: the seams, and an error for every declared joint that has none. */
class WeldmentSeams {

  public function new(public final seams:Array<WeldSeam>, public final diagnostics:Diagnostics) {}

  /** The seams, or an exception listing every joint that could not be found. */
  public function require():Array<WeldSeam> {
    diagnostics.throwIfErrors();
    return seams;
  }

  /** The seam with that name, or null. */
  public function named(name:String):Null<WeldSeam> {
    for (seam in seams) {
      if (seam.name() == name) return seam;
    }
    return null;
  }

  /** The seams between two members, whichever order they were declared in. */
  public function between(a:String, b:String):Array<WeldSeam> return [for (seam in seams) if ((seam.a.member == a
    && seam.b.member == b) || (seam.a.member == b && seam.b.member == a)) seam];
}

/**
 * The welded joints of a workpiece. It names the members that make up the workpiece and the pairs of them
 * that are welded, with the leg size and passes for each. It does not say where: the seams come from the
 * members' geometry (`WeldSeams`), so they follow the members as they are edited and a pair that does not
 * touch is reported rather than skipped.
 *
 * The seams are expressed in the workpiece's own frame, the pose of its `reference` member. A robot's
 * program gets the seam frames there and places them with the workpiece's pose in the world, so a
 * correction to that pose (the part lay a little off, or touch sensing found it) moves every seam.
 */
class Weldment {
  /** The member whose pose is the workpiece's frame. */
  public final reference:String;
  /** Occurrence ids of the members. */
  public final members:Array<String>;
  public final joints:Array<WeldJoint> = [];

  public function new(reference:String, members:Array<String>) {
    if (!members.contains(reference)) throw 'Weldment reference "$reference" is not one of its members';
    this.reference = reference;
    this.members = members.copy();
  }

  /** Declares that members `a` and `b` are welded, with a leg of `legSize` millimetres in `passes` passes. */
  public function join(a:String,
      b:String,
      legSize:Float,
      passes:Int = 1,
      travelAngle:Float = WeldSeam.PUSH_ANGLE,
      workAngle:Float = 0):Weldment {
    for (id in [a, b]) {
      if (!members.contains(id)) throw 'Weldment joint names "$id", which is not a member';
    }
    if (a == b) throw "A weld joint joins two different members";
    joints.push({a: a, b: b, legSize: legSize, passes: passes, travelAngle: travelAngle, workAngle: workAngle});
    return this;
  }

  /** The same weldment for an assembly that includes the workpiece under `prefix`, such as `work/`. */
  public function prefixed(prefix:String):Weldment {
    final result = Weldment(prefix + reference, [for (id in members) prefix + id]);
    for (joint in joints) {
      result.join(prefix + joint.a,
        prefix + joint.b,
        joint.legSize,
        joint.passes,
        joint.travelAngle,
        joint.workAngle);
    }
    return result;
  }

  /**
   * Finds the seams of every declared joint in the members' parts (by occurrence id, in the world), expressed in the
   * frame of `workpiece`, the reference member's pose, when given. The parts are borrowed. A joint whose members do
   * not touch gives an error naming them and the gap between their bounds.
   */
  public function find(parts:Map<String, Part>, ?workpiece:AssemblyFrame):WeldmentSeams {
    final seams:Array<WeldSeam> = [];
    final diagnostics = Diagnostics();
    final inverse = workpiece == null ? null : AssemblyFrames.inverse(workpiece);
    for (joint in joints) {
      final a = parts.get(joint.a);
      final b = parts.get(joint.b);
      if (a == null || b == null) {
        diagnostics.error("weld.missing-geometry",
          '${joint.a}|${joint.b}',
          'Welded joint ${joint.a} to ${joint.b} has no geometry for ${a == null ? joint.a : joint.b}');
        continue;
      }
      final found = WeldSeams.find({id: joint.a, part: a},
        {id: joint.b, part: b},
        joint.legSize,
        joint.passes,
        joint.travelAngle,
        joint.workAngle);
      if (found.length == 0) {
        final apart = gap(a, b);
        diagnostics.error("weld.no-seam",
          '${joint.a}|${joint.b}',
          'No seam between ${joint.a} and ${joint.b}: ' + (apart
          > 0 ? 'their bounds are ${apart.roundTo(2)} mm apart'
          : 'they do not meet in a corner a weld can fill'));
        continue;
      }
      for (seam in found) seams.push(inverse == null ? seam : seam.transformed(inverse));
    }
    return WeldmentSeams(seams, diagnostics);
  }

  /**
   * Finds the seams in an assembly that contains the members, from their geometry at `poses` (`assembly.solvedPoses()`,
   * or the state a robot is simulated in). They come out in the workpiece's frame, so they stay put when the
   * workpiece is moved as a whole.
   */
  public function findIn(assembly:MachineAssembly, poses:Map<String, AssemblyFrame>):WeldmentSeams {
    final parts:Map<String, Part> = Map();
    defer {
      for (part in parts) part.close();
    }
    for (entry in assembly.components()) {
      if (members.contains(entry.id)) {
        final pose = poses.get(entry.id);
        if (pose == null) throw 'No pose for weldment member "${entry.id}"';
        parts.set(entry.id, posed(entry.component.geometry(ComponentDetail.Preview), pose));
      }
    }
    final reference = poses.get(this.reference);
    if (reference == null) throw 'No pose for weldment reference "${this.reference}"';
    final result = find(parts, reference);
    return result;
  }

  /** The distance between the two parts' bounding boxes, 0 when they overlap. */
  static function gap(a:Part, b:Part):Float {
    final first = a.shape.bounds();
    final second = b.shape.bounds();
    final lowA = first.get_min();
    final highA = first.get_max();
    final lowB = second.get_min();
    final highB = second.get_max();
    final dx = Math.max(0, Math.max(lowA.get_x() - highB.get_x(), lowB.get_x() - highA.get_x()));
    final dy = Math.max(0, Math.max(lowA.get_y() - highB.get_y(), lowB.get_y() - highA.get_y()));
    final dz = Math.max(0, Math.max(lowA.get_z() - highB.get_z(), lowB.get_z() - highA.get_z()));
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  /** `local` moved to `pose`; takes ownership of `local`. */
  static function posed(local:Part, pose:AssemblyFrame):Part {
    final x = AssemblyFrames.transformVector(pose, 1, 0, 0);
    final z = AssemblyFrames.transformVector(pose, 0, 0, 1);
    final placed = local.placed(Location(Plane(Vector(pose.x, pose.y, pose.z),
      Vector(x.x, x.y, x.z),
      Vector(z.x, z.y, z.z))));
    local.close();
    return placed;
  }

  /** The welded joints of `frame` as a `Weldment` of its members, its first member the reference. */
  public static function ofStructuralFrame(frame:materia.machine.structural.StructuralFrame):Weldment {
    final result = Weldment(frame.members[0], frame.members);
    for (joint in frame.joints) {
      if (joint.joining is Welded(legSize)) {
        result.join(joint.a, joint.b, legSize);
      }
    }
    return result;
  }

  /** The seams of every welded joint in `frame`, found in the members' geometry, in the frame's coordinates. */
  public static function seamsOfStructuralFrame(frame:materia.machine.structural.StructuralFrame):WeldmentSeams {
    final parts = Map<String, Part>();
    defer {
      for (part in parts) part.close();
    }
    for (name in frame.members) parts.set(name, frame.frame.geometry(name));
    final found = ofStructuralFrame(frame).find(parts);
    return found;
  }

  /** Throws for a weld whose seam is not there or a bolted joint whose members do not touch (within `contact` mm). */
  public static function requireStructuralJoints(frame:materia.machine.structural.StructuralFrame,
      contact:Float = 0.05):Void {
    seamsOfStructuralFrame(frame).require();
    frame.requireBoltedJoints(contact);
  }

  /** The welds of `frame` as a `Weldment` of its members, its first member the reference. */
  public static function ofWeldedFrame(frame:materia.machine.structural.WeldedFrame):Weldment {
    final result = Weldment(frame.members[0], frame.members);
    for (weld in frame.welds) result.join(weld.a, weld.b, weld.legSize);
    return result;
  }

  /** The seams of every declared weld in `frame`, found in the members' geometry, in the frame's coordinates. */
  public static function seamsOfWeldedFrame(frame:materia.machine.structural.WeldedFrame):WeldmentSeams {
    final parts = Map<String, Part>();
    defer {
      for (part in parts) part.close();
    }
    for (name in frame.members) parts.set(name, frame.frame.geometry(name));
    final found = ofWeldedFrame(frame).find(parts);
    return found;
  }
}
