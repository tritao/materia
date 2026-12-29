package materia.framing;

import materia.bim.core.Dormer;
import materia.bim.core.Roof;
import materia.bim.core.RoofOpening;
import materia.bim.core.RoofSurface.RoofEdge;
import materia.bim.core.RoofSurface.RoofEdgeKind;
import materia.bim.core.RoofSurface.RoofVertex;
import materia.framing.MemberPose.Vec3;

/** Framing role of a roof boundary or interior fold edge. */
enum abstract RoofEdgeRole(String) to String {
  var Ridge = "RIDGE";
  var Hip = "HIP";
  var Valley = "VALLEY";
  var Eave = "EAVE";
  var HighEave = "HIGH";
  var Rake = "RAKE";
  var Seam = "SEAM";
}

/** Architectural source of an opening projected onto a roof face. */
enum abstract RoofOpeningKind(String) to String {
  var Skylight = "SKYLIGHT";
  var Dormer = "DORMER";
  var Penetration = "PENETRATION";
  var Generic = "OPENING";
}

/** Point in a roof face's local (u along eave, v uphill) plane, in millimetres. */
struct RoofLocalPoint implements Equatable {
  public final u:Float;
  public final v:Float;
}

/** Edge incidence seen from one roof face, in counterclockwise face order. */
struct RoofFaceEdgeRef {
  public final edgeIndex:Int;
  public final role:RoofEdgeRole;
  /** True when this face is the single deterministic owner of the edge joint. */
  public final ownsJoint:Bool;
  /** 1-based adjacent face index for shared folds and seams, or null on the roof perimeter. */
  public final neighborFace:Null<Int>;
  public final start:RoofLocalPoint;
  public final end:RoofLocalPoint;

  public function length():Float {
    final du = end.u - start.u;
    final dv = end.v - start.v;
    return Math.sqrt(du * du + dv * dv);
  }
}

/** Single undirected edge in the roof face graph with a single deterministic joint owner. */
struct RoofJointEdge {
  public final index:Int;
  public final id:String;
  public final a:Int;
  public final b:Int;
  public final start:Vec3;
  public final end:Vec3;
  public final length:Float;
  public final role:RoofEdgeRole;
  /** 1-based face index that owns the joint detail along this edge. */
  public final ownerFace:Int;
  /** 1-based adjacent face index, or null for a perimeter edge. */
  public final secondaryFace:Null<Int>;
  /** Unsigned fold angle between incident face normals in degrees; zero on perimeters and seams. */
  public final dihedralDeg:Float;

  public function isShared():Bool return secondaryFace != null;

  public function isPerimeter():Bool return secondaryFace == null;

  public function isOwner(faceIndex:Int):Bool return ownerFace == faceIndex;

  public function otherFace(faceIndex:Int):Null<Int> {
    final other = secondaryFace;
    if (other == null) return null;
    if (ownerFace == faceIndex) return other;
    if (other == faceIndex) return ownerFace;
    return null;
  }
}

/** Roof opening projected into its host face's local (u, v) frame. */
struct RoofFaceOpening {
  public final id:String;
  public final kind:RoofOpeningKind;
  public final faceIndex:Int;
  public final round:Bool;
  public final source:RoofOpening;
  public final dormer:Null<Dormer>;
  public final centerU:Float;
  public final centerV:Float;
  public final polygon:Array<RoofLocalPoint>;
  public final envelope:Array<RoofLocalPoint>;
  public final minU:Float;
  public final maxU:Float;
  public final minV:Float;
  public final maxV:Float;

  public function width():Float return maxU - minU;

  public function depth():Float return maxV - minV;
}

/** One planar face of a roof with a canonical right-handed local frame, classified edges and openings. */
class RoofFaceNode {
  public final id:String;
  public final vertices:Array<Int>;
  public final worldPolygon:Array<Vec3>;
  public final localPolygon:Array<RoofLocalPoint>;
  public final origin:Vec3;
  public final x:Vec3;
  public final y:Vec3;
  public final normal:Vec3;
  public final length:Float;
  public final width:Float;
  public final area:Float;
  public final slope:Float;
  public final pitchDeg:Float;
  public final edges:Array<RoofFaceEdgeRef> = [];
  public final openings:Array<RoofFaceOpening> = [];

  public function new(public final roof:Roof, public final index:Int, vertices:Array<Int>) {
    this.id = '${roof.spec.id}/face/$index';
    this.vertices = vertices.copy();
    worldPolygon = [for (vi in vertices) Vec3.fromVertex(roof.surface.vertices[vi])];
    if (worldPolygon.length < 3) throw Exception('Roof face $id needs at least three vertices');

    // Newell normal is robust on convex and concave planar polygons alike.
    var nx = 0.0;
    var ny = 0.0;
    var nz = 0.0;
    for (i in 0...worldPolygon.length) {
      final p = worldPolygon[i];
      final q = worldPolygon[(i + 1) % worldPolygon.length];
      nx += (p.y - q.y) * (p.z + q.z);
      ny += (p.z - q.z) * (p.x + q.x);
      nz += (p.x - q.x) * (p.y + q.y);
    }
    final mag = Math.sqrt(nx * nx + ny * ny + nz * nz);
    if (!mag.isFinite() || mag < 1e-9) throw Exception('Degenerate roof face $id');
    final flip = nz < 0 ? -1.0 : 1.0;
    normal = Vec3(flip * nx / mag, flip * ny / mag, flip * nz / mag);
    area = mag / 2;

    final horiz = Math.sqrt(normal.x * normal.x + normal.y * normal.y);
    if (horiz < 1e-9) {
      slope = 0.0;
      pitchDeg = 0.0;
      x = roof.alongX() ? Vec3.X : Vec3.Y;
      y = normal.cross(x).normalized();
    } else {
      slope = horiz / normal.z;
      pitchDeg = Math.atan(slope) * 180 / Math.PI;
      // Right-handed frame: x runs horizontally along the eave, y climbs straight up the slope.
      x = Vec3(-normal.y / horiz, normal.x / horiz, 0.0);
      y = normal.cross(x).normalized();
    }

    final anchor = worldPolygon[0];
    final rawU:Array<Float> = [];
    final rawV:Array<Float> = [];
    var minU = Math.POSITIVE_INFINITY;
    var maxU = Math.NEGATIVE_INFINITY;
    var minV = Math.POSITIVE_INFINITY;
    var maxV = Math.NEGATIVE_INFINITY;
    for (p in worldPolygon) {
      final d = p.subtract(anchor);
      final u = d.dot(x);
      final v = d.dot(y);
      rawU.push(u);
      rawV.push(v);
      minU = Math.min(minU, u);
      maxU = Math.max(maxU, u);
      minV = Math.min(minV, v);
      maxV = Math.max(maxV, v);
    }
    // Snap origin directly onto the matching corner vertex when present to eliminate arithmetic drift.
    var cornerOrigin:Null<Vec3> = null;
    for (i in 0...worldPolygon.length) {
      if (Math.abs(rawU[i] - minU) < 1e-9 && Math.abs(rawV[i] - minV) < 1e-9) {
        cornerOrigin = worldPolygon[i];
        break;
      }
    }
    origin = cornerOrigin ?? anchor.add(x.scale(minU)).add(y.scale(minV));
    length = maxU - minU;
    width = maxV - minV;
    localPolygon = [for (i in 0...worldPolygon.length) RoofLocalPoint(rawU[i] - minU, rawV[i] - minV)];
  }

  public function pose():MemberPose return MemberPose(origin, x, normal);

  public function point(u:Float, v:Float, w:Float = 0):Vec3
    return origin.add(x.scale(u)).add(y.scale(v)).add(normal.scale(w));

  public function toLocal(world:Vec3):Vec3 {
    final d = world.subtract(origin);
    return Vec3(d.dot(x), d.dot(y), d.dot(normal));
  }

  /** Intersect a vertical line at plan coordinates (px, py) with this face plane and return face-local (u, v). */
  public function projectPlan(px:Float, py:Float):RoofLocalPoint {
    final pz = origin.z - (normal.x * (px - origin.x) + normal.y * (py - origin.y)) / normal.z;
    final local = toLocal(Vec3(px, py, pz));
    return RoofLocalPoint(local.x, local.y);
  }

  /** Test whether plan coordinates (px, py) lie inside this face's plan polygon. */
  public function containsPlan(px:Float, py:Float):Bool {
    var a = worldPolygon[worldPolygon.length - 1];
    var inside = false;
    for (b in worldPolygon) {
      if ((a.y > py) != (b.y > py) && px < a.x + (py - a.y) * (b.x - a.x) / (b.y - a.y)) inside = !inside;
      a = b;
    }
    return inside;
  }

  public function isFlat():Bool return slope < 1e-7;

  public function isRectangular():Bool {
    if (localPolygon.length != 4 || length <= 1e-6 || width <= 1e-6) return false;
    if (Math.abs(area - length * width) > Math.max(1e-3, length * width * 1e-9)) return false;
    for (p in localPolygon) {
      final onU = Math.abs(p.u) < 1e-5 || Math.abs(p.u - length) < 1e-5;
      final onV = Math.abs(p.v) < 1e-5 || Math.abs(p.v - width) < 1e-5;
      if (!onU || !onV) return false;
    }
    return true;
  }

  public function edgeRoles():Array<RoofEdgeRole> return [for (e in edges) e.role];

  public function edgesByRole(role:RoofEdgeRole):Array<RoofFaceEdgeRef> return edges.filter(e -> e.role == role);

  public function ownedJoints():Array<RoofFaceEdgeRef> return edges.filter(e -> e.ownsJoint);

  public function neighbors():Array<Int> {
    final result:Array<Int> = [];
    for (e in edges) {
      final n = e.neighborFace;
      if (n != null && !result.contains(n)) result.push(n);
    }
    result.sort((a, b) -> std.Comparison.compare(a, b));
    return result;
  }
}

typedef RoofFaceGraph = RoofTopology;

/** Headless face/edge/opening topology graph extracted from an architectural `materia.bim.core.Roof`.
    Provides shared faces, classified edges (Ridge, Hip, Valley, Eave, HighEave, Rake, Seam),
    single-owner edge joints, edit-stable face-local frames, and projected face openings. */
class RoofTopology {
  public final faces:Array<RoofFaceNode> = [];
  public final edges:Array<RoofJointEdge> = [];
  public final openings:Array<RoofFaceOpening> = [];

  public static function from(roof:Roof):RoofTopology return RoofTopology(roof);

  static function edgeKey(a:Int, b:Int):String return a.min(b) + ":" + a.max(b);

  static function splitSegment(a:Int, b:Int, vertices:Array<RoofVertex>):Array<Int> {
    final p = Vec3.fromVertex(vertices[a]);
    final q = Vec3.fromVertex(vertices[b]);
    final dir = q.subtract(p);
    final lenSq = dir.dot(dir);
    if (lenSq < 1e-12) return [a, b];
    final len = Math.sqrt(lenSq);
    final inner:Array<{id:Int, t:Float}> = [];
    for (k in 0...vertices.length) {
      if (k == a || k == b) continue;
      final v = Vec3.fromVertex(vertices[k]);
      final rel = v.subtract(p);
      final t = rel.dot(dir) / lenSq;
      if (t <= 1e-7 || t >= 1.0 - 1e-7) continue;
      final closest = p.add(dir.scale(t));
      if (v.subtract(closest).length() < Math.max(1e-5, len * 1e-9)) inner.push({id: k, t: t});
    }
    if (inner.length == 0) return [a, b];
    inner.sort((u, v) -> std.Comparison.compare(u.t, v.t));
    final ids = [a];
    for (item in inner) ids.push(item.id);
    ids.push(b);
    return ids;
  }

  static function classifyPerimeter(face:RoofFaceNode, start:Vec3, end:Vec3):RoofEdgeRole {
    if (Math.abs(start.z - end.z) > 1e-5) return Rake;
    if (face.isFlat()) return Eave;
    // Face polygon is CCW from above; normal x (end - start) points inward into the face.
    final inward = face.normal.cross(end.subtract(start));
    return inward.dot(face.y) >= 0 ? Eave : HighEave;
  }

  static function classifyShared(kind:RoofEdgeKind):RoofEdgeRole return switch kind {
    case Ridge: Ridge;
    case Hip: Hip;
    case Valley: Valley;
    case Seam: Seam;
    case Perimeter: Seam;
  };

  public function new(public final roof:Roof) {
    final surface = roof.surface;
    for (i in 0...surface.faces.length) faces.push(RoofFaceNode(roof, i + 1, surface.faces[i]));

    // Index surface edges by undirected vertex pair for O(1) lookup.
    final surfaceEdgeByKey:Map<String, RoofEdge> = [];
    for (e in surface.edges) surfaceEdgeByKey.set(edgeKey(e.a, e.b), e);

    // Collect every face's boundary sub-segments in CCW order, handling split edges on multi-wing roofs.
    final faceSubEdges:Array<Array<{u:Int, v:Int, key:String}>> = [for (_ in faces) []];
    final incidences:Map<String, Array<{faceIndex:Int, u:Int, v:Int}>> = [];
    final orderedKeys:Array<String> = [];

    for (i in 0...faces.length) {
      final ring = faces[i].vertices;
      final faceIndex = i + 1;
      for (j in 0...ring.length) {
        final a = ring[j];
        final b = ring[(j + 1) % ring.length];
        final chain = splitSegment(a, b, surface.vertices);
        for (k in 1...chain.length) {
          final u = chain[k - 1];
          final v = chain[k];
          final key = edgeKey(u, v);
          faceSubEdges[i].push({u: u, v: v, key: key});
          final list = incidences.get(key);
          if (list == null) {
            incidences.set(key, [{faceIndex: faceIndex, u: u, v: v}]);
            orderedKeys.push(key);
          } else {
            list.push({faceIndex: faceIndex, u: u, v: v});
          }
        }
      }
    }

    // Build single-owner joint edges.
    final edgeIndexByKey:Map<String, Int> = [];
    for (key in orderedKeys) {
      final refs = incidences.get(key) ?? throw Exception('Missing edge incidences for $key');
      refs.sort((a, b) -> std.Comparison.compare(a.faceIndex, b.faceIndex));
      final primary = refs[0];
      final secondary = refs.length > 1 ? refs[1] : null;
      final faceA = faces[primary.faceIndex - 1];
      final faceB = secondary == null ? null : faces[secondary.faceIndex - 1];
      final p = Vec3.fromVertex(surface.vertices[primary.u]);
      final q = Vec3.fromVertex(surface.vertices[primary.v]);
      final surfaceEdge = surfaceEdgeByKey.get(key);
      final role = if (faceB == null) classifyPerimeter(faceA, p, q) else if (surfaceEdge != null)
        classifyShared(surfaceEdge.kind) else if (Math.abs(p.z - q.z) <= 1e-5) Ridge else Hip;
      var dihedralDeg = 0.0;
      if (faceB != null && role != Seam) {
        final cosAngle = Math.max(-1.0, Math.min(1.0, faceA.normal.dot(faceB.normal)));
        dihedralDeg = Math.acos(cosAngle) * 180 / Math.PI;
      }
      final idx = edges.length;
      edgeIndexByKey.set(key, idx);
      edges.push(RoofJointEdge(idx, '${roof.spec.id}/edge/${idx + 1}', primary.u, primary.v, p, q,
        q.subtract(p).length(), role, primary.faceIndex, secondary?.faceIndex, dihedralDeg));
    }

    // Populate face-local edge references preserving CCW perimeter order.
    for (i in 0...faces.length) {
      final node = faces[i];
      for (sub in faceSubEdges[i]) {
        final idx = edgeIndexByKey.get(sub.key) ?? throw Exception('Missing joint edge ${sub.key}');
        final edge = edges[idx];
        final sLocal = node.toLocal(Vec3.fromVertex(surface.vertices[sub.u]));
        final eLocal = node.toLocal(Vec3.fromVertex(surface.vertices[sub.v]));
        node.edges.push(RoofFaceEdgeRef(idx, edge.role, edge.isOwner(node.index), edge.otherFace(node.index),
          RoofLocalPoint(sLocal.x, sLocal.y), RoofLocalPoint(eLocal.x, eLocal.y)));
      }
    }

    // Extract and project openings onto their host roof faces.
    for (cut in roof.openings) {
      final host = faces.find(f -> f.containsPlan(cut.x, cut.y));
      if (host == null) throw Exception('Opening #${cut.id} does not lie on any face of roof #${roof.spec.id}');
      final dormer = roof.spec.dormers.find(d -> d.id == cut.id);
      final kind:RoofOpeningKind = if (dormer != null) Dormer else if (roof.spec.skylights.exists(s -> s.id == cut.id))
        Skylight else if (roof.spec.penetrations.exists(p -> p.id == cut.id)) Penetration else Generic;
      final center = host.projectPlan(cut.x, cut.y);
      final poly = [for (pt in cut.polygon()) host.projectPlan(pt.x, pt.y)];
      final env = [for (pt in cut.envelope()) host.projectPlan(pt.x, pt.y)];
      var minU = Math.POSITIVE_INFINITY;
      var maxU = Math.NEGATIVE_INFINITY;
      var minV = Math.POSITIVE_INFINITY;
      var maxV = Math.NEGATIVE_INFINITY;
      for (pt in env) {
        minU = Math.min(minU, pt.u);
        maxU = Math.max(maxU, pt.u);
        minV = Math.min(minV, pt.v);
        maxV = Math.max(maxV, pt.v);
      }
      final projected = RoofFaceOpening(cut.id, kind, host.index, cut.round, cut, dormer, center.u, center.v,
        poly, env, minU, maxU, minV, maxV);
      host.openings.push(projected);
      openings.push(projected);
    }
  }

  public function face(index:Int):RoofFaceNode {
    if (index < 1 || index > faces.length)
      throw Exception('Roof face index $index out of bounds for #${roof.spec.id}');
    return faces[index - 1];
  }

  public function edgesByRole(role:RoofEdgeRole):Array<RoofJointEdge> return edges.filter(e -> e.role == role);

  public function sharedEdges():Array<RoofJointEdge> return edges.filter(e -> e.isShared());

  public function perimeterEdges():Array<RoofJointEdge> return edges.filter(e -> e.isPerimeter());

  public function jointBetween(faceA:Int, faceB:Int):Array<RoofJointEdge>
    return edges.filter(e -> (e.ownerFace == faceA && e.secondaryFace == faceB)
      || (e.ownerFace == faceB && e.secondaryFace == faceA));

  /** True when the roof is a regular rectangular mono-pitch or two-face gable roof. */
  public function isRegularGableOrMono():Bool {
    if (faces.length == 1) {
      final f = faces[0];
      return !f.isFlat() && f.isRectangular() && f.edgesByRole(Eave).length == 1
        && f.edgesByRole(HighEave).length == 1 && f.edgesByRole(Rake).length == 2;
    }
    if (faces.length == 2) {
      return faces.all(f -> !f.isFlat() && f.isRectangular() && f.edgesByRole(Eave).length == 1
        && f.edgesByRole(Ridge).length == 1 && f.edgesByRole(Rake).length == 2)
        && edgesByRole(Ridge).length == 1;
    }
    return false;
  }
}
