package materia.motion.path;

/** Small transport-neutral Cartesian point used by geometric path primitives. */
struct PathPoint implements Hashable {

  public function new(public final x:Float = 0.0, public final y:Float = 0.0, public final z:Float = 0.0) {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) throw "Path point coordinates must be finite";
  }

  public function distanceTo(other:PathPoint):Float {
    final dx = other.x - x;
    final dy = other.y - y;
    final dz = other.z - z;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  public function lerp(other:PathPoint, alpha:Float):PathPoint {
    return PathPoint(x + (other.x - x) * alpha, y + (other.y - y) * alpha, z + (other.z - z) * alpha);
  }
}
