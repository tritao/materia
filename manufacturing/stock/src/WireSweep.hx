package materia.stock;

import materia.spatial.Vec3;

/**
  A wire piece at the start and end of a move, thickened by its kerf radius.
  Use several CutMoves for a bowed wire or a radius varying along it.
  Nonplanar sweeps have at most `tolerance` metres of surface error.
 **/
class WireSweep {

  public function new(public final startA:Vec3,
      public final startB:Vec3,
      public final endA:Vec3,
      public final endB:Vec3,
      public final radius:Float,
      public final tolerance:Float = 1e-6) {
    for (point in [startA, startB, endA, endB]) {
      if (!Math.isFinite(point.x) || !Math.isFinite(point.y) || !Math.isFinite(point.z))
        throw "wire sweep endpoints must be finite";
    }
    if (!(radius > 0) || !Math.isFinite(radius) || !(tolerance > 0) || !Math.isFinite(tolerance))
      throw "wire sweep radius and tolerance must be positive and finite";
  }
}
