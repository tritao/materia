package simkit.blueprint.ui;

import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.ui.ModelessFaceSketchController.ExternalSnapPoint;
import componentkit.Blueprint.BlueprintPose;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import spatialkit.SpatialInference3D;
import spatialkit.SpatialInference3D.DragInferenceResult;
import spatialkit.SpatialInference3D.InferenceResult;
import spatialkit.SpatialInference3D.SnapFeature;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;

/** A solid to read geometry from, with the millimetres one of its model units measures. */
typedef SolidBody = {
  final shape:Shape;
  final mmPerUnit:Float;
}

/** Where a ray first meets a solid, in the solid's own frame (mm). */
struct SolidFaceHit {
  public final faceIndex:Int;
  public final point:Vec3;
  public final distanceMm:Float;
}

/** A neighbour's bore or port axis that a point is held on, in the edited part's frame (mm). */
struct CoaxialSnap {
  public final occurrenceId:String;
  public final axisOrigin:Vec3;
  public final axisDirection:Vec3;
  /** Zero for a port, which has an axis but no radius. */
  public final radiusMm:Float;
  /** The point on the axis, with its cue. */
  public final inference:InferenceResult;
}

/** The triangles of a solid in its own frame (mm), for picking exactly the face under a ray. */
class SolidFaceMesh {
  static inline final DEFLECTION:Float = 0.002;

  final corners:Array<Vec3> = [];
  final faces:Array<Int> = [];

  public function new(body:SolidBody) {
    final mesh = body.shape.tessellateRelative(DEFLECTION);
    for (range in mesh.faceRanges) {
      for (at in range.firstIndex...range.endIndex()) {
        final offset = mesh.indices.getInt32(at * 4) * 24;
        corners.push(Vec3(mesh.vertices.getDouble(offset), mesh.vertices.getDouble(offset + 8),
          mesh.vertices.getDouble(offset + 16)).scale(body.mmPerUnit));
        if ((at - range.firstIndex) % 3 == 0) faces.push(range.faceIndex);
      }
    }
  }

  /** The nearest face in front of `origin` along the unit direction `dir`, or null. */
  public function pick(origin:Vec3, dir:Vec3):Null<SolidFaceHit> {
    var best = Math.POSITIVE_INFINITY;
    var face = -1;
    for (i in 0...faces.length) {
      final t = distanceTo(corners[i * 3], corners[i * 3 + 1], corners[i * 3 + 2], origin, dir);
      if (t == null || t >= best) continue;
      best = t;
      face = faces[i];
    }
    return face < 0 ? null : SolidFaceHit(face, origin.add(dir.scale(best)), best);
  }

  static function distanceTo(a:Vec3, b:Vec3, c:Vec3, origin:Vec3, dir:Vec3):Null<Float> {
    final ab = b.sub(a);
    final ac = c.sub(a);
    final p = dir.cross(ac);
    final det = ab.dot(p);
    if (Math.abs(det) < 1e-12) return null;
    final from = origin.sub(a);
    final u = from.dot(p) / det;
    if (u < 0.0 || u > 1.0) return null;
    final q = from.cross(ab);
    final v = dir.dot(q) / det;
    if (v < 0.0 || u + v > 1.0) return null;
    final t = ac.dot(q) / det;
    return t >= 0.0 ? t : null;
  }
}

/** Snap features of one solid in its own frame (mm), shared by every occurrence with the same blueprint hash. */
class SolidSnapGeometry {
  /** A solid with more faces than this offers only its bounding box, so that entering an edit stays immediate. */
  public static inline final MAX_EXACT_FACES:Int = 600;

  /** Bounding corners and box planes, then the exact planes, axes, edges and vertices of the B-Rep. */
  public final features:Array<SnapFeature> = [];
  final boxPlanes:Array<SnapFeature> = [];
  final facePlanes:Map<Int, SnapFeature> = Map();
  var mesh:Null<SolidFaceMesh> = null;

  public function new(public final low:Vec3, public final high:Vec3, body:Null<SolidBody>) {
    for (i in 0...8) {
      features.push(Vertex(Vec3(i & 1 != 0 ? high.x : low.x, i & 2 != 0 ? high.y : low.y,
        i & 4 != 0 ? high.z : low.z)));
    }
    final middle = low.lerp(high, 0.5);
    for (axis in 0...3) {
      final normal = SpatialInference3D.worldAxis(axis);
      final half = high.sub(low).dot(normal) * 0.5;
      boxPlanes.push(FacePlane(middle.sub(normal.scale(half)), normal.negate(), "bounds"));
      boxPlanes.push(FacePlane(middle.add(normal.scale(half)), normal, "bounds"));
    }
    for (plane in boxPlanes) features.push(plane);
    if (body == null || body.shape.subshapeCount(CadKit.ShapeKind.Face) > MAX_EXACT_FACES) return;
    readFaces(body);
    readEdges(body);
    for (plane in facePlanes) features.push(plane);
  }

  public static function ofBody(body:SolidBody):SolidSnapGeometry {
    final bounds = body.shape.bounds();
    return SolidSnapGeometry(point(bounds.get_min(), body), point(bounds.get_max(), body), body);
  }

  static function vector(v:CadKit.Vec3):Vec3 {
    final read = Vector.fromNative(v);
    return Vec3(read.x, read.y, read.z);
  }

  static function point(v:CadKit.Vec3, body:SolidBody):Vec3 return vector(v).scale(body.mmPerUnit);

  function readFaces(body:SolidBody):Void {
    for (index in 0...body.shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = body.shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      try {
        final center = point(face.center(), body);
        switch face.surfaceKind() {
          case Plane:
            facePlanes.set(index, FacePlane(center, vector(face.faceNormal()).normalized(), "face"));
          case Cylinder:
            final axis = face.faceAxis();
            final origin = point(axis.get_origin(), body);
            final direction = vector(axis.get_direction()).normalized();
            features.push(ArcCenter(origin.add(direction.scale(center.sub(origin).dot(direction))), direction,
              axis.get_radius() * body.mmPerUnit));
          default:
        }
      } catch (_:cadkit.CadKitError) {
        // A degenerate face offers no snap; its neighbours and the bounding box still do.
      }
    }
  }

  function readEdges(body:SolidBody):Void {
    for (index in 0...body.shape.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = body.shape.subshape(CadKit.ShapeKind.Edge, index);
      defer edge.close();
      try {
        final kind = edge.curveKind();
        if (kind == CadKit.CurveKind.Line) {
          final a = point(edge.positionAt(0.0), body);
          final b = point(edge.positionAt(1.0), body);
          features.push(Vertex(a));
          features.push(Vertex(b));
          features.push(EdgeMidpoint(a.lerp(b, 0.5), a, b));
          features.push(EdgeSegment(a, b));
        } else if (kind == CadKit.CurveKind.Circle) {
          final axis = edge.edgeAxis();
          features.push(ArcCenter(point(axis.get_origin(), body), vector(axis.get_direction()).normalized(),
            axis.get_radius() * body.mmPerUnit));
        }
      } catch (_:cadkit.CadKitError) {
        // As for faces: skip an edge the kernel cannot describe.
      }
    }
  }

  /** The plane of the face a local ray meets first and how far away that is; the box stands in for a missing solid. */
  public function planeUnder(origin:Vec3, dir:Vec3, body:Null<SolidBody>):Null<{
    plane:Null<SnapFeature>,
    distanceMm:Float
  }> {
    final box = boxHit(origin, dir);
    if (box == null || body == null) return box;
    var picker = mesh;
    if (picker == null) {
      picker = SolidFaceMesh(body);
      mesh = picker;
    }
    final hit = picker.pick(origin, dir);
    return hit == null ? null : {plane: facePlanes.get(hit.faceIndex), distanceMm: hit.distanceMm};
  }

  function boxHit(origin:Vec3, dir:Vec3):Null<{plane:Null<SnapFeature>, distanceMm:Float}> {
    final o = origin.toArray();
    final d = dir.toArray();
    final lows = low.toArray();
    final highs = high.toArray();
    var near = 0.0;
    var far = Math.POSITIVE_INFINITY;
    var side = -1;
    for (axis in 0...3) {
      if (Math.abs(d[axis]) < 1e-12) {
        if (o[axis] < lows[axis] || o[axis] > highs[axis]) return null;
        continue;
      }
      final forward = d[axis] > 0.0;
      final enter = ((forward ? lows[axis] : highs[axis]) - o[axis]) / d[axis];
      final leave = ((forward ? highs[axis] : lows[axis]) - o[axis]) / d[axis];
      if (enter > near) {
        near = enter;
        side = axis * 2 + (forward ? 0 : 1);
      }
      far = Math.min(far, leave);
      if (near > far) return null;
    }
    return {plane: side < 0 ? null : boxPlanes[side], distanceMm: near};
  }
}

/** One other occurrence of the assembly, read into the edited part's frame. */
private class Neighbour {
  final pose:BlueprintPose;
  public final targets:Array<SnapFeature>;

  public function new(public final id:String, public final geometry:SolidSnapGeometry,
      public final body:Null<SolidBody>, occurrence:ResolvedOccurrence, final edited:Transform3,
      ports:Map<String, BlueprintPose>) {
    pose = occurrence.pose;
    targets = [for (feature in geometry.features) place(feature)];
    for (port in ports) {
      targets.push(place(ArcCenter(Vec3(port.ox, port.oy, port.oz), Vec3(port.zx, port.zy, port.zz).normalized(),
        0.0)));
    }
  }

  // A mirrored instance has a left-handed basis, which a `Transform3` cannot hold, so its own pose is applied as is.
  function point(p:Vec3):Vec3 {
    final world = pose.transformPoint(p.x, p.y, p.z);
    return edited.inverse().transformPoint(world.x, world.y, world.z);
  }

  function direction(v:Vec3):Vec3 {
    final world = pose.transformVector(v.x, v.y, v.z);
    return edited.inverse().transformVector(world.x, world.y, world.z);
  }

  function place(feature:SnapFeature):SnapFeature return switch feature {
    case Vertex(p): Vertex(point(p));
    case EdgeMidpoint(p, a, b): EdgeMidpoint(point(p), point(a), point(b));
    case EdgeSegment(a, b): EdgeSegment(point(a), point(b));
    case ArcCenter(center, normal, radius): ArcCenter(point(center), direction(normal), radius);
    case FacePlane(origin, normal, label): FacePlane(point(origin), direction(normal), '$id ${label ?? "face"}');
  };

  /** The plane under a ray given in the edited part's frame, in that frame too. */
  public function planeUnder(origin:Vec3, dir:Vec3):Null<{plane:Null<SnapFeature>, distanceMm:Float}> {
    final at = edited.transformPointVec(origin).sub(Vec3(pose.ox, pose.oy, pose.oz));
    final along = edited.transformVectorVec(dir);
    final x = Vec3(pose.xx, pose.xy, pose.xz);
    final y = Vec3(pose.yx, pose.yy, pose.yz);
    final z = Vec3(pose.zx, pose.zy, pose.zz);
    final hit = geometry.planeUnder(Vec3(at.dot(x), at.dot(y), at.dot(z)),
      Vec3(along.dot(x), along.dot(y), along.dot(z)), body);
    final plane = hit?.plane;
    return hit == null || plane == null ? hit : {plane: place(plane), distanceMm: hit.distanceMm};
  }
}

/** What `BlueprintNeighbourContext` reads the other occurrences from. */
typedef NeighbourSource = {
  final session:BlueprintAssemblySession;
  final editedId:String;
  /** The edited occurrence's pose in the assembly (mm). */
  final editedPose:Transform3;
  /** The solid an occurrence shows now, or null when only its bounds are known. */
  final bodyOf:(ResolvedOccurrence) -> Null<SolidBody>;
  /** Geometry already read, by blueprint hash. */
  final cache:Map<String, SolidSnapGeometry>;
}

/**
 * Read-only snap geometry of every occurrence around the one being edited. All coordinates are millimetres in the
 * edited part's own frame, which is the frame `PartPushPullDraft` and face sketches measure in.
 */
class BlueprintNeighbourContext {
  static inline final PARALLEL_COS:Float = 0.9999;

  /** Everything that can be snapped to. A `FacePlane` here is unbounded: use `targetsUnder` for a cursor ray. */
  public final targets:ReadonlyArray<SnapFeature>;
  final neighbours:Array<Neighbour> = [];

  public function new(source:NeighbourSource) {
    final session = source.session;
    final all:Array<SnapFeature> = [];
    for (occurrence in session.evaluated()?.resolved ?? []) {
      if (occurrence.id == source.editedId) continue;
      final body = source.bodyOf(occurrence);
      final geometry = geometryOf(source, occurrence, body);
      if (geometry == null) continue;
      final neighbour = Neighbour(occurrence.id, geometry, body, occurrence, source.editedPose,
        session.resolvePortPosesForOccurrence(occurrence));
      neighbours.push(neighbour);
      for (target in neighbour.targets) all.push(target);
    }
    targets = all;
  }

  static function geometryOf(source:NeighbourSource, occurrence:ResolvedOccurrence,
      body:Null<SolidBody>):Null<SolidSnapGeometry> {
    if (body == null) {
      final bounds = source.session.previewMesh(occurrence.id)?.bounds;
      if (bounds == null) return null;
      final low = bounds.get_min();
      final high = bounds.get_max();
      return SolidSnapGeometry(Vec3(low.get_x(), low.get_y(), low.get_z()),
        Vec3(high.get_x(), high.get_y(), high.get_z()), null);
    }
    final key = occurrence.hash;
    final known = key == null ? null : source.cache.get(key);
    if (known != null) return known;
    final read = SolidSnapGeometry.ofBody(body);
    if (key != null) source.cache.set(key, read);
    return read;
  }

  /** The corners, midpoints, centres and ports of every neighbour, each named for the cue of a face sketch. */
  public function sketchPoints():Array<ExternalSnapPoint> {
    final points:Array<ExternalSnapPoint> = [];
    for (neighbour in neighbours) {
      for (target in neighbour.targets) {
        final named:Null<{at:Vec3, what:String}> = switch target {
          case ArcCenter(center, _, radius): {at: center, what: radius > 0.0 ? "centre" : "port"};
          case Vertex(p): {at: p, what: "corner"};
          case EdgeMidpoint(p, _, _): {at: p, what: "midpoint"};
          case EdgeSegment(_, _) | FacePlane(_, _, _): null;
        };
        if (named != null)
          points.push(ExternalSnapPoint(named.at.x, named.at.y, named.at.z, '${neighbour.id} ${named.what}'));
      }
    }
    return points;
  }

  /** The targets a cursor ray may snap to: every point and edge, but only the face plane it actually meets first. */
  public function targetsUnder(origin:Vec3, dir:Vec3):Array<SnapFeature> {
    final result = [for (target in targets) if (!target.match(FacePlane(_, _, _))) target];
    var nearest = Math.POSITIVE_INFINITY;
    var plane:Null<SnapFeature> = null;
    for (neighbour in neighbours) {
      final hit = neighbour.planeUnder(origin, dir);
      if (hit == null || hit.distanceMm >= nearest) continue;
      nearest = hit.distanceMm;
      plane = hit.plane;
    }
    if (plane != null) result.push(plane);
    return result;
  }

  /**
   * The neighbour height nearest to `cursor` along a face's normal, as a flush drag of that face, or null when none lies
   * within `toleranceMm`. Parallel faces, vertices, midpoints and centres all give a height.
   */
  public function flushHeight(origin:Vec3, normal:Vec3, cursor:Vec3, toleranceMm:Float):Null<DragInferenceResult> {
    final unit = normal.normalized();
    var best:Null<Vec3> = null;
    var bestGap = toleranceMm;
    for (target in targets) {
      final at:Null<Vec3> = switch target {
        case Vertex(p) | EdgeMidpoint(p, _, _): p;
        case ArcCenter(center, _, _): center;
        case FacePlane(on, facing, _): Math.abs(facing.dot(unit)) > PARALLEL_COS ? on : null;
        case EdgeSegment(_, _): null;
      };
      if (at == null) continue;
      final gap = Math.abs(at.sub(cursor).dot(unit));
      final known = best;
      final closer = known == null || gap < bestGap - 1e-9 || at.distanceTo(cursor) < known.distanceTo(cursor);
      if (gap > bestGap + 1e-9 || !closer) continue;
      best = at;
      bestGap = Math.min(gap, toleranceMm);
    }
    if (best == null) return null;
    // Look straight at the height, so that the shared engine projects it and writes the cue.
    final side = across(unit);
    return SpatialInference3D.projectDragAlongAxis(origin, unit, best.sub(side), side, [Vertex(best)], 1e-6);
  }

  /** The bore, circular edge or port axis nearest to `cursor`, or null when none passes within `toleranceMm`. */
  public function coaxialAxis(cursor:Vec3, toleranceMm:Float):Null<CoaxialSnap> {
    var found:Null<CoaxialSnap> = null;
    var bestGap = toleranceMm;
    for (neighbour in neighbours) {
      for (target in neighbour.targets) {
        if (target is ArcCenter(center, axis, radius)) {
          final on = center.add(axis.scale(cursor.sub(center).dot(axis)));
          final gap = on.distanceTo(cursor);
          // At one distance a bore says more than the port at its mouth.
          final known = found;
          final better = gap < bestGap - 1e-9 || known == null || (known.radiusMm == 0.0 && radius > 0.0);
          if (gap > bestGap + 1e-9 || !better) continue;
          final side = gap > 1e-9 ? on.sub(cursor).normalized() : across(axis);
          final held = SpatialInference3D.resolvePoint(on.sub(side), side, null, LocalAxis(center, axis, "magenta"), [],
            toleranceMm);
          found = CoaxialSnap(neighbour.id, center, axis, radius, InferenceResult(held.point, held.kind, center,
            held.point, "Coaxial", held.colorHex));
          bestGap = Math.min(gap, toleranceMm);
        }
      }
    }
    return found;
  }

  /** A unit vector across `unit`. */
  static function across(unit:Vec3):Vec3
    return unit.cross(Math.abs(unit.z) < 0.9 ? Vec3.unitZ() : Vec3.unitX()).normalized();
}
