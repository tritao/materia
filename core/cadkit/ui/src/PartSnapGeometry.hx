package cadkit.ui;

import app.core.ui.PerspectiveCamera;
import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.threads.Threads;
import spatialkit.SpatialInference3D;
import spatialkit.SpatialInference3D.SnapFeature;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;

/** One edge of the part's solid in part millimetres. */
class PartSnapEdge {
  /** The edge from end to end; a straight one has just its two ends. */
  public final points:ReadonlyArray<Vec3>;
  /** The circle a circular edge lies on, or null for any other curve. */
  public final circle:Null<PartSnapCircle>;

  public function new(points:ReadonlyArray<Vec3>, public final straight:Bool, circle:Null<PartSnapCircle>) {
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
}

struct PartSnapCircle {
  public final center:Vec3;
  /** Unit axis. */
  public final axis:Vec3;
  public final radius:Float;
}

/** One face of the part's solid in part millimetres: a flat one has `plane`, a round one `cylinder`. */
class PartSnapFace {

  public function new(public final index:Int, public final edges:ReadonlyArray<PartSnapEdge>,
      public final plane:Null<{origin:Vec3, normal:Vec3}>, public final cylinder:Null<PartSnapCircle>) {}
}

/** The open part's edges and faces as snap features and pick targets, read once per revision and only where asked. */
class PartSnapGeometry {
  static inline final CURVE_STEPS:Int = 48;

  var revision:Int = -1;
  final faces:Map<Int, PartSnapFace> = [];
  var allEdges:Null<Array<PartSnapEdge>> = null;
  var picker:Null<ProjectionFaces> = null;
  var diagonal:Float = 0.0;

  public function new(final part:HxonPartProject) {}

  /** The part's solid when it can be read, after dropping what was cached for another revision. */
  @:borrowed function solid():Null<Shape> {
    final doc = part.current.partDocument;
    if (revision != part.revision) {
      revision = part.revision;
      faces.clear();
      allEdges = null;
      picker = null;
      diagonal = 0.0;
    }
    return doc == null || !part.hasSolid ? null : doc.result();
  }

  function mmPerUnit():Float return (part.current.partDocument?.document?.metresPerUnit ?? 0.001) * 1000.0;

  static function vec(value:Vector, scale:Float):Vec3 return Vec3(value.x * scale, value.y * scale, value.z * scale);

  static function readEdge(edge:Shape, mm:Float):PartSnapEdge {
    final kind = edge.curveKind();
    final straight = kind == CadKit.CurveKind.Line;
    final steps = straight ? 1 : CURVE_STEPS;
    final points = [for (i in 0...(steps + 1)) vec(Vector.fromNative(edge.positionAt(i / steps)), mm)];
    if (kind != CadKit.CurveKind.Circle) return PartSnapEdge(points, straight, null);
    final axis = edge.edgeAxis();
    return PartSnapEdge(points, false, PartSnapCircle(vec(Vector.fromNative(axis.get_origin()), mm),
      vec(Vector.fromNative(axis.get_direction()), 1.0).normalized(), axis.get_radius() * mm));
  }

  static function readEdges(shape:Shape, mm:Float):Array<PartSnapEdge> {
    final result:Array<PartSnapEdge> = [];
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = shape.subshape(CadKit.ShapeKind.Edge, i);
      defer edge.close();
      result.push(readEdge(edge, mm));
    }
    return result;
  }

  /** Face `index` of the part's solid, or null when there is no such face. */
  public function face(index:Int):Null<PartSnapFace> {
    final shape = solid();
    if (shape == null || index < 0 || index >= shape.subshapeCount(CadKit.ShapeKind.Face)) return null;
    final known = faces.get(index);
    if (known != null) return known;
    final mm = mmPerUnit();
    final picked = shape.subshape(CadKit.ShapeKind.Face, index);
    defer picked.close();
    var plane:Null<{origin:Vec3, normal:Vec3}> = null;
    var cylinder:Null<PartSnapCircle> = null;
    final kind = picked.surfaceKind();
    if (kind == CadKit.SurfaceKind.Plane) {
      plane = {
        origin: vec(Vector.fromNative(picked.center()), mm),
        normal: vec(Vector.fromNative(picked.faceNormal()), 1.0).normalized()
      };
    } else if (kind == CadKit.SurfaceKind.Cylinder) {
      final axis = picked.faceAxis();
      final along = vec(Vector.fromNative(axis.get_direction()), 1.0).normalized();
      final span = Threads.extent(picked);
      final middle = (span.minimum + span.maximum) * 0.5 * mm;
      cylinder = PartSnapCircle(vec(Vector.fromNative(axis.get_origin()), mm).add(along.scale(middle)), along,
        axis.get_radius() * mm);
    }
    final made = PartSnapFace(index, readEdges(picked, mm), plane, cylinder);
    faces.set(index, made);
    return made;
  }

  /** Every edge of the solid. */
  public function edges():ReadonlyArray<PartSnapEdge> {
    final shape = solid();
    if (shape == null) return [];
    final known = allEdges;
    if (known != null) return known;
    final read = readEdges(shape, mmPerUnit());
    allEdges = read;
    return read;
  }

  /** The length of the solid's bounding diagonal, for how long to draw a guide. */
  public function size():Float {
    final shape = solid();
    if (shape != null && diagonal == 0.0) {
      final box = shape.bounds();
      diagonal = vec(Vector.fromNative(box.get_max()), mmPerUnit())
        .distanceTo(vec(Vector.fromNative(box.get_min()), mmPerUnit()));
    }
    return diagonal;
  }

  /** The face of the solid drawn at a viewport pixel, or -1. */
  public function pick(camera:PerspectiveCamera, x:Float, y:Float, width:Float, height:Float):Int {
    final shape = solid();
    if (shape == null) return -1;
    var body = picker;
    if (body == null) {
      body = ProjectionFaces(shape.tessellateRelative(0.001), mmPerUnit() * 0.001, _ -> []);
      picker = body;
    }
    return body.pick(x, y, v -> camera.project(v.x, v.y, v.z, width, height));
  }

  static function pushSnaps(into:Array<SnapFeature>, edge:PartSnapEdge):Void {
    if (!edge.closed) {
      into.push(Vertex(edge.start));
      into.push(Vertex(edge.end));
    }
    if (edge.straight) {
      into.push(EdgeMidpoint(edge.start.lerp(edge.end, 0.5), edge.start, edge.end));
      into.push(EdgeSegment(edge.start, edge.end));
    }
    final circle = edge.circle;
    if (circle != null) into.push(ArcCenter(circle.center, circle.axis, circle.radius));
  }

  /** The edges near the pointer: the hovered face's own, or every edge when it hovers none (a silhouette). */
  public function edgesNear(faceIndex:Int):ReadonlyArray<PartSnapEdge> return face(faceIndex)?.edges ?? edges();

  /** Snap features of the hovered face, or of every edge when no face is hovered. */
  public function snaps(faceIndex:Int):Array<SnapFeature> {
    final result:Array<SnapFeature> = [];
    for (edge in edgesNear(faceIndex)) pushSnaps(result, edge);
    final plane = face(faceIndex)?.plane;
    if (plane != null) result.push(FacePlane(plane.origin, plane.normal, null));
    return result;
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

  /** How far `ray` passes from the drawn curve of `edge`. */
  public static function distanceToEdge(edge:PartSnapEdge, rayOrigin:Vec3, rayDir:Vec3):Float {
    var best = Math.POSITIVE_INFINITY;
    for (i in 1...edge.points.length) {
      final a = edge.points[i - 1];
      final span = edge.points[i].sub(a);
      final length = span.length();
      if (length < 1e-9) continue;
      final unit = span.scale(1.0 / length);
      final t = SpatialInference3D.rayLineParameter(rayOrigin, rayDir, a, unit) ?? 0.0;
      final at = a.add(unit.scale(Math.max(0.0, Math.min(length, t))));
      best = Math.min(best, SpatialInference3D.distanceToRay(at, rayOrigin, rayDir));
    }
    return best;
  }
}
