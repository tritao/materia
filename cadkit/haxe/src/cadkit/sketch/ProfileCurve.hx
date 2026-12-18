package cadkit.sketch;

import cadkit.modeling.Vector;

/**
 * Exact profile curve in canonical wall-local millimetres: a line, an arc (with `center`), or an interpolating spline
 * through `through` (its first and last points are `start` and `end`).
 */
class ProfileCurve {
  public final entityId:String;
  public final start:Vector;
  public final end:Vector;
  public final center:Null<Vector>;
  public final radius:Float;
  public final startAngle:Float;
  public final sweep:Float;
  public final through:Null<Array<Vector>>;
  public function new(entityId:String,
      start:Vector,
      end:Vector,
      ?center:Vector,
      radius:Float = 0,
      startAngle:Float = 0,
      sweep:Float = 0,
      ?through:Array<Vector>) {
    this.entityId = entityId;
    this.start = start;
    this.end = end;
    this.center = center;
    this.radius = radius;
    this.startAngle = startAngle;
    this.sweep = sweep;
    this.through = through == null ? null : through.copy();
  }

  /** An interpolating spline through `points`, in order. */
  public static function spline(entityId:String, points:Array<Vector>):ProfileCurve {
    if (points.length < 3) throw new ProfileError("invalid", [entityId], "a spline needs at least three points");
    return new ProfileCurve(entityId, points[0], points[points.length - 1], null, 0, 0, 0, points);
  }
  public function arcCenter():Vector {
    var value = center;
    if (value == null) throw new ProfileError("invalid", [entityId], "straight profile curve has no circle centre");
    return value;
  }
}
