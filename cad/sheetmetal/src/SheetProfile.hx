package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.cad.ir.PartFeatureSemantics;
import materia.cad.ir.PartFeatureSemantics.ResolvedSketchPrimitive2D;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.features.ProfileFeature;
import materia.cad.sketch.ProfileCurve;
import materia.cad.sketch.ProfileRegion;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;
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
  /** Convert a single-source `ResolvedSketchPrimitive2D` (plus optional cutouts) into a `WallOutline`. */
  public static function fromPrimitive(outer:ResolvedSketchPrimitive2D,
      cutouts:ReadonlyArray<ResolvedSketchPrimitive2D>, source:Plane, target:Plane):WallOutline {
    if (Math.abs(source.normal.dot(target.normal)) < 1 - 1e-9) {
      throw SheetDiagnosis("sheet.cut-plane",
        "Sketch and wall planes must be parallel");
    }
    final outerLoop = primitiveLoop(outer, source, target, false, "sketch");
    final holeLoops = [
      for (i in 0...cutouts.length) primitiveLoop(cutouts[i], source, target, true, 'cutout$i')
    ];
    final identities = [outerLoop.identities];
    for (h in holeLoops) identities.push(h.identities);
    return WallOutline(outerLoop.segments, [for (h in holeLoops) h.segments], identities);
  }

  /** Convert a `ProfileFeature` region into a `WallOutline` in `target` plane coordinates. */
  public static function fromProfileFeature(profile:ProfileFeature, target:Plane):WallOutline {
    final geom = profile.geometry();
    final regions = geom.regions();
    if (regions.length != 1) {
      throw SheetDiagnosis("sheet.base-region-count",
        "A sheet profile requires one connected region, got " + regions.length);
    }
    return region(regions[0], profile.plane, target);
  }

  static function primitiveLoop(prim:ResolvedSketchPrimitive2D, source:Plane, target:Plane, clockwise:Bool,
      idPrefix:String):{
        segments:Array<Segment>,
        identities:Array<String>
      } {
    final orientation = source.normal.dot(target.normal) > 0 ? 1 : -1;
    var segments:Array<Segment> = [];
    final identities:Array<String> = [];

    function pushPoly(pts:Array<{x:Float, y:Float}>, ids:Array<String>):Void {
      for (i in 0...pts.length) {
        final a = point(Vector(pts[i].x, pts[i].y), source, target);
        final b = point(Vector(pts[(i + 1) % pts.length].x, pts[(i + 1) % pts.length].y), source, target);
        segments.push(Segment.line(a, b));
        identities.push(i < ids.length ? ids[i] : '$idPrefix:e$i');
      }
    }

    switch prim {
      case PrimRect(_, _, _, _, _):
        final pts = PartFeatureSemantics.tessellateSketchPrimitive2D(prim);
        final ids = idPrefix == "sketch"
          ? PartFeatureSemantics.primitiveEdgeIds(prim)
          : ['$idPrefix:bottom', '$idPrefix:right', '$idPrefix:top', '$idPrefix:left'];
        pushPoly(pts, ids);
      case PrimPolygon(_):
        final pts = PartFeatureSemantics.tessellateSketchPrimitive2D(prim);
        final ids = [for (k in 0...pts.length) '$idPrefix:e$k'];
        pushPoly(pts, ids);
      case PrimCircle(cx, cy, r):
        final c = point(Vector(cx, cy), source, target);
        segments.push(Segment.arc(c, r, 0.0, Math.PI * orientation));
        segments.push(Segment.arc(c, r, Math.PI * orientation, Math.PI * orientation));
        identities.push('$idPrefix:a');
        identities.push('$idPrefix:b');
      case PrimSlot(slot):
        if (slot.isCircle || (slot.overallLength - slot.width) <= 1e-9) {
          final c = point(Vector(slot.cx, slot.cy), source, target);
          final r = slot.width * 0.5;
          segments.push(Segment.arc(c, r, 0.0, Math.PI * orientation));
          segments.push(Segment.arc(c, r, Math.PI * orientation, Math.PI * orientation));
          identities.push('$idPrefix:a');
          identities.push('$idPrefix:b');
        } else {
          final r = slot.width * 0.5;
          final cOff = (slot.overallLength - slot.width) * 0.5;
          final cosA = Math.cos(slot.angleRad);
          final sinA = Math.sin(slot.angleRad);
          function localToTarget(lx:Float, ly:Float):Vec2 {
            final sx = slot.cx + lx * cosA - ly * sinA;
            final sy = slot.cy + lx * sinA + ly * cosA;
            return point(Vector(sx, sy), source, target);
          }
          final p0 = localToTarget(-cOff, -r);
          final p1 = localToTarget(cOff, -r);
          final p2 = localToTarget(cOff, r);
          final p3 = localToTarget(-cOff, r);
          final cR = localToTarget(cOff, 0.0);
          final cL = localToTarget(-cOff, 0.0);
          segments.push(Segment.line(p0, p1));
          identities.push('$idPrefix:bottom');
          segments.push(Segment.arc(cR, r, Math.atan2(p1.y - cR.y, p1.x - cR.x), Math.PI * orientation));
          identities.push('$idPrefix:right');
          segments.push(Segment.line(p2, p3));
          identities.push('$idPrefix:top');
          segments.push(Segment.arc(cL, r, Math.atan2(p3.y - cL.y, p3.x - cL.x), Math.PI * orientation));
          identities.push('$idPrefix:left');
        }
      case PrimRoundedRect(cx, cy, w, h, r, angleRad):
        final hx = w * 0.5;
        final hy = h * 0.5;
        final cosA = Math.cos(angleRad);
        final sinA = Math.sin(angleRad);
        function localToTarget(lx:Float, ly:Float):Vec2 {
          final sx = cx + lx * cosA - ly * sinA;
          final sy = cy + lx * sinA + ly * cosA;
          return point(Vector(sx, sy), source, target);
        }
        final b0 = localToTarget(-hx + r, -hy);
        final b1 = localToTarget(hx - r, -hy);
        final r0 = localToTarget(hx, -hy + r);
        final r1 = localToTarget(hx, hy - r);
        final t0 = localToTarget(hx - r, hy);
        final t1 = localToTarget(-hx + r, hy);
        final l0 = localToTarget(-hx, hy - r);
        final l1 = localToTarget(-hx, -hy + r);
        final cBR = localToTarget(hx - r, -hy + r);
        final cTR = localToTarget(hx - r, hy - r);
        final cTL = localToTarget(-hx + r, hy - r);
        final cBL = localToTarget(-hx + r, -hy + r);
        final qSweep = (Math.PI * 0.5) * orientation;
        segments.push(Segment.line(b0, b1));
        identities.push('$idPrefix:bottom');
        segments.push(Segment.arc(cBR, r, Math.atan2(b1.y - cBR.y, b1.x - cBR.x), qSweep));
        identities.push('$idPrefix:corner-br');
        segments.push(Segment.line(r0, r1));
        identities.push('$idPrefix:right');
        segments.push(Segment.arc(cTR, r, Math.atan2(r1.y - cTR.y, r1.x - cTR.x), qSweep));
        identities.push('$idPrefix:corner-tr');
        segments.push(Segment.line(t0, t1));
        identities.push('$idPrefix:top');
        segments.push(Segment.arc(cTL, r, Math.atan2(t1.y - cTL.y, t1.x - cTL.x), qSweep));
        identities.push('$idPrefix:corner-tl');
        segments.push(Segment.line(l0, l1));
        identities.push('$idPrefix:left');
        segments.push(Segment.arc(cBL, r, Math.atan2(l1.y - cBL.y, l1.x - cBL.x), qSweep));
        identities.push('$idPrefix:corner-bl');
      case PrimEllipse(_):
        final pts = PartFeatureSemantics.tessellateSketchPrimitive2D(prim, 64);
        final ids = [for (k in 0...pts.length) '$idPrefix:e$k'];
        pushPoly(pts, ids);
    }

    var area = 0.0;
    for (seg in segments) area += seg.area();
    if ((area < 0.0) != clockwise) {
      final reversed:Array<Segment> = [];
      var idx = segments.length;
      while (idx > 0) {
        final seg = segments[--idx];
        reversed.push(seg.isLine() ? Segment.line(seg.end, seg.start) : Segment.arc(seg.arcCenter(), seg.radius,
          seg.startAngle + seg.sweep, -seg.sweep));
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
