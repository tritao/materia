package projectkit.drawing;

import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.ThreadRenderData;
import materia.project.ThreadRenderData.ThreadRenderDataValues;
import materia.project.ThreadSpecData.ThreadProfile;

/** Orthographic view inputs use the part's model units; direction points toward the viewer. */
typedef DrawingViewSpec = {
  var id:String;
  var direction:Array<Float>;
  var up:Array<Float>;
  @:optional var showHiddenLines:Bool;
  @:optional var section:DrawingSectionSpec;
}

/** A section keeps the selected half-space of the source part. */
struct DrawingSectionSpec {
  public final origin:Array<Float>;
  public final normal:Array<Float>;
  public final keepPositive:Bool;
}

/** Projected drawing primitives are in millimetres, with +Y upward. */
typedef DrawingLine = {
  var x1:Float;
  var y1:Float;
  var x2:Float;
  var y2:Float;
  var style:String;
  @:optional var faceName:String;
}

struct DrawingCallout {
  public final x:Float;
  public final y:Float;
  public final leaderX:Float;
  public final leaderY:Float;
  public final text:String;
  public final faceName:String;
}

struct DrawingBounds {
  public final minX:Float;
  public final minY:Float;
  public final maxX:Float;
  public final maxY:Float;
}

typedef ProjectedDrawingView = {
  var partId:String;
  var viewId:String;
  var lengthUnit:String;
  var lines:Array<DrawingLine>;
  var callouts:Array<DrawingCallout>;
  var bounds:DrawingBounds;
}

private typedef Point3 = {
  var x:Float;
  var y:Float;
  var z:Float;
}
private typedef Point2 = {
  var x:Float;
  var y:Float;
  var depth:Float;
}
private typedef Segment3 = {
  var a:Point3;
  var b:Point3;
}

private class ProjectedTriangle {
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

private class DrawingOcclusionNode {
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public final triangles:Null<Array<ProjectedTriangle>>;
  public final left:Null<DrawingOcclusionNode>;
  public final right:Null<DrawingOcclusionNode>;

  public function new(values:Array<ProjectedTriangle>) {
    var loX = Math.POSITIVE_INFINITY, hiX = Math.NEGATIVE_INFINITY;
    var loY = Math.POSITIVE_INFINITY, hiY = Math.NEGATIVE_INFINITY;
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
        return first < second ? -1 : first > second ? 1 : 0;
      });
      final middle = (values.length / 2).toInt();
      left = new DrawingOcclusionNode(values.slice(0, middle));
      right = new DrawingOcclusionNode(values.slice(middle));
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
    final first = left, second = right;
    first?.collectCandidates(minX, maxX, minY, maxY, output);
    second?.collectCandidates(minX, maxX, minY, maxY, output);
  }
}

/** Builds vector orthographic views from the portable CAD mesh and its named thread packets. */
class DrawingProjection {
  static inline final MAX_EDGE_SEGMENTS:Int = 2000000;
  static inline final THREAD_CIRCLE_SEGMENTS:Int = 64;
  static inline final SECTION_HATCH_SPACING_MM:Float = 3.0;
  static inline final MAX_SECTION_HATCH_LINES:Int = 20000;

  /**
   * Builds standard mechanical engineering drawing view specs (Front, Top, Right, Isometric,
   * and an optional center-plane Section A-A along X=0, Y=1, or Z=2).
   */
  public static function standardViewSpecs(?center:Array<Float>, includeFront:Bool = true, includeTop:Bool = true,
      includeRight:Bool = true, includeIso:Bool = true, includeSection:Bool = false, sectionAxis:Int = 1,
      showHiddenLines:Bool = true):Array<DrawingViewSpec> {
    final specs:Array<DrawingViewSpec> = [];
    if (includeFront) {
      specs.push({
        id: "Front",
        direction: [0.0, -1.0, 0.0],
        up: [0.0, 0.0, 1.0],
        showHiddenLines: showHiddenLines
      });
    }
    if (includeTop) {
      specs.push({
        id: "Top",
        direction: [0.0, 0.0, 1.0],
        up: [0.0, 1.0, 0.0],
        showHiddenLines: showHiddenLines
      });
    }
    if (includeRight) {
      specs.push({
        id: "Right",
        direction: [1.0, 0.0, 0.0],
        up: [0.0, 0.0, 1.0],
        showHiddenLines: showHiddenLines
      });
    }
    if (includeIso) {
      final inv3 = 1.0 / Math.sqrt(3.0);
      final inv6 = 1.0 / Math.sqrt(6.0);
      specs.push({
        id: "Isometric",
        direction: [inv3, -inv3, inv3],
        up: [-inv6, inv6, 2.0 * inv6],
        showHiddenLines: false
      });
    }
    if (includeSection) {
      final axis = sectionAxis < 0 ? 0 : (sectionAxis > 2 ? 2 : sectionAxis);
      final normal = axis == 0 ? [1.0, 0.0, 0.0] : (axis == 1 ? [0.0, -1.0, 0.0] : [0.0, 0.0, 1.0]);
      final up = axis == 2 ? [0.0, 1.0, 0.0] : [0.0, 0.0, 1.0];
      specs.push({
        id: "Section A-A",
        direction: normal,
        up: up,
        showHiddenLines: false,
        section: new DrawingSectionSpec(center ?? [0.0, 0.0, 0.0], normal, false)
      });
    }
    return specs;
  }

  public static function project(part:SceneArtifactPart,
      metresPerUnit:Float, view:DrawingViewSpec):ProjectedDrawingView {
    if (part == null || view == null
      || part.id == null || part.id == "") {
      throw "Drawing projection needs a named CAD part and view";
    }
    if (!Math.isFinite(metresPerUnit)
      || metresPerUnit <= 0) {
      throw 'Drawing part "${part.id}" needs a positive finite unit scale';
    }
    if (view.id == null || view.id == "") throw "Drawing view needs an ID";
    final direction = unit(view.direction, 'Drawing view "${view.id}" direction');
    final up = unit(view.up, 'Drawing view "${view.id}" up');
    if (Math.abs(dot(direction, up)) > 1e-6) throw 'Drawing view "${view.id}" axes must be perpendicular';
    final right = unitPoint(cross(up, direction), 'Drawing view "${view.id}" horizontal axis');
    var section:Null<{origin:Point3, normal:Point3, sign:Float}> = null;
    final sectionSpec = view.section;
    if (sectionSpec != null) {
      section = {
        origin: point(sectionSpec.origin, 'Drawing view "${view.id}" section origin'),
        normal: unit(sectionSpec.normal, 'Drawing view "${view.id}" section normal'),
        sign: sectionSpec.keepPositive ? 1.0 : -1.0
      };
    }
    if (part.vertices == null || part.indices == null || part.vertexCount <= 0 || part.indexCount <= 0
      || part.vertices.length != part.vertexCount * 24 || part.indices.length != part.indexCount * 4
      || part.indexCount % 3 != 0) {
      throw 'Drawing part "${part.id}" has invalid mesh streams';
    }
    final edges = part.edgeSegments;
    if (edges == null || edges.length == 0 || edges.length % 48 != 0 || edges.length / 48
      > MAX_EDGE_SEGMENTS) {
      throw 'Drawing part "${part.id}" needs tessellated CAD edges for projection';
    }
    final unitScale = metresPerUnit * 1000.0;
    final projectPoint = function(p:Point3):Point2 return {
      x: dot(p, right) * unitScale,
      y: dot(p, up) * unitScale,
      depth: dot(p, direction) * unitScale
    };
    final vertices:Array<Point3> = [];
    for (index in 0...part.vertexCount) {
      vertices.push({
        x: part.vertices.getDouble(index * 24),
        y: part.vertices.getDouble(index * 24 + 8),
        z: part.vertices.getDouble(index * 24 + 16)
      });
    }
    final occlusionTriangles:Array<ProjectedTriangle> = [], sectionLines:Array<Segment3> = [];
    final sectionKeys = new Map<String, Bool>();
    final sectionCoplanarTriangles:Array<Array<Point2>> = [];
    final sectionFaceEdges = new Map<String, Segment3>();
    final sectionFaceEdgeCounts = new Map<String, Int>();
    for (offset in 0...(part.indexCount / 3).toInt()) {
      final base = offset * 12;
      final ia = part.indices.getInt32(base),
        ib = part.indices.getInt32(base + 4),
        ic = part.indices.getInt32(base + 8);
      if (ia < 0 || ib < 0 || ic < 0 || ia >= vertices.length || ib >= vertices.length
        || ic >= vertices.length) {
        throw 'Drawing part "${part.id}" has a triangle index outside its vertex stream';
      }
      final a = vertices[ia], b = vertices[ib], c = vertices[ic];
      final sectionValue = section;
      if (sectionValue != null) {
        final onPlaneA = Math.abs(signedSection(a, sectionValue)) <= 1e-10;
        final onPlaneB = Math.abs(signedSection(b, sectionValue)) <= 1e-10;
        final onPlaneC = Math.abs(signedSection(c, sectionValue)) <= 1e-10;
        if (onPlaneA && onPlaneB && onPlaneC) {
          sectionCoplanarTriangles.push([projectPoint(a), projectPoint(b), projectPoint(c)]);
          for (edge in [{a: a, b: b}, {a: b, b: c}, {a: c, b: a}]) {
            final key = segmentKey(edge);
            sectionFaceEdges.set(key, edge);
            sectionFaceEdgeCounts.set(key, sectionFaceEdgeCounts.exists(key) ? sectionFaceEdgeCounts.get(key) + 1 : 1);
          }
        } else {
          final cut = triangleSection(a, b, c, sectionValue);
          if (cut != null) {
            final key = segmentKey(cut);
            if (!sectionKeys.exists(key)) {
              sectionKeys.set(key, true);
              sectionLines.push(cut);
            }
          }
        }
      }
      final sectionForClip = section;
      final polygon = sectionForClip == null ? [a, b, c] : clipTriangle(a, b, c, sectionForClip);
      if (polygon.length >= 3) {
        final first = projectPoint(polygon[0]);
        for (index in 1...polygon.length - 1) {
          final second = projectPoint(polygon[index]), third = projectPoint(polygon[index + 1]);
          final area = (second.x - first.x) * (third.y - first.y) - (second.y - first.y) * (third.x - first.x);
          if (Math.abs(area) > 1e-12) occlusionTriangles.push(new ProjectedTriangle(first, second, third));
        }
      }
    }
    for (key => count in sectionFaceEdgeCounts) {
      final edge = sectionFaceEdges.get(key);
      if (count % 2 == 1 && !sectionKeys.exists(key) && edge != null) {
        sectionKeys.set(key, true);
        sectionLines.push(edge);
      }
    }
    final occlusion = occlusionTriangles.length == 0 ? null : new DrawingOcclusionNode(occlusionTriangles);
    final edgeLines:Array<DrawingLine> = [];
    final edgeCount = (edges.length / 48).toInt();
    final depthEpsilon = Math.max(1e-7, unitScale * 1e-8);
    for (index in 0...edgeCount) {
      final offset = index * 48;
      final a:Point3 = {x: edges.getDouble(offset), y: edges.getDouble(offset + 8), z: edges.getDouble(offset + 16)};
      final b:Point3 = {
        x: edges.getDouble(offset + 24),
        y: edges.getDouble(offset + 32),
        z: edges.getDouble(offset + 40)
      };
      final sectionForEdge = section;
      final clipped = sectionForEdge == null ? {
        a: a, b: b
      }
        : clipEdge(a, b, sectionForEdge);
      if (clipped == null) continue;
      appendClassifiedEdge(edgeLines,
        clipped,
        projectPoint,
        occlusion,
        view.showHiddenLines == true,
        depthEpsilon,
        "visible",
        null);
    }
    final lines:Array<DrawingLine> = [];
    if (section != null) appendSectionHatches(lines, sectionLines, sectionCoplanarTriangles, projectPoint);
    for (cut in sectionLines) appendLine(lines, cut, projectPoint, "section", null, section);
    for (line in edgeLines) lines.push(line);
    final callouts:Array<DrawingCallout> = [];
    final threads = part.threads;
    if (threads != null) {
      for (thread in threads) {
        ThreadRenderDataValues.validate(thread);
        appendThread(lines,
          callouts,
          thread,
          direction,
          projectPoint,
          section,
          occlusion,
          view.showHiddenLines == true,
          depthEpsilon,
          unitScale);
      }
    }
    if (lines.length
      == 0) {
      throw 'Drawing view "${view.id}" projected no CAD edges or thread symbols from part "${part.id}"';
    }
    var minX = Math.POSITIVE_INFINITY, minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY, maxY = Math.NEGATIVE_INFINITY;
    for (line in lines) {
      minX = Math.min(minX, Math.min(line.x1, line.x2));
      minY = Math.min(minY, Math.min(line.y1, line.y2));
      maxX = Math.max(maxX, Math.max(line.x1, line.x2));
      maxY = Math.max(maxY, Math.max(line.y1, line.y2));
    }
    layoutCallouts(callouts, maxX, minY, maxY);
    for (callout in callouts) {
      minX = Math.min(minX, callout.x);
      minY = Math.min(minY, callout.y - 1.5);
      maxX = Math.max(maxX, callout.x + callout.text.codePointCount() * 1.35);
      maxY = Math.max(maxY, callout.y + 1.5);
    }
    return {
      partId: part.id,
      viewId: view.id,
      lengthUnit: "mm",
      lines: lines,
      callouts: callouts,
      bounds: new DrawingBounds(minX:, minY:, maxX:, maxY:)
    };
  }

  /** Hatches the section's actual coplanar material mesh or its closed cut loops. */
  static function appendSectionHatches(output:Array<DrawingLine>,
      boundaries:Array<Segment3>,
      coplanarTriangles:Array<Array<Point2>>,
      project:(Point3) -> Point2):Void {
    if (boundaries.length == 0 && coplanarTriangles.length == 0) return;
    final axis = Math.sqrt(0.5), normalX = -axis, normalY = axis;
    final projectedBoundaries:Array<{a:Point2, b:Point2}> = [];
    var minimum = Math.POSITIVE_INFINITY, maximum = Math.NEGATIVE_INFINITY;
    if (coplanarTriangles.length > 0) {
      for (triangle in coplanarTriangles) {
        for (point in triangle) {
          final offset = point.x * normalX + point.y * normalY;
          minimum = Math.min(minimum, offset);
          maximum = Math.max(maximum, offset);
        }
      }
    } else {
      for (boundary in boundaries) {
        final a = project(boundary.a), b = project(boundary.b);
        final da = a.x * normalX + a.y * normalY, db = b.x * normalX + b.y * normalY;
        projectedBoundaries.push({a: a, b: b});
        minimum = Math.min(minimum, Math.min(da, db));
        maximum = Math.max(maximum, Math.max(da, db));
      }
    }
    final first = Math.fceil(minimum / SECTION_HATCH_SPACING_MM) * SECTION_HATCH_SPACING_MM;
    final count = Math.floor((maximum - first) / SECTION_HATCH_SPACING_MM) + 1;
    if (count
      > MAX_SECTION_HATCH_LINES) {
      throw 'Section view needs $count hatch lines; the limit is $MAX_SECTION_HATCH_LINES';
    }
    for (lineIndex in 0...count) {
      final offset = first + lineIndex * SECTION_HATCH_SPACING_MM;
      final intervals:Array<{start:Float, end:Float}> = [];
      if (coplanarTriangles.length > 0) {
        for (triangle in coplanarTriangles) {
          appendHatchIntervals(intervals,
            lineHits(triangle, offset, axis, normalX, normalY),
            offset);
        }
      } else {
        var hits = boundaryHits(projectedBoundaries, offset, axis, normalX, normalY);
        if (hits.length % 2 != 0) hits = boundaryHits(projectedBoundaries, offset + 1e-5, axis, normalX, normalY);
        appendHatchIntervals(intervals, hits, offset);
      }
      intervals.sort((a, b) -> std.Comparison.compare(a.start, b.start));
      var start:Null<Float> = null, end = 0.0;
      for (interval in intervals) {
        if (start == null) {
          start = interval.start;
          end = interval.end;
        } else if (interval.start <= end + 1e-7) {
          end = Math.max(end, interval.end);
        }
        else {
          appendHatch(output, start, end, offset, axis, normalX, normalY);
          start = interval.start;
          end = interval.end;
        }
      }
      final finalStart = start;
      if (finalStart != null) appendHatch(output, finalStart, end, offset, axis, normalX, normalY);
    }
  }

  static function boundaryHits(boundaries:Array<{a:Point2, b:Point2}>, offset:Float, axis:Float, normalX:Float,
      normalY:Float):Array<Float> {
    final intersections:Array<Float> = [];
    for (boundary in boundaries) {
      appendSegmentHit(intersections,
        boundary.a,
        boundary.b,
        offset,
        axis,
        normalX,
        normalY);
    }
    return parityHits(intersections);
  }

  static function lineHits(points:Array<Point2>, offset:Float, axis:Float, normalX:Float, normalY:Float):Array<Float> {
    final intersections:Array<Float> = [];
    for (index in 0...points.length) {
      appendSegmentHit(intersections,
        points[index],
        points[(index + 1) % points.length],
        offset,
        axis,
        normalX,
        normalY);
    }
    return parityHits(intersections);
  }

  static function appendSegmentHit(intersections:Array<Float>,
      a:Point2,
      b:Point2,
      offset:Float,
      axis:Float,
      normalX:Float,
      normalY:Float):Void {
    final aNormal = a.x * normalX + a.y * normalY, bNormal = b.x * normalX + b.y * normalY;
    // Half-open crossing avoids counting a shared vertex twice.
    if ((aNormal <= offset && offset < bNormal) || (bNormal <= offset && offset < aNormal)) {
      final fraction = (offset - aNormal) / (bNormal - aNormal);
      final x = a.x + (b.x - a.x) * fraction, y = a.y + (b.y - a.y) * fraction;
      intersections.push(x * axis + y * axis);
    }
  }

  static function parityHits(intersections:Array<Float>):Array<Float> {
    intersections.sort((a, b) -> std.Comparison.compare(a, b));
    final unique:Array<Float> = [];
    var groupStart = 0;
    while (groupStart < intersections.length) {
      var groupEnd = groupStart + 1;
      while (groupEnd < intersections.length
        && Math.abs(intersections[groupEnd] - intersections[groupStart]) <= 1e-7) {
        groupEnd++;
      }
      // Tangencies contribute two coincident hits and do not change parity.
      if ((groupEnd - groupStart) % 2 == 1) unique.push(intersections[groupStart]);
      groupStart = groupEnd;
    }
    return unique;
  }

  static function appendHatchIntervals(intervals:Array<{start:Float,
    end:Float}>, hits:Array<Float>, offset:Float):Void {
    if (hits.length % 2
      != 0) {
      throw 'Section boundary is open or ambiguous at hatch offset ${offset} mm (${hits.join(", ")})';
    }
    for (index in 0...(hits.length / 2).toInt()) {
      if (hits[index * 2 + 1] - hits[index * 2] > 1e-7) {
        intervals.push({
          start: hits[index * 2],
          end: hits[index * 2 + 1]
        });
      }
    }
  }

  static function appendHatch(output:Array<DrawingLine>,
      start:Float,
      end:Float,
      offset:Float,
      axis:Float,
      normalX:Float,
      normalY:Float):Void {
    output.push({
      x1: start * axis + offset * normalX,
      y1: start * axis + offset * normalY,
      x2: end * axis + offset * normalX,
      y2: end * axis + offset * normalY,
      style: "section-hatch"
    });
  }

  static function appendClassifiedEdge(output:Array<DrawingLine>,
      segment:Segment3,
      project:(Point3) -> Point2,
      occlusion:Null<DrawingOcclusionNode>,
      showHidden:Bool,
      epsilon:Float,
      visibleStyle:String,
      faceName:Null<String>):Void {
    final a = project(segment.a), b = project(segment.b);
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
        final first = pointAlong(a, b, interval.start), last = pointAlong(a, b, interval.end);
        final firstTriangleDepth = triangle.depthAt(first.x, first.y),
          lastTriangleDepth = triangle.depthAt(last.x,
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
    var cursor = 0.0, activeStart:Null<Float> = null, activeEnd = 0.0;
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

  static function appendLine(output:Array<DrawingLine>,
      segment:Segment3,
      project:(Point3) -> Point2,
      style:String,
      faceName:Null<String>,
      section:Null<{origin:Point3, normal:Point3, sign:Float}>):Void {
    final clipped = section == null ? segment : clipEdge(segment.a, segment.b, section);
    if (clipped != null) appendProjectedLine(output, project(clipped.a), project(clipped.b), style, faceName);
  }

  static function appendThreadLine(output:Array<DrawingLine>,
      segment:Segment3,
      project:(Point3) -> Point2,
      section:Null<{origin:Point3, normal:Point3, sign:Float}>,
      occlusion:Null<DrawingOcclusionNode>,
      showHidden:Bool,
      epsilon:Float,
      style:String,
      faceName:String):Void {
    final clipped = section == null ? segment : clipEdge(segment.a, segment.b, section);
    if (clipped != null) {
      appendClassifiedEdge(output,
        clipped, project, occlusion, showHidden, epsilon, style, faceName);
    }
  }

  static function appendProjectedLine(output:Array<DrawingLine>,
      a:Point2,
      b:Point2,
      style:String,
      faceName:Null<String>):Void {
    if (Math.abs(a.x - b.x) + Math.abs(a.y - b.y) < 1e-9) return;
    if (faceName != null) output.push({x1: a.x, y1: a.y, x2: b.x, y2: b.y, style: style, faceName: faceName});
    else output.push({x1: a.x, y1: a.y, x2: b.x, y2: b.y, style: style});
  }

  static function appendThread(lines:Array<DrawingLine>,
      callouts:Array<DrawingCallout>,
      thread:ThreadRenderData,
      direction:Point3,
      project:(Point3) -> Point2,
      section:Null<{origin:Point3, normal:Point3, sign:Float}>,
      occlusion:Null<DrawingOcclusionNode>,
      showHidden:Bool,
      epsilon:Float,
      unitScale:Float):Void {
    // Ball-race packets are semantic intervals, not screw-thread profiles.
    if (thread.spec.profile == ThreadProfile.Ball) return;
    final start = point(thread.origin, 'Thread "${thread.faceName}" origin');
    final axis = unit(thread.direction, 'Thread "${thread.faceName}" axis');
    final end = add(start, scale(axis, thread.length));
    final radial = unit(thread.xDirection, 'Thread "${thread.faceName}" radial axis');
    final transverse = unitPoint(cross(axis, radial), 'Thread "${thread.faceName}" transverse axis');
    final major = thread.spec.majorDiameter / 2.0 / unitScale;
    final minorDiameter = minorDiameterMm(thread);
    final minor = minorDiameter / 2.0 / unitScale;
    final axisView = Math.abs(dot(axis, direction));
    final majorStyle = thread.spec.internal ? "thread-minor" : "thread-major";
    final minorStyle = thread.spec.internal ? "thread-major" : "thread-minor";
    final face = thread.faceName;
    if (axisView >= 0.92) {
      final visibleEnd = dot(axis, direction) >= 0 ? end : start;
      final projectedCentre = project(visibleEnd);
      final visibleRing = dot(axis, direction) >= 0 ? thread.ringAtEnd : thread.ringAtStart;
      if (visibleRing) {
        // ISO conventional end views use a full major-diameter circle outside
        // the part, but a 3/4 circle for internal threads; the minor diameter
        // uses the complementary convention.
        appendThreadCircle(lines,
          visibleEnd,
          radial,
          transverse,
          major,
          !thread.spec.internal,
          majorStyle,
          face,
          project,
          section,
          occlusion,
          showHidden,
          epsilon);
        appendThreadCircle(lines,
          visibleEnd,
          radial,
          transverse,
          minor,
          thread.spec.internal,
          minorStyle,
          face,
          project,
          section,
          occlusion,
          showHidden,
          epsilon);
      }
      final callout:DrawingCallout = new DrawingCallout(x: 0,
        y: 0,
        leaderX: projectedCentre.x,
        leaderY: projectedCentre.y,
        text: threadCallout(thread, unitScale),
        faceName: face);
      callouts.push(callout);
      return;
    }
    final side = unitPoint(cross(direction, axis), 'Thread "${thread.faceName}" projected radial axis');
    for (entry in [{radius: major, style: majorStyle}, {radius: minor, style: minorStyle}]) {
      for (sign in [-1.0, 1.0]) {
        final offset = scale(side, entry.radius * sign);
        appendThreadLine(lines,
          {a: add(start, offset), b: add(end, offset)},
          project,
          section,
          occlusion,
          showHidden,
          epsilon,
          entry.style,
          face);
      }
    }
    if (thread.ringAtStart) {
      appendThreadLine(lines,
        {a: add(start, scale(side, -major)), b: add(start, scale(side, major))},
        project,
        section,
        occlusion,
        showHidden,
        epsilon,
        majorStyle,
        face);
    }
    if (thread.ringAtEnd) {
      appendThreadLine(lines,
        {a: add(end, scale(side, -major)), b: add(end, scale(side, major))},
        project,
        section,
        occlusion,
        showHidden,
        epsilon,
        majorStyle,
        face);
    }
    final midpoint = project(scale(add(start, end), 0.5));
    callouts.push(new DrawingCallout(x: 0,
      y: 0,
      leaderX: midpoint.x,
      leaderY: midpoint.y,
      text: threadCallout(thread, unitScale),
      faceName: face));
  }

  static function layoutCallouts(callouts:Array<DrawingCallout>, right:Float, bottom:Float, top:Float):Void {
    if (callouts.length == 0) return;
    callouts.sort((a, b) -> std.Comparison.compare(a.faceName, b.faceName));
    final centre = (bottom + top) / 2;
    final spacing = Math.max(4.0, (top - bottom) / (callouts.length + 1));
    for (index in 0...callouts.length) {
      final callout = callouts[index];
      callouts[index] = new DrawingCallout(x: right + 7.0,
        y: centre + (index - (callouts.length - 1) / 2) * spacing,
        leaderX: callout.leaderX,
        leaderY: callout.leaderY,
        text: callout.text,
        faceName: callout.faceName);
    }
  }

  static function appendThreadCircle(lines:Array<DrawingLine>,
      centre:Point3,
      axisX:Point3,
      axisY:Point3,
      radius:Float,
      full:Bool,
      style:String,
      faceName:String,
      project:(Point3) -> Point2,
      section:Null<{origin:Point3, normal:Point3, sign:Float}>,
      occlusion:Null<DrawingOcclusionNode>,
      showHidden:Bool,
      epsilon:Float):Void {
    final start = full ? 0 : Math.PI / 4, finish = full ? 2 * Math.PI : start + 1.5 * Math.PI;
    var previous:Null<Point3> = null;
    final segments = full ? THREAD_CIRCLE_SEGMENTS : (THREAD_CIRCLE_SEGMENTS * 0.75).toInt();
    for (step in 0...segments + 1) {
      final angle = start + (finish - start) * step / segments;
      final current = add(centre, add(scale(axisX, radius * Math.cos(angle)), scale(axisY, radius * Math.sin(angle))));
      final prev = previous;
      if (prev != null) {
        appendThreadLine(lines,
          {a: prev, b: current},
          project,
          section,
          occlusion,
          showHidden,
          epsilon,
          style,
          faceName);
      }
      previous = current;
    }
  }

  static function minorDiameterMm(thread:ThreadRenderData):Float {
    final spec = thread.spec, reduction = switch spec.profile {
      case ThreadProfile.Metric:
        spec.internal ? 1.082532 * spec.pitch : 1.226869 * spec.pitch;
      case ThreadProfile.Trapezoidal:
        spec.pitch;
      case ThreadProfile.Acme:
        0.5 * spec.pitch;
      case ThreadProfile.Ball:
        throw 'Ball-race face "${thread.faceName}" has no screw-thread minor diameter';
    };
    final value = spec.majorDiameter - reduction;
    if (!Math.isFinite(value)
      || value <= 0) {
      throw 'Thread "${thread.faceName}" has no positive symbolic minor diameter';
    }
    return value;
  }

  static function threadCallout(thread:ThreadRenderData, unitScale:Float):String {
    final spec = thread.spec, pitch = fmt(spec.pitch), lengthMm = thread.length * unitScale;
    final starts = spec.starts > 1 ? ' · ${spec.starts}-start' : "";
    final hand = switch spec.hand {
      case materia.project.ThreadSpecData.ThreadHand.LeftHand:
        " LH";
      case _:
        "";
    };
    final extent = spec.internal ? " deep" : " long";
    return '${spec.designation} × ${pitch}${starts}${hand} · ${spec.toleranceClass} · ${fmt(lengthMm)} mm$extent';
  }

  static function triangleSection(a:Point3,
      b:Point3, c:Point3, section:{origin:Point3, normal:Point3, sign:Float}):Null<Segment3> {
    if (Math.abs(signedSection(a,
      section)) < 1e-10 && Math.abs(signedSection(b, section)) < 1e-10 && Math.abs(signedSection(c,
      section)) < 1e-10) {
      return null;
    }
    final points:Array<Point3> = [];
    for (edge in [{a: a, b: b}, {a: b, b: c}, {a: c, b: a}]) {
      final da = signedSection(edge.a, section), db = signedSection(edge.b, section);
      if (Math.abs(da) < 1e-10) addUnique(points, edge.a, 1e-9);
      if (da * db < -1e-20) addUnique(points, lerp(edge.a, edge.b, da / (da - db)), 1e-9);
    }
    if (points.length < 2) return null;
    var first = points[0], second = points[1], farthest = distanceSquared(first, second);
    for (i in 0...points.length) {
      for (j in i + 1...points.length) {
        final distance = distanceSquared(points[i], points[j]);
        if (distance > farthest) {
          first = points[i];
          second = points[j];
          farthest = distance;
        }
      }
    }
    return farthest < 1e-18 ? null : {a: first, b: second};
  }

  static function clipTriangle(a:Point3,
      b:Point3, c:Point3, section:{origin:Point3, normal:Point3, sign:Float}):Array<Point3> {
    final input = [a, b, c], output:Array<Point3> = [];
    for (index in 0...input.length) {
      final current = input[index], next = input[(index + 1) % input.length];
      final currentDistance = signedSection(current, section), nextDistance = signedSection(next, section);
      final currentInside = currentDistance >= -1e-10, nextInside = nextDistance >= -1e-10;
      if (currentInside && nextInside) output.push(next);
      else if (currentInside && !nextInside) {
        output.push(lerp(current,
          next,
          currentDistance / (currentDistance - nextDistance)));
      }
      else if (!currentInside && nextInside) {
        output.push(lerp(current, next, currentDistance / (currentDistance - nextDistance)));
        output.push(next);
      }
    }
    return output;
  }

  static function clipEdge(a:Point3, b:Point3, section:{origin:Point3, normal:Point3, sign:Float}):Null<Segment3> {
    final da = signedSection(a, section), db = signedSection(b, section);
    final insideA = da >= -1e-10, insideB = db >= -1e-10;
    if (!insideA && !insideB) return null;
    if (insideA && insideB) return {a: a, b: b};
    final crossing = lerp(a, b, da / (da - db));
    return insideA ? {
      a: a, b: crossing
    }
      : {a: crossing, b: b};
  }

  static function signedSection(point:Point3,
      section:{origin:Point3, normal:Point3, sign:Float}):Float return dot(sub(point, section.origin),
    section.normal) * section.sign;

  static function addUnique(points:Array<Point3>, value:Point3, epsilon:Float):Void {
    for (point in points) {
      if (distanceSquared(point, value) <= epsilon * epsilon) return;
    }
    points.push(value);
  }

  static function segmentKey(segment:Segment3):String {
    final first = pointKey(segment.a), second = pointKey(segment.b);
    return std.Comparison.compare(first, second) <= 0 ? first + "|" + second : second + "|" + first;
  }

  static function pointKey(value:Point3):String {
    return coordKey(value.x) + "," + coordKey(value.y) + "," + coordKey(value.z);
  }

  static function coordKey(value:Float):String {
    final quantized = Math.fround(value * 1e8);
    if (quantized == 0.0) return "0:0";
    final sign = quantized < 0.0 ? "-" : "";
    final mag = Math.abs(quantized);
    final whole = Math.ffloor(mag / 1e8);
    final frac = Math.round(mag - whole * 1e8);
    final wholeText = whole < 2e9 ? '${Math.round(whole)}' : '${whole}';
    return '$sign$wholeText:$frac';
  }

  static function point(values:Array<Float>, label:String):Point3 {
    if (values == null || values.length != 3) throw '$label must contain three coordinates';
    for (value in values) {
      if (!Math.isFinite(value)) throw '$label must be finite';
    }
    return {x: values[0], y: values[1], z: values[2]};
  }

  static function unit(values:Array<Float>, label:String):Point3 {
    return unitPoint(point(values, label), label);
  }

  static function unitPoint(value:Point3, label:String):Point3 {
    final length = Math.sqrt(dot(value, value));
    if (!Math.isFinite(length) || length <= 1e-12) throw '$label must be nonzero';
    if (Math.abs(length - 1) > 1e-6) throw '$label must be normalized';
    return scale(value, 1 / length);
  }

  static function add(a:Point3, b:Point3):Point3 return {x: a.x + b.x, y: a.y + b.y, z: a.z + b.z};
  static function sub(a:Point3, b:Point3):Point3 return {x: a.x - b.x, y: a.y - b.y, z: a.z - b.z};
  static function scale(a:Point3, factor:Float):Point3 return {x: a.x * factor, y: a.y * factor, z: a.z * factor};
  static function dot(a:Point3, b:Point3):Float return a.x * b.x + a.y * b.y + a.z * b.z;
  static function cross(a:Point3, b:Point3):Point3 return {
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x
  };
  static function lerp(a:Point3, b:Point3, t:Float):Point3 return add(a, scale(sub(b, a), t));
  static function distanceSquared(a:Point3, b:Point3):Float return dot(sub(a, b), sub(a, b));
  static function fmt(value:Float):String return '${value.roundTo(3)}';
}
