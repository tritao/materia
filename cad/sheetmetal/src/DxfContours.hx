package materia.cad.sheetmetal;

import materia.drawing.dxf.DxfReader.DxfCurve;
import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;

typedef DxfContour = {id:String, layer:String, operation:String, segments:Array<Segment>, area:Float};
struct DxfGap {
  public final layer:String;
  public final position:Vec2;
  public final nearest:Vec2;
  public final distance:Float;
  public final reason:String;
}
typedef DxfPart = {outer:DxfContour, holes:Array<DxfContour>, outline:WallOutline};
typedef DxfContourResult = {contours:Array<DxfContour>, parts:Array<DxfPart>, gaps:Array<DxfGap>};

/** Exact line/arc assembly; accepted endpoint gaps become explicit short bridges rather than altered arcs. */
class DxfContours {
  static function reverse(segment:Segment):Segment return segment.isLine() ? Segment.line(segment.end,
    segment.start) : Segment.arc(segment.arcCenter(),
    segment.radius,
    segment.startAngle + segment.sweep,
    -segment.sweep);
  static function oriented(loop:Array<Segment>, ccw:Bool):Array<Segment> {
    var area = 0.0;
    for (s in loop) area += s.area();
    if ((area > 0) == ccw) return loop.copy();
    final result = loop.copy();
    result.reverse();
    return [for (s in result) reverse(s)];
  }
  static function bridge(loop:Array<Segment>, next:Segment):Void {
    final end = loop[loop.length - 1].end;
    if (end.distanceTo(next.start) > 1e-8) loop.push(Segment.line(end, next.start));
    loop.push(next);
  }
  public static function assemble(curves:Array<DxfCurve>,
      gapTolerance:Float = 0.05, ?operations:Map<String, String>):DxfContourResult {
    if (!Math.isFinite(gapTolerance) || gapTolerance < 1e-8) throw "DXF gap tolerance must be at least 1e-8 mm";
    final out:DxfContourResult = {contours: [], parts: [], gaps: []};
    final layers:Array<String> = [];
    for (curve in curves) {
      if (!layers.contains(curve.layer)) layers.push(curve.layer);
    }
    for (layer in layers) {
      final unused = [for (c in curves) if (c.layer == layer) c.segment];
      while (unused.length > 0) {
        final first = unused.shift();
        if (first == null) break;
        var loop:Array<Segment> = [first];
        var failed = false;
        // Extend at both ends so input ordering and line direction do not determine whether a chain closes.
        for (_ in 0...2) {
          while (loop[loop.length - 1].end.distanceTo(loop[0].start) > gapTolerance) {
            final end = loop[loop.length - 1].end;
            final candidates:Array<{index:Int, back:Bool}> = [];
            for (i in 0...unused.length) {
              if (end.distanceTo(unused[i].start) <= gapTolerance) candidates.push({index: i, back: false});
              if (end.distanceTo(unused[i].end) <= gapTolerance) candidates.push({index: i, back: true});
            }
            if (candidates.length != 1) {
              if (candidates.length > 1) {
                out.gaps.push(DxfGap(layer:,
                  position: end,
                  nearest: end,
                  distance: 0,
                  reason: "ambiguous endpoint branch"));
                failed = true;
              }
              break;
            }
            final choice = candidates[0];
            final next = unused.splice(choice.index, 1)[0];
            bridge(loop, choice.back ? reverse(next) : next);
          }
          if (loop[loop.length - 1].end.distanceTo(loop[0].start) <= gapTolerance || failed) break;
          loop.reverse();
          loop = [for (s in loop) reverse(s)];
        }
        final end = loop[loop.length - 1].end;
        final start = loop[0].start;
        final distance = end.distanceTo(start);
        if (distance > gapTolerance || failed) {
          if (!failed) {
            var nearest = start;
            var closest = distance;
            for (s in unused) {
              for (p in [s.start, s.end]) {
                if (end.distanceTo(p) < closest) {
                  nearest = p;
                  closest = end.distanceTo(p);
                }
              }
            }
            out.gaps.push(DxfGap(layer:, position: end, nearest:, distance: closest,
              reason: "open contour"));
          }
          continue;
        }
        if (distance > 1e-8) loop.push(Segment.line(end, start));
        var area = 0.0;
        for (s in loop) area += s.area();
        if (Math.abs(area) <= 1e-12) throw 'DXF zero-area contour on layer "$layer"';
        // A single closed contour must also be simple.
        final normalized = oriented(loop, true);
        WallOutline(normalized);
        out.contours.push({
          id: 'contour-${out.contours.length+1}',
          layer: layer,
          operation: operations != null && operations.exists(layer) ? operations.get(layer) : layer,
          segments: normalized,
          area: Math.abs(area)
        });
      }
    }
    // Crossings between loops cannot define an unambiguous material hierarchy.
    for (i in 0...out.contours.length) {
      for (j in i + 1...out.contours.length) {
        final a = out.contours[i];
        final b = out.contours[j];
        if (a.operation != b.operation) continue;
        for (s in a.segments) {
          for (t in b.segments) {
            if (OutlineGeometry.intersections(s,
              t).length > 0) {
              throw 'DXF contours ${a.id} and ${b.id} touch or intersect';
            }
          }
        }
      }
    }
    final parents:Array<Int> = [];
    final depths:Array<Int> = [];
    for (i in 0...out.contours.length) {
      final child = out.contours[i];
      var parent = -1;
      for (j in 0...out.contours.length) {
        if (i != j) {
          final candidate = out.contours[j];
          if (candidate.operation == child.operation && candidate.area > child.area
            && OutlineGeometry.contains(candidate.segments,
            child.segments[0].start) && (parent < 0 || candidate.area < out.contours[parent].area)) {
            parent = j;
          }
        }
      }
      parents.push(parent);
    }
    for (i in 0...out.contours.length) {
      var depth = 0;
      var p = parents[i];
      while (p >= 0) {
        depth++;
        p = parents[p];
      }
      depths.push(depth);
    }
    for (i in 0...out.contours.length) {
      if (depths[i] % 2 == 0) {
        final outer = out.contours[i];
        final holes = [for (j in 0...out.contours.length) if (parents[j] == i) out.contours[j]];
        final outline = WallOutline(outer.segments, [for (hole in holes) oriented(hole.segments, false)]);
        out.parts.push({outer: outer, holes: holes, outline: outline});
      }
    }
    return out;
  }
}
