package materia.cad.parametric;

import materia.cad.ElementNames;
import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.features.ExternalProjection;
import materia.cad.parametric.features.ExternalProjection.ProjectedCurve;
import materia.cad.sketch.FaceWorkplane;
import materia.spatial.Vec2;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** How a caller names the picked face. */
enum FaceSelector {
  /** A persistent `ElementMap` face name (or one of its aliases). */
  ByName(name:String);
  ByIndex(index:Int);
}

/** The shape of one boundary edge in face-local millimetres. */
enum FaceEdgeCurve {
  LineEdge;
  ArcEdge(center:Vec2, radius:Float, clockwise:Bool);
  CircleEdge(center:Vec2, radius:Float);
  /** A curve sketches cannot copy exactly; only its sampled polyline is known. */
  FreeformEdge;
}

/** One boundary edge, running from `start` to `end` along its loop. */
class FaceEdge {
  /** The edge's persistent name, or null when it is weak or not unique on the solid. */
  public final elementName:Null<String>;
  /** True when the loop runs against the edge's own direction. */
  public final againstEdge:Bool;
  /** Interior samples of a curved edge, in loop order. */
  public final samples:ReadonlyArray<Vec2>;

  public function new(public final curve:FaceEdgeCurve, public final start:Vec2, public final end:Vec2,
      ?samples:ReadonlyArray<Vec2>, ?elementName:String, againstEdge:Bool = false) {
    this.samples = samples ?? [];
    this.elementName = elementName;
    this.againstEdge = againstEdge;
  }

  /** The same edge walked the other way. */
  public function reversed():FaceEdge {
    final turned = switch curve {
      case ArcEdge(center, radius, clockwise): ArcEdge(center, radius, !clockwise);
      case LineEdge | CircleEdge(_, _) | FreeformEdge: curve;
    };
    final back = samples.copy();
    back.reverse();
    return FaceEdge(turned, end, start, back, elementName, !againstEdge);
  }
}

/** One closed boundary loop. Outer and inner loops alike run counterclockwise about the face normal. */
class FaceLoop {
  /** The loop as an open-ended polygon (the last point joins the first); curves are sampled. */
  public final points:ReadonlyArray<Vec2>;

  public function new(public final edges:ReadonlyArray<FaceEdge>) {
    final polygon:Array<Vec2> = [];
    for (edge in edges) {
      polygon.push(edge.start);
      for (sample in edge.samples) polygon.push(sample);
    }
    points = polygon;
  }

  /** Whether every edge is a line, arc or circle, so that a sketch can hold the loop without approximating it. */
  public var isExact:Bool {
    get return !edges.exists(edge -> edge.curve.match(FreeformEdge));
  }
}

/** What Push/Pull and Face Offset need to know about one planar face. Every length is in millimetres. */
class FaceProfileInfo {
  public final faceIndex:Int;
  /** The face's persistent name, or null when it only has a weak one. */
  public final elementName:Null<String>;
  public final origin:Vec3;
  /** Unit outward normal. */
  public final normal:Vec3;
  public final xAxis:Vec3;
  public final yAxis:Vec3;
  public final outer:FaceLoop;
  public final holes:ReadonlyArray<FaceLoop>;
  public final areaMm2:Float;
  /** Wall thickness: how far behind the face the nearest opposing parallel face lies; null when there is none. */
  public final oppositeFaceDistanceMm:Null<Float>;
  /** Whether nothing of the solid lies behind that opposing face, so that a cut through everything removes only this wall. */
  public final clearBeyondOpposite:Bool;

  public function new(spec:{
    faceIndex:Int,
    elementName:Null<String>,
    frame:Plane,
    mmPerUnit:Float,
    outer:FaceLoop,
    holes:ReadonlyArray<FaceLoop>,
    areaMm2:Float,
    opposite:Null<OppositeFace>
  }) {
    faceIndex = spec.faceIndex;
    elementName = spec.elementName;
    origin = vec(spec.frame.origin.scale(spec.mmPerUnit));
    normal = vec(spec.frame.normal);
    xAxis = vec(spec.frame.xDirection);
    yAxis = vec(spec.frame.yDirection);
    outer = spec.outer;
    holes = spec.holes;
    areaMm2 = spec.areaMm2;
    oppositeFaceDistanceMm = spec.opposite?.distanceMm;
    clearBeyondOpposite = spec.opposite?.clearBeyond ?? true;
  }

  /** Whether a sketch can hold the whole outline without approximating it. */
  public var isExact:Bool {
    get return outer.isExact && !holes.exists(loop -> !loop.isExact);
  }

  public function toWorld(point:Vec2):Vec3
    return origin.add(xAxis.scale(point.x)).add(yAxis.scale(point.y));

  public function toLocal(world:Vec3):Vec2 {
    final offset = world.sub(origin);
    return Vec2(offset.dot(xAxis), offset.dot(yAxis));
  }

  static function vec(value:Vector):Vec3 return Vec3(value.x, value.y, value.z);
}

/** The nearest parallel face looking back at a picked face through the solid. */
struct OppositeFace {
  public final faceIndex:Int;
  public final distanceMm:Float;
  /** Whether no other face reaches deeper behind the picked face's outline. */
  public final clearBeyond:Bool;
}

/** Optional units and sketch frame for `FaceTopologyQuery.extractFaceProfile`. */
typedef FaceProfileOptions = {
  /** Millimetres per model unit of the shape; 1 by default. */
  ?mmPerUnit:Float,
  /** The frame to report coordinates in, such as an attached sketch's workplane; must lie on the face. */
  ?frame:Plane
}

/** A face's extent on another face's axes, and its extent in depth behind that face. */
private struct ProjectedExtent {
  public final minX:Float;
  public final minY:Float;
  public final maxX:Float;
  public final maxY:Float;
  public final maxDepth:Float;

  public function overlaps(other:ProjectedExtent, tolerance:Float):Bool
    return Math.min(maxX, other.maxX) - Math.max(minX, other.minX) > tolerance
      && Math.min(maxY, other.maxY) - Math.max(minY, other.minY) > tolerance;
}

/**
 * Planar-face queries behind direct modeling: a face's workplane and boundary loops, the wall thickness behind it, and
 * exact 2D offsets of those loops. Every native handle is closed before a query returns.
 */
class FaceTopologyQuery {
  /** Chords sampled per full turn of a circular edge. */
  static inline final CIRCLE_SEGMENTS:Int = 64;
  static inline final FREEFORM_SEGMENTS:Int = 24;
  static inline final PARALLEL_COS:Float = 1.0 - 1e-8;
  /** An outward corner whose miter would reach further than this many offsets is bevelled instead. */
  static inline final MITER_LIMIT:Float = 4.0;

  /** The index `selector` picks on `shape`, or why it picks none. */
  public static function resolveFace(shape:Shape, selector:FaceSelector):Result<Int, String> {
    return switch selector {
      case ByIndex(index):
        index >= 0 && index < shape.subshapeCount(CadKit.ShapeKind.Face) ? Ok(index) : Err("Select a face again");
      case ByName(name):
        final found = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, name);
        found.state == ReferenceState.Resolved ? Ok(found.index) : Err('The face "$name" is not on this solid');
    };
  }

  /** The workplane, boundary loops, area and wall thickness of one planar face. */
  public static function extractFaceProfile(shape:Shape, selector:FaceSelector,
      ?options:FaceProfileOptions):Result<FaceProfileInfo, String> {
    final index = try resolveFace(shape, selector);
    final mm = options?.mmPerUnit ?? 1.0;
    try {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane) return Err("Select a flat face");
      final normal = Vector.fromNative(face.faceNormal()).normalized();
      final frame = options?.frame ?? FaceWorkplane.fromFace(face, FaceWorkplane.xForNormal(normal));
      final loops = try faceLoops(shape, face, frame, mm);
      var outer = 0;
      for (i in 1...loops.length) {
        if (Math.abs(signedArea(loops[i].points)) > Math.abs(signedArea(loops[outer].points))) outer = i;
      }
      final name = shape.elementName(CadKit.ShapeKind.Face, index);
      return Ok(FaceProfileInfo({
        faceIndex: index,
        elementName: ElementNames.isStrong(name) ? name : null,
        frame: frame,
        mmPerUnit: mm,
        outer: loops[outer],
        holes: [for (i in 0...loops.length) if (i != outer) loops[i]],
        areaMm2: face.faceArea() * mm * mm,
        opposite: oppositeOf(shape, index, face, frame, mm)
      }));
    } catch (failure:Exception) {
      return Err(failure.message);
    }
  }

  /**
   * The nearest planar face looking back at the picked one from behind it, whose projected bounds overlap the picked
   * face's: the wall thickness there. Null when the pick is not a flat face or nothing opposes it.
   */
  public static function findOppositeFace(shape:Shape, selector:FaceSelector,
      mmPerUnit:Float = 1.0):Null<OppositeFace> {
    final index = switch resolveFace(shape, selector) {
      case Ok(value): value;
      case Err(_): return null;
    };
    final face = shape.subshape(CadKit.ShapeKind.Face, index);
    defer face.close();
    if (face.surfaceKind() != CadKit.SurfaceKind.Plane) return null;
    final normal = Vector.fromNative(face.faceNormal()).normalized();
    return oppositeOf(shape, index, face, FaceWorkplane.fromFace(face, FaceWorkplane.xForNormal(normal)), mmPerUnit);
  }

  public static function findOppositeFaceDistance(shape:Shape, selector:FaceSelector, mmPerUnit:Float = 1.0):Null<Float>
    return findOppositeFace(shape, selector, mmPerUnit)?.distanceMm;

  static function oppositeOf(shape:Shape, index:Int, face:Shape, frame:Plane, mm:Float):Null<OppositeFace> {
    final picked = projectedExtent(face, frame);
    final tolerance = 1e-6 * Math.max(1.0, Math.max(picked.maxX - picked.minX, picked.maxY - picked.minY));
    var nearest = -1;
    var distance = Math.POSITIVE_INFINITY;
    var deepest = 0.0;
    for (other in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      if (other == index) continue;
      final candidate = shape.subshape(CadKit.ShapeKind.Face, other);
      defer candidate.close();
      final extent = projectedExtent(candidate, frame);
      if (!extent.overlaps(picked, tolerance)) continue;
      deepest = Math.max(deepest, extent.maxDepth);
      if (candidate.surfaceKind() != CadKit.SurfaceKind.Plane) continue;
      final normal = Vector.fromNative(candidate.faceNormal()).normalized();
      if (normal.dot(frame.normal) > -PARALLEL_COS) continue;
      final depth = -frame.toLocal(Vector.fromNative(candidate.center())).z;
      if (depth > tolerance && depth < distance) {
        distance = depth;
        nearest = other;
      }
    }
    if (nearest < 0) return null;
    return OppositeFace(nearest, distance * mm, deepest <= distance + Math.max(tolerance, 1e-4 * distance));
  }

  static function projectedExtent(face:Shape, frame:Plane):ProjectedExtent {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxDepth = Math.NEGATIVE_INFINITY;
    function include(world:Vector):Void {
      final at = frame.toLocal(world);
      minX = Math.min(minX, at.x);
      minY = Math.min(minY, at.y);
      maxX = Math.max(maxX, at.x);
      maxY = Math.max(maxY, at.y);
      maxDepth = Math.max(maxDepth, -at.z);
    }
    for (index in 0...face.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = face.subshape(CadKit.ShapeKind.Edge, index);
      defer edge.close();
      final steps = edge.curveKind() == CadKit.CurveKind.Line ? 1 : FREEFORM_SEGMENTS;
      for (step in 0...(steps + 1)) include(Vector.fromNative(edge.positionAt(step / steps)));
    }
    // A curved face can bulge past its edges; its box is a safe outer bound.
    if (face.surfaceKind() != CadKit.SurfaceKind.Plane) {
      final box = face.bounds();
      final low = box.get_min();
      final high = box.get_max();
      for (x in [low.get_x(), high.get_x()]) {
        for (y in [low.get_y(), high.get_y()]) {
          for (z in [low.get_z(), high.get_z()]) include(Vector(x, y, z));
        }
      }
    }
    return ProjectedExtent(minX, minY, maxX, maxY, maxDepth);
  }

  static function faceLoops(shape:Shape, face:Shape, frame:Plane, mm:Float):Result<Array<FaceLoop>, String> {
    final names = shape.elementNames(CadKit.ShapeKind.Edge);
    final loops:Array<FaceLoop> = [];
    for (index in 0...face.subshapeCount(CadKit.ShapeKind.Wire)) {
      final wire = face.subshape(CadKit.ShapeKind.Wire, index);
      defer wire.close();
      final edges:Array<FaceEdge> = [];
      for (at in 0...wire.subshapeCount(CadKit.ShapeKind.Edge)) {
        final edge = wire.subshape(CadKit.ShapeKind.Edge, at);
        defer edge.close();
        final name = edge.elementName(CadKit.ShapeKind.Edge, 0);
        final unique = ElementNames.isStrong(name) && names.count(other -> other == name) == 1;
        edges.push(faceEdge(edge, frame, mm, unique ? name : null));
      }
      loops.push(try chain(edges));
    }
    return loops.length == 0 ? Err("The face has no boundary") : Ok(loops);
  }

  static function faceEdge(edge:Shape, frame:Plane, mm:Float, name:Null<String>):FaceEdge {
    function at(parameter:Float):Vec2 {
      final local = frame.toLocal(Vector.fromNative(edge.positionAt(parameter)));
      return Vec2(local.x * mm, local.y * mm);
    }
    function sampled(steps:Int):Array<Vec2> return [for (i in 1...steps) at(i / steps)];
    final kind = edge.curveKind();
    if (kind != CadKit.CurveKind.Line && kind != CadKit.CurveKind.Circle)
      return FaceEdge(FreeformEdge, at(0.0), at(1.0), sampled(FREEFORM_SEGMENTS), name);
    final curve:ProjectedCurve = ExternalProjection.edge(edge, frame, 1.0 / mm);
    final center = Vec2(curve.cx, curve.cy);
    return switch curve.shape {
      case "circle": FaceEdge(CircleEdge(center, curve.radius), at(0.0), at(0.0), sampled(CIRCLE_SEGMENTS), name);
      case "arc":
        final turn = edge.edgeLength() * mm / (2.0 * Math.PI * curve.radius);
        final steps = Math.ceil(Math.max(2.0, turn * CIRCLE_SEGMENTS));
        FaceEdge(ArcEdge(center, curve.radius, curve.clockwise), at(0.0), at(1.0), sampled(steps), name);
      default: FaceEdge(LineEdge, at(0.0), at(1.0), null, name);
    };
  }

  /** Orders the unordered edges of one wire head to tail, counterclockwise. */
  static function chain(edges:Array<FaceEdge>):Result<FaceLoop, String> {
    if (edges.length == 0) return Err("The face has an empty boundary");
    final open = edges.copy();
    final first = open.shift() ?? edges[0];
    final ordered = [first];
    var tail = first.end;
    while (open.length > 0) {
      var best = 0;
      var gap = Math.POSITIVE_INFINITY;
      var backwards = false;
      for (i in 0...open.length) {
        final ahead = between(open[i].start, tail);
        final behind = between(open[i].end, tail);
        if (Math.min(ahead, behind) < gap) {
          gap = Math.min(ahead, behind);
          best = i;
          backwards = behind < ahead;
        }
      }
      if (gap > 1e-3) return Err("The face boundary is not closed");
      final edge = open[best];
      _ = open.splice(best, 1);
      final next = backwards ? edge.reversed() : edge;
      ordered.push(next);
      tail = next.end;
    }
    if (between(tail, first.start) > 1e-3) return Err("The face boundary is not closed");
    final loop = FaceLoop(ordered);
    if (signedArea(loop.points) >= 0.0) return Ok(loop);
    final turned = [for (edge in ordered) edge.reversed()];
    turned.reverse();
    return Ok(FaceLoop(turned));
  }

  // --- Pure 2D offsets -------------------------------------------------------------------

  /** Shoelace area of a closed polygon: positive when it runs counterclockwise. */
  public static function signedArea(points:ReadonlyArray<Vec2>):Float {
    var twice = 0.0;
    for (i in 0...points.length) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      twice += a.x * b.y - b.x * a.y;
    }
    return twice * 0.5;
  }

  /**
   * A closed polygon grown (`signedOffsetMm > 0`) or shrunk by a constant distance, whichever way it runs. Corners are
   * mitred; outward spikes past the miter limit are bevelled. Fails, rather than returning a broken loop, when the
   * offset swallows an edge or the result crosses itself.
   */
  public static function offsetPolygon2D(loop:ReadonlyArray<Vec2>, signedOffsetMm:Float):Result<Array<Vec2>, String> {
    if (!Math.isFinite(signedOffsetMm)) return Err("Enter a finite offset");
    final points = withoutRepeats(loop);
    if (points.length < 3) return Err("An outline needs at least three corners");
    final area = signedArea(points);
    if (Math.abs(area) < 1e-9) return Err("The outline encloses no area");
    if (signedOffsetMm == 0.0) return Ok(points);
    final outward = area > 0.0 ? 1.0 : -1.0;
    final count = points.length;
    final directions = [for (i in 0...count) unit(points[i], points[(i + 1) % count])];
    final result:Array<Vec2> = [];
    // Where each source edge starts and ends in the result, to see that none has turned over.
    final starts:Array<Vec2> = [];
    final ends:Array<Vec2> = [];
    for (i in 0...count) {
      final corner = points[i];
      final before = directions[(i + count - 1) % count];
      final after = directions[i];
      final n1 = Vec2(before.y * outward, -before.x * outward);
      final n2 = Vec2(after.y * outward, -after.x * outward);
      final spread = 1.0 + n1.x * n2.x + n1.y * n2.y;
      final turn = (before.x * after.y - before.y * after.x) * outward;
      if (turn * signedOffsetMm > 0.0 && 2.0 / Math.max(spread, 1e-12) > MITER_LIMIT * MITER_LIMIT) {
        final from = along(corner, n1, signedOffsetMm);
        final to = along(corner, n2, signedOffsetMm);
        ends.push(from);
        starts.push(to);
        result.push(from);
        result.push(to);
        continue;
      }
      if (spread < 1e-9) return Err("The outline doubles back on itself");
      final joint = Vec2(corner.x + (n1.x + n2.x) * signedOffsetMm / spread,
        corner.y + (n1.y + n2.y) * signedOffsetMm / spread);
      ends.push(joint);
      starts.push(joint);
      result.push(joint);
    }
    for (i in 0...count) {
      final to = ends[(i + 1) % count];
      final kept = (to.x - starts[i].x) * directions[i].x + (to.y - starts[i].y) * directions[i].y;
      if (kept <= 1e-6) return Err(collapse(signedOffsetMm));
    }
    if (signedArea(result) * outward <= 1e-9 || crossesItself(result)) return Err(collapse(signedOffsetMm));
    return Ok(result);
  }

  /**
   * A face loop offset exactly: lines stay lines and arcs stay concentric arcs. An arc can only meet a neighbour it is
   * tangent to; an outline with a sharp corner on an arc is refused because its offset corner is not where a mitre puts it.
   */
  public static function offsetLoop(loop:FaceLoop, signedOffsetMm:Float):Result<FaceLoop, String> {
    if (!Math.isFinite(signedOffsetMm)) return Err("Enter a finite offset");
    if (!loop.isExact) return Err("This outline has a freeform edge, which cannot be offset exactly");
    if (loop.edges.length == 1) {
      if (loop.edges[0].curve is CircleEdge(center, radius)) {
        final grown = radius + signedOffsetMm;
        return grown > 1e-6 ? Ok(FaceLoop([circle(center, grown)])) : Err(collapse(signedOffsetMm));
      }
    }
    if (!loop.edges.exists(edge -> !edge.curve.match(LineEdge))) {
      final corners = try offsetPolygon2D(loop.points, signedOffsetMm);
      return Ok(FaceLoop([for (i in 0...corners.length)
        FaceEdge(LineEdge, corners[i], corners[(i + 1) % corners.length])]));
    }
    final count = loop.edges.length;
    final joints:Array<Vec2> = [];
    for (i in 0...count) {
      final before = tangent(loop.edges[(i + count - 1) % count], true);
      final after = tangent(loop.edges[i], false);
      final lines = loop.edges[(i + count - 1) % count].curve.match(LineEdge) && loop.edges[i].curve.match(LineEdge);
      final cosine = before.x * after.x + before.y * after.y;
      if (!lines && cosine < 1.0 - 1e-6)
        return Err("This outline has a sharp corner on an arc, which cannot be offset");
      if (cosine < -1.0 + 1e-6) return Err("The outline doubles back on itself");
      final corner = loop.edges[i].start;
      final scale = signedOffsetMm / (1.0 + cosine);
      joints.push(Vec2(corner.x + (before.y + after.y) * scale, corner.y - (before.x + after.x) * scale));
    }
    final edges:Array<FaceEdge> = [];
    for (i in 0...count) {
      final start = joints[i];
      final end = joints[(i + 1) % count];
      switch loop.edges[i].curve {
        case ArcEdge(center, radius, clockwise):
          final grown = radius + (clockwise ? -signedOffsetMm : signedOffsetMm);
          if (grown <= 1e-6) return Err(collapse(signedOffsetMm));
          edges.push(FaceEdge(ArcEdge(center, grown, clockwise), start, end, [
            for (sample in loop.edges[i].samples)
              Vec2(center.x + (sample.x - center.x) * grown / radius, center.y + (sample.y - center.y) * grown / radius)
          ]));
        case LineEdge | CircleEdge(_, _) | FreeformEdge:
          final direction = tangent(loop.edges[i], false);
          if ((end.x - start.x) * direction.x + (end.y - start.y) * direction.y <= 1e-6)
            return Err(collapse(signedOffsetMm));
          edges.push(FaceEdge(LineEdge, start, end));
      }
    }
    final result = FaceLoop(edges);
    return signedArea(result.points) <= 1e-9 || crossesItself(result.points)
      ? Err(collapse(signedOffsetMm)) : Ok(result);
  }

  /** Signed distance from `point` to a closed polygon: negative inside it. */
  public static function signedDistance(points:ReadonlyArray<Vec2>, point:Vec2):Float {
    var nearest = Math.POSITIVE_INFINITY;
    var inside = false;
    for (i in 0...points.length) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final length = dx * dx + dy * dy;
      final t = length <= 0.0 ? 0.0 : Math.max(0.0,
        Math.min(1.0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length));
      nearest = Math.min(nearest, between(point, Vec2(a.x + dx * t, a.y + dy * t)));
      if ((a.y > point.y) != (b.y > point.y) && point.x < dx * (point.y - a.y) / dy + a.x) inside = !inside;
    }
    return inside ? -nearest : nearest;
  }

  static function circle(center:Vec2, radius:Float):FaceEdge {
    function at(step:Int):Vec2 {
      final angle = 2.0 * Math.PI * step / CIRCLE_SEGMENTS;
      return Vec2(center.x + radius * Math.cos(angle), center.y + radius * Math.sin(angle));
    }
    return FaceEdge(CircleEdge(center, radius), at(0), at(0), [for (i in 1...CIRCLE_SEGMENTS) at(i)]);
  }

  /** The unit direction a loop runs in at one end of an edge. */
  static function tangent(edge:FaceEdge, atEnd:Bool):Vec2 {
    return switch edge.curve {
      case ArcEdge(center, radius, clockwise):
        final at = atEnd ? edge.end : edge.start;
        final turn = (clockwise ? -1.0 : 1.0) / radius;
        Vec2(-(at.y - center.y) * turn, (at.x - center.x) * turn);
      case LineEdge | CircleEdge(_, _) | FreeformEdge: unit(edge.start, edge.end);
    };
  }

  static function collapse(signedOffsetMm:Float):String
    return signedOffsetMm < 0.0 ? "The outline is too small to offset that far inward"
      : "The outline runs into itself when offset that far outward";

  static function withoutRepeats(loop:ReadonlyArray<Vec2>):Array<Vec2> {
    final points:Array<Vec2> = [];
    for (point in loop) {
      if (points.length == 0 || between(points[points.length - 1], point) > 1e-9) points.push(point);
    }
    while (points.length > 1 && between(points[0], points[points.length - 1]) <= 1e-9) _ = points.pop();
    return points;
  }

  static function crossesItself(points:ReadonlyArray<Vec2>):Bool {
    final count = points.length;
    for (i in 0...count) {
      for (j in (i + 2)...count) {
        if (i == 0 && j == count - 1) continue;
        if (segmentsMeet(points[i], points[i + 1], points[j], points[(j + 1) % count])) return true;
      }
    }
    return false;
  }

  static function segmentsMeet(a:Vec2, b:Vec2, c:Vec2, d:Vec2):Bool {
    function side(p:Vec2, q:Vec2, r:Vec2):Float return (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x);
    if (Math.max(a.x, b.x) < Math.min(c.x, d.x) || Math.max(c.x, d.x) < Math.min(a.x, b.x)
      || Math.max(a.y, b.y) < Math.min(c.y, d.y) || Math.max(c.y, d.y) < Math.min(a.y, b.y)) {
      return false;
    }
    return side(a, b, c) * side(a, b, d) <= 0.0 && side(c, d, a) * side(c, d, b) <= 0.0;
  }

  static function unit(from:Vec2, to:Vec2):Vec2 {
    final length = between(from, to);
    return Vec2((to.x - from.x) / length, (to.y - from.y) / length);
  }

  static function along(point:Vec2, direction:Vec2, distance:Float):Vec2
    return Vec2(point.x + direction.x * distance, point.y + direction.y * distance);

  static function between(a:Vec2, b:Vec2):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    return Math.sqrt(dx * dx + dy * dy);
  }
}
