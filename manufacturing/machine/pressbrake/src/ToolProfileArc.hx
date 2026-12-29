package materia.machine.pressbrake;

import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;

/** Circular section arc with a conservative tangent-facet cover. Angles are radians. */
class ToolProfileArc {

  public function new(public final center:ToolProfilePoint, public final radius:Float, public final startAngle:Float,
      public final sweep:Float) {
    if (center == null || !Math.isFinite(radius)
      || !(radius > 0) || !Math.isFinite(startAngle) || !Math.isFinite(sweep) || !(Math.abs(sweep) > 0
      && Math.abs(sweep) < Math.PI)) {
      throw "Tool contact arc needs a centre, radius and sweep below pi";
    }
  }

  public function point(fraction:Float):ToolProfilePoint {
    final angle = startAngle + fraction * sweep;
    return ToolProfilePoint(center.y + radius * Math.cos(angle), center.z + radius * Math.sin(angle));
  }
  /** Exact section coordinates use (Y,Z) as their two planar coordinates. */
  public function segment():Segment return Segment.arc(Vec2(center.y, center.z), radius, startAngle, sweep);

  /** Intersections of neighbouring circle tangents, excluding the exact endpoints.
   * The radial excess is at most `maximumError` mm; no inscribed chord enters the material.
   */
  public function tangentVertices(maximumError:Float):Array<ToolProfilePoint> {
    if (!Math.isFinite(maximumError) || !(maximumError > 0)) throw "Tool contact cover needs a positive error";
    final maximumSweep = 2 * Math.acos(radius / (radius + maximumError));
    if (!(maximumSweep > 0)) throw "Tool contact cover error is below numerical resolution";
    final count = Math.ceil(Math.abs(sweep) / maximumSweep);
    if (count > 100000) throw "Tool contact cover needs too many facets";
    final step = sweep / count;
    final outerRadius = radius / Math.cos(step / 2);
    return [for (i in 0...count) {
      final angle = startAngle + (i + 0.5) * step;
      ToolProfilePoint(center.y + outerRadius * Math.cos(angle), center.z + outerRadius * Math.sin(angle));
    }];
  }
}
