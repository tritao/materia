package materia.project.drawing;

import materia.project.drawing.DrawingProjection.DrawingLine;
import materia.project.drawing.DrawingVectors.Point2;
import materia.project.drawing.DrawingVectors.Point3;
import materia.project.drawing.DrawingVectors.SectionPlane;
import materia.project.drawing.DrawingVectors.Segment3;
import materia.project.drawing.DrawingVectors.distanceSquared;
import materia.project.drawing.DrawingVectors.dot;
import materia.project.drawing.DrawingVectors.lerp;
import materia.project.drawing.DrawingVectors.sub;

private typedef HatchFrame = {
  var axisX:Float;
  var axisY:Float;
  var normalX:Float;
  var normalY:Float;
}

/** Cuts the mesh at a section plane, clips what lies in front of it, and hatches the cut material. */
internal class DrawingSectionProjection {
  static inline final MAX_SECTION_HATCH_LINES:Int = 20000;

  /** Hatches the section's actual coplanar material mesh or its closed cut loops. */
  public static function appendSectionHatches(output:Array<DrawingLine>,
      boundaries:Array<Segment3>,
      coplanarTriangles:Array<Array<Point2>>,
      project:(Point3) -> Point2,
      hatchAngleDeg:Float,
      hatchSpacingMm:Float):Void {
    if (boundaries.length == 0 && coplanarTriangles.length == 0) return;
    final rad = hatchAngleDeg * Math.PI / 180.0;
    final frame:HatchFrame = {
      axisX: Math.cos(rad),
      axisY: Math.sin(rad),
      normalX: -Math.sin(rad),
      normalY: Math.cos(rad)
    };
    final projectedBoundaries:Array<{a:Point2, b:Point2}> = [];
    var minimum = Math.POSITIVE_INFINITY;
    var maximum = Math.NEGATIVE_INFINITY;
    if (coplanarTriangles.length > 0) {
      for (triangle in coplanarTriangles) {
        for (point in triangle) {
          final offset = point.x * frame.normalX + point.y * frame.normalY;
          minimum = Math.min(minimum, offset);
          maximum = Math.max(maximum, offset);
        }
      }
    } else {
      for (boundary in boundaries) {
        final a = project(boundary.a);
        final b = project(boundary.b);
        final da = a.x * frame.normalX + a.y * frame.normalY;
        final db = b.x * frame.normalX + b.y * frame.normalY;
        projectedBoundaries.push({a: a, b: b});
        minimum = Math.min(minimum, Math.min(da, db));
        maximum = Math.max(maximum, Math.max(da, db));
      }
    }
    var spacing = Math.max(0.25, hatchSpacingMm);
    final span = maximum - minimum;
    if (span > 0.0 && Math.floor(span / spacing) + 1 > MAX_SECTION_HATCH_LINES) {
      spacing = span / (MAX_SECTION_HATCH_LINES - 2);
    }
    final first = Math.fceil(minimum / spacing) * spacing;
    final count = Math.floor((maximum - first) / spacing) + 1;
    for (lineIndex in 0...count) {
      final offset = first + lineIndex * spacing;
      final intervals:Array<{start:Float, end:Float}> = [];
      if (coplanarTriangles.length > 0) {
        for (triangle in coplanarTriangles) {
          appendHatchIntervals(intervals, lineHits(triangle, offset, frame), offset);
        }
      } else {
        var hits = boundaryHits(projectedBoundaries, offset, frame);
        if (hits.length % 2 != 0) hits = boundaryHits(projectedBoundaries, offset + 1e-5, frame);
        appendHatchIntervals(intervals, hits, offset);
      }
      intervals.sort((a, b) -> std.Comparison.compare(a.start, b.start));
      var start:Null<Float> = null;
      var end = 0.0;
      for (interval in intervals) {
        if (start == null) {
          start = interval.start;
          end = interval.end;
        } else if (interval.start <= end + 1e-7) {
          end = Math.max(end, interval.end);
        }
        else {
          appendHatch(output, start, end, offset, frame);
          start = interval.start;
          end = interval.end;
        }
      }
      final finalStart = start;
      if (finalStart != null) appendHatch(output, finalStart, end, offset, frame);
    }
  }

  static function boundaryHits(boundaries:Array<{a:Point2, b:Point2}>, offset:Float,
      frame:HatchFrame):Array<Float> {
    final intersections:Array<Float> = [];
    for (boundary in boundaries) {
      appendSegmentHit(intersections, boundary.a, boundary.b, offset, frame);
    }
    return parityHits(intersections);
  }

  static function lineHits(points:Array<Point2>, offset:Float, frame:HatchFrame):Array<Float> {
    final intersections:Array<Float> = [];
    for (index in 0...points.length) {
      appendSegmentHit(intersections, points[index], points[(index + 1) % points.length], offset, frame);
    }
    return parityHits(intersections);
  }

  static function appendSegmentHit(intersections:Array<Float>, a:Point2, b:Point2, offset:Float,
      frame:HatchFrame):Void {
    final aNormal = a.x * frame.normalX + a.y * frame.normalY;
    final bNormal = b.x * frame.normalX + b.y * frame.normalY;
    // Half-open crossing avoids counting a shared vertex twice.
    if ((aNormal <= offset && offset < bNormal) || (bNormal <= offset && offset < aNormal)) {
      final fraction = (offset - aNormal) / (bNormal - aNormal);
      final x = a.x + (b.x - a.x) * fraction;
      final y = a.y + (b.y - a.y) * fraction;
      intersections.push(x * frame.axisX + y * frame.axisY);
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

  static function appendHatch(output:Array<DrawingLine>, start:Float, end:Float, offset:Float,
      frame:HatchFrame):Void {
    output.push({
      x1: start * frame.axisX + offset * frame.normalX,
      y1: start * frame.axisY + offset * frame.normalY,
      x2: end * frame.axisX + offset * frame.normalX,
      y2: end * frame.axisY + offset * frame.normalY,
      style: "section-hatch"
    });
  }

  public static function appendLine(output:Array<DrawingLine>,
      segment:Segment3,
      project:(Point3) -> Point2,
      style:String,
      faceName:Null<String>,
      section:Null<SectionPlane>):Void {
    final clipped = section == null ? segment : clipEdge(segment.a, segment.b, section);
    if (clipped != null)
      DrawingHiddenLines.appendProjectedLine(output, project(clipped.a), project(clipped.b), style, faceName);
  }

  public static function triangleSection(a:Point3,
      b:Point3, c:Point3, section:SectionPlane):Null<Segment3> {
    if (Math.abs(signedSection(a,
      section)) < 1e-10 && Math.abs(signedSection(b, section)) < 1e-10 && Math.abs(signedSection(c,
      section)) < 1e-10) {
      return null;
    }
    final points:Array<Point3> = [];
    for (edge in [{a: a, b: b}, {a: b, b: c}, {a: c, b: a}]) {
      final da = signedSection(edge.a, section);
      final db = signedSection(edge.b, section);
      if (Math.abs(da) < 1e-10) addUnique(points, edge.a, 1e-9);
      if (da * db < -1e-20) addUnique(points, lerp(edge.a, edge.b, da / (da - db)), 1e-9);
    }
    if (points.length < 2) return null;
    var first = points[0];
    var second = points[1];
    var farthest = distanceSquared(first, second);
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

  public static function clipTriangle(a:Point3,
      b:Point3, c:Point3, section:SectionPlane):Array<Point3> {
    final input = [a, b, c];
    final output:Array<Point3> = [];
    for (index in 0...input.length) {
      final current = input[index];
      final next = input[(index + 1) % input.length];
      final currentDistance = signedSection(current, section);
      final nextDistance = signedSection(next, section);
      final currentInside = currentDistance >= -1e-10;
      final nextInside = nextDistance >= -1e-10;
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

  public static function clipEdge(a:Point3, b:Point3, section:SectionPlane):Null<Segment3> {
    final da = signedSection(a, section);
    final db = signedSection(b, section);
    final insideA = da >= -1e-10;
    final insideB = db >= -1e-10;
    if (!insideA && !insideB) return null;
    if (insideA && insideB) return {a: a, b: b};
    final crossing = lerp(a, b, da / (da - db));
    return insideA ? {
      a: a, b: crossing
    }
      : {a: crossing, b: b};
  }

  public static function signedSection(point:Point3,
      section:SectionPlane):Float return dot(sub(point, section.origin),
    section.normal) * section.sign;

  static function addUnique(points:Array<Point3>, value:Point3, epsilon:Float):Void {
    for (point in points) {
      if (distanceSquared(point, value) <= epsilon * epsilon) return;
    }
    points.push(value);
  }

  public static function segmentKey(segment:Segment3):String {
    final first = pointKey(segment.a);
    final second = pointKey(segment.b);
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
}
