package stockkit;

import toolpathkit.geometry.Point3;

/**
  A rigid frame in the workpiece: its origin and its unit, right-handed axes, in workpiece coordinates (metres). A
  point given in the frame sits at origin + x px + y py + z pz.
**/
class CutFrame {
  public final origin:Point3;
  public final x:Point3;
  public final y:Point3;
  public final z:Point3;

  public function new(origin:Point3, x:Point3, y:Point3, z:Point3) {
    for (p in [origin, x, y, z]) if (p == null || !Math.isFinite(p.x) || !Math.isFinite(p.y) || !Math.isFinite(p.z))
      throw "cut frame needs a finite origin and axes";
    var axes = [x, y, z];
    for (a in 0...3) for (b in 0...3) {
      var dot = axes[a].x * axes[b].x + axes[a].y * axes[b].y + axes[a].z * axes[b].z;
      if (Math.abs(dot - (a == b ? 1.0 : 0.0)) > 1e-9) throw "cut frame axes must be orthonormal";
    }
    var handed = (x.y * y.z - x.z * y.y) * z.x + (x.z * y.x - x.x * y.z) * z.y + (x.x * y.y - x.y * y.x) * z.z;
    if (handed < 0) throw "cut frame axes must be right-handed";
    this.origin = origin;
    this.x = x;
    this.y = y;
    this.z = z;
  }

  /** The workpiece's own frame moved by `origin`. */
  public static function translation(origin:Point3):CutFrame
    return new CutFrame(origin, new Point3(1, 0, 0), new Point3(0, 1, 0), new Point3(0, 0, 1));

  /** A point given in this frame, in the workpiece. */
  public function place(p:Point3):Point3
    return new Point3(origin.x + x.x * p.x + y.x * p.y + z.x * p.z,
      origin.y + x.y * p.x + y.y * p.y + z.y * p.z,
      origin.z + x.z * p.x + y.z * p.y + z.z * p.z);

  /** Row-major rotation taking frame directions to workpiece ones: its columns are the axes. */
  public function rotation():Array<Float> return [x.x, y.x, z.x, x.y, y.y, z.y, x.z, y.z, z.z];
}
