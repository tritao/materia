package materia.machine.pressbrake;

import materia.cad.sheetmetal.WallOutline;
import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;

/** Authored punch contact dimensions and its upper section, in millimetres and radians.
 * The upper section begins above the rounded tip's tangent points; the contact nose is derived
 * from the radius and included angle. A gooseneck's concavity belongs to this section.
 */
class PunchProfile {
  final contactEdge:Int;

  public function new(public final id:String,
      public final kind:PunchKind,
      public final tipRadius:Float,
      public final includedAngle:Float,
      public final height:Float,
      public final upperSection:ToolProfilePolygon) {
    if (id == null || id == "") throw "Punch profile needs an identity";
    if (kind == null || upperSection == null) throw 'Punch profile "$id" needs a kind and an upper section';
    if (!Math.isFinite(tipRadius) || !(tipRadius > 0)) throw 'Punch profile "$id" needs a positive tip radius';
    if (!Math.isFinite(includedAngle) || !(includedAngle > 0
      && includedAngle < Math.PI)) {
      throw 'Punch profile "$id" needs an included angle between zero and pi';
    }
    if (!Math.isFinite(height) || !(height > tipRadius)) throw 'Punch profile "$id" needs a height above its tip';
    final th = tipRadius * (1 - Math.sin(includedAngle / 2));
    final tw = tipRadius * Math.cos(includedAngle / 2);
    var maximum = 0.0;
    var minimum = height;
    for (point in upperSection.points()) {
      if (point.z < th - 1e-9
        || point.z > height + 1e-9) {
        throw 'Punch profile "$id" upper section exceeds its contact or height datum';
      }
      maximum = Math.max(maximum, point.z);
      minimum = Math.min(minimum, point.z);
    }
    if (Math.abs(maximum - height) > 1e-9 || Math.abs(minimum - th)
      > 1e-9) {
      throw 'Punch profile "$id" upper section must reach the tangent and mounting datums';
    }
    final points = upperSection.points();
    var edge = -1;
    for (i in 0...points.length) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      if (Math.abs(a.z - th) <= 1e-9 && Math.abs(b.z - th) <= 1e-9
        && Math.abs(a.y + tw) <= 1e-9 && Math.abs(b.y - tw) <= 1e-9) {
        edge = i;
      }
    }
    if (edge < 0) throw 'Punch profile "$id" needs a chord between its two contact tangents';
    contactEdge = edge;
    final before = points[(edge + points.length - 1) % points.length];
    final after = points[(edge + 2) % points.length];
    final slope = Math.tan(includedAngle / 2);
    if (!(before.z > th) || !(after.z > th) || Math.abs(before.y + tw + slope
      * (before.z - th)) > 1e-8 || Math.abs(after.y - tw - slope * (after.z - th))
      > 1e-8) {
      throw 'Punch profile "$id" sides must meet its rounded tip tangentially';
    }
  }

  /** Tangent-line cover of the contact arc. Its outward error is at most `maximumError` mm. */
  public function collisionSection(maximumError:Float):ToolProfilePolygon {
    if (!Math.isFinite(maximumError)
      || !(maximumError > 0)) {
      throw 'Punch profile "$id" needs a positive collision section error';
    }
    final arc = contactArc();
    final result:Array<ToolProfilePoint> = [];
    final points = upperSection.points();
    for (i in 0...points.length) {
      result.push(points[i]);
      if (i == contactEdge) {
        for (point in arc.tangentVertices(maximumError)) result.push(point);
      }
    }
    return ToolProfilePolygon(result);
  }
  /** Exact contact section for refining prism overlap at the rounded nose. */
  public function contactSection():WallOutline {
    final points = upperSection.points();
    final edges:Array<Segment> = [];
    for (i in 0...points.length) {
      final next = points[(i + 1) % points.length];
      edges.push(i == contactEdge ? contactArc().segment() : Segment.line(Vec2(points[i].y, points[i].z),
        Vec2(next.y, next.z)));
    }
    return WallOutline(edges);
  }
  function contactArc():ToolProfileArc return ToolProfileArc(ToolProfilePoint(0, tipRadius),
    tipRadius,
    -Math.PI + includedAngle / 2,
    Math.PI - includedAngle);

  /** Tip at z=0; the circle centre is one radius above it. */
  public function tangentHeight():Float return tipRadius * (1 - Math.sin(includedAngle / 2));

  /** The positive-Y contact tangent; the opposite tangent is its reflection. */
  public function tangentWidth():Float return tipRadius * Math.cos(includedAngle / 2);
}
