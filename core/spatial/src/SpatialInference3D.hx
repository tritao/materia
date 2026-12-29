package materia.spatial;

import std.collections.ReadonlyArray;

/**
 * Pure-data scene snap candidate reported by the caller's picking (the engine never
 * touches B-Rep, meshes, or renderers). Features from the dragged body and from other
 * assembly bodies are treated alike, which is what makes cross-body flush snapping work.
 */
enum SnapFeature {
  /** A B-Rep vertex or sketch endpoint. */
  Vertex(p:Vec3);
  /** The midpoint `p` of edge `a -> b`. */
  EdgeMidpoint(p:Vec3, a:Vec3, b:Vec3);
  /** A straight edge: on-edge snap target and parallel / perpendicular reference. */
  EdgeSegment(a:Vec3, b:Vec3);
  /** The centre of a circle or arc. */
  ArcCenter(center:Vec3, normal:Vec3, radius:Float);
  /**
   * The plane of a face under the cursor. The engine treats it as an unbounded plane, so
   * callers pass only faces their picking actually reports as hovered.
   */
  FacePlane(origin:Vec3, normal:Vec3, label:Null<String>);
}

/** Axis or reference lock held by the gesture (arrow keys, `Shift`, or a taught edge). */
enum InferenceLock {
  None;
  /** World axis through the anchor: 0 = red X, 1 = green Y, 2 = blue Z. */
  WorldAxis(axisIndex:Int);
  /** Arbitrary line `origin + t * direction`, such as an active face normal or local U/V. */
  LocalAxis(origin:Vec3, direction:Vec3, colorTag:String);
  /** Magenta lock to a line through the anchor parallel to `direction`. */
  ParallelTo(direction:Vec3);
  /** Magenta lock to the plane through the anchor whose normal is `direction`. */
  PerpendicularTo(direction:Vec3);
  /** `Shift` workplane lock. */
  OnPlane(origin:Vec3, normal:Vec3);
}

enum InferenceKind {
  Free;
  AxisX;
  AxisY;
  AxisZ;
  LocalAxis;
  Parallel;
  Perpendicular;
  Vertex;
  Midpoint;
  ArcCenter;
  OnEdge;
  OnFace;
  FlushHeight;
}

/** Resolved cursor point with its inference cue. `guideStart -> guideEnd` is the dashed guide line. */
struct InferenceResult {
  public final point:Vec3;
  public final kind:InferenceKind;
  public final guideStart:Null<Vec3>;
  public final guideEnd:Null<Vec3>;
  public final label:String;
  public final colorHex:Int;
}

/** Resolved 1D drag: `value` is the signed distance along the unit drag axis, `point` its world position. */
struct DragInferenceResult {
  public final value:Float;
  public final point:Vec3;
  public final kind:InferenceKind;
  public final guideStart:Null<Vec3>;
  public final guideEnd:Null<Vec3>;
  public final label:String;
  public final colorHex:Int;
}

/** Nearest point on a feature to the cursor ray, with its perpendicular distance to that ray. */
private struct FeatureHit {
  public final point:Vec3;
  public final distance:Float;
  public final kind:InferenceKind;
  public final rank:Int;
}

/** The cursor ray (unit direction) with the scene's snap candidates and world tolerance. */
private struct CursorQuery {
  public final origin:Vec3;
  public final dir:Vec3;
  public final candidates:ReadonlyArray<SnapFeature>;
  public final tolWorld:Float;
}

/** A candidate constraint line through `origin` along unit `direction`. */
private struct InferenceLine {
  public final origin:Vec3;
  public final direction:Vec3;
  public final kind:InferenceKind;
  public final colorHex:Int;
  /** Where the dashed guide ends when the reference is not the line itself (e.g. foot of a perpendicular). */
  public final reference:Null<Vec3>;
}

/**
 * Renderer-agnostic 3D spatial inference shared by Push/Pull, on-face sketching, and
 * assembly drag/patterning. All queries are pure functions of their arguments; distances
 * are in world units, so callers convert their pixel snap radius with the camera's
 * pixel size at the cursor depth.
 */
class SpatialInference3D {
  public static inline final COLOR_RED_X:Int = 0xE04F5F;
  public static inline final COLOR_GREEN_Y:Int = 0x3FB950;
  public static inline final COLOR_BLUE_Z:Int = 0x388BFD;
  public static inline final COLOR_MAGENTA:Int = 0xD946EF;
  public static inline final COLOR_CYAN:Int = 0x22D3EE;
  public static inline final COLOR_AMBER_FLUSH:Int = 0xF59E0B;
  public static inline final COLOR_ON_GEOMETRY:Int = 0xCBD5E1;
  public static inline final COLOR_FREE:Int = 0x94A3B8;

  static inline final EPSILON:Float = 1e-12;
  /** Directions whose |cos| exceeds this are considered parallel (about 0.8 degrees). */
  static inline final PARALLEL_COS:Float = 0.9999;

  /** Unit world axis for `index` (0 = X, 1 = Y, 2 = Z); throws for any other index. */
  public static function worldAxis(index:Int):Vec3 return switch index {
    case 0: Vec3.unitX();
    case 1: Vec3.unitY();
    case 2: Vec3.unitZ();
    default: throw 'World axis index must be 0, 1 or 2, got $index';
  };

  public static function axisKind(index:Int):InferenceKind return switch index {
    case 0: AxisX;
    case 1: AxisY;
    default: AxisZ;
  };

  /** Default cue text for `kind`. */
  public static function labelFor(kind:InferenceKind):String return switch kind {
    case Free: "";
    case AxisX: "On Red Axis";
    case AxisY: "On Green Axis";
    case AxisZ: "On Blue Axis";
    case LocalAxis: "On Local Axis";
    case Parallel: "Parallel";
    case Perpendicular: "Perpendicular";
    case Vertex: "Endpoint";
    case Midpoint: "Midpoint";
    case ArcCenter: "Center";
    case OnEdge: "On Edge";
    case OnFace: "On Face";
    case FlushHeight: "Flush";
  };

  /** Default `0xRRGGBB` cue color for `kind`. */
  public static function colorFor(kind:InferenceKind):Int return switch kind {
    case AxisX: COLOR_RED_X;
    case AxisY: COLOR_GREEN_Y;
    case AxisZ: COLOR_BLUE_Z;
    case LocalAxis | Parallel | Perpendicular: COLOR_MAGENTA;
    case Vertex | Midpoint | ArcCenter: COLOR_CYAN;
    case FlushHeight: COLOR_AMBER_FLUSH;
    case OnEdge | OnFace: COLOR_ON_GEOMETRY;
    case Free: COLOR_FREE;
  };

  /** Maps a `LocalAxis` color tag (`red`/`green`/`blue`/`magenta`/`cyan`/`amber` or `#RRGGBB`) to `0xRRGGBB`. */
  public static function colorForTag(tag:String):Int {
    switch tag.toLowerCase() {
      case "red" | "x" | "u":
        return COLOR_RED_X;
      case "green" | "y" | "v":
        return COLOR_GREEN_Y;
      case "blue" | "z" | "normal":
        return COLOR_BLUE_Z;
      case "cyan":
        return COLOR_CYAN;
      case "amber":
        return COLOR_AMBER_FLUSH;
      default:
    }
    if (tag.startsWith("#") && tag.byteLength() == 7) {
      if (Int.parse(tag.removePrefix("#"), 16) is Ok(value)) return value;
    }
    return COLOR_MAGENTA;
  }

  /**
   * Resolve the cursor ray to a 3D point.
   *
   * With a line lock (`WorldAxis`, `LocalAxis`, `ParallelTo`) the point stays on the locked
   * line and hovered features project flush onto it. With a plane lock (`OnPlane`,
   * `PerpendicularTo`) the point stays on the plane. Unlocked, the priority is: Vertex /
   * Midpoint / ArcCenter within `tolWorld` -> magenta parallel / perpendicular to a
   * reference edge -> RGB world axes from `anchor` -> on-edge -> on-face -> free.
   */
  public static function resolvePoint(rayOrigin:Vec3, rayDir:Vec3, anchor:Null<Vec3>, lock:InferenceLock,
      candidates:ReadonlyArray<SnapFeature>, tolWorld:Float):InferenceResult {
    final q = CursorQuery(rayOrigin, rayDir.normalized(), candidates, tolWorld);
    final from = anchor ?? Vec3.zero();
    switch lock {
      case WorldAxis(index):
        return lineLocked(q, InferenceLine(from, worldAxis(index), axisKind(index), colorFor(axisKind(index)), null));
      case LocalAxis(origin, direction, colorTag):
        return lineLocked(q, InferenceLine(origin, direction.normalized(), LocalAxis, colorForTag(colorTag), null));
      case ParallelTo(direction):
        return lineLocked(q, InferenceLine(from, direction.normalized(), Parallel, COLOR_MAGENTA, null));
      case PerpendicularTo(direction):
        return planeLocked(q, from, direction.normalized(), Perpendicular, anchor);
      case OnPlane(origin, normal):
        return planeLocked(q, origin, normal.normalized(), OnFace, anchor);
      case None:
    }

    final point = nearestPointFeature(q);
    if (point != null) return result(point.point, point.kind);

    if (anchor != null) {
      final reference = nearestLine(referenceLines(anchor, candidates), q);
      if (reference != null) return reference;
      final axis = nearestLine(axisLines(anchor), q);
      if (axis != null) return axis;
    }

    final edge = nearestEdge(q);
    if (edge != null) return result(edge.point, OnEdge);

    final face = nearestFace(q);
    if (face != null) return face;

    return result(freePoint(q, anchor), Free);
  }

  /**
   * Resolve a 1D drag along `origin + t * axisDir` (the Push/Pull distance).
   *
   * A hovered Vertex / EdgeMidpoint / ArcCenter (within `tolWorld` of the ray), then a hovered
   * edge, then a hovered `FacePlane` -- on any body -- projects orthogonally onto the axis:
   * `t = dot(hit - origin, unitAxis)`, `kind = FlushHeight`, with a guide from the projected
   * axis point to the hit. Otherwise `t` is the closest approach between the cursor ray and the
   * drag line, rounded to `gridStep` when it is positive.
   */
  public static function projectDragAlongAxis(origin:Vec3, axisDir:Vec3, rayOrigin:Vec3, rayDir:Vec3,
      candidates:ReadonlyArray<SnapFeature>, tolWorld:Float, gridStep:Float = 0.0):DragInferenceResult {
    final unit = axisDir.normalized();
    final dir = rayDir.normalized();
    final hit = hoveredFeature(CursorQuery(rayOrigin, dir, candidates, tolWorld));
    if (hit != null) {
      final t = hit.sub(origin).dot(unit);
      final onAxis = origin.add(unit.scale(t));
      return DragInferenceResult(t, onAxis, FlushHeight, onAxis, hit, labelFor(FlushHeight), COLOR_AMBER_FLUSH);
    }
    var t = rayLineParameter(rayOrigin, dir, origin, unit) ?? 0.0;
    if (gridStep > 0.0 && Math.isFinite(gridStep)) t = Math.fround(t / gridStep) * gridStep;
    return DragInferenceResult(t, origin.add(unit.scale(t)), Free, null, null, "", COLOR_FREE);
  }

  // --- Lock resolution -------------------------------------------------------------------

  static function lineLocked(q:CursorQuery, line:InferenceLine):InferenceResult {
    final drag = projectDragAlongAxis(line.origin, line.direction, q.origin, q.dir, q.candidates, q.tolWorld);
    if (drag.kind == FlushHeight) {
      return InferenceResult(drag.point, FlushHeight, drag.guideStart, drag.guideEnd, labelFor(FlushHeight),
        COLOR_AMBER_FLUSH);
    }
    return InferenceResult(drag.point, line.kind, line.origin, drag.point, labelFor(line.kind), line.colorHex);
  }

  static function planeLocked(q:CursorQuery, origin:Vec3, normal:Vec3, kind:InferenceKind,
      anchor:Null<Vec3>):InferenceResult {
    final feature = nearestPointFeature(q);
    if (feature != null) {
      final offset = feature.point.sub(origin).dot(normal);
      if (Math.abs(offset) <= q.tolWorld * 1e-3) return result(feature.point, feature.kind);
      final projected = feature.point.sub(normal.scale(offset));
      return InferenceResult(projected, FlushHeight, projected, feature.point, labelFor(FlushHeight),
        COLOR_AMBER_FLUSH);
    }
    final hit = rayPlane(q.origin, q.dir, origin, normal);
    final onPlane = hit ?? projectOntoPlane(freePoint(q, anchor), origin, normal);
    if (anchor != null) {
      // In-plane axis inference: only world axes lying in the plane can be followed.
      final inPlane = axisLines(anchor).filter(line -> Math.abs(line.direction.dot(normal)) < 1.0 - PARALLEL_COS);
      final axis = nearestLineToPoint(inPlane, onPlane, q.tolWorld);
      if (axis != null) return axis;
    }
    final label = kind == Perpendicular ? labelFor(Perpendicular) : "On Plane";
    return InferenceResult(onPlane, kind, anchor, anchor == null ? null : onPlane, label, colorFor(kind));
  }

  // --- Candidate searches ----------------------------------------------------------------

  /** The hit point of the highest-priority hovered feature, or null when the cursor hovers nothing. */
  static function hoveredFeature(q:CursorQuery):Null<Vec3> {
    final point = nearestPointFeature(q);
    if (point != null) return point.point;
    final edge = nearestEdge(q);
    if (edge != null) return edge.point;
    return nearestFace(q)?.point;
  }

  static function nearestPointFeature(q:CursorQuery):Null<FeatureHit> {
    var best:Null<FeatureHit> = null;
    for (feature in q.candidates) {
      final hit = switch feature {
        case Vertex(p): pointHit(p, Vertex, 0, q);
        case EdgeMidpoint(p, _, _): pointHit(p, Midpoint, 1, q);
        case ArcCenter(center, _, _): pointHit(center, ArcCenter, 2, q);
        case EdgeSegment(_, _) | FacePlane(_, _, _): null;
      };
      if (hit != null && hit.distance <= q.tolWorld && better(hit, best)) best = hit;
    }
    return best;
  }

  static function nearestEdge(q:CursorQuery):Null<FeatureHit> {
    var best:Null<FeatureHit> = null;
    for (feature in q.candidates) {
      if (feature is EdgeSegment(a, b)) {
        final point = segmentPointNearestRay(a, b, q.origin, q.dir);
        final hit = FeatureHit(point, distanceToRay(point, q.origin, q.dir), OnEdge, 3);
        if (hit.distance <= q.tolWorld && better(hit, best)) best = hit;
      }
    }
    return best;
  }

  static function nearestFace(q:CursorQuery):Null<InferenceResult> {
    var best:Null<InferenceResult> = null;
    var bestDepth = Math.POSITIVE_INFINITY;
    for (feature in q.candidates) {
      if (feature is FacePlane(origin, normal, label)) {
        if (normal.lengthSquared() <= EPSILON) continue;
        final hit = rayPlane(q.origin, q.dir, origin, normal.normalized());
        if (hit == null) continue;
        final depth = hit.sub(q.origin).dot(q.dir);
        if (depth >= bestDepth) continue;
        bestDepth = depth;
        best = InferenceResult(hit, OnFace, null, null, label == null ? labelFor(OnFace) : 'On $label',
          COLOR_ON_GEOMETRY);
      }
    }
    return best;
  }

  /** Magenta reference lines through `anchor`: parallel to each non-axis edge, and perpendicular to each edge. */
  static function referenceLines(anchor:Vec3, candidates:ReadonlyArray<SnapFeature>):Array<InferenceLine> {
    final lines:Array<InferenceLine> = [];
    for (feature in candidates) {
      if (feature is EdgeSegment(a, b)) {
        if (b.sub(a).lengthSquared() > EPSILON) addReferenceLines(lines, anchor, a, b, candidates);
      }
    }
    return lines;
  }

  static function addReferenceLines(lines:Array<InferenceLine>, anchor:Vec3, a:Vec3, b:Vec3,
      candidates:ReadonlyArray<SnapFeature>):Void {
    final span = b.sub(a);
    final unit = span.normalized();
    if (!isWorldAxis(unit)) lines.push(InferenceLine(anchor, unit, Parallel, COLOR_MAGENTA, a.lerp(b, 0.5)));
    // Perpendicular from the anchor to the edge's supporting line.
    final foot = a.add(unit.scale(anchor.sub(a).dot(unit)));
    final drop = foot.sub(anchor);
    if (drop.lengthSquared() > EPSILON && !isWorldAxis(drop.normalized())) {
      lines.push(InferenceLine(anchor, drop.normalized(), Perpendicular, COLOR_MAGENTA, foot));
    }
    // In-face perpendicular for every hovered face containing this edge's direction.
    for (other in candidates) {
      final n = faceNormal(other);
      if (n != null) {
        if (Math.abs(n.dot(unit)) > 1.0 - PARALLEL_COS) continue;
        final inFace = n.cross(unit).normalized();
        if (!isWorldAxis(inFace)) lines.push(InferenceLine(anchor, inFace, Perpendicular, COLOR_MAGENTA, null));
      }
    }
  }

  static function faceNormal(feature:SnapFeature):Null<Vec3> return switch feature {
    case FacePlane(_, normal, _): normal.lengthSquared() > EPSILON ? normal.normalized() : null;
    case Vertex(_) | EdgeMidpoint(_, _, _) | EdgeSegment(_, _) | ArcCenter(_, _, _): null;
  };

  static function axisLines(anchor:Vec3):Array<InferenceLine> return [
    for (index in 0...3)
      InferenceLine(anchor, worldAxis(index), axisKind(index), colorFor(axisKind(index)), null)
  ];

  /** The line whose closest approach to the ray is nearest and within `tolWorld`. */
  static function nearestLine(lines:Array<InferenceLine>, q:CursorQuery):Null<InferenceResult> {
    var best:Null<InferenceResult> = null;
    var bestDistance = q.tolWorld;
    for (line in lines) {
      final t = rayLineParameter(q.origin, q.dir, line.origin, line.direction);
      if (t == null) continue;
      final point = line.origin.add(line.direction.scale(t));
      final distance = distanceToRay(point, q.origin, q.dir);
      if (distance > bestDistance) continue;
      bestDistance = distance;
      best = lineResult(line, point);
    }
    return best;
  }

  /** The line passing nearest `point` (already constrained to a plane), within `tolWorld`. */
  static function nearestLineToPoint(lines:Array<InferenceLine>, point:Vec3, tolWorld:Float):Null<InferenceResult> {
    var best:Null<InferenceResult> = null;
    var bestDistance = tolWorld;
    for (line in lines) {
      final onLine = line.origin.add(line.direction.scale(point.sub(line.origin).dot(line.direction)));
      final distance = onLine.distanceTo(point);
      if (distance > bestDistance) continue;
      bestDistance = distance;
      best = lineResult(line, onLine);
    }
    return best;
  }

  static function lineResult(line:InferenceLine, point:Vec3):InferenceResult
    return InferenceResult(point, line.kind, line.reference ?? line.origin, point, labelFor(line.kind),
      line.colorHex);

  // --- Geometry ----------------------------------------------------------------------------

  static function result(point:Vec3, kind:InferenceKind):InferenceResult
    return InferenceResult(point, kind, null, null, labelFor(kind), colorFor(kind));

  static function better(hit:FeatureHit, best:Null<FeatureHit>):Bool {
    if (best == null) return true;
    if (Math.abs(hit.distance - best.distance) <= EPSILON) return hit.rank < best.rank;
    return hit.distance < best.distance;
  }

  static function pointHit(p:Vec3, kind:InferenceKind, rank:Int, q:CursorQuery):FeatureHit
    return FeatureHit(p, distanceToRay(p, q.origin, q.dir), kind, rank);

  static function isWorldAxis(unit:Vec3):Bool
    return Math.abs(unit.x) > PARALLEL_COS || Math.abs(unit.y) > PARALLEL_COS || Math.abs(unit.z) > PARALLEL_COS;

  /** Perpendicular distance from `p` to the ray (points behind the origin measure to the origin). */
  public static function distanceToRay(p:Vec3, rayOrigin:Vec3, dir:Vec3):Float {
    final s = Math.max(0.0, p.sub(rayOrigin).dot(dir));
    return p.distanceTo(rayOrigin.add(dir.scale(s)));
  }

  /**
   * Parameter `t` on line `origin + t * unit` closest to the ray `rayOrigin + s * dir` (`s >= 0`),
   * or null when the ray is parallel to the line.
   */
  public static function rayLineParameter(rayOrigin:Vec3, dir:Vec3, origin:Vec3, unit:Vec3):Null<Float> {
    final b = dir.dot(unit);
    final denom = 1.0 - b * b;
    if (denom <= 1e-9) return null;
    final w = rayOrigin.sub(origin);
    final d = dir.dot(w);
    final e = unit.dot(w);
    final s = (b * e - d) / denom;
    if (s >= 0.0) return (e - b * d) / denom;
    // The closest approach lies behind the eye: use the ray origin instead.
    return e;
  }

  static function segmentPointNearestRay(a:Vec3, b:Vec3, rayOrigin:Vec3, dir:Vec3):Vec3 {
    final span = b.sub(a);
    final lengthSq = span.lengthSquared();
    if (lengthSq <= EPSILON) return a;
    final length = Math.sqrt(lengthSq);
    final unit = span.scale(1.0 / length);
    final t = rayLineParameter(rayOrigin, dir, a, unit) ?? 0.0;
    return a.add(unit.scale(Math.max(0.0, Math.min(length, t))));
  }

  /** Forward intersection of the ray with the plane, or null when parallel or behind the eye. */
  public static function rayPlane(rayOrigin:Vec3, dir:Vec3, origin:Vec3, unitNormal:Vec3):Null<Vec3> {
    final denom = dir.dot(unitNormal);
    if (Math.abs(denom) <= 1e-9) return null;
    final s = origin.sub(rayOrigin).dot(unitNormal) / denom;
    if (s < 0.0) return null;
    return rayOrigin.add(dir.scale(s));
  }

  static function projectOntoPlane(p:Vec3, origin:Vec3, unitNormal:Vec3):Vec3
    return p.sub(unitNormal.scale(p.sub(origin).dot(unitNormal)));

  /** Free cursor point: on the view-facing plane through `anchor`, else on the `z = 0` ground plane. */
  static function freePoint(q:CursorQuery, anchor:Null<Vec3>):Vec3 {
    if (anchor != null) return q.origin.add(q.dir.scale(Math.max(0.0, anchor.sub(q.origin).dot(q.dir))));
    return rayPlane(q.origin, q.dir, Vec3.zero(), Vec3.unitZ()) ?? q.origin.add(q.dir);
  }
}
