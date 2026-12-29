package materia.project.drawing;

import materia.project.drawing.DrawingProjection.DrawingLine;
import materia.project.drawing.DrawingVectors.Point2;
import materia.project.drawing.DrawingVectors.Point3;
import materia.project.drawing.DrawingVectors.SectionPlane;
import materia.project.drawing.DrawingVectors.Segment3;

/** A mesh triangle in view space. */
internal class ProjectedTriangle {
  public final x0:Float;
  public final y0:Float;
  public final d0:Float;
  public final x1:Float;
  public final y1:Float;
  public final d1:Float;
  public final x2:Float;
  public final y2:Float;
  public final d2:Float;
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public final centreX:Float;
  public final centreY:Float;

  public function new(a:Point2, b:Point2, c:Point2) {
    x0 = a.x;
    y0 = a.y;
    d0 = a.depth;
    x1 = b.x;
    y1 = b.y;
    d1 = b.depth;
    x2 = c.x;
    y2 = c.y;
    d2 = c.depth;
    minX = Math.min(x0, Math.min(x1, x2));
    maxX = Math.max(x0, Math.max(x1, x2));
    minY = Math.min(y0, Math.min(y1, y2));
    maxY = Math.max(y0, Math.max(y1, y2));
    centreX = (x0 + x1 + x2) / 3;
    centreY = (y0 + y1 + y2) / 3;
  }

  public function depthAt(x:Float, y:Float):Null<Float> {
    final denominator = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2);
    if (Math.abs(denominator) < 1e-14) return null;
    final a = ((y1 - y2) * (x - x2) + (x2 - x1) * (y - y2)) / denominator;
    final b = ((y2 - y0) * (x - x2) + (x0 - x2) * (y - y2)) / denominator;
    final c = 1 - a - b;
    if (a < -1e-8 || b < -1e-8 || c < -1e-8) return null;
    return a * d0 + b * d1 + c * d2;
  }
}

/** A bounding-box tree over the view-space triangles that can hide an edge. */
internal class DrawingOcclusionNode {
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public final triangles:Null<Array<ProjectedTriangle>>;
  public final left:Null<DrawingOcclusionNode>;
  public final right:Null<DrawingOcclusionNode>;

  public function new(values:Array<ProjectedTriangle>) {
    var loX = Math.POSITIVE_INFINITY;
    var hiX = Math.NEGATIVE_INFINITY;
    var loY = Math.POSITIVE_INFINITY;
    var hiY = Math.NEGATIVE_INFINITY;
    for (triangle in values) {
      loX = Math.min(loX, triangle.minX);
      hiX = Math.max(hiX, triangle.maxX);
      loY = Math.min(loY, triangle.minY);
      hiY = Math.max(hiY, triangle.maxY);
    }
    minX = loX;
    maxX = hiX;
    minY = loY;
    maxY = hiY;
    if (values.length <= 8) {
      triangles = values;
      left = null;
      right = null;
    } else {
      triangles = null;
      final splitX = hiX - loX >= hiY - loY;
      values.sort((a, b) -> {
        final first = splitX ? a.centreX : a.centreY, second = splitX ? b.centreX : b.centreY;
        return if (first < second) -1 else if (first > second) 1 else 0;
      });
      final middle = (values.length / 2).toInt();
      left = DrawingOcclusionNode(values.slice(0, middle));
      right = DrawingOcclusionNode(values.slice(middle));
    }
  }

  public function collectCandidates(minX:Float,
      maxX:Float, minY:Float, maxY:Float, output:Array<ProjectedTriangle>):Void {
    if (maxX < this.minX || minX > this.maxX || maxY < this.minY || minY > this.maxY) return;
    final leaf = triangles;
    if (leaf != null) {
      for (triangle in leaf) {
        if (!(maxX < triangle.minX
          || minX > triangle.maxX || maxY < triangle.minY || minY > triangle.maxY)) {
          output.push(triangle);
        }
      }
      return;
    }
    final first = left;
    final second = right;
    first?.collectCandidates(minX, maxX, minY, maxY, output);
    second?.collectCandidates(minX, maxX, minY, maxY, output);
  }
}

/** What every projected edge of one view shares. */
internal typedef ProjectionContext = {
  project:(Point3) -> Point2,
  section:Null<SectionPlane>,
  occlusion:Null<DrawingOcclusionNode>,
  showHidden:Bool,
  epsilon:Float,
  unitScale:Float
}

/** Splits projected edges into visible and hidden ranges against the part's own triangles. */
internal class DrawingHiddenLines {
  public static function appendClassifiedEdge(output:Array<DrawingLine>,
      segment:Segment3,
      ctx:ProjectionContext,
      visibleStyle:String,
      faceName:Null<String>):Void {
    final occlusion = ctx.occlusion;
    final showHidden = ctx.showHidden;
    final epsilon = ctx.epsilon;
    final a = ctx.project(segment.a);
    final b = ctx.project(segment.b);
    final hidden:Array<{start:Float, end:Float}> = [];
    if (occlusion != null) {
      final candidates:Array<ProjectedTriangle> = [];
      occlusion.collectCandidates(Math.min(a.x, b.x),
        Math.max(a.x, b.x),
        Math.min(a.y, b.y),
        Math.max(a.y, b.y),
        candidates);
      for (triangle in candidates) {
        final overlap = segmentTriangleInterval(a, b, triangle);
        if (overlap == null) continue;
        final interval = overlap;
        final first = pointAlong(a, b, interval.start);
        final last = pointAlong(a, b, interval.end);
        final firstTriangleDepth = triangle.depthAt(first.x, first.y);
        final lastTriangleDepth = triangle.depthAt(last.x,
          last.y);
        if (firstTriangleDepth == null || lastTriangleDepth == null) continue;
        final firstDifference = firstTriangleDepth - first.depth - epsilon;
        final lastDifference = lastTriangleDepth - last.depth - epsilon;
        if (firstDifference > 0 && lastDifference > 0) hidden.push(interval);
        else if (firstDifference > 0) {
          final crossing = interval.start
            + (interval.end - interval.start) * firstDifference / (firstDifference - lastDifference);
          hidden.push({start: interval.start, end: crossing});
        } else if (lastDifference > 0) {
          final crossing = interval.start
            + (interval.end - interval.start) * firstDifference / (firstDifference - lastDifference);
          hidden.push({start: crossing, end: interval.end});
        }
      }
    }
    hidden.sort((left, right) -> std.Comparison.compare(left.start, right.start));
    var cursor = 0.0;
    var activeStart:Null<Float> = null;
    var activeEnd = 0.0;
    for (interval in hidden) {
      if (interval.end <= cursor + 1e-12) continue;
      if (activeStart == null) {
        activeStart = interval.start;
        activeEnd = interval.end;
      } else if (interval.start <= activeEnd + 1e-12) {
        activeEnd = Math.max(activeEnd, interval.end);
      }
      else {
        final spanStart:Float = activeStart;
        appendEdgeRange(output, a, b, cursor, spanStart, visibleStyle, faceName);
        if (showHidden) appendEdgeRange(output, a, b, spanStart, activeEnd, "hidden", faceName);
        cursor = activeEnd;
        activeStart = interval.start;
        activeEnd = interval.end;
      }
    }
    final finalActiveStart = activeStart;
    if (finalActiveStart != null) {
      appendEdgeRange(output, a, b, cursor, finalActiveStart, visibleStyle, faceName);
      if (showHidden) appendEdgeRange(output, a, b, finalActiveStart, activeEnd, "hidden", faceName);
      cursor = activeEnd;
    }
    appendEdgeRange(output, a, b, cursor, 1.0, visibleStyle, faceName);
  }

  static function segmentTriangleInterval(a:Point2,
      b:Point2, triangle:ProjectedTriangle):Null<{start:Float, end:Float}> {
    final area = (triangle.x1
      - triangle.x0) * (triangle.y2 - triangle.y0) - (triangle.y1 - triangle.y0) * (triangle.x2 - triangle.x0);
    if (Math.abs(area) < 1e-14) return null;
    var orientation = area > 0 ? 1.0 : -1.0, lower = 0.0, upper = 1.0;
    for (edge in [
      {x0: triangle.x0, y0: triangle.y0, x1: triangle.x1, y1: triangle.y1},
      {x0: triangle.x1, y0: triangle.y1, x1: triangle.x2, y1: triangle.y2},
      {x0: triangle.x2, y0: triangle.y2, x1: triangle.x0, y1: triangle.y0}
    ]) {
      final dx = edge.x1 - edge.x0, dy = edge.y1 - edge.y0;
      final first = orientation * (dx * (a.y - edge.y0) - dy * (a.x - edge.x0));
      final last = orientation * (dx * (b.y - edge.y0) - dy * (b.x - edge.x0));
      if (first < -1e-10 && last < -1e-10) return null;
      if (first < -1e-10) lower = Math.max(lower, first / (first - last));
      else if (last < -1e-10) upper = Math.min(upper, first / (first - last));
      if (lower > upper) return null;
    }
    return upper - lower <= 1e-12 ? null : {start: lower, end: upper};
  }

  static function pointAlong(a:Point2, b:Point2, amount:Float):Point2 return {
    x: a.x + (b.x - a.x) * amount,
    y: a.y + (b.y - a.y) * amount,
    depth: a.depth + (b.depth - a.depth) * amount
  };

  static function appendEdgeRange(output:Array<DrawingLine>,
      a:Point2,
      b:Point2,
      start:Float,
      end:Float,
      style:String,
      faceName:Null<String>):Void {
    if (end - start <= 1e-12) return;
    appendProjectedLine(output, pointAlong(a, b, start), pointAlong(a, b, end), style, faceName);
  }

  public static function appendProjectedLine(output:Array<DrawingLine>,
      a:Point2,
      b:Point2,
      style:String,
      faceName:Null<String>):Void {
    if (Math.abs(a.x - b.x) + Math.abs(a.y - b.y) < 1e-9) return;
    if (faceName != null) output.push({x1: a.x, y1: a.y, x2: b.x, y2: b.y, style: style, faceName: faceName});
    else output.push({x1: a.x, y1: a.y, x2: b.x, y2: b.y, style: style});
  }

  public static function isPointOccluded(p:Point2, occlusion:Null<DrawingOcclusionNode>, epsilon:Float):Bool {
    if (occlusion == null) return false;
    final candidates:Array<ProjectedTriangle> = [];
    occlusion.collectCandidates(p.x, p.x, p.y, p.y, candidates);
    for (tri in candidates) {
      final triDepth = tri.depthAt(p.x, p.y);
      if (triDepth != null && triDepth - p.depth - epsilon > 0.0) return true;
    }
    return false;
  }
}
