package materia.cad.parametric;

import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.parametric.FaceTopologyQuery.FaceProfileInfo;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.InferenceKind;
import materia.spatial.SpatialInference3D.InferenceResult;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

struct SnapCircle {
  public final center:Vec3;
  /** Unit axis. */
  public final axis:Vec3;
  public final radius:Float;
}

/** One edge of a solid. */
class SnapEdge {
  /** The edge from end to end; a straight one has just its two ends. */
  public final points:ReadonlyArray<Vec3>;
  /** The circle a circular edge lies on, or null for any other curve. */
  public final circle:Null<SnapCircle>;

  public function new(points:ReadonlyArray<Vec3>, public final straight:Bool, circle:Null<SnapCircle>) {
    this.points = points;
    this.circle = circle;
  }

  public var start:Vec3 {
    get return points[0];
  }
  public var end:Vec3 {
    get return points[points.length - 1];
  }
  /** Whether the edge is a full loop, whose seam is not a corner. */
  public var closed:Bool {
    get return start.distanceTo(end) < 1e-6;
  }

  /** How far a ray passes from the drawn curve. */
  public function distanceToRay(rayOrigin:Vec3, rayDir:Vec3):Float {
    var best = Math.POSITIVE_INFINITY;
    for (i in 1...points.length) {
      final a = points[i - 1];
      final span = points[i].sub(a);
      final length = span.length();
      if (length < 1e-9) continue;
      final unit = span.scale(1.0 / length);
      final t = SpatialInference3D.rayLineParameter(rayOrigin, rayDir, a, unit) ?? 0.0;
      final at = a.add(unit.scale(Math.max(0.0, Math.min(length, t))));
      best = Math.min(best, SpatialInference3D.distanceToRay(at, rayOrigin, rayDir));
    }
    return best;
  }

  /** The ends, midpoint, line and centre the edge offers to snap to. */
  public function features():Array<SnapFeature> {
    final result:Array<SnapFeature> = [];
    if (!closed) {
      result.push(Vertex(start));
      result.push(Vertex(end));
    }
    if (straight) {
      result.push(EdgeMidpoint(start.lerp(end, 0.5), start, end));
      result.push(EdgeSegment(start, end));
    }
    final round = circle;
    if (round != null) result.push(ArcCenter(round.center, round.axis, round.radius));
    return result;
  }
}

/** One face of a solid: a flat one has `plane`, a cylindrical one `cylinder`, centred halfway along the face. */
class SnapFace {
  public function new(public final index:Int, public final edges:ReadonlyArray<SnapEdge>,
      public final plane:Null<{origin:Vec3, normal:Vec3}>, public final cylinder:Null<SnapCircle>) {}
}

/** What a picked reference rests on. */
enum SnapTarget {
  /** A corner, an edge midpoint or a guide intersection. */
  Point;
  /** A straight edge or guide; `direction` runs along it. */
  Edge;
  /** A flat face; `direction` is its normal. */
  Face;
  /** A round face or circular edge; the point is its centre and `direction` its axis. */
  Round;
}

/** One picked reference on a solid. */
struct SnapReference {
  public final target:SnapTarget;
  public final point:Vec3;
  /** Unit direction, or null for a bare point. */
  public final direction:Null<Vec3>;
  public final radiusMm:Null<Float>;
  public final faceIndex:Int;
}

/** A picked reference with the cue to show for it. */
struct SnapPick {
  public final reference:SnapReference;
  public final cue:InferenceResult;
}

/** What `ShapeSnapIndex.pickReference` looks at besides the ray. */
typedef SnapPickOptions = {
  /** The face the ray hits, or -1 for none; by default it is found from the ray. */
  ?faceIndex:Int,
  /** Features that are not the solid's own, such as construction guides. */
  ?extra:ReadonlyArray<SnapFeature>
}

/**
 * What can be snapped to on one solid: corners, edges, midpoints, flat faces and the axes of round ones, in the solid's own
 * frame. Each face and edge is read when it is first asked for and then kept. The index does not own the solid, which must
 * stay open while anything is still unread.
 */
class ShapeSnapIndex {
  static inline final CURVE_STEPS:Int = 48;
  static inline final PICK_DEFLECTION:Float = 0.001;

  final faces:Map<Int, SnapFace> = [];
  var allEdges:Null<Array<SnapEdge>> = null;
  var features:Null<Array<SnapFeature>> = null;
  var triangles:Null<{corners:Array<Vec3>, faces:Array<Int>}> = null;
  var diagonal:Float = -1.0;

  /** `scale` is what one model unit measures in the unit wanted, normally millimetres. */
  public function new(final shape:Shape, final scale:Float = 1.0) {}

  function point(value:CadKit.Vec3):Vec3 return direction(value).scale(scale);

  static function direction(value:CadKit.Vec3):Vec3 return Vec3(value.get_x(), value.get_y(), value.get_z());

  function readEdges(of:Shape):Array<SnapEdge> {
    final result:Array<SnapEdge> = [];
    for (i in 0...of.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = of.subshape(CadKit.ShapeKind.Edge, i);
      defer edge.close();
      try {
        final kind = edge.curveKind();
        final straight = kind == CadKit.CurveKind.Line;
        final steps = straight ? 1 : CURVE_STEPS;
        final points = [for (step in 0...(steps + 1)) point(edge.positionAt(step / steps))];
        var circle:Null<SnapCircle> = null;
        if (kind == CadKit.CurveKind.Circle) {
          final axis = edge.edgeAxis();
          circle = SnapCircle(point(axis.get_origin()), direction(axis.get_direction()).normalized(),
            axis.get_radius() * scale);
        }
        result.push(SnapEdge(points, straight, circle));
      } catch (_:materia.cad.CadKitError) {
        // A degenerate edge the kernel cannot describe offers no snap; the others still do.
      }
    }
    return result;
  }

  public function faceCount():Int return shape.subshapeCount(CadKit.ShapeKind.Face);

  /** Face `index`, or null when there is no such face. */
  public function face(index:Int):Null<SnapFace> {
    final known = faces.get(index);
    if (known != null) return known;
    if (index < 0 || index >= faceCount()) return null;
    final picked = shape.subshape(CadKit.ShapeKind.Face, index);
    defer picked.close();
    final edges = readEdges(picked);
    var plane:Null<{origin:Vec3, normal:Vec3}> = null;
    var cylinder:Null<SnapCircle> = null;
    try {
      final kind = picked.surfaceKind();
      if (kind == CadKit.SurfaceKind.Plane) {
        plane = {origin: point(picked.center()), normal: direction(picked.faceNormal()).normalized()};
      } else if (kind == CadKit.SurfaceKind.Cylinder) {
        final axis = picked.faceAxis();
        final along = direction(axis.get_direction()).normalized();
        final origin = point(axis.get_origin());
        // A cylinder reaches furthest along its axis on its boundary.
        var low = Math.POSITIVE_INFINITY;
        var high = Math.NEGATIVE_INFINITY;
        for (edge in edges) {
          for (at in edge.points) {
            final height = at.sub(origin).dot(along);
            low = Math.min(low, height);
            high = Math.max(high, height);
          }
        }
        cylinder = SnapCircle(origin.add(along.scale((low + high) * 0.5)), along, axis.get_radius() * scale);
      }
    } catch (_:materia.cad.CadKitError) {
      // A degenerate face has neither a plane nor an axis to offer.
    }
    final made = SnapFace(index, edges, plane, cylinder);
    faces.set(index, made);
    return made;
  }

  /** The outline of flat face `index`, exact and named, laid out in `frame` or in a frame of the face's own. */
  public function faceProfile(index:Int, ?frame:Plane):Result<FaceProfileInfo, String>
    return FaceTopologyQuery.extractFaceProfile(shape, ByIndex(index), {mmPerUnit: scale, frame: frame});

  public function edges():ReadonlyArray<SnapEdge> {
    final known = allEdges;
    if (known != null) return known;
    final read = readEdges(shape);
    allEdges = read;
    return read;
  }

  /** The edges near the pointer: the hovered face's own, or every edge when it hovers none (a silhouette). */
  public function edgesNear(faceIndex:Int):ReadonlyArray<SnapEdge> return face(faceIndex)?.edges ?? edges();

  /** The length of the bounding diagonal. */
  public function size():Float {
    if (diagonal < 0.0) {
      final box = shape.bounds();
      diagonal = point(box.get_max()).distanceTo(point(box.get_min()));
    }
    return diagonal;
  }

  /** What the hovered face offers, or every edge when no face is hovered. */
  public function featuresNear(faceIndex:Int):Array<SnapFeature> {
    final result:Array<SnapFeature> = [];
    for (edge in edgesNear(faceIndex)) {
      for (feature in edge.features()) result.push(feature);
    }
    final plane = face(faceIndex)?.plane;
    if (plane != null) result.push(FacePlane(plane.origin, plane.normal, null));
    return result;
  }

  /** Everything the solid offers: its edges, the planes of its flat faces and the axes of its cylindrical ones. */
  public function allFeatures():ReadonlyArray<SnapFeature> {
    final known = features;
    if (known != null) return known;
    final result = featuresNear(-1);
    for (index in 0...faceCount()) {
      final read = face(index);
      final plane = read?.plane;
      if (plane != null) result.push(FacePlane(plane.origin, plane.normal, null));
      final cylinder = read?.cylinder;
      if (cylinder != null) result.push(ArcCenter(cylinder.center, cylinder.axis, cylinder.radius));
    }
    features = result;
    return result;
  }

  /** `allFeatures` of the solid placed at `transform`, whose translation is in the unit of the index. */
  public function featuresInFrame(transform:Transform3):Array<SnapFeature> {
    function at(p:Vec3):Vec3 return transform.transformPointVec(p);
    function along(v:Vec3):Vec3 return transform.transformVectorVec(v);
    return [for (feature in allFeatures()) switch feature {
      case Vertex(p): Vertex(at(p));
      case EdgeMidpoint(p, a, b): EdgeMidpoint(at(p), at(a), at(b));
      case EdgeSegment(a, b): EdgeSegment(at(a), at(b));
      case ArcCenter(center, axis, radius): ArcCenter(at(center), along(axis), radius);
      case FacePlane(origin, normal, label): FacePlane(at(origin), along(normal), label);
    }];
  }

  /** The first face a ray meets, or -1. */
  public function pickFace(rayOrigin:Vec3, rayDir:Vec3):Int {
    var mesh = triangles;
    if (mesh == null) {
      mesh = readTriangles();
      triangles = mesh;
    }
    var nearest = Math.POSITIVE_INFINITY;
    var hit = -1;
    for (i in 0...mesh.faces.length) {
      final t = distanceToTriangle(mesh.corners, i * 3, rayOrigin, rayDir);
      if (t < 0.0 || t >= nearest) continue;
      nearest = t;
      hit = mesh.faces[i];
    }
    return hit;
  }

  function readTriangles():{corners:Array<Vec3>, faces:Array<Int>} {
    final mesh = shape.tessellateRelative(PICK_DEFLECTION);
    final corners:Array<Vec3> = [];
    final owners:Array<Int> = [];
    for (range in mesh.faceRanges) {
      for (at in range.firstIndex...range.endIndex()) {
        final offset = mesh.indices.getInt32(at * 4) * 24;
        corners.push(Vec3(mesh.vertices.getDouble(offset), mesh.vertices.getDouble(offset + 8),
          mesh.vertices.getDouble(offset + 16)).scale(scale));
        if ((at - range.firstIndex) % 3 == 0) owners.push(range.faceIndex);
      }
    }
    return {corners: corners, faces: owners};
  }

  /** How far along the ray the triangle starting at corner `first` lies, or -1 when the ray misses it. */
  static function distanceToTriangle(corners:Array<Vec3>, first:Int, origin:Vec3, dir:Vec3):Float {
    final a = corners[first];
    final ab = corners[first + 1].sub(a);
    final ac = corners[first + 2].sub(a);
    final p = dir.cross(ac);
    final determinant = ab.dot(p);
    if (Math.abs(determinant) < 1e-12) return -1.0;
    final from = origin.sub(a);
    final u = from.dot(p) / determinant;
    if (u < -1e-9 || u > 1.0 + 1e-9) return -1.0;
    final q = from.cross(ab);
    final v = dir.dot(q) / determinant;
    return v < -1e-9 || u + v > 1.0 + 1e-9 ? -1.0 : ac.dot(q) / determinant;
  }

  /**
   * What a ray points at: exact points first, then circular rims, straight edges, and then the face it hits. Null when it
   * points at nothing that can be measured.
   */
  public function pickReference(rayOrigin:Vec3, rayDir:Vec3, tolerance:Float,
      ?options:SnapPickOptions):Null<SnapPick> {
    final dir = rayDir.normalized();
    final faceIndex = options?.faceIndex ?? pickFace(rayOrigin, dir);
    final snaps = featuresNear(faceIndex);
    for (feature in options?.extra ?? []) snaps.push(feature);
    final hit = SpatialInference3D.resolvePoint(rayOrigin, dir, null, None, snaps, tolerance);
    switch hit.kind {
      case Vertex:
        return SnapPick(SnapReference(Point, hit.point, null, null, faceIndex), hit);
      case Midpoint:
        return SnapPick(SnapReference(Point, hit.point, directionAt(snaps, hit.point), null, faceIndex), hit);
      case ArcCenter:
        for (snap in snaps) {
          if (snap is ArcCenter(center, axis, radius)) {
            if (center.distanceTo(hit.point) > 1e-9) continue;
            return SnapPick(SnapReference(Round, center, axis, radius, faceIndex), hit);
          }
        }
      default:
    }
    final read = face(faceIndex);
    final rim = rimAt(faceIndex, rayOrigin, dir, tolerance);
    var round = rim;
    if (round == null && hit.kind != OnEdge) round = read?.cylinder;
    if (round != null) {
      final cue = InferenceResult(round.center, ArcCenter, null, null,
        SpatialInference3D.labelFor(InferenceKind.ArcCenter), SpatialInference3D.colorFor(InferenceKind.ArcCenter));
      return SnapPick(SnapReference(Round, round.center, round.axis, round.radius, faceIndex), cue);
    }
    if (hit.kind == OnEdge)
      return SnapPick(SnapReference(Edge, hit.point, directionAt(snaps, hit.point), null, faceIndex), hit);
    final plane = read?.plane;
    if (plane == null || hit.kind != OnFace) return null;
    return SnapPick(SnapReference(Face, hit.point, plane.normal, null, faceIndex), hit);
  }

  static function directionAt(snaps:ReadonlyArray<SnapFeature>, at:Vec3):Null<Vec3> {
    for (snap in snaps) {
      if (snap is EdgeSegment(a, b)) {
        final along = b.sub(a);
        final length = along.length();
        if (length < 1e-9) continue;
        final unit = along.scale(1.0 / length);
        final t = at.sub(a).dot(unit);
        if (t > -1e-6 && t < length + 1e-6 && a.add(unit.scale(t)).distanceTo(at) < 1e-6) return unit;
      }
    }
    return null;
  }

  function rimAt(faceIndex:Int, rayOrigin:Vec3, dir:Vec3, tolerance:Float):Null<SnapCircle> {
    var best = tolerance;
    var found:Null<SnapCircle> = null;
    for (edge in edgesNear(faceIndex)) {
      if (edge.circle == null) continue;
      final distance = edge.distanceToRay(rayOrigin, dir);
      if (distance > best) continue;
      best = distance;
      found = edge.circle;
    }
    return found;
  }

  /**
   * Of `features`, those a drag from `origin` along unit `axis` can stop flush with: points, and edges and planes that
   * lie at one height. What lies at the drag's own start is left out, or it would hold the drag there.
   */
  public static function flush(features:ReadonlyArray<SnapFeature>, origin:Vec3, axis:Vec3):Array<SnapFeature> {
    function height(at:Vec3):Float return at.sub(origin).dot(axis);
    function level(at:Vec3):Bool return Math.abs(height(at)) > 1e-6;
    return features.filter(feature -> switch feature {
      case Vertex(p) | EdgeMidpoint(p, _, _) | ArcCenter(p, _, _): level(p);
      case EdgeSegment(a, b): level(a) && Math.abs(height(a) - height(b)) < 1e-6;
      case FacePlane(at, normal, _): level(at) && Math.abs(normal.dot(axis)) > 1.0 - 1e-6;
    });
  }
}
