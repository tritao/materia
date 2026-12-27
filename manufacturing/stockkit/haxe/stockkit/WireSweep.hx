package stockkit;

import spatialkit.Vec3;

/**
  A wire piece at the start and end of a move, thickened by its kerf radius.
  Use several CutMoves for a bowed wire or a radius varying along it.
  Nonplanar sweeps have at most `tolerance` metres of surface error.
 **/
class WireSweep {
  public final startA:Vec3;
  public final startB:Vec3;
  public final endA:Vec3;
  public final endB:Vec3;
  public final radius:Float;
  public final tolerance:Float;

  public function new(startA:Vec3,
      startB:Vec3,
      endA:Vec3,
      endB:Vec3,
      radius:Float,
      tolerance:Float = 1e-6) {
    for (point in [startA, startB, endA, endB]) {
      if (!Math.isFinite(point.x) || !Math.isFinite(point.y) || !Math.isFinite(point.z))
        throw "wire sweep endpoints must be finite";
    }
    if (!(radius > 0) || !Math.isFinite(radius) || !(tolerance > 0) || !Math.isFinite(tolerance))
      throw "wire sweep radius and tolerance must be positive and finite";
    this.startA = startA;
    this.startB = startB;
    this.endA = endA;
    this.endB = endB;
    this.radius = radius;
    this.tolerance = tolerance;
  }
}
