package cadkit.sheetmetal;

import drawingkit.dxf.Segment;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.sketch.ProfileCurve;
import cadkit.sketch.ProfileRegion;
import materialkit.sheetmetal.SheetDiagnosis;
import spatialkit.Vec2;
import std.collections.ReadonlyArray;

/** One solved sketch region mapped exactly into a parallel sheet-wall frame, preserving authored curve identities. */
class SheetProfile {
  public static function region(region:ProfileRegion, source:Plane, target:Plane):WallOutline {
    if (Math.abs(source.normal.dot(target.normal)) < 1 - 1e-9) {
      throw SheetDiagnosis("sheet.cut-plane",
        "Sketch and wall planes must be parallel");
    }
    final outer = loop(region.outer(), source, target, false);
    final holes = [for (curves in region.holes()) loop(curves, source, target, true)];
    final identities = [outer.identities];
    for (hole in holes) identities.push(hole.identities);
    return WallOutline(outer.segments, [for (hole in holes) hole.segments], identities);
  }
  /** Rigid mapping of an authored developed region, with identities independent of contour order. */
  public static function transform(outline:WallOutline, source:Plane, target:Plane):WallOutline {
    if (Math.abs(source.normal.dot(target.normal)) < 1 - 1e-9) {
      throw SheetDiagnosis("sheet.cut-plane",
        "Developed region planes must be parallel");
    }
    final orientation = source.normal.dot(target.normal) > 0 ? 1 : -1;
    final mapped:Array<Array<Segment>> = [];
    final identities = outline.identities();
    final origins = outline.origins();
    for (loop in outline.loops()) {
      var segments:Array<Segment> = [];
      for (segment in loop) {
        final start = point(Vector(segment.start.x, segment.start.y), source, target);
        final end = point(Vector(segment.end.x, segment.end.y), source, target);
        if (segment.isLine()) {
          segments.push(Segment.line(start, end));
        }
        else {
          final c = segment.arcCenter();
          final center = point(Vector(c.x, c.y), source, target);
          segments.push(Segment.arc(center,
            segment.radius,
            Math.atan2(start.y - center.y, start.x - center.x),
            segment.sweep * orientation));
        }
      }
      if (orientation < 0) {
        final reversed:Array<Segment> = [];
        var index = segments.length;
        while (index > 0) {
          final segment = segments[--index];
          reversed.push(segment.isLine() ? Segment.line(segment.end, segment.start) : Segment.arc(segment.arcCenter(),
            segment.radius,
            segment.startAngle + segment.sweep,
            -segment.sweep));
        }
        segments = reversed;
        identities[mapped.length].reverse();
        origins[mapped.length].reverse();
      }
      mapped.push(segments);
    }
    return WallOutline(mapped[0], mapped.slice(1), identities, origins);
  }
  static function loop(curves:ReadonlyArray<ProfileCurve>, source:Plane, target:Plane, clockwise:Bool):{
    segments:Array<Segment>,
    identities:Array<String>
  } {
    var segments:Array<Segment> = [];
    final identities:Array<String> = [];
    var area = 0.0;
    final orientation = source.normal.dot(target.normal) > 0 ? 1 : -1;
    for (curve in curves) {
      final start = point(curve.start, source, target);
      final end = point(curve.end, source, target);
      var segment:Segment;
      if (curve.center == null) {
        segment = Segment.line(start, end);
      }
      else {
        final center = point(curve.arcCenter(), source, target);
        segment = Segment.arc(center,
          curve.radius,
          Math.atan2(start.y - center.y, start.x - center.x),
          curve.sweep * orientation);
      }
      segments.push(segment);
      identities.push("sketch:" + curve.entityId);
      area += segment.area();
    }
    if ((area < 0) != clockwise) {
      final reversed:Array<Segment> = [];
      var index = segments.length;
      while (index > 0) {
        final segment = segments[--index];
        reversed.push(segment.isLine() ? Segment.line(segment.end, segment.start) : Segment.arc(segment.arcCenter(),
          segment.radius,
          segment.startAngle + segment.sweep,
          -segment.sweep));
      }
      identities.reverse();
      segments = reversed;
    }
    return {segments: segments, identities: identities};
  }
  static function point(local:Vector, source:Plane, target:Plane):Vec2 {
    final transformed = target.toLocal(source.toWorld(local));
    return Vec2(transformed.x, transformed.y);
  }
}
