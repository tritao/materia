package materia.bim.core;

import materia.bim.core.Roof.ProfilePoint;

typedef RoofVertex = {x:Float, y:Float, z:Float}

enum RoofEdgeKind {
  Perimeter;
  Hip;
  Valley;
  Seam;
  Ridge;
}

struct RoofEdge {
  public final a:Int;
  public final b:Int;
  public final kind:RoofEdgeKind;
}

/** Panel underside in absolute millimetres. Counterclockwise faces reference
    shared vertices. Each edge occurs once, including at a pyramid apex. */
class RoofSurface {
  public final vertices:Array<RoofVertex> = [];
  public final faces:Array<Array<Int>> = [];
  public final edges:Array<RoofEdge> = [];

  /** One sloping face per roof panel, excluding vertical edges. The oriented
      triangle sum also handles concave planar faces. Coordinates are in mm. */
  public function surfaceAreaM2():Float {
    var area = 0.0;
    for (face in faces) {
      final a = vertices[face[0]];
      var x = 0.0;
      var y = 0.0;
      var z = 0.0;
      for (i in 2...face.length) {
        final b = vertices[face[i - 1]];
        final c = vertices[face[i]];
        x += (b.y - a.y) * (c.z - a.z) - (b.z - a.z) * (c.y - a.y);
        y += (b.z - a.z) * (c.x - a.x) - (b.x - a.x) * (c.z - a.z);
        z += (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
      }
      area += Math.sqrt(x * x + y * y + z * z) / 2;
    }
    return area / 1e6;
  }

  final panels:Null<RoofPanels>;
  function new(?panels:RoofPanels) {
    this.panels = panels;
  }

  internal static function polygon(panels:RoofPanels):RoofSurface {
    final surface = RoofSurface(panels);
    final indices = Map<String, Int>();
    for (face in panels.faces) {
      final ring:Array<Int> = [];
      for (p in face) {
        final key = p.x + "," + p.y;
        final known = indices.get(key);
        if (known == null) {
          final id = surface.vertex(p.x, p.y, p.z);
          indices.set(key, id);
          ring.push(id);
        } else {
          ring.push(known);
        }
      }
      surface.faces.push(ring);
    }
    // A long front can meet several shorter spans at a split event.
    final owners = Map<String, {index:Int, face:Int}>();
    final points = surface.vertices;
    for (i in 0...surface.faces.length) {
      final face = surface.faces[i];
      var a = face[face.length - 1];
      for (b in face) {
        final p = points[a];
        final q = points[b];
        final ids = [a, b];
        if (p.x == q.x || p.y == q.y) {
          for (k in 0...points.length) {
            final v = points[k];
            if (p.x == q.x ? v.x == p.x && (v.y - p.y) * (v.y - q.y) < 0
              : v.y == p.y && (v.x - p.x) * (v.x - q.x) < 0) {
              ids.push(k);
            }
          }
          ids.sort((u, v) -> std.Comparison.compare(Math.abs(points[u].x - p.x) + Math.abs(points[u].y - p.y),
            Math.abs(points[v].x - p.x) + Math.abs(points[v].y - p.y)));
        }
        for (k in 1...ids.length) {
          final u = ids[k - 1];
          final v = ids[k];
          final key = u.min(v) + ":" + u.max(v);
          final idx = owners.get(key);
          if (idx == null) {
            owners.set(key, {index: surface.edges.length, face: i});
            surface.edges.push(RoofEdge(u, v, Perimeter));
          } else {
            final kind = fold(points, surface.faces[idx.face], face, points[u].z == points[v].z);
            surface.edges[idx.index] = RoofEdge(u, v, kind);
          }
        }
        a = b;
      }
    }
    return surface;
  }

  static function fold(points:Array<RoofVertex>, one:Array<Int>, two:Array<Int>, horizontal:Bool):RoofEdgeKind {
    final a = points[one[0]];
    final b = points[one[1]];
    final c = points[one[2]];
    final det = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    final dx = ((b.z - a.z) * (c.y - a.y) - (c.z - a.z) * (b.y - a.y)) / det;
    final dy = ((c.z - a.z) * (b.x - a.x) - (b.z - a.z) * (c.x - a.x)) / det;
    for (id in two) {
      final p = points[id];
      final delta = p.z - a.z - dx * (p.x - a.x) - dy * (p.y - a.y);
      if (Math.abs(delta) > 1e-7) return if (delta > 0) Valley else if (horizontal) Ridge else Hip;
    }
    return Seam;
  }

  function vertex(x:Float, y:Float, z:Float):Int {
    vertices.push({x: x, y: y, z: z});
    return vertices.length - 1;
  }

  function indexEdges():Void {
    final seen = Map<Int, Int>();
    for (face in faces) {
      var a = face[face.length - 1];
      for (b in face) {
        final key = a.min(b) * vertices.length + a.max(b);
        final index = seen.get(key);
        if (index == null) {
          seen.set(key, edges.length);
          edges.push(RoofEdge(a, b, Perimeter));
        } else {
          edges[index] = RoofEdge(a, b, vertices[a].z == vertices[b].z ? Ridge : Hip);
        }
        a = b;
      }
    }
  }

  internal static function rectangle(spec:Roof.RoofSpec, west:Float, south:Float, east:Float,
      north:Float, low:Float, rise:Float):RoofSurface {
    final surface = RoofSurface();
    final high = low + rise;
    final hip = spec.form == "hip";
    final alongX = hip ? east - west >= north - south : spec.ridge == "x";
    function corner(x:Float, y:Float):Int {
      final far = alongX ? y == north : x == east;
      return surface.vertex(x, y, spec.form == "mono" && far == (spec.pitch > 0) ? high : low);
    }
    final sw = corner(west, south);
    final se = corner(east, south);
    final ne = corner(east, north);
    final nw = corner(west, north);
    if (hip || spec.form == "gable") {
      final inset = hip ? Math.min(east - west, north - south) / 2 : 0.0;
      final x = (east + west) / 2;
      final y = (north + south) / 2;
      final a = surface.vertex(alongX ? west + inset : x, alongX ? y : south + inset, high);
      final b = hip && east - west == north - south ? a
        : surface.vertex(alongX ? east - inset : x, alongX ? y : north - inset, high);
      // Rotate the corner order so the first edge runs parallel to the ridge.
      final c = alongX ? [sw, se, ne, nw] : [se, ne, nw, sw];
      surface.faces.push(a == b ? [c[0], c[1], a] : [c[0], c[1], b, a]);
      if (hip) surface.faces.push([c[1], c[2], b]);
      surface.faces.push(a == b ? [c[2], c[3], b] : [c[2], c[3], a, b]);
      if (hip) surface.faces.push([c[3], c[0], a]);
    } else {
      surface.faces.push([sw, se, ne, nw]);
    }
    surface.indexEdges();
    return surface;
  }

  /** A courtyard or gap between wings splits a cut into multiple paths. */
  public function sections(alongX:Bool, offset:Float):Array<Array<ProfilePoint>> {
    if (panels != null) return panels.profiles(alongX, offset);
    final path = section(alongX, offset);
    return path.length == 0 ? [] : [path];
  }

  /** Intersect the convex roof with an axis-aligned vertical plane, including
      cuts coincident with an eave or ridge. */
  public function section(alongX:Bool, offset:Float):Array<ProfilePoint> {
    if (panels != null) {
      final paths = panels.profiles(alongX, offset);
      if (paths.length > 1) throw Exception("Split roof cut requires sections()");
      return paths.length == 0 ? [] : paths[0];
    }
    final points:Array<ProfilePoint> = [];
    for (edge in edges) {
      final a = vertices[edge.a];
      final b = vertices[edge.b];
      final v = alongX ? a.y : a.x;
      final w = alongX ? b.y : b.x;
      if (v == w || offset < Math.min(v, w) || offset > Math.max(v, w)) continue;
      final t = (offset - v) / (w - v);
      final u = alongX ? a.x + t * (b.x - a.x) : a.y + t * (b.y - a.y);
      if (!points.exists(p -> Math.abs(p.u - u) < 1e-7)) points.push({u: u, z: a.z + t * (b.z - a.z)});
    }
    points.sort((a, b) -> std.Comparison.compare(a.u, b.u));
    return points;
  }
}
