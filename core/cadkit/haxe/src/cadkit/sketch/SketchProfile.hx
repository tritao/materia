package cadkit.sketch;

import cadkit.modeling.Curve;
import cadkit.modeling.Plane;
import cadkit.modeling.Sketch;
import cadkit.modeling.Vector;
import spatialkit.LengthUnit;
import std.collections.ReadonlyArray;

private class ProfileSegment {
  public final entity:SketchEntity;
  public final start:Array<Float>;
  public final end:Array<Float>;
  public final reversed:Bool;

  public function new(entity:SketchEntity, start:Array<Float>, end:Array<Float>, reversed:Bool = false) {
    this.entity = entity;
    this.start = start;
    this.end = end;
    this.reversed = reversed;
  }

  public function flip():ProfileSegment return new ProfileSegment(entity, end, start, !reversed);
}

private class ProfileBoundary {
  public final segments:Null<Array<ProfileSegment>>;
  public final circle:Null<SketchEntity>;
  public final polyline:Array<Array<Float>>;
  public final area:Float;
  public final entityIds:Array<String>;
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public var parent:Int;
  public var depth:Int;

  public function new(segments:Null<Array<ProfileSegment>>, circle:Null<SketchEntity>, polyline:Array<Array<Float>>,
      area:Float,
      entityIds:Array<String>) {
    this.segments = segments;
    this.circle = circle;
    this.polyline = polyline;
    this.area = area;
    this.entityIds = entityIds;
    var loX = 1e300;
    var hiX = -1e300;
    var loY = 1e300;
    var hiY = -1e300;
    for (point in polyline) {
      var px = point[0];
      var py = point[1];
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
  public final cx:Float;
  public final cy:Float;
  public final major:Float;
  public final minor:Float;
  public final direction:Float;

  public function new(cx:Float, cy:Float, along:Float, across:Float, rotation:Float) {
    this.cx = cx;
    this.cy = cy;
    var swapped = across > along;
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
    for (entity in authored.viewEntities())
      if (!entity.construction && (entity.kind == "ellipse" || entity.kind == "ellipseArc" || entity.kind == "spline"
        || entity.kind == "conic"))
        return fromFilledRegions(authored, solved);
    return geometry(authored, solved).build();
  }

  /** Validate once and expose exact, canonical regions without recognising a native face. */
  public static function geometry(authored:ConstrainedSketch, solved:SolvedSketch):ProfileGeometry {
    final data = collect(authored, solved);
    final canonical = data.canonical, tolerance = data.tolerance;
    final segments = data.segments, circles = data.circles;
    var boundaries:Array<ProfileBoundary> = [];
    for (loop in connectedChains(segments, tolerance))
      boundaries.push(chainBoundary(loop, canonical, tolerance));
    for (circle in circles)
      boundaries.push(circleBoundary(circle, canonical, tolerance));
    validateIntersections(boundaries, tolerance);
    classifyNesting(boundaries, tolerance);
    var regions:Array<ProfileRegion> = [];
    for (index in 0...boundaries.length) {
      if (boundaries[index].depth % 2 != 0)
        continue;
      var holes:Array<Array<ProfileCurve>> = [];
      for (candidate in 0...boundaries.length)
        if (boundaries[candidate].parent == index && boundaries[candidate].depth % 2 == 1)
          holes.push(curveData(boundaries[candidate], canonical));
      var ids = boundaries[index].entityIds.copy();
      std.Comparison.sort(ids);
      regions.push(new ProfileRegion("r." + ids.join("+"), curveData(boundaries[index], canonical), holes));
    }
    return new ProfileGeometry(authored.plane, regions);
  }

  private static function collect(authored:ConstrainedSketch, solved:SolvedSketch):{
    canonical:SolvedSketch, tolerance:Float, segments:Array<ProfileSegment>, circles:Array<SketchEntity>
  } {
    var factor = LengthUnit.tryMillimetresPerUnit(authored.units);
    if (factor == null)
      throw new ProfileError("invalid", [], "unsupported sketch length unit: " + authored.units);
    var canonical = toMillimetres(authored, solved, factor);
    var scale = modelScale(authored, canonical);
    var tolerance = Math.max(authored.settings.tolerance * factor * Math.max(1, scale) * 10,
      1e-8 * Math.max(1, scale));
    var segments:Array<ProfileSegment> = [];
    var circles:Array<SketchEntity> = [];
    for (entity in authored.entities()) {
      if (entity.construction)
        continue;
      if (entity.kind == "circle") {
        circles.push(entity);
      } else if (entity.kind == "line") {
        var second = entity.second;
        if (second == null)
          throw new ProfileError("invalid", [entity.id], "line is missing its end point");
        segments.push(new ProfileSegment(entity, canonical.point(entity.first), canonical.point(second)));
      } else if (entity.kind == "arc") {
        var second = entity.second;
        var third = entity.third;
        if (second == null || third == null)
          throw new ProfileError("invalid", [entity.id], "arc is missing an end point");
        segments.push(new ProfileSegment(entity, canonical.point(second), canonical.point(third)));
      } else throw new ProfileError("invalid", [entity.id], "paths require lines and circular arcs");
    }
    if (segments.length == 0 && circles.length == 0)
      throw new ProfileError("empty", [], "sketch has no profile geometry");

    return {canonical: canonical, tolerance: tolerance, segments: segments, circles: circles};
  }

  /** Traverse one open chain from an endpoint. The first authored segment sets travel direction. */
  public static function openPath(authored:ConstrainedSketch, solved:SolvedSketch):Curve {
    final data = collect(authored, solved);
    final segments = data.segments;
    final tolerance = data.tolerance;
    if (data.circles.length > 0) throw new ProfileError("closed", [], "An open path cannot contain circles");
    final first = segments[0];
    var start = -1;
    var reverse = false;
    var ends = 0;
    for (i => segment in segments) {
      if (near(segment.start, segment.end, tolerance))
        throw new ProfileError("invalid", [segment.entity.id], "Zero-length path segment");
      for (point in [segment.start, segment.end]) {
        var degree = 0;
        for (other in segments) {
          if (near(point, other.start, tolerance)) degree++;
          if (near(point, other.end, tolerance)) degree++;
        }
        if (degree > 2) throw new ProfileError("branching", [segment.entity.id], "A path cannot branch");
        if (degree == 1) {
          if (ends == 0) {
            start = i;
            reverse = point == segment.end;
          }
          ends++;
        }
      }
    }
    if (ends != 2) throw new ProfileError("invalid", ids(segments), "Draw one connected path with two open ends");
    final seed = segments[start];
    segments[start] = first;
    segments[0] = reverse ? seed.flip() : seed;
    final chain = connectedChains(segments, tolerance, true)[0];
    if (chain.find(s -> s.entity == first.entity && s.reversed) != null) {
      chain.reverse();
      for (i => segment in chain) chain[i] = segment.flip();
    }
    final boundary = chainBoundary(chain, data.canonical, tolerance, false);
    return makeCurve(boundary, authored.plane, data.canonical);
  }

  private static function curveData(boundary:ProfileBoundary, solved:SolvedSketch):Array<ProfileCurve> {
    if (boundary.circle != null) {
      var entity = boundary.circle;
      var center = solved.point(entity.first);
      var radius = solved.radius(entity.id);
      var start = new Vector(center[0] + radius, center[1]);
      return [new ProfileCurve(entity.id, start, start, new Vector(center[0], center[1]), radius, 0, 2 * Math.PI)];
    }
    var segments = boundary.segments;
    if (segments == null)
      return [];
    var result:Array<ProfileCurve> = [];
    for (segment in segments) {
      var start = new Vector(segment.start[0], segment.start[1]);
      var end = new Vector(segment.end[0], segment.end[1]);
      var entity = segment.entity;
      if (entity.kind == "line")
        result.push(new ProfileCurve(entity.id, start, end));
      else {
        var center = solved.point(entity.first);
        var delta = arcDelta(entity, solved);
        var startAngle = arcAngle(entity, solved, segment.reversed);
        result.push(new ProfileCurve(entity.id, start, end, new Vector(center[0], center[1]),
          solved.radius(entity.id), startAngle, segment.reversed ? -delta : delta));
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
    var factor = LengthUnit.tryMillimetresPerUnit(authored.units);
    if (factor == null)
      throw new ProfileError("invalid", [], "unsupported sketch length unit: " + authored.units);
    if (regions.length == 0)
      throw new ProfileError("empty", [], "no regions to build a profile from");
    var plane = authored.plane;
    var frames = new Map<String, EllipseFrame>();
    for (entity in authored.viewEntities())
      if (entity.kind == "ellipse" || entity.kind == "ellipseArc") {
        var c = solved.viewPoint(entity.first),
          m = solved.viewPoint(entity.second ?? throw "ellipse missing major point");
        frames.set(entity.id, new EllipseFrame(c[0], c[1],
          Math.sqrt((m[0] - c[0]) * (m[0] - c[0]) + (m[1] - c[1]) * (m[1] - c[1])), solved.radius(entity.id),
          Math.atan2(m[1] - c[1], m[0] - c[0])));
      }
    var splines = new Map<String, SketchEntity>();
    for (entity in authored.viewEntities())
      if (entity.kind == "spline" || entity.kind == "conic")
        splines.set(entity.id, entity);
    var result:Null<Sketch> = null;
    var curves:Array<Curve> = [];
    try {
      for (region in regions) {
        var loops = region.loops();
        var outer:Null<Curve> = null;
        var holes:Array<Curve> = [];
        for (index in 0...loops.length) {
          var curve = loopCurve(loops[index], plane, factor, frames, splines, solved);
          curves.push(curve);
          if (index == 0)
            outer = curve;
          else
            holes.push(curve);
        }
        if (outer == null)
          throw new ProfileError("invalid", [], "region " + region.name + " has no outer boundary");
        var face = Sketch.named(Sketch.face(outer, holes, plane), region.name);
        if (result == null) {
          result = face;
        } else {
          defer face.close();
          var combined = result.combine(face);
          result.close();
          result = combined;
        }
      }
      for (curve in curves)
        curve.close();
      if (result == null)
        throw new ProfileError("empty", [], "no regions to build a profile from");
      return result;
    } catch (error:Exception) {
      for (curve in curves)
        curve.close();
      if (result != null)
        result.close();
      if ((error is ProfileError))
        throw error;
      throw new ProfileError("invalid", [for (region in regions) region.name],
        "native region construction failed: " + '$error');
    }
  }

  /** The ellipse's own frame as a native curve: its plane (at the centre), the major direction in the world, and the radii in millimetres. */
  private static function ellipseCurve(frame:EllipseFrame, plane:Plane, factor:Float, full:Bool, from:Float,
      to:Float):Curve {
    var at = (x:Float, y:Float) -> world(plane, [x * factor, y * factor]);
    var centre = at(frame.cx, frame.cy);
    var major = at(frame.cx + Math.cos(frame.direction),
      frame.cy + Math.sin(frame.direction)).subtract(centre).normalized();
    return Curve.ellipse(new Plane(centre, plane.xDirection, plane.normal), major, frame.major * factor,
      frame.minor * factor, full, from, to);
  }

  private static function counterclockwise(from:Float, to:Float):Float {
    var turn = (to - from) % (2 * Math.PI);
    return turn < 0 ? turn + 2 * Math.PI : turn;
  }

  private static function fromFilledRegions(authored:ConstrainedSketch, solved:SolvedSketch):Sketch {
    var geometry = SketchGeometry.build(authored, solved);
    var chosen:Array<SketchRegion> = [];
    {
      defer geometry.close();
      for (region in geometry.regions())
        if (region.filled())
          chosen.push(region);
    }
    if (chosen.length == 0)
      throw new ProfileError("empty", [], "the sketch encloses no region");
    return fromRegions(authored, solved, chosen);
  }

  private static function loopCurve(loop:Array<SketchRegionPiece>, plane:Plane, factor:Float,
      frames:Map<String, EllipseFrame>, splines:Map<String, SketchEntity>,
      solved:SolvedSketch):Curve {
    var at = (x:Float, y:Float) -> world(plane, [x * factor, y * factor]);
    if (loop.length == 1 && loop[0].kind == SketchRegionPiece.ELLIPSE) {
      var frame = frames.get(loop[0].entityId);
      if (frame == null)
        throw new ProfileError("invalid", [loop[0].entityId],
          "a region's boundary names an ellipse that is not in the sketch");
      return Curve.named(ellipseCurve(frame, plane, factor, true, 0, 0), "e." + loop[0].token);
    }
    if (loop.length == 1 && loop[0].kind == SketchRegionPiece.CIRCLE) {
      var piece = loop[0];
      var cx = (piece.startX + piece.midX) / 2, cy = (piece.startY + piece.midY) / 2;
      var radius = Math.sqrt((piece.startX - piece.midX) * (piece.startX - piece.midX) + (piece.startY - piece.midY)
        * (piece.startY - piece.midY)) / 2;
      var localPlane = new Plane(at(cx, cy), plane.xDirection, plane.normal);
      return Curve.named(Curve.circle(radius * factor, localPlane), "e." + piece.token);
    }
    var parts:Array<Curve> = [];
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
          var spline = splines.get(piece.entityId);
          if (spline == null)
            throw new ProfileError("invalid", [piece.entityId],
              "a region's boundary names a spline that is not in the sketch");
          // The piece may run against the curve; the edge's own direction does not matter to the wire.
          var low = Math.min(piece.startT, piece.endT), high = Math.max(piece.startT, piece.endT);
          if (spline.kind == "conic") {
            var s = solved.viewPoint(spline.first),
              pp = solved.viewPoint(spline.second ?? throw "conic missing apex point"),
              e = solved.viewPoint(spline.third ?? throw "conic missing end point");
            part = Curve.conic(at(s[0], s[1]), at(pp[0], pp[1]), at(e[0], e[1]),
              SketchConic.weight(solved.radius(spline.id)), low, high);
          } else {
            var poles = [for (id in spline.controls) at(solved.viewPoint(id)[0], solved.viewPoint(id)[1])];
            part = Curve.bspline(poles, spline.degree, low, high);
          }
        } else if (piece.kind == SketchRegionPiece.ELLIPSE_ARC) {
          var frame = frames.get(piece.entityId);
          if (frame == null)
            throw new ProfileError("invalid", [piece.entityId],
              "a region's boundary names an ellipse that is not in the sketch");
          // The arc runs counterclockwise from one end to the other: the way round that contains the piece's middle.
          var from = frame.angleOf(piece.startX, piece.startY),
            to = frame.angleOf(piece.endX, piece.endY),
            middle = frame.angleOf(piece.midX, piece.midY);
          var sweep = counterclockwise(from, to);
          if (counterclockwise(from, middle) <= sweep)
            part = ellipseCurve(frame, plane, factor, false, from, from + sweep);
          else
            part = ellipseCurve(frame, plane, factor, false, to, to + counterclockwise(to, from));
        } else {
          part = Curve.arc(at(piece.startX, piece.startY), at(piece.midX, piece.midY), at(piece.endX, piece.endY));
        }
        parts.push(Curve.named(part, "e." + piece.token));
      }
      var wire = Curve.wire(parts);
      return wire;
    }
  }

  private static function toMillimetres(authored:ConstrainedSketch, solved:SolvedSketch, factor:Float):SolvedSketch {
    var coordinates:Map<String, Array<Float>> = new Map();
    for (point in authored.points()) {
      var value = solved.point(point.id);
      coordinates.set(point.id, [value[0] * factor, value[1] * factor]);
    }
    var radii:Map<String, Float> = new Map();
    for (entity in authored.entities())
      if (entity.kind == "circle" || entity.kind == "arc")
        radii.set(entity.id, solved.radius(entity.id) * factor);
    return new SolvedSketch(coordinates, radii, solved.diagnostic);
  }

  private static function chainBoundary(loop:Array<ProfileSegment>, solved:SolvedSketch,
      tolerance:Float, closed:Bool = true):ProfileBoundary {
    var polyline:Array<Array<Float>> = [];
    var signedArea = 0.0;
    for (segment in loop) {
      if (segment.entity.kind == "line") {
        appendPoint(polyline, segment.start, tolerance);
        signedArea += cross(segment.start, segment.end) / 2;
        continue;
      }
      var entity = segment.entity;
      var center = solved.point(entity.first);
      var radius = solved.radius(entity.id);
      var delta = arcDelta(entity, solved);
      var startAngle = arcAngle(entity, solved, false);
      if (segment.reversed) {
        startAngle = arcAngle(entity, solved, true);
        delta = -delta;
      }
      var steps = arcSteps(radius, Math.abs(delta), tolerance);
      for (index in 0...steps)
        appendPoint(polyline, arcPoint(center, radius, startAngle + delta * index / steps), tolerance);
      signedArea += (center[0] * (segment.end[1] - segment.start[1])
        - center[1] * (segment.end[0] - segment.start[0]) + radius * radius * delta) / 2;
    }
    appendPoint(polyline, loop[loop.length - 1].end, tolerance);
    var entityIds = ids(loop);
    rejectSelfIntersection(polyline, entityIds, tolerance, closed);
    return new ProfileBoundary(loop, null, polyline, Math.abs(signedArea), entityIds);
  }

  private static function circleBoundary(entity:SketchEntity, solved:SolvedSketch, tolerance:Float):ProfileBoundary {
    var center = solved.point(entity.first);
    var radius = solved.radius(entity.id);
    var count = arcSteps(radius, 2 * Math.PI, tolerance);
    var polyline:Array<Array<Float>> = [];
    for (index in 0...count)
      polyline.push(arcPoint(center, radius, 2 * Math.PI * index / count));
    polyline.push(polyline[0]);
    return new ProfileBoundary(null, entity, polyline, Math.PI * radius * radius, [entity.id]);
  }

  private static function classifyNesting(boundaries:Array<ProfileBoundary>, tolerance:Float):Void {
    for (index in 0...boundaries.length) {
      var sample = interiorPoint(boundaries[index].polyline);
      var best = -1;
      var bestArea = 1e300;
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
          throw new ProfileError("ambiguous", boundaries[index].entityIds, "cyclic profile nesting");
      }
      boundaries[index].depth = depth;
    }
  }

  private static function validateIntersections(boundaries:Array<ProfileBoundary>, tolerance:Float):Void {
    for (first in 0...boundaries.length) {
      var a = boundaries[first];
      var aMaxSeg = maxSegmentSpan(a.polyline);
      for (second in (first + 1)...boundaries.length) {
        var b = boundaries[second];
        var padding = tolerance * Math.max(1.0, Math.max(aMaxSeg, maxSegmentSpan(b.polyline)));
        if (a.maxX + padding < b.minX - padding || b.maxX + padding < a.minX - padding
          || a.maxY + padding < b.minY - padding || b.maxY + padding < a.minY - padding)
          continue;
        if (polylinesIntersect(a.polyline, b.polyline, tolerance))
          throw new ProfileError("overlapping", a.entityIds.concat(b.entityIds),
            "profile boundaries overlap or touch");
      }
    }
  }

  private static function maxSegmentSpan(polyline:Array<Array<Float>>):Float {
    var best = 0.0;
    for (index in 0...(polyline.length - 1)) {
      var p = polyline[index];
      var q = polyline[index + 1];
      var dx = Math.abs(q[0] - p[0]);
      var dy = Math.abs(q[1] - p[1]);
      if (dx > best) best = dx;
      if (dy > best) best = dy;
    }
    return best;
  }

  private static function constructFaces(boundaries:Array<ProfileBoundary>, plane:Plane, solved:SolvedSketch):Sketch {
    var curves:Array<Curve> = [];
    var result:Null<Sketch> = null;
    try {
      for (boundary in boundaries)
        curves.push(makeCurve(boundary, plane, solved));
      for (index in 0...boundaries.length) {
        if (boundaries[index].depth % 2 != 0)
          continue;
        var holes:Array<Curve> = [];
        for (candidate in 0...boundaries.length)
          if (boundaries[candidate].parent == index && boundaries[candidate].depth % 2 == 1)
            holes.push(curves[candidate]);
        // Edges are named by their entities (makeCurve); a region by the entities of its outer loop.
        var regionIds = boundaries[index].entityIds.copy();
        std.Comparison.sort(regionIds);
        var face = Sketch.named(Sketch.face(curves[index], holes, plane), "r." + regionIds.join("+"));
        if (result == null) {
          result = face;
        } else {
          defer face.close();
          var combined = result.combine(face);
          result.close();
          result = combined;
        }
      }
      if (result == null)
        throw new ProfileError("ambiguous", allIds(boundaries), "profile has no outer boundary");
      for (curve in curves)
        curve.close();
      return result;
    } catch (error:Exception) {
      for (curve in curves)
        curve.close();
      if (result != null)
        result.close();
      if ((error is ProfileError))
        throw error;
      throw new ProfileError("invalid", allIds(boundaries), "native profile construction failed: " + '$error');
    }
  }

  private static function makeCurve(boundary:ProfileBoundary, plane:Plane, solved:SolvedSketch):Curve {
    if (boundary.circle != null) {
      var entity = boundary.circle;
      var center = solved.point(entity.first);
      var localPlane = new Plane(world(plane, center), plane.xDirection, plane.normal);
      return Curve.named(Curve.circle(solved.radius(entity.id), localPlane), "e." + entity.id);
    }
    var segments = boundary.segments;
    if (segments == null)
      throw new ProfileError("invalid", boundary.entityIds, "profile boundary has no segments");
    var parts:Array<Curve> = [];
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
        var entity = segment.entity;
        var center = solved.point(entity.first);
        var radius = solved.radius(entity.id);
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
      var wire = Curve.wire(parts);
      return wire;
    }
  }

  private static function connectedChains(segments:Array<ProfileSegment>, tolerance:Float,
      open:Bool = false):Array<Array<ProfileSegment>> {
    var loops:Array<Array<ProfileSegment>> = [];
    var used:Array<Bool> = [];
    for (_ in segments)
      used.push(false);
    for (index in 0...segments.length) {
      if (used[index])
        continue;
      var loop:Array<ProfileSegment> = [];
      var current = index;
      var start = segments[index].start;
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
          if (loop.length != segments.length) throw new ProfileError("disconnected", ids(loop),
            "Path has disconnected geometry");
          break;
        }
        if (count == 0)
          throw new ProfileError("open", ids(loop), "open boundary near entity " + segments[current].entity.id);
        if (count > 1)
          throw new ProfileError("branching", ids(loop),
            "branching boundary near entity " + segments[current].entity.id);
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
    var count = polyline.length - 1;
    for (first in 0...count) {
      for (second in (first + 1)...count) {
        if (second == first + 1 || (closed && first == 0 && second == count - 1))
          continue;
        if (segmentsIntersect(polyline[first], polyline[first + 1], polyline[second], polyline[second + 1], tolerance))
          throw new ProfileError("self-intersecting", entityIds, "self-intersecting profile boundary");
      }
    }
  }

  private static function polylinesIntersect(first:Array<Array<Float>>, second:Array<Array<Float>>,
      tolerance:Float):Bool {
    for (a in 0...(first.length - 1))
      for (b in 0...(second.length - 1))
        if (segmentsIntersect(first[a], first[a + 1], second[b], second[b + 1], tolerance))
          return true;
    return false;
  }

  private static function segmentsIntersect(a:Array<Float>, b:Array<Float>, c:Array<Float>, d:Array<Float>,
      tolerance:Float):Bool {
    // Most pairs in a discretized profile are spatially separate. Reject those
    // before doing the intersection math.
    var ax = a[0];
    var ay = a[1];
    var bx = b[0];
    var by = b[1];
    var cx = c[0];
    var cy = c[1];
    var dx = d[0];
    var dy = d[1];
    var abX = bx - ax;
    var abY = by - ay;
    var cdX = dx - cx;
    var cdY = dy - cy;
    var span = Math.abs(abX);
    var t = Math.abs(abY);
    if (t > span) span = t;
    t = Math.abs(cdX);
    if (t > span) span = t;
    t = Math.abs(cdY);
    if (t > span) span = t;
    var padding = tolerance * span;
    if (tolerance > padding) padding = tolerance;
    var aMaxX = ax > bx ? ax : bx;
    var cMinX = cx < dx ? cx : dx;
    if (aMaxX + padding < cMinX - padding) return false;
    var cMaxX = cx > dx ? cx : dx;
    var aMinX = ax < bx ? ax : bx;
    if (cMaxX + padding < aMinX - padding) return false;
    var aMaxY = ay > by ? ay : by;
    var cMinY = cy < dy ? cy : dy;
    if (aMaxY + padding < cMinY - padding) return false;
    var cMaxY = cy > dy ? cy : dy;
    var aMinY = ay < by ? ay : by;
    if (cMaxY + padding < aMinY - padding) return false;
    var denominator = abX * cdY - abY * cdX;
    if (Math.abs(denominator) <= tolerance)
      return pointSegmentDistanceXY(ax, ay, cx, cy, dx, dy) <= tolerance
        || pointSegmentDistanceXY(bx, by, cx, cy, dx, dy) <= tolerance
        || pointSegmentDistanceXY(cx, cy, ax, ay, bx, by) <= tolerance
        || pointSegmentDistanceXY(dx, dy, ax, ay, bx, by) <= tolerance;
    var acX = cx - ax;
    var acY = cy - ay;
    var u = (acX * cdY - acY * cdX) / denominator;
    var v = (acX * abY - acY * abX) / denominator;
    return u >= -tolerance && u <= 1 + tolerance && v >= -tolerance && v <= 1 + tolerance;
  }

  private static function pointSegmentDistanceXY(px:Float, py:Float, sx:Float, sy:Float, ex:Float, ey:Float):Float {
    var dx = ex - sx;
    var dy = ey - sy;
    var lengthSquared = dx * dx + dy * dy;
    if (lengthSquared == 0) {
      var qx = px - sx;
      var qy = py - sy;
      return Math.sqrt(qx * qx + qy * qy);
    }
    var parameter = ((px - sx) * dx + (py - sy) * dy) / lengthSquared;
    if (parameter < 0) parameter = 0;
    else if (parameter > 1) parameter = 1;
    var rx = px - (sx + parameter * dx);
    var ry = py - (sy + parameter * dy);
    return Math.sqrt(rx * rx + ry * ry);
  }

  private static function pointIn(polyline:Array<Array<Float>>, point:Array<Float>, tolerance:Float):Bool {
    var px = point[0];
    var py = point[1];
    for (index in 0...(polyline.length - 1)) {
      var a = polyline[index];
      var b = polyline[index + 1];
      if (pointSegmentDistanceXY(px, py, a[0], a[1], b[0], b[1]) <= tolerance)
        return false;
    }
    var inside = false;
    var previous = polyline.length - 2;
    for (index in 0...(polyline.length - 1)) {
      var current = polyline[index];
      var prior = polyline[previous];
      if ((current[1] > py) != (prior[1] > py)
        && px < (prior[0] - current[0]) * (py - current[1]) / (prior[1] - current[1]) + current[0])
        inside = !inside;
      previous = index;
    }
    return inside;
  }

  private static function interiorPoint(polyline:Array<Array<Float>>):Array<Float> {
    var x = 0.0;
    var y = 0.0;
    var count = polyline.length - 1;
    for (index in 0...count) {
      x += polyline[index][0];
      y += polyline[index][1];
    }
    var center = [x / count, y / count];
    if (pointIn(polyline, center, 0))
      return center;
    for (index in 0...count) {
      var candidate = [(polyline[index][0] + center[0]) / 2, (polyline[index][1] + center[1]) / 2];
      if (pointIn(polyline, candidate, 0))
        return candidate;
    }
    return polyline[0];
  }

  private static function modelScale(authored:ConstrainedSketch, solved:SolvedSketch):Float {
    var scale = 1.0;
    for (point in authored.points()) {
      var value = solved.point(point.id);
      scale = Math.max(scale, Math.max(Math.abs(value[0]), Math.abs(value[1])));
    }
    for (entity in authored.entities())
      if (entity.kind == "circle" || entity.kind == "arc")
        scale = Math.max(scale, solved.radius(entity.id));
    return scale;
  }

  /** The angle about the arc's centre of its start point, or of its end point when `end`. */
  private static function arcAngle(entity:SketchEntity, solved:SolvedSketch, end:Bool):Float {
    var center = solved.point(entity.first),
      at = solved.point((end ? entity.third : entity.second) ?? throw "arc missing endpoint");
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
    var target = Math.max(tolerance, radius * 1e-4);
    var step = Math.pow(8 * target / Math.max(radius, 1e-12), 0.5);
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
    return plane.toWorld(new Vector(point[0], point[1]));
  }

  private static function near(first:Array<Float>, second:Array<Float>, tolerance:Float):Bool {
    return distance(first, second) <= tolerance;
  }

  private static function distance(first:Array<Float>, second:Array<Float>):Float {
    var x = first[0] - second[0];
    var y = first[1] - second[1];
    return Math.sqrt(x * x + y * y);
  }

  private static function cross(first:Array<Float>, second:Array<Float>):Float {
    return first[0] * second[1] - first[1] * second[0];
  }

  private static function ids(loop:Array<ProfileSegment>):Array<String> {
    var result:Array<String> = [];
    for (segment in loop)
      result.push(segment.entity.id);
    return result;
  }

  private static function allIds(boundaries:Array<ProfileBoundary>):Array<String> {
    var result:Array<String> = [];
    for (boundary in boundaries)
      for (id in boundary.entityIds)
        result.push(id);
    return result;
  }
}
