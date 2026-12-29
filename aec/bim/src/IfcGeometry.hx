package materia.bim;

/** Pure-data 3D point/direction in millimetres (zero native/OCCT dependencies). */
struct IfcPoint3 {
  public final x:Float;
  public final y:Float;
  public final z:Float = 0.0;

  public static inline function zero():IfcPoint3 return IfcPoint3(0.0, 0.0, 0.0);
  public static inline function unitX():IfcPoint3 return IfcPoint3(1.0, 0.0, 0.0);
  public static inline function unitY():IfcPoint3 return IfcPoint3(0.0, 1.0, 0.0);
  public static inline function unitZ():IfcPoint3 return IfcPoint3(0.0, 0.0, 1.0);

  public inline function add(other:IfcPoint3):IfcPoint3
    return IfcPoint3(x + other.x, y + other.y, z + other.z);

  public inline function subtract(other:IfcPoint3):IfcPoint3
    return IfcPoint3(x - other.x, y - other.y, z - other.z);
}

/** Pure-data right-handed local placement frame (origin in mm, X-direction and Z-normal). */
struct IfcPlane {
  public final origin:IfcPoint3;
  public final xDirection:IfcPoint3;
  public final normal:IfcPoint3;

  public static inline function xy():IfcPlane
    return IfcPlane(IfcPoint3.zero(), IfcPoint3.unitX(), IfcPoint3.unitZ());
}

/** Pure-data closed prism triangulation for sloped planar polygons (roof faces, sloped decks). */
internal class IfcPrismMesh {
  /** Extrude a simple 3D polygon vertically by `dz` mm into a closed, outward-oriented triangle mesh. */
  public static function verticalPrism(base:Array<IfcPoint3>,
      dz:Float):Null<{
        vertices:Array<IfcPoint3>,
        triangles:Array<Int>
      }> {
    if (base.length < 3 || !dz.isFinite() || dz == 0.0) return null;
    final pts = base.copy();
    var area2 = 0.0;
    for (i in 0...pts.length) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length];
      area2 += a.x * b.y - b.x * a.y;
    }
    if (Math.abs(area2) < 1e-6) return null;
    if (area2 < 0.0) pts.reverse();
    final low = dz > 0.0 ? pts : [for (p in pts) IfcPoint3(p.x, p.y, p.z + dz)];
    final high = dz > 0.0 ? [for (p in pts) IfcPoint3(p.x, p.y, p.z + dz)] : pts;
    final n = low.length;
    final vertices:Array<IfcPoint3> = [];
    for (p in low) vertices.push(p);
    for (p in high) vertices.push(p);

    final tris = triangulate2D([for (p in low) p.x], [for (p in low) p.y]);
    if (tris.length < 3) return null;
    final indices:Array<Int> = [];
    // Bottom face (CW when viewed from +Z, normal pointing -Z).
    var t = 0;
    while (t < tris.length) {
      indices.push(tris[t]);
      indices.push(tris[t + 2]);
      indices.push(tris[t + 1]);
      t += 3;
    }
    // Top face (CCW when viewed from +Z, normal pointing +Z).
    t = 0;
    while (t < tris.length) {
      indices.push(n + tris[t]);
      indices.push(n + tris[t + 1]);
      indices.push(n + tris[t + 2]);
      t += 3;
    }
    // Side walls (outward normals).
    for (i in 0...n) {
      final j = (i + 1) % n;
      indices.push(i);
      indices.push(j);
      indices.push(n + j);
      indices.push(i);
      indices.push(n + j);
      indices.push(n + i);
    }
    return {vertices: vertices, triangles: indices};
  }

  /** Ear-clipping triangulation of a CCW simple 2D polygon. */
  static function triangulate2D(xs:Array<Float>, ys:Array<Float>):Array<Int> {
    final n = xs.length;
    final result:Array<Int> = [];
    if (n < 3) return result;
    if (n == 3) return [0, 1, 2];
    final ring = [for (i in 0...n) i];
    var guard = n * n;
    while (ring.length > 3 && guard-- > 0) {
      final m = ring.length;
      var clipped = false;
      for (i in 0...m) {
        final prev = ring[(i + m - 1) % m];
        final curr = ring[i];
        final next = ring[(i + 1) % m];
        final ax = xs[prev];
        final ay = ys[prev];
        final bx = xs[curr];
        final by = ys[curr];
        final cx = xs[next];
        final cy = ys[next];
        final cross = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
        if (cross <= 1e-9) continue;
        var inside = false;
        for (k in 0...m) {
          final idx = ring[k];
          if (idx == prev || idx == curr || idx == next) continue;
          if (pointInTriangle(xs, ys, idx, prev, curr, next)) {
            inside = true;
            break;
          }
        }
        if (!inside) {
          result.push(prev);
          result.push(curr);
          result.push(next);
          ring.splice(i, 1);
          clipped = true;
          break;
        }
      }
      if (!clipped) break;
    }
    if (ring.length == 3) {
      result.push(ring[0]);
      result.push(ring[1]);
      result.push(ring[2]);
    }
    return result;
  }

  static function pointInTriangle(xs:Array<Float>, ys:Array<Float>, p:Int, a:Int, b:Int, c:Int):Bool {
    final px = xs[p];
    final py = ys[p];
    final ax = xs[a];
    final ay = ys[a];
    final bx = xs[b];
    final by = ys[b];
    final cx = xs[c];
    final cy = ys[c];
    final c1 = (bx - ax) * (py - ay) - (by - ay) * (px - ax);
    final c2 = (cx - bx) * (py - by) - (cy - by) * (px - bx);
    final c3 = (ax - cx) * (py - cy) - (ay - cy) * (px - cx);
    return c1 >= -1e-9 && c2 >= -1e-9 && c3 >= -1e-9;
  }
}
