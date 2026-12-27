package cadkit.sheetmetal;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import materialkit.sheetmetal.SheetDiagnosis;

/** Exact supporting-edge offsets account for both flange thicknesses in their folded planes. */
class CornerGeometry {
  function new(public final first:Float, public final second:Float) {}

  /** Gap is the perpendicular stand-off from the mate's slab; overlap extends past its far face. */
  public static function of(firstOutline:WallOutline,
      firstEdge:WallEdge,
      firstPlane:Plane,
      secondOutline:WallOutline,
      secondEdge:WallEdge,
      secondPlane:Plane,
      thickness:Float,
      join:CornerJoin,
      gap:Float,
      overlap:Float = 0):CornerGeometry {
    if (!Math.isFinite(thickness) || thickness <= 0) {
      throw SheetDiagnosis("sheet.invalid-thickness",
        "Corner closure requires positive finite stock thickness");
    }
    if (!Math.isFinite(gap) || gap < 0 || !Math.isFinite(overlap)
      || overlap < 0 || (join == Gap && overlap != 0)
      || (join != Gap && overlap == 0)) {
      throw SheetDiagnosis("sheet.invalid-corner-dimension",
        "Corner gap must be nonnegative; an overlap join requires positive overlap");
    }
    var axis = firstPlane.normal.cross(secondPlane.normal);
    if (axis.length() < 1e-8) {
      throw SheetDiagnosis("sheet.corner-planes",
        "Corner flanges must have intersecting folded planes");
    }
    axis = axis.normalized();
    return CornerGeometry(offset(firstOutline, firstEdge, firstPlane, secondPlane, axis, thickness, gap,
      join == OverlapFirst, overlap),
      offset(secondOutline, secondEdge, secondPlane, firstPlane, axis, thickness, gap, join == OverlapSecond, overlap));
  }
  static function offset(outline:WallOutline,
      edge:WallEdge,
      plane:Plane,
      mate:Plane,
      axis:Vector,
      thickness:Float,
      gap:Float,
      extendsMate:Bool,
      overlap:Float):Float {
    final segment = outline.segment(edge.loop, edge.segment);
    if (edge.loop != 0 || !segment.isLine()) {
      throw SheetDiagnosis("sheet.corner-boundary",
        "Corner closure requires a straight outer boundary",
        [outline.identity(edge.loop, edge.segment)]);
    }
    final length = segment.length();
    final tangent = plane.xDirection.scale((segment.end.x
      - segment.start.x) / length).add(plane.yDirection.scale((segment.end.y - segment.start.y) / length));
    if (tangent.cross(axis).length() > 1e-8) {
      throw SheetDiagnosis("sheet.corner-boundary",
        "Corner boundary must run along the folded planes' intersection",
        [outline.identity(edge.loop, edge.segment)]);
    }
    final outward = tangent.cross(plane.normal);
    final projection = outward.dot(mate.normal);
    final sign = projection > 0 ? 1.0 : -1.0;
    final normal = mate.normal.scale(sign);
    final mateDepth = -thickness * sign;
    final ownDepth = -thickness * plane.normal.dot(normal);
    final target = extendsMate ? Math.max(0,
      mateDepth) + overlap - Math.min(0, ownDepth) : Math.min(0, mateDepth) - gap - Math.max(0,
      ownDepth);
    final midpoint = segment.point(0.5);
    final current = plane.toWorld(Vector(midpoint.x, midpoint.y, 0)).subtract(mate.origin).dot(normal);
    return (target - current) / Math.abs(projection);
  }
}
