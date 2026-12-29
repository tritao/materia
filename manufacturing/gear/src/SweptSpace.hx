package materia.gear;

import materia.spatial.Vec2;

/** The circular-spline tooth space derived as the envelope of a swept flexspline tooth
    (TOOTH_DESIGN_PLAN.md TD-D3), sampled: for each radius, the half-angle of the space about its
    axis (+Y), valid for `radii[0] .. radii[last]`. The space repeats `teeth` times around the ring.
    `deviationBound` is the largest change of the half-angle (as a length at its radius) when the
    sweep is refined, i.e. the numerical accuracy of this sampling, not a design tolerance. */
class SweptSpace {
  /** Largest left/right difference of the swept extent, as a length. */
  public final asymmetry:Float;

  public function new(public final teeth:Int, public final radii:Array<Float>, public final halfAngles:Array<Float>,
      public final deviationBound:Float, asymmetry:Float) {
    if (radii.length != halfAngles.length || radii.length < 3) throw "swept space needs matching samples";
    this.asymmetry = asymmetry;
  }

  public function pitchAngle():Float return 2 * Math.PI / teeth;
  public function minRadius():Float return radii[0];
  public function maxRadius():Float return radii[radii.length - 1];

  function segmentAt(r:Float):Int {
    var lo = 0;
    var hi = radii.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (radii[mid] <= r) lo = mid;
      else hi = mid;
    }
    return lo;
  }

  /** Half-angle of the space at radius r (linear between samples); outside the sampled range is rejected. */
  public function halfAngleAt(r:Float):Float {
    if (!(r >= radii[0] && r <= radii[radii.length - 1])) throw "radius is outside the swept space samples";
    final i = segmentAt(r);
    final f = (r - radii[i]) / (radii[i + 1] - radii[i]);
    return halfAngles[i] + f * (halfAngles[i + 1] - halfAngles[i]);
  }

  /** Circular-spline tooth thickness (arc length at radius r) between this space and its neighbour. */
  public function toothThickness(r:Float):Float return r * (pitchAngle() - 2 * halfAngleAt(r));

  /** Distance (mm) from a point of the flexspline, in the circular-spline frame, to the circular
      spline: positive in the open space (clearance), negative inside circular-spline material
      (penetration). Valid for radii inside the sampled range; above it the caller owns the root. */
  public function clearance(p:Vec2):Float {
    final r = p.norm();
    if (r < radii[0] || r > radii[radii.length - 1]) throw "point is outside the swept space radii";
    var a = Math.atan2(p.x, p.y);
    final pitch = pitchAngle();
    a = a - pitch * Math.round(a / pitch);
    final x = Math.abs(a);
    final s = halfAngleAt(r);
    final i = segmentAt(r);
    var best = Math.POSITIVE_INFINITY;
    // Distance to the flank polyline near the radius, in the frame where the space axis is +Y.
    final px = r * Math.sin(x);
    final py = r * Math.cos(x);
    final k0 = Math.max(0, i - 4).toInt();
    final k1 = Math.min(radii.length - 2, i + 4).toInt();
    for (k in k0...k1 + 1) {
      final ax = radii[k] * Math.sin(halfAngles[k]);
      final ay = radii[k] * Math.cos(halfAngles[k]);
      final bx = radii[k + 1] * Math.sin(halfAngles[k + 1]);
      final by = radii[k + 1] * Math.cos(halfAngles[k + 1]);
      final dx = bx - ax;
      final dy = by - ay;
      var u = ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy);
      u = Math.max(0, Math.min(1, u));
      final ex = ax + u * dx - px;
      final ey = ay + u * dy - py;
      best = Math.min(best, Math.sqrt(ex * ex + ey * ey));
    }
    return x <= s ? best : -best;
  }
}
