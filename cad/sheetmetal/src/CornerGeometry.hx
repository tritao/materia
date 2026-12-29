package materia.cad.sheetmetal;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.material.sheetmetal.SheetDiagnosis;

/** One folded flange wall, supporting boundary edge, and plane for `CornerGeometry.of`. */
typedef FlangeSide = {
  outline:WallOutline,
  edge:WallEdge,
  plane:Plane
}

/** Exact supporting-edge offsets account for both flange thicknesses in their folded planes. */
class CornerGeometry {
  function new(public final first:Float, public final second:Float) {}

  /** Gap is the perpendicular stand-off from the mate's slab; overlap extends past its far face. */
  public static function of(first:FlangeSide,
      second:FlangeSide,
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
    var axis = first.plane.normal.cross(second.plane.normal);
    if (axis.length() < 1e-8) {
      throw SheetDiagnosis("sheet.corner-planes",
        "Corner flanges must have intersecting folded planes");
    }
    axis = axis.normalized();
    final fit:CornerFit = {axis: axis, thickness: thickness, gap: gap, overlap: overlap};
    return CornerGeometry(offset(first, second.plane, fit, join == OverlapFirst),
      offset(second, first.plane, fit, join == OverlapSecond));
  }

  static function offset(side:FlangeSide, mate:Plane, fit:CornerFit, extendsMate:Bool):Float {
    final segment = side.outline.segment(side.edge.loop, side.edge.segment);
    if (side.edge.loop != 0 || !segment.isLine()) {
      throw SheetDiagnosis("sheet.corner-boundary",
        "Corner closure requires a straight outer boundary",
        [side.outline.identity(side.edge.loop, side.edge.segment)]);
    }
    final length = segment.length();
    final tangent = side.plane.xDirection.scale((segment.end.x
      - segment.start.x) / length).add(side.plane.yDirection.scale((segment.end.y - segment.start.y) / length));
    if (tangent.cross(fit.axis).length() > 1e-8) {
      throw SheetDiagnosis("sheet.corner-boundary",
        "Corner boundary must run along the folded planes' intersection",
        [side.outline.identity(side.edge.loop, side.edge.segment)]);
    }
    final outward = tangent.cross(side.plane.normal);
    final projection = outward.dot(mate.normal);
    final sign = projection > 0 ? 1.0 : -1.0;
    final normal = mate.normal.scale(sign);
    final mateDepth = -fit.thickness * sign;
    final ownDepth = -fit.thickness * side.plane.normal.dot(normal);
    final target = extendsMate ? Math.max(0,
      mateDepth) + fit.overlap - Math.min(0, ownDepth) : Math.min(0, mateDepth) - fit.gap - Math.max(0,
      ownDepth);
    final midpoint = segment.point(0.5);
    final current = side.plane.toWorld(Vector(midpoint.x, midpoint.y, 0)).subtract(mate.origin).dot(normal);
    return (target - current) / Math.abs(projection);
  }
}

private typedef CornerFit = {
  axis:Vector,
  thickness:Float,
  gap:Float,
  overlap:Float
}
