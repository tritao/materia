package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Exact boundary edits retain authored identities and let outline validation reject crossings or lost holes. */
class WallOutlineEditor {
  /** Move one straight supporting edge, positive outward, and intersect its two neighbours analytically. */
  public static function offset(outline:WallOutline, edge:WallEdge, distance:Float):WallOutline {
    if (!Math.isFinite(distance)) throw SheetDiagnosis("sheet.flange-position", "Edge offset must be finite");
    final selected = outline.segment(edge.loop, edge.segment);
    if (!selected.isLine()) {
      throw SheetDiagnosis("sheet.flange-position",
        "Only a straight edge can be offset for a bend");
    }
    if (distance == 0) return outline;
    final loops = outline.loops();
    final loop = loops[edge.loop];
    if (loop.length < 2) {
      throw SheetDiagnosis("sheet.flange-position",
        "Offset edge needs two neighbouring boundaries");
    }
    final previous = (edge.segment + loop.length - 1) % loop.length;
    final next = (edge.segment + 1) % loop.length;
    final length = selected.length();
    final tx = (selected.end.x - selected.start.x) / length;
    final ty = (selected.end.y - selected.start.y) / length;
    final origin = Vec2(selected.start.x + distance * ty, selected.start.y - distance * tx);
    final start = crossing(loop[previous], origin, tx, ty, selected.start);
    final end = crossing(loop[next], origin, tx, ty, selected.end);
    if ((end.x - start.x) * tx + (end.y - start.y) * ty <= 1e-9) {
      throw SheetDiagnosis("sheet.flange-position",
        "Offset consumes or reverses the selected edge");
    }
    loop[previous] = replaceEnd(loop[previous], start);
    loop[next] = replaceStart(loop[next], end);
    loop[edge.segment] = Segment.line(start, end);
    return WallOutline(loops[0], loops.slice(1), outline.identities(), outline.origins());
  }
  static function crossing(neighbour:Segment, origin:Vec2, tx:Float, ty:Float, old:Vec2):Vec2 {
    if (neighbour.isLine()) {
      final dx = neighbour.end.x - neighbour.start.x;
      final dy = neighbour.end.y - neighbour.start.y;
      final determinant = tx * dy - ty * dx;
      if (Math.abs(determinant) <= 1e-12 * neighbour.length()) {
        throw SheetDiagnosis("sheet.flange-position",
          "Offset edge is parallel to its neighbour");
      }
      final px = neighbour.start.x - origin.x;
      final py = neighbour.start.y - origin.y;
      final along = (px * dy - py * dx) / determinant;
      return Vec2(origin.x + along * tx, origin.y + along * ty);
    }
    final center = neighbour.arcCenter();
    final projection = (center.x - origin.x) * tx + (center.y - origin.y) * ty;
    final nearest = Vec2(origin.x + projection * tx, origin.y + projection * ty);
    final separation = nearest.distanceTo(center);
    final square = neighbour.radius * neighbour.radius - separation * separation;
    if (square < -1e-10) {
      throw SheetDiagnosis("sheet.flange-position",
        "Offset line does not intersect its circular neighbour");
    }
    final delta = Math.sqrt(Math.max(0, square));
    final a = Vec2(nearest.x + delta * tx, nearest.y + delta * ty);
    final b = Vec2(nearest.x - delta * tx, nearest.y - delta * ty);
    if (a.distanceTo(b) < 1e-9) return a;
    final difference = a.distanceTo(old) - b.distanceTo(old);
    if (Math.abs(difference) < 1e-9) {
      throw SheetDiagnosis("sheet.flange-position",
        "Two circular intersections are equally close to the authored corner");
    }
    return difference < 0 ? a : b;
  }
  static function replaceStart(segment:Segment, point:Vec2):Segment {
    if (segment.isLine()) return Segment.line(point, segment.end);
    final center = segment.arcCenter();
    final start = Math.atan2(point.y - center.y, point.x - center.x);
    return Segment.arc(center,
      segment.radius,
      start,
      directed(segment.startAngle + segment.sweep - start, segment.sweep));
  }
  static function replaceEnd(segment:Segment, point:Vec2):Segment {
    if (segment.isLine()) return Segment.line(segment.start, point);
    final center = segment.arcCenter();
    final end = Math.atan2(point.y - center.y, point.x - center.x);
    return Segment.arc(center, segment.radius, segment.startAngle, directed(end - segment.startAngle, segment.sweep));
  }
  static function directed(delta:Float, previous:Float):Float {
    final sign = previous > 0 ? 1.0 : -1.0;
    var magnitude = (sign * delta) % (2 * Math.PI);
    if (magnitude < 0) magnitude += 2 * Math.PI;
    return sign * magnitude;
  }
}
