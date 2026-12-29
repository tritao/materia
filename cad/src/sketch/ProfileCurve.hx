package materia.cad.sketch;

import materia.cad.modeling.Vector;

/** Circular arc parameters for a `ProfileCurve`. */
typedef ProfileCurveArc = {
  center:Vector,
  radius:Float,
  startAngle:Float,
  sweep:Float
}

/**
 * Exact profile curve in canonical wall-local millimetres: a line, an arc (with `center`), or an interpolating spline
 * through `through` (its first and last points are `start` and `end`).
 */
class ProfileCurve {
  public final center:Null<Vector>;
  public final radius:Float;
  public final startAngle:Float;
  public final sweep:Float;
  public final through:Null<Array<Vector>>;

  public function new(public final entityId:String,
      public final start:Vector,
      public final end:Vector,
      ?arc:ProfileCurveArc,
      ?through:Array<Vector>) {
    this.center = arc?.center;
    this.radius = arc?.radius ?? 0.0;
    this.startAngle = arc?.startAngle ?? 0.0;
    this.sweep = arc?.sweep ?? 0.0;
    this.through = through?.copy();
  }

  /** An interpolating spline through `points`, in order. */
  public static function spline(entityId:String, points:Array<Vector>):ProfileCurve {
    if (points.length < 3) throw ProfileError("invalid", [entityId], "a spline needs at least three points");
    return ProfileCurve(entityId, points[0], points[points.length - 1], null, points);
  }
  public function arcCenter():Vector {
    final value = center;
    if (value == null) throw ProfileError("invalid", [entityId], "straight profile curve has no circle centre");
    return value;
  }
}
