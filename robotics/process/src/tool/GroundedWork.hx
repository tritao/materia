package materia.process.tool;

import materia.robot.tool.ConvexSolid;
import materia.spatial.Transform3;

/**
 * Grounded work made of convex solids, each carried by a body whose pose is read when asked, so the work
 * follows what carries it (a fixture on a moving base, a workpiece on a positioner).
 */
class GroundedWork implements WeldWork {
  final solids:Array<ConvexSolid> = [];
  final poses:Array<() -> Transform3> = [];
  final additions:Array<WeldWork> = [];

  public function new() {}

  /** Runtime metal, whose geometry changes as it is deposited. */
  public function addWork(work:WeldWork):GroundedWork {
    if (work == null || work == this) throw "Grounded work needs a distinct geometry provider";
    additions.push(work);
    return this;
  }

  /** Adds a solid whose vertices are in the frame of the body `pose` reports. */
  public function add(solid:ConvexSolid, pose:() -> Transform3):GroundedWork {
    if (solid == null || pose == null) throw "Grounded work needs a solid and its pose";
    solids.push(solid);
    poses.push(pose);
    return this;
  }

  /** A solid fixed in the world. */
  public function addFixed(solid:ConvexSolid):GroundedWork {
    final pose = Transform3.identity();
    return add(solid, () -> pose);
  }

  public function count():Int return solids.length;

  public function distance(x:Float, y:Float, z:Float):Float {
    var result = Math.POSITIVE_INFINITY;
    for (index in 0...solids.length) {
      final local = poses[index]().inverse().transformPoint(x, y, z);
      result = Math.min(result, solids[index].distance(local.x, local.y, local.z));
    }
    for (work in additions) result = Math.min(result, work.distance(x, y, z));
    return result;
  }

  public function ray(ox:Float, oy:Float, oz:Float, dx:Float, dy:Float, dz:Float, range:Float):Float {
    var result = Math.POSITIVE_INFINITY;
    for (index in 0...solids.length) {
      final inverse = poses[index]().inverse();
      final origin = inverse.transformPoint(ox, oy, oz);
      final direction = inverse.transformVector(dx, dy, dz);
      result = Math.min(result,
        solids[index].ray(origin.x, origin.y, origin.z, direction.x, direction.y, direction.z, range));
    }
    for (work in additions) result = Math.min(result, work.ray(ox, oy, oz, dx, dy, dz, range));
    return result;
  }
}
