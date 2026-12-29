package materia.arch;

import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceLayout.ServiceRoutes;
import materia.arch.ServiceLayout.ServiceSegment;
import materia.bim.core.Beam;
import materia.bim.core.Column;
import materia.bim.core.PadFooting.ConcreteBox;
import materia.bim.core.PolygonRoom.PolygonPart;
import materia.bim.core.Roof;
import materia.bim.core.Roof.ProfilePoint;
import materia.bim.core.RoofPenetration.RoofSleeve;
import materia.bim.core.RoofSurface.RoofVertex;
import materia.bim.core.RoofTrim;
import materia.bim.core.Slab;
import materia.bim.core.Stair;
import materia.bim.core.StairPiece;
import materia.bim.core.StripFoundation;
import materia.bim.core.Wall;
import materia.terrain.Earthworks;
import materia.terrain.Terrain;

/** Pure-data indexed triangle mesh in world millimetres (Z-up). */
struct IndexedTriangleMesh {
  public final positions:Array<Float>;
  public final indices:Array<Int>;
}

/**
 * Pure-data solid primitive in world millimetres (Z-up).
 *
 * Building elements decompose into these once (`BuildingSceneMesh.*Solid(s)`); each renderer then
 * chooses how to realize them: `BuildingSceneMesh.triangulate` for pure-data scenes, or boolean
 * operations in a solid kernel for watertight desktop previews.
 */
enum BuildingSolid {
  Box(x0:Float, y0:Float, z0:Float, x1:Float, y1:Float, z1:Float);
  /** Level or sloped planar polygon swept straight up by `height`. */
  VerticalPanel(path:Array<RoofVertex>, height:Float);
  /** YZ (`vertical`) or XZ cross-section swept along the other plan axis over `[low, high]`. */
  ProfilePrism(vertical:Bool, low:Float, high:Float, path:Array<ProfilePoint>);
  /** Matching bottom and top rings, which may meet along an edge. */
  Wedge(bottom:Array<RoofVertex>, top:Array<RoofVertex>);
  Sleeve(sleeve:RoofSleeve);
}

/** One solid of a composite element with a suffix that is unique and stable within that element. */
struct BuildingSolidPart {
  public final key:String;
  public final solid:BuildingSolid;
}

/** Pure-data locally centered triangle mesh with normals and bounds, all in millimetres (Z-up). */
struct CenteredTriangleMesh {
  public final positions:Array<Float>;
  public final normals:Array<Float>;
  public final indices:Array<Int>;
  public final center:Array<Float>;
  public final size:Array<Float>;
}

/** Pure-data descriptor for one 3D MEP service route tube segment in millimetres. */
struct ServiceTubeSpec {
  public final id:String;
  public final meshKey:String;
  public final label:String;
  public final cx:Float;
  public final cy:Float;
  public final cz:Float;
  public final dx:Float;
  public final dy:Float;
  public final dz:Float;
  public final radius:Float;
  public final size:Array<Float>;
  public final color:Int;
}

/** Pure-data descriptor for one 3D MEP service route node (device cube or bend sphere) in millimetres. */
struct ServicePointSpec {
  public final id:String;
  public final meshKey:Null<String>;
  public final label:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final diameter:Float;
  public final isBox:Bool;
  public final color:Int;
}

/**
 * Pure-data, Wasm-safe (`host` + `wasm32` + `wasm-gc`) element decomposition and 3D mesh
 * triangulation primitives shared by the desktop renderers and the browser WebGL scene builder.
 */
class BuildingSceneMesh {
  public static inline final TUBE_SIDES = 12;
  public static inline final NODE_RINGS = 6;
  /** Default cube edge for a service device or unconnected point, in mm. */
  public static inline final DEVICE_EDGE_MM = 80.0;
  public static inline final UNUSED_SERVICE_COLOR = 0x8a9097;

  public static function serviceSegmentId(segment:ServiceSegment):String {
    return "hxon:" + segment.id + ":derived:segment/" + segment.index;
  }

  public static function servicePointId(point:ServicePoint):String {
    return "hxon:" + point.id;
  }

  /** Rectangular floor panel below its storey datum, before threshold pockets are cut. */
  public static function slabSolid(slab:Slab, elevation:Int):BuildingSolid {
    final p = slab.part;
    final base = slab.base(elevation) * 1.0;
    return Box(p.x, p.y, base, p.east(), p.north(), base + slab.thickness);
  }

  public static function columnSolid(c:Column):BuildingSolid
    return Box(c.left(), c.south(), c.bottom, c.left() + c.width, c.south() + c.depth, c.bottom * 1.0 + c.height);

  public static function beamSolid(b:Beam):BuildingSolid
    return Box(b.left, b.south, b.bottom, b.left + b.sizeX(), b.south + b.sizeY(), b.bottom + b.spec.depth);

  /** Non-empty concrete prisms of a pad, raft or strip, followed by any polygonal strip pours. */
  public static function concreteSolids(parts:Array<ConcreteBox>, ?strip:StripFoundation):Array<BuildingSolidPart> {
    final out:Array<BuildingSolidPart> = [];
    for (i in 0...parts.length) {
      final p = parts[i];
      if (p.east <= p.west || p.north <= p.south || p.top <= p.bottom) continue;
      final path = p.path;
      out.push(BuildingSolidPart('$i', path == null
        ? Box(p.west, p.south, p.bottom, p.east, p.north, p.top)
        : VerticalPanel([for (c in path) {x: c.x, y: c.y, z: p.bottom}], p.top - p.bottom)));
    }
    if (strip != null) {
      for (i in 0...strip.pours.length) {
        final pour = strip.pours[i];
        out.push(BuildingSolidPart('pour$i',
          VerticalPanel([for (c in pour.path) {x: c.x, y: c.y, z: pour.base}], strip.top - pour.base)));
      }
    }
    return out;
  }

  /**
   * Elevation rectangle of a straight wall as a full-depth box. `u` runs along the untrimmed
   * baseline (the same datum as `Opening.along`), `z` is absolute, and `grow` extends both faces.
   */
  public static function wallPanel(wall:Wall, u0:Float, u1:Float, z0:Float, z1:Float,
      grow:Float = 0.0):BuildingSolid {
    return wall.vertical
      ? Box(wall.left() - grow, wall.y + u0, z0, wall.right() + grow, wall.y + u1, z1)
      : Box(wall.x + u0, wall.bottom() - grow, z0, wall.x + u1, wall.top() + grow, z1);
  }

  /**
   * Wall head under a roof profile, swept through the wall depth (`lengthwise`, profile along the
   * wall) or along its span (profile across the wall). The section closes at `floor`; the profile
   * never dips below `base`.
   */
  public static function wallHeadPrism(wall:Wall, path:Array<ProfilePoint>, lengthwise:Bool, base:Float,
      floor:Float):BuildingSolid {
    final section:Array<ProfilePoint> = [for (p in path) {u: p.u, z: base.max(p.z)}];
    section.push({u: path[path.length - 1].u, z: floor});
    section.push({u: path[0].u, z: floor});
    final vertical = wall.vertical == lengthwise;
    return ProfilePrism(vertical, vertical ? wall.left() : wall.bottom(), vertical ? wall.right() : wall.top(),
      section);
  }

  /** Mitred wall or (possibly sloping) floor of a polygon room or deck, before openings are cut. */
  public static function polygonPartSolid(part:PolygonPart):BuildingSolid
    return VerticalPanel([for (c in part.path) {x: c.x, y: c.y, z: part.bottom + part.rise(c.x, c.y)}], part.height);

  public static function stairPieceSolid(stair:Stair, piece:StairPiece):BuildingSolid {
    return piece.horizontal
      ? VerticalPanel([for (p in piece.path) {x: p.u, y: p.z, z: stair.bottom + piece.low}], piece.high - piece.low)
      : ProfilePrism(piece.vertical, piece.low, piece.high,
      [for (p in piece.path) {u: p.u, z: stair.bottom + p.z}]);
  }

  /** One panel per roof facet with vertical thickness `depth`, before roof openings are cut. */
  public static function roofSolids(roof:Roof, depth:Float):Array<BuildingSolid> {
    final vertices = roof.surface.vertices;
    return [for (face in roof.surface.faces) VerticalPanel([for (index in face) vertices[index]], depth)];
  }

  /** Every panel, board, tapering cheek and sleeve of one roof trim element. */
  public static function roofTrimSolids(trim:RoofTrim):Array<BuildingSolidPart> {
    final out:Array<BuildingSolidPart> = [];
    for (i in 0...trim.panels.faces.length)
      out.push(BuildingSolidPart('p$i', VerticalPanel(trim.panels.faces[i], trim.height)));
    for (i in 0...trim.prisms.length) {
      final board = trim.prisms[i];
      out.push(BuildingSolidPart('pr$i', ProfilePrism(board.vertical, board.start, board.end, board.path)));
    }
    for (i in 0...trim.wedges.length) {
      final bottom = trim.wedges[i].bottom.faces;
      final top = trim.wedges[i].top.faces;
      for (j in 0...bottom.length.min(top.length))
        out.push(BuildingSolidPart('w${i}_$j', Wedge(bottom[j], top[j])));
    }
    for (i in 0...trim.sleeves.length) out.push(BuildingSolidPart('sl$i', Sleeve(trim.sleeves[i])));
    return out;
  }

  /** Triangulate any shared solid, or `null` when it is degenerate. */
  public static function triangulate(solid:BuildingSolid):Null<IndexedTriangleMesh> return switch solid {
    case Box(x0, y0, z0, x1, y1, z1):
      verticalExtrusion([{x: x0, y: y0, z: z0}, {x: x1, y: y0, z: z0}, {x: x1, y: y1, z: z0}, {x: x0, y: y1, z: z0}],
        z1 - z0);
    case VerticalPanel(path, height): verticalExtrusion(path, height);
    case ProfilePrism(vertical, low, high, path): profilePrism(vertical, low, high, path);
    case Wedge(bottom, top): wedge(bottom, top);
    case Sleeve(s): sleeve(s);
  };

  /** Extrude a 3D bottom polygon straight upward by `height` (mm) into a closed indexed mesh. */
  public static function verticalExtrusion(bottomPoly:Array<RoofVertex>, height:Float):Null<IndexedTriangleMesh> {
    final n = bottomPoly.length;
    if (n < 3 || height <= 0.1) return null;
    final positions:Array<Float> = [];

    // 0..n-1: bottom ring, n..2n-1: top ring
    for (p in bottomPoly) {
      positions.push(p.x);
      positions.push(p.y);
      positions.push(p.z);
    }
    for (p in bottomPoly) {
      positions.push(p.x);
      positions.push(p.y);
      positions.push(p.z + height);
    }
    return closeRings(positions, [for (p in bottomPoly) p.x], [for (p in bottomPoly) p.y]);
  }

  /** Extrude a 2D cross-section (`ProfilePoint`: u, z) along the perpendicular axis `[low, high]` (mm). */
  public static function profilePrism(vertical:Bool, low:Float, high:Float,
      path:Array<ProfilePoint>):Null<IndexedTriangleMesh> {
    final n = path.length;
    if (n < 3 || Math.abs(high - low) <= 0.1) return null;
    final lo = low.min(high);
    final hi = low.max(high);
    final positions:Array<Float> = [];

    function pushPoint(cross:Float, p:ProfilePoint):Void {
      positions.push(vertical ? cross : p.u);
      positions.push(vertical ? p.u : cross);
      positions.push(p.z);
    }

    for (p in path) pushPoint(lo, p);
    for (p in path) pushPoint(hi, p);
    return closeRings(positions, [for (p in path) p.u], [for (p in path) p.z]);
  }

  /** Connect two matching 3D polygon rings (`bot`, `top`) into a closed indexed wedge mesh. */
  public static function wedge(bot:Array<RoofVertex>, top:Array<RoofVertex>):Null<IndexedTriangleMesh> {
    final n = bot.length;
    if (n < 3 || top.length != n) return null;
    final positions:Array<Float> = [];
    for (p in bot) {
      positions.push(p.x);
      positions.push(p.y);
      positions.push(p.z);
    }
    for (p in top) {
      positions.push(p.x);
      positions.push(p.y);
      positions.push(p.z);
    }
    return closeRings(positions, [for (p in bot) p.x], [for (p in bot) p.y]);
  }

  /**
   * Close two matching rings (vertices `0..n-1` and `n..2n-1`) into a mesh whose triangles all face
   * outward, counterclockwise. `(u, v)` is the first ring in the plane of its section. Either ring
   * direction and either sweep direction are accepted.
   */
  static function closeRings(positions:Array<Float>, u:Array<Float>, v:Array<Float>):IndexedTriangleMesh {
    final n = u.length;
    final cap = capTriangles(u, v);
    final indices:Array<Int> = [];
    var t = 0;
    while (t < cap.length) {
      indices.push(cap[t]);
      indices.push(cap[t + 2]);
      indices.push(cap[t + 1]);

      indices.push(n + cap[t]);
      indices.push(n + cap[t + 1]);
      indices.push(n + cap[t + 2]);
      t += 3;
    }
    // Side quads
    for (i in 0...n) {
      final next = (i + 1) % n;
      indices.push(i);
      indices.push(next);
      indices.push(n + next);

      indices.push(i);
      indices.push(n + next);
      indices.push(n + i);
    }
    // The faces agree with each other, so a negative volume means all of them point inward.
    if (signedVolume(positions, indices) < 0.0) {
      t = 0;
      while (t < indices.length) {
        final second = indices[t + 1];
        indices[t + 1] = indices[t + 2];
        indices[t + 2] = second;
        t += 3;
      }
    }
    return IndexedTriangleMesh(positions, indices);
  }

  /**
   * Ear-clip a simple polygon into `n - 2` triangles that turn the same way as the polygon, so that
   * concave sections are capped without reversed or overlapping faces.
   */
  static function capTriangles(u:Array<Float>, v:Array<Float>):Array<Int> {
    final n = u.length;
    var area = 0.0;
    for (i in 0...n) {
      final next = (i + 1) % n;
      area += u[i] * v[next] - u[next] * v[i];
    }
    final turn = area < 0.0 ? -1.0 : 1.0;
    final ring:Array<Int> = [for (i in 0...n) i];
    final out:Array<Int> = [];

    function bend(a:Int, b:Int, c:Int):Float
      return turn * ((u[b] - u[a]) * (v[c] - v[a]) - (v[b] - v[a]) * (u[c] - u[a]));
    function same(a:Int, b:Int):Bool return u[a] == u[b] && v[a] == v[b];
    function isEar(a:Int, b:Int, c:Int):Bool {
      if (bend(a, b, c) <= 1e-6) return false;
      for (p in ring) {
        if (same(p, a) || same(p, b) || same(p, c)) continue;
        if (bend(a, b, p) >= -1e-6 && bend(b, c, p) >= -1e-6 && bend(c, a, p) >= -1e-6) return false;
      }
      return true;
    }
    function clip(at:Int):Void {
      out.push(ring[(at + ring.length - 1) % ring.length]);
      out.push(ring[at]);
      out.push(ring[(at + 1) % ring.length]);
    }

    while (ring.length > 3) {
      final m = ring.length;
      var ear = -1;
      // Starting at the second vertex keeps a convex polygon fanned from its first.
      for (i in 1...(m + 1)) {
        if (isEar(ring[i - 1], ring[i % m], ring[(i + 1) % m])) {
          ear = i % m;
          break;
        }
      }
      // No proper ear: remove a collinear or repeated point, which keeps its edges closed.
      if (ear < 0) {
        for (i in 0...m) {
          if (Math.abs(bend(ring[(i + m - 1) % m], ring[i], ring[(i + 1) % m])) <= 1e-6) {
            ear = i;
            break;
          }
        }
      }
      if (ear < 0) ear = 1;
      clip(ear);
      ring.splice(ear, 1);
    }
    clip(1);
    return out;
  }

  /** Enclosed volume of a closed mesh (mm³), positive when its triangles face outward. */
  static function signedVolume(positions:Array<Float>, indices:Array<Int>):Float {
    var volume = 0.0;
    var t = 0;
    while (t < indices.length) {
      // Measure from the first vertex to keep precision far from the world origin.
      final a = indices[t] * 3;
      final b = indices[t + 1] * 3;
      final c = indices[t + 2] * 3;
      final ax = positions[a] - positions[0];
      final ay = positions[a + 1] - positions[1];
      final az = positions[a + 2] - positions[2];
      final bx = positions[b] - positions[0];
      final by = positions[b + 1] - positions[1];
      final bz = positions[b + 2] - positions[2];
      final cx = positions[c] - positions[0];
      final cy = positions[c + 1] - positions[1];
      final cz = positions[c + 2] - positions[2];
      volume += ax * (by * cz - bz * cy) + ay * (bz * cx - bx * cz) + az * (bx * cy - by * cx);
      t += 3;
    }
    return volume / 6.0;
  }

  /** Sloped rectangle centred on a sleeve in the plane parallel to its base through `base`. */
  public static function sleevePlate(s:RoofSleeve, width:Float, depth:Float, base:Float):Array<RoofVertex> {
    final u = width * 0.5;
    final v = depth * 0.5;
    function corner(du:Float, dv:Float):RoofVertex
      return {x: s.x + du, y: s.y + dv, z: base + du * s.dx + dv * s.dy};
    return [corner(-u, -v), corner(u, -v), corner(u, v), corner(-u, v)];
  }

  /** Triangulate the outside of a round or rectangular sloped-base roof penetration sleeve. */
  public static function sleeve(sl:RoofSleeve, sides:Int = 12):Null<IndexedTriangleMesh> {
    if (!sl.round) return verticalExtrusion(sleevePlate(sl, sl.width, sl.depth, sl.base), sl.height);
    final rx = sl.width / 2.0;
    final ry = sl.depth / 2.0;
    final poly:Array<RoofVertex> = [for (i in 0...sides) {
      final angle = i * 2.0 * Math.PI / sides;
      final px = sl.x + rx * Math.cos(angle);
      final py = sl.y + ry * Math.sin(angle);
      {x: px, y: py, z: sl.z(px, py)};
    }];
    return verticalExtrusion(poly, sl.height);
  }

  /**
   * Build a centered flat-shaded triangle mesh (in mm) for terrain soil or earthworks retaining walls.
   */
  public static function terrain(site:Terrain, work:Null<Earthworks>, walls:Bool = false):CenteredTriangleMesh {
    final soil = walls ? null : work?.soil;
    final faces = if (work == null) site.faces else if (walls) work.wallFaces else if (soil == null) work.faces
      else soil.faces;
    final vertices = if (work == null) site.vertices else if (walls) work.wallVertices else if (soil == null)
      work.vertices else soil.vertices;
    final bottom = work == null ? site.low.z : work.low;
    final top = work == null ? site.high.z : work.high;
    final lo = site.low;
    final hi = site.high;
    final center = [(lo.x + hi.x) / 2.0, (lo.y + hi.y) / 2.0, (bottom + top) / 2.0];
    final size = [hi.x - lo.x, hi.y - lo.y, (top - bottom).max(1.0)];
    final positions:Array<Float> = [];
    final normals:Array<Float> = [];
    final indices:Array<Int> = [];
    var index = 0;
    for (f in faces) {
      final a = vertices[f.a];
      final b = vertices[f.b];
      final c = vertices[f.c];
      final x = (b.y - a.y) * (c.z - a.z) - (b.z - a.z) * (c.y - a.y);
      final y = (b.z - a.z) * (c.x - a.x) - (b.x - a.x) * (c.z - a.z);
      final z = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
      final length = Math.sqrt(x * x + y * y + z * z);
      final inv = length > 1e-12 ? 1.0 / length : 0.0;
      for (p in [a, b, c]) {
        positions.push(p.x - center[0]);
        positions.push(p.y - center[1]);
        positions.push(p.z - center[2]);
        normals.push(x * inv);
        normals.push(y * inv);
        normals.push(z * inv);
        indices.push(index);
        index++;
      }
    }
    return CenteredTriangleMesh(positions, normals, indices, center, size);
  }

  /** Axis-aligned bounding box extents (mm) around a flat-ended tube along `(dx, dy, dz)`. */
  public static function tubeExtent(dx:Float, dy:Float, dz:Float, radius:Float):Array<Float> {
    final length = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (length <= 1e-9) return [2.0 * radius, 2.0 * radius, 2.0 * radius];
    return [for (d in [dx, dy, dz]) {
      final along = d / length;
      Math.abs(d) + 2.0 * radius * Math.sqrt((1.0 - along * along).max(0.0));
    }];
  }

  /** Centered closed cylinder mesh (mm) along `(dx, dy, dz)` with radius `radius` and flat end caps. */
  public static function tube(dx:Float, dy:Float, dz:Float, radius:Float,
      sides:Int = TUBE_SIDES):CenteredTriangleMesh {
    final length = Math.sqrt(dx * dx + dy * dy + dz * dz);
    final safeLen = length > 1e-9 ? length : 1.0;
    final w = [dx / safeLen, dy / safeLen, dz / safeLen];
    final flat = Math.abs(w[2]) < 0.9;
    final cross = flat ? [-w[1], w[0], 0.0] : [0.0, -w[2], w[1]];
    final scale = Math.sqrt(cross[0] * cross[0] + cross[1] * cross[1] + cross[2] * cross[2]);
    final u = [for (c in cross) c / scale];
    final v = [w[1] * u[2] - w[2] * u[1], w[2] * u[0] - w[0] * u[2], w[0] * u[1] - w[1] * u[0]];
    final positions:Array<Float> = [];
    final normals:Array<Float> = [];
    final indices:Array<Int> = [];
    var count = 0;

    function vertex(at:Array<Float>, norm:Array<Float>):Int {
      for (c in at) positions.push(c);
      for (c in norm) normals.push(c);
      return count++;
    }
    function face(a:Int, b:Int, c:Int):Void {
      indices.push(a);
      indices.push(b);
      indices.push(c);
    }
    function normal(side:Int):Array<Float> {
      final angle = 2.0 * Math.PI * side / sides;
      final c = Math.cos(angle);
      final s = Math.sin(angle);
      return [for (i in 0...3) u[i] * c + v[i] * s];
    }
    function point(n:Array<Float>, end:Float):Array<Float> {
      return [for (i in 0...3) n[i] * radius + w[i] * length * 0.5 * end];
    }
    final back = [for (c in w) -c];
    for (side in 0...sides) {
      final n = normal(side);
      final m = normal(side + 1);
      final a = vertex(point(n, -1.0), n);
      final b = vertex(point(m, -1.0), m);
      final c = vertex(point(m, 1.0), m);
      final d = vertex(point(n, 1.0), n);
      face(a, b, c);
      face(a, c, d);
      face(vertex(point([0.0, 0.0, 0.0], 1.0), w), vertex(point(n, 1.0), w), vertex(point(m, 1.0), w));
      face(vertex(point([0.0, 0.0, 0.0], -1.0), back), vertex(point(m, -1.0), back), vertex(point(n, -1.0), back));
    }
    return CenteredTriangleMesh(positions, normals, indices, [0.0, 0.0, 0.0], tubeExtent(dx, dy, dz, radius));
  }

  /** Centered UV sphere mesh (mm) of radius `radius`, used for service route bends and junctions. */
  public static function sphere(radius:Float, sides:Int = TUBE_SIDES, rings:Int = NODE_RINGS):CenteredTriangleMesh {
    final positions:Array<Float> = [];
    final normals:Array<Float> = [];
    final indices:Array<Int> = [];
    var count = 0;

    function corner(ring:Int, side:Int):Int {
      final polar = Math.PI * ring / rings;
      final angle = 2.0 * Math.PI * side / sides;
      final nx = Math.sin(polar) * Math.cos(angle);
      final ny = Math.sin(polar) * Math.sin(angle);
      final nz = Math.cos(polar);
      positions.push(nx * radius);
      positions.push(ny * radius);
      positions.push(nz * radius);
      normals.push(nx);
      normals.push(ny);
      normals.push(nz);
      return count++;
    }
    for (ring in 0...rings) {
      for (side in 0...sides) {
        final a = corner(ring, side);
        final b = corner(ring + 1, side);
        final c = corner(ring + 1, side + 1);
        final d = corner(ring, side + 1);
        if (ring < rings - 1) {
          indices.push(a);
          indices.push(b);
          indices.push(c);
        }
        if (ring > 0) {
          indices.push(a);
          indices.push(c);
          indices.push(d);
        }
      }
    }
    return CenteredTriangleMesh(positions, normals, indices, [0.0, 0.0, 0.0],
      [2.0 * radius, 2.0 * radius, 2.0 * radius]);
  }

  /** Build pure-data tube descriptors for every segment in `routes`. */
  public static function serviceTubes(routes:ServiceRoutes):Array<ServiceTubeSpec> {
    final out:Array<ServiceTubeSpec> = [];
    for (s in routes.segments) {
      final dx = s.b.x - s.a.x;
      final dy = s.b.y - s.a.y;
      final dz = s.b.z - s.a.z;
      final radius = s.diameter * 0.5;
      out.push(ServiceTubeSpec(serviceSegmentId(s),
        'service-tube/$dx/$dy/$dz/${s.diameter}',
        '${s.label} / ${s.system} ${s.diameter} mm / ${s.index}',
        (s.a.x + s.b.x) * 0.5,
        (s.a.y + s.b.y) * 0.5,
        (s.a.z + s.b.z) * 0.5,
        dx,
        dy,
        dz,
        radius,
        tubeExtent(dx, dy, dz, radius),
        s.color()));
    }
    return out;
  }

  /** Build pure-data device cube or bend sphere descriptors for every point in `routes`. */
  public static function servicePoints(routes:ServiceRoutes):Array<ServicePointSpec> {
    final out:Array<ServicePointSpec> = [];
    for (p in routes.points) {
      final segment = routes.at(p);
      if (p.device != "" || segment == null) {
        final label = p.device == "" ? "service point" : p.device;
        out.push(ServicePointSpec(servicePointId(p),
          null,
          '${p.label} / $label',
          p.x,
          p.y,
          p.z,
          DEVICE_EDGE_MM,
          true,
          segment?.color() ?? UNUSED_SERVICE_COLOR));
        continue;
      }
      final widest = routes.segments.fold(0,
        (wide, s) -> s.a.id == p.id || s.b.id == p.id ? wide.max(s.diameter) : wide);
      final diameter = (widest * 1.3).max(30.0);
      out.push(ServicePointSpec(servicePointId(p),
        'service-node/$diameter',
        '${p.label} / service point',
        p.x,
        p.y,
        p.z,
        diameter,
        false,
        segment.color()));
    }
    return out;
  }
}
