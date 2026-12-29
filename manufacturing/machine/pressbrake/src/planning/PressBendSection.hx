package materia.machine.pressbrake.planning;

import materia.cad.modeling.Location;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.Bend;
import materia.cad.sheetmetal.BendZone;
import materia.cad.sheetmetal.WallOutline;
import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;

/** Exact bend material projected through a bed interval when its axis is parallel to the press X axis. */
class PressBendSection {
  /** Null means the axis needs the general prism query; an empty array means no material in this interval. */
  public static function of(record:Bend,
      zone:BendZone, placement:Location, first:Float, last:Float):Null<Array<WallOutline>> {
    final frame = placement.compose(zone.frame);
    final axis = frame.direction(Vector(0, 1, 0));
    if (Math.abs(axis.y) > 1e-12 || Math.abs(axis.z) > 1e-12) return null;
    final start = placement.plane.toWorld(zone.point(0, 0));
    final a = (first - start.x) / axis.x;
    final b = (last - start.x) / axis.x;
    final low = Math.max(0, Math.min(a, b));
    final high = Math.min(zone.width, Math.max(a, b));
    if (high - low <= 1e-8) return [];
    final result:Array<WallOutline> = [];
    final query = PressSectionQuery();
    for (region in record.materialRegions(zone.allowance)) {
      final intervals = record.hasCuts() ? query.projection(region, low, high) : [0.0, zone.allowance];
      for (i in 0...(intervals.length / 2).toInt()) {
        result.push(cap(zone,
          placement,
          intervals[2 * i] / zone.allowance,
          intervals[2 * i + 1] / zone.allowance));
      }
    }
    return result;
  }
  static function cap(zone:BendZone, placement:Location, first:Float, last:Float):WallOutline {
    final inner = zone.angle >= 0 ? 0.0 : zone.thickness;
    final outer = zone.thickness - inner;
    var edges:Array<Segment> = [];
    final a = point(zone, placement, first, inner);
    final b = point(zone, placement, last, inner);
    final c = point(zone, placement, last, outer);
    final d = point(zone, placement, first, outer);
    if (zone.angle == 0) {
      edges = [Segment.line(a, b), Segment.line(b, c), Segment.line(c, d), Segment.line(d, a)];
    }
    else {
      final center3 = placement.plane.toWorld(zone.axis());
      final center = Vec2(center3.y, center3.z);
      final frame = placement.compose(zone.frame);
      final x = frame.direction(Vector(1, 0, 0));
      final z = frame.direction(Vector(0,
        0,
        1));
      final sweep = zone.angle * (x.y * z.z - x.z * z.y) * (last - first);
      if (zone.curvedInnerRadius() > 0) {
        edges.push(Segment.arc(center,
          zone.curvedInnerRadius(),
          Math.atan2(a.y - center.y, a.x - center.x),
          sweep));
      }
      edges.push(Segment.line(b, c));
      edges.push(Segment.arc(center,
        zone.curvedInnerRadius() + zone.thickness,
        Math.atan2(c.y - center.y, c.x - center.x),
        -sweep));
      edges.push(Segment.line(d, a));
    }
    var area = 0.0;
    for (edge in edges) area += edge.area();
    if (area < 0) {
      final reversed:Array<Segment> = [];
      for (i in 0...edges.length) {
        final edge = edges[edges.length - 1 - i];
        reversed.push(edge.isLine() ? Segment.line(edge.end, edge.start) : Segment.arc(edge.arcCenter(),
          edge.radius,
          edge.startAngle + edge.sweep,
          -edge.sweep));
      }
      edges = reversed;
    }
    return WallOutline(edges);
  }
  static function point(zone:BendZone, placement:Location, fraction:Float, depth:Float):Vec2 {
    final p = placement.plane.toWorld(zone.point(fraction, 0, depth));
    return Vec2(p.y, p.z);
  }
}
