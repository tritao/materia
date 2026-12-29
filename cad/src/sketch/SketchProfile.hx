package materia.cad.sketch;

import materia.cad.modeling.Curve;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.spatial.LengthUnit;
import std.collections.ReadonlyArray;

private class ProfileSegment {

  public function new(public final entity:SketchEntity, public final start:Array<Float>, public final end:Array<Float>,
      public final reversed:Bool = false) {}

  public function flip():ProfileSegment return ProfileSegment(entity, end, start, !reversed);
}

private class ProfileBoundary {
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public var parent:Int;
  public var depth:Int;

  public function new(public final segments:Null<Array<ProfileSegment>>, public final circle:Null<SketchEntity>,
      public final polyline:Array<Array<Float>>,
      public final area:Float,
      public final entityIds:Array<String>) {
    var loX = Math.POSITIVE_INFINITY;
    var hiX = Math.NEGATIVE_INFINITY;
    var loY = Math.POSITIVE_INFINITY;
    var hiY = Math.NEGATIVE_INFINITY;
    for (point in polyline) {
      final px = point[0];
      final py = point[1];
      if (px < loX) loX = px;
      if (px > hiX) hiX = px;
      if (py < loY) loY = py;
      if (py > hiY) hiY = py;
    }
    minX = loX;
    maxX = hiX;
    minY = loY;
    maxY = hiY;
    parent = -1;
    depth = 0;
  }
}

/** An ellipse of the solved sketch as the native curve wants it: the longer semi-axis `major` along `direction` and the eccentric angles measured from there. */
private class EllipseFrame {
  public final major:Float;
  public final minor:Float;
  public final direction:Float;

  public function new(public final cx:Float, public final cy:Float, along:Float, across:Float, rotation:Float) {
    final swapped = across > along;
    major = swapped ? across : along;
    minor = swapped ? along : across;
    direction = swapped ? rotation + Math.PI / 2 : rotation;
  }

  public function angleOf(x:Float, y:Float):Float
    return SketchGeometry.eccentricAngle([cx, cy], major, minor, direction, [x, y]);
}

/** Curve-aware validation and exact native construction of solved profile boundaries. */
class SketchProfile {
  public static function build(authored:ConstrainedSketch, solved:SolvedSketch):Sketch {
    // Ellipses and splines are found and joined by the native arrangement (the tolerance chaining below knows lines, arcs and circles): the regions an even-odd fill fills.
    for (entity in authored.viewEntities()) {
      if (!entity.construction && (entity.kind == "ellipse" || entity.kind == "ellipseArc" || entity.kind == "spline"
        || entity.kind == "conic")) {
        return fromFilledRegions(authored, solved);
      }
    }
    return geometry(authored, solved).build();
  }

  /** Validate once and expose exact, canonical regions without recognising a native face. */
  public static function geometry(authored:ConstrainedSketch, solved:SolvedSketch):ProfileGeometry {
    final data = collect(authored, solved);
    final canonical = data.canonical;
    final tolerance = data.tolerance;
    final segments = data.segments;
    final circles = data.circles;
    final boundaries:Array<ProfileBoundary> = [];
    for (loop in connectedChains(segments, tolerance))
      boundaries.push(chainBoundary(loop, canonical, tolerance));
    for (circle in circles)
      boundaries.push(circleBoundary(circle, canonical, tolerance));
    validateIntersections(boundaries, tolerance);
    classifyNesting(boundaries, tolerance);
    final regions:Array<ProfileRegion> = [];
    for (index in 0...boundaries.length) {
      if (boundaries[index].depth % 2 != 0)
        continue;
      final holes:Array<Array<ProfileCurve>> = [];
      for (candidate in 0...boundaries.length) {
        if (boundaries[candidate].parent == index && boundaries[candidate].depth % 2 == 1)
          holes.push(curveData(boundaries[candidate], canonical));
      }
      final ids = boundaries[index].entityIds.copy();
      std.Comparison.sort(ids);
      regions.push(ProfileRegion("r." + ids.join("+"), curveData(boundaries[index], canonical), holes));
    }
    return ProfileGeometry(authored.plane, regions);
  }

  private static function collect(authored:ConstrainedSketch, solved:SolvedSketch):{
    canonical:SolvedSketch, tolerance:Float, segments:Array<ProfileSegment>, circles:Array<SketchEntity>
  } {
    final factor = LengthUnit.tryMillimetresPerUnit(authored.units);
    if (factor == null)
      throw ProfileError("invalid", [], "unsupported sketch length unit: " + authored.units);
    final canonical = toMillimetres(authored, solved, factor);
    final scale = modelScale(authored, canonical);
    final tolerance = Math.max(authored.settings.tolerance * factor * Math.max(1, scale) * 10,
      1e-8 * Math.max(1, scale));
    final segments:Array<ProfileSegment> = [];
    final circles:Array<SketchEntity> = [];
    for (entity in authored.entities()) {
      if (entity.construction)
        continue;
      if (entity.kind == "circle") {
        circles.push(entity);
      } else if (entity.kind == "line") {
        final second = entity.second;
        if (second == null)
          throw ProfileError("invalid", [entity.id], "line is missing its end point");
        segments.push(ProfileSegment(entity, canonical.point(entity.first), canonical.point(second)));
      } else if (entity.kind == "arc") {
        final second = entity.second;
        final third = entity.third;
        if (second == null || third == null)
          throw ProfileError("invalid", [entity.id], "arc is missing an end point");
        segments.push(ProfileSegment(entity, canonical.point(second), canonical.point(third)));
      } else {
        throw ProfileError("invalid", [entity.id], "paths require lines and circular arcs");
      }
    }
    if (segments.length == 0 && circles.length == 0)
      throw ProfileError("empty", [], "sketch has no profile geometry");

    return {canonical: canonical, tolerance: tolerance, segments: segments, circles: circles};
  }

  /** Traverse one open chain from an endpoint. The first authored segment sets travel direction. */
  public static function openPath(authored:ConstrainedSketch, solved:SolvedSketch):Curve {
    final path = openBoundary(authored, solved);
    return makeCurve(path.boundary, authored.plane, path.solved);
  }

  /** The curves of `openPath` in travel order, in the sketch's own plane. */
  public static function openPathCurves(authored:ConstrainedSketch, solved:SolvedSketch):Array<ProfileCurve> {
    final path = openBoundary(authored, solved);
    return curveData(path.boundary, path.solved);
  }

  private static function openBoundary(authored:ConstrainedSketch, solved:SolvedSketch):{
    boundary:ProfileBoundary,
    solved:SolvedSketch
  } {
    final data = collect(authored, solved);
    final segments = data.segments;
    final tolerance = data.tolerance;
    if (data.circles.length > 0) throw ProfileError("closed", [], "An open path cannot contain circles");
    final first = segments[0];
    var start = -1;
    var reverse = false;
    var ends = 0;
    for (i => segment in segments) {
      if (near(segment.start, segment.end, tolerance))
        throw ProfileError("invalid", [segment.entity.id], "Zero-length path segment");
      for (point in [segment.start, segment.end]) {
        var degree = 0;
        for (other in segments) {
          if (near(point, other.start, tolerance)) degree++;
          if (near(point, other.end, tolerance)) degree++;
        }
        if (degree > 2) throw ProfileError("branching", [segment.entity.id], "A path cannot branch");
        if (degree == 1) {
          if (ends == 0) {
            start = i;
            reverse = point == segment.end;
          }
          ends++;
        }
      }
    }
    if (ends != 2) throw ProfileError("invalid", ids(segments), "Draw one connected path with two open ends");
    final seed = segments[start];
    segments[start] = first;
    segments[0] = reverse ? seed.flip() : seed;
    final chain = connectedChains(segments, tolerance, true)[0];
    if (chain.find(s -> s.entity == first.entity && s.reversed) != null) {
      chain.reverse();
      for (i => segment in chain) chain[i] = segment.flip();
    }
    return {boundary: chainBoundary(chain, data.canonical, tolerance, false), solved: data.canonical};
  }

  private static function curveData(boundary:ProfileBoundary, solved:SolvedSketch):Array<ProfileCurve> {
    if (boundary.circle != null) {
      final entity = boundary.circle;
      final center = solved.point(entity.first);
      final radius = solved.radius(entity.id);
      final start = Vector(center[0] + radius, center[1]);
      return [ProfileCurve(entity.id, start, start, {
        center: Vector(center[0], center[1]),
        radius: radius,
        startAngle: 0,
        sweep: 2 * Math.PI
      })];
    }
    final segments = boundary.segments;
    if (segments == null)
      return [];
    final result:Array<ProfileCurve> = [];
    for (segment in segments) {
      final start = Vector(segment.start[0], segment.start[1]);
      final end = Vector(segment.end[0], segment.end[1]);
      final entity = segment.entity;
      if (entity.kind == "line") {
        result.push(ProfileCurve(entity.id, start, end));
      }
      else {
        final center = solved.point(entity.first);
        final delta = arcDelta(entity, solved);
        final startAngle = arcAngle(entity, solved, segment.reversed);
        result.push(ProfileCurve(entity.id, start, end, {
          center: Vector(center[0], center[1]),
          radius: solved.radius(entity.id),
          startAngle: startAngle,
          sweep: segment.reversed ? -delta : delta
        }));
      }
    }
    return result;
  }

  /**
    The face (or faces, combined) of the given regions of a solved sketch (see `SketchGeometry.regions`), with holes
    where a region has them. Unlike `build`, curves may cross and overlap: each region is a face of its own. Edges are
    named `e.<entity>` (with `.k` where the entity is split) and each face by its region's name.
   */
  public static function fromRegions(authored:ConstrainedSketch, solved:SolvedSketch,
      regions:ReadonlyArray<SketchRegion>):Sketch {
    final factor = LengthUnit.tryMillimetresPerUnit(authored.units);
    if (factor == null)
      throw ProfileError("invalid", [], "unsupported sketch length unit: " + authored.units);
    if (regions.length == 0)
      throw ProfileError("empty", [], "no regions to build a profile from");
    final plane = authored.plane;
    final frames = Map<String, EllipseFrame>();
    for (entity in authored.viewEntities()) {
      if (entity.kind == "ellipse" || entity.kind == "ellipseArc") {
        final c = solved.viewPoint(entity.first);
        final m = solved.viewPoint(entity.second ?? throw "ellipse missing major point");
        frames.set(entity.id, EllipseFrame(c[0], c[1],
          Math.sqrt((m[0] - c[0]) * (m[0] - c[0]) + (m[1] - c[1]) * (m[1] - c[1])), solved.radius(entity.id),
          Math.atan2(m[1] - c[1], m[0] - c[0])));
      }
    }
    final splines = Map<String, SketchEntity>();
    for (entity in authored.viewEntities()) {
      if (entity.kind == "spline" || entity.kind == "conic")
        splines.set(entity.id, entity);
    }
    var result:Null<Sketch> = null;
    final curves:Array<Curve> = [];
    try {
      for (region in regions) {
        final loops = region.loops();
        var outer:Null<Curve> = null;
        final holes:Array<Curve> = [];
        for (index in 0...loops.length) {
          final curve = loopCurve(loops[index], plane, factor, frames, splines, solved);
          curves.push(curve);
          if (index == 0)
            outer = curve;
          else
            holes.push(curve);
        }
        if (outer == null)
          throw ProfileError("invalid", [], "region " + region.name + " has no outer boundary");
        final face = Sketch.named(Sketch.face(outer, holes, plane), region.name);
        if (result == null) {
          result = face;
        } else {
          defer face.close();
          final combined = result.combine(face);
          result.close();
          result = combined;
        }
      }
      for (curve in curves)
        curve.close();
      if (result == null)
        throw ProfileError("empty", [], "no regions to build a profile from");
      return result;
    } catch (error:Exception) {
      for (curve in curves)
        curve.close();
      result?.close();
      if ((error is ProfileError))
        throw error;
      throw ProfileError("invalid", [for (region in regions) region.name],
        "native region construction failed: " + '$error');
    }
  }

  /** The ellipse's own frame as a native curve: its plane (at the centre), the major direction in the world, and the radii in millimetres. */
  private static function ellipseCurve(frame:EllipseFrame, plane:Plane, factor:Float, full:Bool, from:Float,
      to:Float):Curve {
    final at = (x:Float, y:Float) -> world(plane, [x * factor, y * factor]);
    final centre = at(frame.cx, frame.cy);
    final major = at(frame.cx + Math.cos(frame.direction),
      frame.cy + Math.sin(frame.direction)).subtract(centre).normalized();
    return Curve.ellipse(Plane(centre, plane.xDirection, plane.normal), major, frame.major * factor,
      frame.minor * factor, full, from, to);
  }

  private static function counterclockwise(from:Float, to:Float):Float {
    final turn = (to - from) % (2 * Math.PI);
    return turn < 0 ? turn + 2 * Math.PI : turn;
  }

  private static function fromFilledRegions(authored:ConstrainedSketch, solved:SolvedSketch):Sketch {
    final geometry = SketchGeometry.build(authored, solved);
    final chosen:Array<SketchRegion> = [];
    {
      defer geometry.close();
      for (region in geometry.regions()) {
        if (region.filled())
          chosen.push(region);
      }
    }
    if (chosen.length == 0)
      throw ProfileError("empty", [], "the sketch encloses no region");
    return fromRegions(authored, solved, chosen);
  }

  private static function loopCurve(loop:Array<SketchRegionPiece>, plane:Plane, factor:Float,
      frames:Map<String, EllipseFrame>, splines:Map<String, SketchEntity>,
      solved:SolvedSketch):Curve {
    final at = (x:Float, y:Float) -> world(plane, [x * factor, y * factor]);
    if (loop.length == 1 && loop[0].kind == SketchRegionPiece.ELLIPSE) {
      final frame = frames.get(loop[0].entityId);
      if (frame == null) {
        throw ProfileError("invalid", [loop[0].entityId],
          "a region's boundary names an ellipse that is not in the sketch");
      }
      return Curve.named(ellipseCurve(frame, plane, factor, true, 0, 0), "e." + loop[0].token);
    }
    if (loop.length == 1 && loop[0].kind == SketchRegionPiece.CIRCLE) {
      final piece = loop[0];
      final cx = (piece.startX + piece.midX) / 2;
      final cy = (piece.startY + piece.midY) / 2;
      final radius = Math.sqrt((piece.startX - piece.midX) * (piece.startX - piece.midX) + (piece.startY - piece.midY)
        * (piece.startY - piece.midY)) / 2;
      final localPlane = Plane(at(cx, cy), plane.xDirection, plane.normal);
      return Curve.named(Curve.circle(radius * factor, localPlane), "e." + piece.token);
    }
    final parts:Array<Curve> = [];
    {
      defer {
        for (part in parts)
          part.close();
      }
      for (piece in loop) {
        var part:Curve;
        if (piece.kind == SketchRegionPiece.LINE) {
          part = Curve.line(at(piece.startX, piece.startY), at(piece.endX, piece.endY));
        } else if (piece.kind == SketchRegionPiece.SPLINE) {
          final spline = splines.get(piece.entityId);
          if (spline == null) {
            throw ProfileError("invalid", [piece.entityId],
              "a region's boundary names a spline that is not in the sketch");
          }
          // The piece may run against the curve; the edge's own direction does not matter to the wire.
          final low = Math.min(piece.startT, piece.endT);
          final high = Math.max(piece.startT, piece.endT);
          if (spline.kind == "conic") {
            final s = solved.viewPoint(spline.first);
            final pp = solved.viewPoint(spline.second ?? throw "conic missing apex point");
            final e = solved.viewPoint(spline.third ?? throw "conic missing end point");
            part = Curve.conic(at(s[0], s[1]), at(pp[0], pp[1]), at(e[0], e[1]),
              SketchConic.weight(solved.radius(spline.id)), low, high);
          } else {
            final poles = [for (id in spline.controls) at(solved.viewPoint(id)[0], solved.viewPoint(id)[1])];
            part = Curve.bspline(poles, spline.degree, low, high);
          }
        } else if (piece.kind == SketchRegionPiece.ELLIPSE_ARC) {
          final frame = frames.get(piece.entityId);
          if (frame == null) {
            throw ProfileError("invalid", [piece.entityId],
              "a region's boundary names an ellipse that is not in the sketch");
          }
          // The arc runs counterclockwise from one end to the other: the way round that contains the piece's middle.
          final from = frame.angleOf(piece.startX, piece.startY);
          final to = frame.angleOf(piece.endX, piece.endY);
          final middle = frame.angleOf(piece.midX, piece.midY);
          final sweep = counterclockwise(from, to);
          if (counterclockwise(from, middle) <= sweep)
            part = ellipseCurve(frame, plane, factor, false, from, from + sweep);
          else
            part = ellipseCurve(frame, plane, factor, false, to, to + counterclockwise(to, from));
        } else {
          part = Curve.arc(at(piece.startX, piece.startY), at(piece.midX, piece.midY), at(piece.endX, piece.endY));
        }
        parts.push(Curve.named(part, "e." + piece.token));
      }
      final wire = Curve.wire(parts);
      return wire;
    }
  }

  private static function toMillimetres(authored:ConstrainedSketch, solved:SolvedSketch, factor:Float):SolvedSketch {
    final coordinates:Map<String, Array<Float>> = Map();
    for (point in authored.points()) {
      final value = solved.point(point.id);
      coordinates.set(point.id, [value[0] * factor, value[1] * factor]);
    }
    final radii:Map<String, Float> = Map();
    for (entity in authored.entities()) {
      if (entity.kind == "circle" || entity.kind == "arc")
        radii.set(entity.id, solved.radius(entity.id) * factor);
    }
    return SolvedSketch(coordinates, radii, solved.diagnostic);
  }

  private static function chainBoundary(loop:Array<ProfileSegment>, solved:SolvedSketch,
      tolerance:Float, closed:Bool = true):ProfileBoundary {
    final polyline:Array<Array<Float>> = [];
    var signedArea = 0.0;
    for (segment in loop) {
      if (segment.entity.kind == "line") {
        appendPoint(polyline, segment.start, tolerance);
        signedArea += cross(segment.start, segment.end) / 2;
        continue;
      }
      final entity = segment.entity;
      final center = solved.point(entity.first);
      final radius = solved.radius(entity.id);
      var delta = arcDelta(entity, solved);
      var startAngle = arcAngle(entity, solved, false);
      if (segment.reversed) {
        startAngle = arcAngle(entity, solved, true);
        delta = -delta;
      }
      final steps = arcSteps(radius, Math.abs(delta), tolerance);
      for (index in 0...steps)
        appendPoint(polyline, arcPoint(center, radius, startAngle + delta * index / steps), tolerance);
      signedArea += (center[0] * (segment.end[1] - segment.start[1])
        - center[1] * (segment.end[0] - segment.start[0]) + radius * radius * delta) / 2;
    }
    appendPoint(polyline, loop[loop.length - 1].end, tolerance);
    final entityIds = ids(loop);
    rejectSelfIntersection(polyline, entityIds, tolerance, closed);
    return ProfileBoundary(loop, null, polyline, Math.abs(signedArea), entityIds);
  }

  private static function circleBoundary(entity:SketchEntity, solved:SolvedSketch, tolerance:Float):ProfileBoundary {
    final center = solved.point(entity.first);
    final radius = solved.radius(entity.id);
    final count = arcSteps(radius, 2 * Math.PI, tolerance);
    final polyline:Array<Array<Float>> = [];
    for (index in 0...count)
      polyline.push(arcPoint(center, radius, 2 * Math.PI * index / count));
    polyline.push(polyline[0]);
    return ProfileBoundary(null, entity, polyline, Math.PI * radius * radius, [entity.id]);
  }

  private static function classifyNesting(boundaries:Array<ProfileBoundary>, tolerance:Float):Void {
    for (index in 0...boundaries.length) {
      final sample = interiorPoint(boundaries[index].polyline);
      var best = -1;
      var bestArea = Math.POSITIVE_INFINITY;
      for (candidate in 0...boundaries.length) {
        if (candidate == index || boundaries[candidate].area <= boundaries[index].area + tolerance * tolerance)
          continue;
        if (boundaries[candidate].area < bestArea && pointIn(boundaries[candidate].polyline, sample, tolerance)) {
          best = candidate;
          bestArea = boundaries[candidate].area;
        }
      }
      boundaries[index].parent = best;
    }
    for (index in 0...boundaries.length) {
      var depth = 0;
      var parent = boundaries[index].parent;
      var guard = 0;
      while (parent >= 0) {
        depth++;
        parent = boundaries[parent].parent;
        guard++;
        if (guard > boundaries.length)
          throw ProfileError("ambiguous", boundaries[index].entityIds, "cyclic profile nesting");
      }
      boundaries[index].depth = depth;
    }
  }

  private static function validateIntersections(boundaries:Array<ProfileBoundary>, tolerance:Float):Void {
    for (first in 0...boundaries.length) {
      final a = boundaries[first];
      final aMaxSeg = maxSegmentSpan(a.polyline);
      for (second in (first + 1)...boundaries.length) {
        final b = boundaries[second];
        final padding = tolerance * Math.max(1.0, Math.max(aMaxSeg, maxSegmentSpan(b.polyline)));
        if (a.maxX + padding < b.minX - padding || b.maxX + padding < a.minX - padding
          || a.maxY + padding < b.minY - padding || b.maxY + padding < a.minY - padding) {
          continue;
        }
        if (polylinesIntersect(a.polyline, b.polyline, tolerance)) {
          throw ProfileError("overlapping", a.entityIds.concat(b.entityIds),
            "profile boundaries overlap or touch");
        }
      }
    }
  }

  private static function maxSegmentSpan(polyline:Array<Array<Float>>):Float {
    var best = 0.0;
    for (index in 0...(polyline.length - 1)) {
      final p = polyline[index];
      final q = polyline[index + 1];
      final dx = Math.abs(q[0] - p[0]);
      final dy = Math.abs(q[1] - p[1]);
      if (dx > best) best = dx;
      if (dy > best) best = dy;
    }
    return best;
  }

  private static function makeCurve(boundary:ProfileBoundary, plane:Plane, solved:SolvedSketch):Curve {
    if (boundary.circle != null) {
      final entity = boundary.circle;
      final center = solved.point(entity.first);
      final localPlane = Plane(world(plane, center), plane.xDirection, plane.normal);
      return Curve.named(Curve.circle(solved.radius(entity.id), localPlane), "e." + entity.id);
    }
    final segments = boundary.segments;
    if (segments == null)
      throw ProfileError("invalid", boundary.entityIds, "profile boundary has no segments");
    final parts:Array<Curve> = [];
    {
      defer {
        for (part in parts)
          part.close();
      }
      for (segment in segments) {
        if (segment.entity.kind == "line") {
          parts.push(Curve.named(Curve.line(world(plane, segment.start), world(plane, segment.end)),
            "e." + segment.entity.id));
          continue;
        }
        final entity = segment.entity;
        final center = solved.point(entity.first);
        final radius = solved.radius(entity.id);
        var delta = arcDelta(entity, solved);
        var startAngle = arcAngle(entity, solved, false);
        if (segment.reversed) {
          startAngle = arcAngle(entity, solved, true);
          delta = -delta;
        }
        parts.push(Curve.named(Curve.arc(world(plane, segment.start),
          world(plane, arcPoint(center, radius, startAngle + delta / 2)),
          world(plane, segment.end)), "e." + entity.id));
      }
      final wire = Curve.wire(parts);
      return wire;
    }
  }

  private static function connectedChains(segments:Array<ProfileSegment>, tolerance:Float,
      open:Bool = false):Array<Array<ProfileSegment>> {
    final loops:Array<Array<ProfileSegment>> = [];
    final used:Array<Bool> = [];
    for (_ in segments)
      used.push(false);
    for (index in 0...segments.length) {
      if (used[index])
        continue;
      final loop:Array<ProfileSegment> = [];
      var current = index;
      final start = segments[index].start;
      var end = segments[index].end;
      while (true) {
        used[current] = true;
        loop.push(segments[current]);
        if (near(end, start, tolerance))
          break;
        var found = -1;
        var reversed = false;
        var count = 0;
        for (candidate in 0...segments.length) {
          if (used[candidate])
            continue;
          if (near(segments[candidate].start, end, tolerance)) {
            found = candidate;
            reversed = false;
            count++;
          } else if (near(segments[candidate].end, end, tolerance)) {
            found = candidate;
            reversed = true;
            count++;
          }
        }
        if (count == 0 && open) {
          if (loop.length != segments.length) {
            throw ProfileError("disconnected", ids(loop),
              "Path has disconnected geometry");
          }
          break;
        }
        if (count == 0)
          throw ProfileError("open", ids(loop), "open boundary near entity " + segments[current].entity.id);
        if (count > 1) {
          throw ProfileError("branching", ids(loop),
            "branching boundary near entity " + segments[current].entity.id);
        }
        current = found;
        if (reversed) segments[current] = segments[current].flip();
        end = segments[current].end;
      }
      loops.push(loop);
    }
    return loops;
  }

  private static function rejectSelfIntersection(polyline:Array<Array<Float>>, entityIds:Array<String>,
      tolerance:Float, closed:Bool = true):Void {
    final count = polyline.length - 1;
    for (first in 0...count) {
      for (second in (first + 1)...count) {
        if (second == first + 1 || (closed && first == 0 && second == count - 1))
          continue;
        if (segmentsIntersect(polyline[first], polyline[first + 1], polyline[second], polyline[second + 1], tolerance))
          throw ProfileError("self-intersecting", entityIds, "self-intersecting profile boundary");
      }
    }
  }

  private static function polylinesIntersect(first:Array<Array<Float>>, second:Array<Array<Float>>,
      tolerance:Float):Bool {
    for (a in 0...(first.length - 1)) {
      for (b in 0...(second.length - 1)) {
        if (segmentsIntersect(first[a], first[a + 1], second[b], second[b + 1], tolerance))
          return true;
      }
    }
    return false;
  }

  private static function segmentsIntersect(a:Array<Float>, b:Array<Float>, c:Array<Float>, d:Array<Float>,
      tolerance:Float):Bool {
    // Most pairs in a discretized profile are spatially separate. Reject those
    // before doing the intersection math.
    final ax = a[0];
    final ay = a[1];
    final bx = b[0];
    final by = b[1];
    final cx = c[0];
    final cy = c[1];
    final dx = d[0];
    final dy = d[1];
    final abX = bx - ax;
    final abY = by - ay;
    final cdX = dx - cx;
    final cdY = dy - cy;
    var span = Math.abs(abX);
    var t = Math.abs(abY);
    if (t > span) span = t;
    t = Math.abs(cdX);
    if (t > span) span = t;
    t = Math.abs(cdY);
    if (t > span) span = t;
    var padding = tolerance * span;
    if (tolerance > padding) padding = tolerance;
    final aMaxX = ax > bx ? ax : bx;
    final cMinX = cx < dx ? cx : dx;
    if (aMaxX + padding < cMinX - padding) return false;
    final cMaxX = cx > dx ? cx : dx;
    final aMinX = ax < bx ? ax : bx;
    if (cMaxX + padding < aMinX - padding) return false;
    final aMaxY = ay > by ? ay : by;
    final cMinY = cy < dy ? cy : dy;
    if (aMaxY + padding < cMinY - padding) return false;
    final cMaxY = cy > dy ? cy : dy;
    final aMinY = ay < by ? ay : by;
    if (cMaxY + padding < aMinY - padding) return false;
    final denominator = abX * cdY - abY * cdX;
    if (Math.abs(denominator) <= tolerance) {
      return pointSegmentDistanceXY(ax, ay, cx, cy, dx, dy) <= tolerance
        || pointSegmentDistanceXY(bx, by, cx, cy, dx, dy) <= tolerance
        || pointSegmentDistanceXY(cx, cy, ax, ay, bx, by) <= tolerance
        || pointSegmentDistanceXY(dx, dy, ax, ay, bx, by) <= tolerance;
    }
    final acX = cx - ax;
    final acY = cy - ay;
    final u = (acX * cdY - acY * cdX) / denominator;
    final v = (acX * abY - acY * abX) / denominator;
    return u >= -tolerance && u <= 1 + tolerance && v >= -tolerance && v <= 1 + tolerance;
  }

  private static function pointSegmentDistanceXY(px:Float, py:Float, sx:Float, sy:Float, ex:Float, ey:Float):Float {
    final dx = ex - sx;
    final dy = ey - sy;
    final lengthSquared = dx * dx + dy * dy;
    if (lengthSquared == 0) {
      final qx = px - sx;
      final qy = py - sy;
      return Math.sqrt(qx * qx + qy * qy);
    }
    var parameter = ((px - sx) * dx + (py - sy) * dy) / lengthSquared;
    if (parameter < 0) parameter = 0;
    else if (parameter > 1) parameter = 1;
    final rx = px - (sx + parameter * dx);
    final ry = py - (sy + parameter * dy);
    return Math.sqrt(rx * rx + ry * ry);
  }

  private static function pointIn(polyline:Array<Array<Float>>, point:Array<Float>, tolerance:Float):Bool {
    final px = point[0];
    final py = point[1];
    for (index in 0...(polyline.length - 1)) {
      final a = polyline[index];
      final b = polyline[index + 1];
      if (pointSegmentDistanceXY(px, py, a[0], a[1], b[0], b[1]) <= tolerance)
        return false;
    }
    var inside = false;
    var previous = polyline.length - 2;
    for (index in 0...(polyline.length - 1)) {
      final current = polyline[index];
      final prior = polyline[previous];
      if ((current[1] > py) != (prior[1] > py)
        && px < (prior[0] - current[0]) * (py - current[1]) / (prior[1] - current[1]) + current[0]) {
        inside = !inside;
      }
      previous = index;
    }
    return inside;
  }

  private static function interiorPoint(polyline:Array<Array<Float>>):Array<Float> {
    var x = 0.0;
    var y = 0.0;
    final count = polyline.length - 1;
    for (index in 0...count) {
      x += polyline[index][0];
      y += polyline[index][1];
    }
    final center = [x / count, y / count];
    if (pointIn(polyline, center, 0))
      return center;
    for (index in 0...count) {
      final candidate = [(polyline[index][0] + center[0]) / 2, (polyline[index][1] + center[1]) / 2];
      if (pointIn(polyline, candidate, 0))
        return candidate;
    }
    return polyline[0];
  }

  private static function modelScale(authored:ConstrainedSketch, solved:SolvedSketch):Float {
    var scale = 1.0;
    for (point in authored.points()) {
      final value = solved.point(point.id);
      scale = Math.max(scale, Math.max(Math.abs(value[0]), Math.abs(value[1])));
    }
    for (entity in authored.entities()) {
      if (entity.kind == "circle" || entity.kind == "arc")
        scale = Math.max(scale, solved.radius(entity.id));
    }
    return scale;
  }

  /** The angle about the arc's centre of its start point, or of its end point when `end`. */
  private static function arcAngle(entity:SketchEntity, solved:SolvedSketch, end:Bool):Float {
    final center = solved.point(entity.first);
    final at = solved.point((end ? entity.third : entity.second) ?? throw "arc missing endpoint");
    return Math.atan2(at[1] - center[1], at[0] - center[0]);
  }

  private static function arcDelta(entity:SketchEntity, solved:SolvedSketch):Float {
    var delta = arcAngle(entity, solved, true) - arcAngle(entity, solved, false);
    if (entity.clockwise) {
      while (delta >= 0)
        delta -= 2 * Math.PI;
    } else {
      while (delta <= 0)
        delta += 2 * Math.PI;
    }
    return delta;
  }

  private static function arcSteps(radius:Float, sweep:Float, tolerance:Float):Int {
    final target = Math.max(tolerance, radius * 1e-4);
    final step = Math.sqrt(8 * target / Math.max(radius, 1e-12));
    return Math.max(8, Math.min(512, Math.ceil(sweep / Math.max(step, 0.01)))).toInt();
  }

  private static function arcPoint(center:Array<Float>, radius:Float, angle:Float):Array<Float> {
    return [center[0] + radius * Math.cos(angle), center[1] + radius * Math.sin(angle)];
  }

  private static function appendPoint(values:Array<Array<Float>>, point:Array<Float>, tolerance:Float):Void {
    if (values.length == 0 || !near(values[values.length - 1], point, tolerance))
      values.push(point);
  }

  private static function world(plane:Plane, point:Array<Float>):Vector {
    return plane.toWorld(Vector(point[0], point[1]));
  }

  private static function near(first:Array<Float>, second:Array<Float>, tolerance:Float):Bool {
    return distance(first, second) <= tolerance;
  }

  private static function distance(first:Array<Float>, second:Array<Float>):Float {
    final x = first[0] - second[0];
    final y = first[1] - second[1];
    return Math.sqrt(x * x + y * y);
  }

  private static function cross(first:Array<Float>, second:Array<Float>):Float {
    return first[0] * second[1] - first[1] * second[0];
  }

  private static function ids(loop:Array<ProfileSegment>):Array<String> {
    final result:Array<String> = [];
    for (segment in loop)
      result.push(segment.entity.id);
    return result;
  }
}
