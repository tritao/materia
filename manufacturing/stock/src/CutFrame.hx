package materia.stock;

import materia.spatial.Vec3;

/**
  A rigid frame in the workpiece: its origin and its unit, right-handed axes, in workpiece coordinates (metres). A
  point given in the frame sits at origin + x px + y py + z pz.
 **/
class CutFrame {

  public function new(public final origin:Vec3, public final x:Vec3, public final y:Vec3, public final z:Vec3) {
    for (p in [origin, x, y, z]) {
      if (p == null || !Math.isFinite(p.x) || !Math.isFinite(p.y) || !Math.isFinite(p.z))
        throw "cut frame needs a finite origin and axes";
    }
    final axes = [x, y, z];
    for (a in 0...3) {
      for (b in 0...3) {
        final dot = axes[a].x * axes[b].x + axes[a].y * axes[b].y + axes[a].z * axes[b].z;
        if (Math.abs(dot - (a == b ? 1.0 : 0.0)) > 1e-9) throw "cut frame axes must be orthonormal";
      }
    }
    final handed = (x.y * y.z - x.z * y.y) * z.x + (x.z * y.x - x.x * y.z) * z.y + (x.x * y.y - x.y * y.x) * z.z;
    if (handed < 0) throw "cut frame axes must be right-handed";
  }

  /** The workpiece's own frame moved by `origin`. */
  public static function translation(origin:Vec3):CutFrame
    return CutFrame(origin, Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1));

  /** A point given in this frame, in the workpiece. */
  public function place(p:Vec3):Vec3
    return Vec3(origin.x + x.x * p.x + y.x * p.y + z.x * p.z,
      origin.y + x.y * p.x + y.y * p.y + z.y * p.z,
      origin.z + x.z * p.x + y.z * p.y + z.z * p.z);

  /** Row-major rotation taking frame directions to workpiece ones: its columns are the axes. */
  public function rotation():Array<Float> return [x.x, y.x, z.x, x.y, y.y, z.y, x.z, y.z, z.z];
}
