package materia.machine.structural;

import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.Diagnostics;
import materia.machine.assembly.MachineAssembly;

/** Geometry/tolerance checks only. No structural, modal or process adequacy claim. */
class FoundationIntegrity {
  /** Every foundation member declares functional ownership, including subsequently added members. */
  public static function checkGroups(foundation:MineralFoundation):Diagnostics {
    final out = Diagnostics();
    final groups = foundation.functionalGroups();
    for (member in foundation.components()) {
      final path = groups.get(member.id);
      if (path == null || path == "" || path.split("/").contains("Ungrouped"))
        out.error("foundation.ungrouped", member.id, 'Foundation member "${member.id}" has no purpose group');
    }
    return out;
  }

  public static function check(foundation:MineralFoundation,
      ?measured:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>):Diagnostics {
    final out = checkGroups(foundation);
    final poses = measured ?? foundation.solvedPoses();
    final bodyPose = poses.get("casting");
    if (bodyPose == null) throw "missing casting pose";
    for (row in foundation.insertLocations()) {
      final actual = poses.get(row.id);
      final expected = F.compose(bodyPose, row.pose);
      if (actual == null) throw "missing insert pose";
      final part = foundation.components().filter(m -> m.id == row.id)[0].component;
      final insert = part as? CastInsert ?? throw Exception('Expected CastInsert for "${row.id}"');
      final tolerance = insert.parameterNumber("positionTolerance");
      final distance = Math.sqrt(Math.pow(actual.x - expected.x, 2) + Math.pow(actual.y - expected.y,
        2) + Math.pow(actual.z - expected.z,
        2));
      final normal = F.transformVector(actual, 0, 0, 1);
      final nominal = F.transformVector(expected, 0, 0, 1);
      final tilt = Math.sqrt(Math.pow(normal.x - nominal.x, 2) + Math.pow(normal.y - nominal.y,
        2) + Math.pow(normal.z - nominal.z,
        2));
      final faceSpan = switch materia.casting.InsertSpec.InsertBodyCodec.mouth(row.part.bodySpec()) {
        case Box(width, depth, _):
          Math.max(width, depth);
        case Cylinder(diameter, _):
          diameter;
      };
      if (distance + tilt * faceSpan > tolerance) {
        out.error("foundation.insert-plane",
          row.id,
          'Insert "${row.id}" is outside its position/face-parallelism tolerance');
      }
    }
    return out;
  }

  /** Named steel supports; a supplied connection map also checks the actual assembly mates. */
  public static function checkMounts(assembly:MachineAssembly,
      mounts:Array<{name:String, parent:String}>,
      ?jointIds:Map<String, String>):Diagnostics {
    final out = Diagnostics(), members = assembly.components(), joints = assembly.definition().joints;
    for (m in mounts) {
      final found = members.filter(p -> p.id == m.parent),
        connections = jointIds == null ? [] : joints.filter(j -> j.id == jointIds.get(m.name));
      if (found.length != 1 || !((found[0].component) is CastInsert)
        || (jointIds != null && (connections.length != 1 || connections[0].parent != m.parent))) {
        out.error("foundation.precision-mount",
          m.name,
          'Precision mount "${m.name}" must land on a cast-in steel insert, got "${m.parent}"');
      }
    }
    for (joint in joints) {
      final parents = members.filter(part -> part.id == joint.parent),
        children = members.filter(part -> part.id == joint.child);
      if (parents.length == 1 && children.length == 1 && ((parents[0].component) is MineralCasting)
        && (((children[0].component) is materia.machine.motion.LinearRail)
        || materia.machine.component.PrecisionMountFacet.of(children[0].component) != null)) {
        out.error("foundation.precision-mount",
          joint.id,
          "Precision mount attaches directly to the casting body");
      }
    }
    return out;
  }
}
