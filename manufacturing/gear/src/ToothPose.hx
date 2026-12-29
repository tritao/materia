package materia.gear;

import materia.spatial.Vec2;

/** Rigid planar placement of a flexspline tooth: rotate by `angle` (counter-clockwise) about the
    origin, then translate by (tx, ty). Maps tooth coordinates (tooth centred on +Y) into the
    circular-spline frame. */
struct ToothPose implements Hashable {

  public function new(public final angle:Float, public final tx:Float, public final ty:Float) {}

  public function apply(p:Vec2):Vec2 {
    final c = Math.cos(angle);
    final s = Math.sin(angle);
    return Vec2(c * p.x - s * p.y + tx, s * p.x + c * p.y + ty);
  }
}
