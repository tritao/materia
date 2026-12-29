package materia.robot.simulation;

import materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeContactPair;
import materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape;

/** Pack exact convex geometry into the existing native hull buffer when primitive slots run out. */
class SimulationCollisionPacking {
  public static function pack(shapes:Array<RobotRuntimeLinkShape>,
      pairs:Array<RobotRuntimeContactPair>,
      maxShapes:Int,
      maxHulls:Int):{
        shapes:Array<Int>,
        hulls:Array<Int>,
        shapeMap:Array<Int>
      } {
    if (maxShapes < 0 || maxHulls < 0) throw "Collision capacities must be non-negative";
    final referenced = Map<Int, Bool>();
    for (pair in pairs) {
      for (index in [pair.shapeA, pair.shapeB]) {
        if (index < 0 || index >= shapes.length) throw "Contact pair references an unknown shape";
        referenced.set(index, true);
      }
    }
    final overflow = Math.max(0, shapes.length - maxShapes).toInt(), hulls:Array<Int> = [], kept:Array<Int> = [];
    if (overflow > maxHulls) throw "Simulation collision geometry exceeds primitive and hull capacities";
    // Explicit pair IDs address primitive slots. Keep those shapes in that buffer.
    for (index in 0...shapes.length) {
      final convex = switch shapes[index].shape.geometry {
        case Convex(points):
          points != null && points.length <= 192;
        case _:
          false;
      };
      if (hulls.length < overflow && convex && !referenced.exists(index)) hulls.push(index);
      else kept.push(index);
    }
    if (kept.length > maxShapes) throw "Simulation has too many primitive or explicitly paired collision shapes";
    final map = [for (_ in shapes) -1];
    for (index in 0...kept.length) map[kept[index]] = index;
    return {shapes: kept, hulls: hulls, shapeMap: map};
  }

  /** Pack convex shapes into the hull overflow list without a fixed hull cap. */
  public static function packWithOverflow(shapes:Array<RobotRuntimeLinkShape>,
      pairs:Array<RobotRuntimeContactPair>,
      maxShapes:Int):{
        shapes:Array<Int>,
        hulls:Array<Int>,
        shapeMap:Array<Int>
      } {
    final overflow = Math.max(0, shapes.length - maxShapes).toInt();
    return pack(shapes, pairs, maxShapes, overflow);
  }
}
