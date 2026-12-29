package materia.bim.geometry;

import materia.arch.BuildingSceneMesh;
import materia.arch.BuildingSceneMesh.BuildingSolid;
import materia.bim.core.Roof.ProfilePoint;
import materia.bim.core.RoofPenetration.RoofSleeve;
import materia.bim.core.RoofSurface.RoofVertex;
import materia.cad.Geometry;
import materia.cad.Mesh;
import materia.cad.modeling.Vector;

/** Haxe-owned mesh and summary of one executed preview graph or tessellated OCCT shape. */
internal typedef MeshExecOutput = {
  final mesh:Mesh;
  final bounds:CadKit.Bounds;
  final volume:Float;
  final triangleCount:Int;
  final watertight:Bool;
}

/**
 * Flat POD command-buffer builder targeting CadKit's Manifold FeatureGraph C ABI.
 *
 * Lowers the shared `materia.arch.BuildingSceneMesh` solids, so desktop previews and pure-data scenes
 * realize the same element decomposition. Every `Int` result is an op index, or `-1` when the
 * input is degenerate.
 */
internal class FastPreviewGraph {
  static inline final OP_BOX = 1;
  static inline final OP_CYLINDER = 2;
  static inline final OP_FUSE = 4;
  static inline final OP_CUT = 5;
  static inline final OP_COMMON = 6;
  static inline final OP_TRANSLATE = 7;
  static inline final OP_TRANSFORM = 8;
  static inline final OP_EXTRUDE = 12;
  static inline final NO_INPUT = -1;

  public final ops:Array<CadKit.FeatureOp> = [];
  final profileXy:Array<Float> = [];
  final profileLoopCounts:Array<Int> = [];

  public function new() {}

  function pushOp(opcode:Int, target:Int = NO_INPUT, tool:Int = NO_INPUT):CadKit.FeatureOp {
    final op = CadKit.FeatureOp();
    op.set_opcode(opcode);
    op.set_flags(0);
    op.set_target(target);
    op.set_tool(tool);
    ops.push(op);
    return op;
  }

  public function box(ox:Float, oy:Float, oz:Float, sx:Float, sy:Float, sz:Float):Int {
    final idx = ops.length;
    final op = pushOp(OP_BOX);
    op.set_a(Geometry.vec3(ox, oy, oz));
    op.set_b(Geometry.vec3(sx, sy, sz));
    return idx;
  }

  public function cylinder(origin:{x:Float, y:Float, z:Float}, axis:{x:Float, y:Float, z:Float},
      fromVal:Float, toVal:Float, radius:Float):Int {
    final idx = ops.length;
    final op = pushOp(OP_CYLINDER);
    op.set_a(Geometry.vec3(origin.x, origin.y, origin.z));
    op.set_b(Geometry.vec3(axis.x, axis.y, axis.z));
    op.set_p0(fromVal);
    op.set_p1(toVal);
    op.set_p2(radius);
    return idx;
  }

  public function fuse(first:Int, second:Int):Int {
    final idx = ops.length;
    _ = pushOp(OP_FUSE, first, second);
    return idx;
  }

  public function cut(first:Int, second:Int):Int {
    final idx = ops.length;
    _ = pushOp(OP_CUT, first, second);
    return idx;
  }

  public function common(first:Int, second:Int):Int {
    final idx = ops.length;
    _ = pushOp(OP_COMMON, first, second);
    return idx;
  }

  public function translate(source:Int, dx:Float, dy:Float, dz:Float):Int {
    final idx = ops.length;
    final op = pushOp(OP_TRANSLATE, source);
    op.set_a(Geometry.vec3(dx, dy, dz));
    return idx;
  }

  public function transform(source:Int, ox:Float, oy:Float, oz:Float, xDir:Vector, zDir:Vector):Int {
    final idx = ops.length;
    final op = pushOp(OP_TRANSFORM, source);
    op.set_a(Geometry.vec3(ox, oy, oz));
    op.set_b(Geometry.vec3(xDir.x, xDir.y, xDir.z));
    op.set_c(Geometry.vec3(zDir.x, zDir.y, zDir.z));
    return idx;
  }

  function extrude(ox:Float, oy:Float, oz:Float, xDir:Vector, zDir:Vector,
      height:Float, rawLoop:Array<ProfilePoint>):Int {
    final loop = cleanLoop2D(rawLoop);
    if (loop == null || !Math.isFinite(height) || Math.abs(height) <= 1e-9) return -1;
    final loopOffset = profileLoopCounts.length;
    for (p in loop) {
      profileXy.push(p.u);
      profileXy.push(p.z);
    }
    profileLoopCounts.push(loop.length);
    final idx = ops.length;
    final op = pushOp(OP_EXTRUDE);
    op.set_a(Geometry.vec3(ox, oy, oz));
    op.set_b(Geometry.vec3(xDir.x, xDir.y, xDir.z));
    op.set_c(Geometry.vec3(zDir.x, zDir.y, zDir.z));
    op.set_p0(height);
    op.set_profileLoopOffset(loopOffset);
    op.set_profileLoopCount(1);
    return idx;
  }

  /** Lower one shared building solid. */
  public function solid(part:BuildingSolid):Int return switch part {
    case Box(x0, y0, z0, x1, y1, z1):
      x1 > x0 && y1 > y0 && z1 > z0 ? box(x0, y0, z0, x1 - x0, y1 - y0, z1 - z0) : -1;
    case VerticalPanel(path, height): verticalPanel(path, height);
    case ProfilePrism(vertical, low, high, path): profilePrism(vertical, low.min(high), low.max(high), path);
    case Wedge(bottom, top): wedge(bottom, top);
    case Sleeve(s): sleeve(s);
  };

  /** Lower and fuse several solids, or `-1` when any of them is degenerate. */
  public function fused(parts:Array<BuildingSolid>):Int {
    var combined = -1;
    for (part in parts) {
      final op = solid(part);
      if (op < 0) return -1;
      combined = combined < 0 ? op : fuse(combined, op);
    }
    return combined;
  }

  function profilePrism(vertical:Bool, low:Float, high:Float, path:Array<ProfilePoint>):Int {
    if (path.length < 3) return -1;
    // Keep profile coordinates small; the op origin carries the world offset.
    final u = path[0].u;
    final z = path[0].z;
    final local:Array<ProfilePoint> = [for (p in path) {u: p.u - u, z: p.z - z}];
    return vertical
      ? extrude(low, u, z, Vector.Y(), Vector.X(), high - low, local)
      : extrude(u, high, z, Vector.X(), Vector(0.0, -1.0, 0.0), high - low, local);
  }

  /** Intersect two opposing sweeps so a wedge can taper to zero along an edge. */
  function wedge(bottom:Array<RoofVertex>, top:Array<RoofVertex>):Int {
    if (top.length != bottom.length) return -1;
    var span = 1.0;
    for (i in 0...bottom.length) span = span.max(top[i].z - bottom[i].z + 1.0);
    final up = verticalPanel(bottom, span);
    final down = verticalPanel(top, -span);
    return up < 0 || down < 0 ? -1 : common(up, down);
  }

  /** Bored sleeve between two parallel planes; a round one is an upright ring sliced by its slope. */
  function sleeve(s:RoofSleeve):Int {
    final delta = (Math.abs(s.dx) * s.width + Math.abs(s.dy) * s.depth) * 0.5;
    final margin = delta == 0.0 ? 0.0 : delta + 1.0;
    function part(width:Float, depth:Float, grow:Float):Int {
      return s.round
        ? cylinder({x: s.x, y: s.y, z: 0.0}, {x: 0.0, y: 0.0, z: 1.0}, s.base - margin - grow,
        s.base + s.height + margin + grow, width * 0.5)
        : verticalPanel(BuildingSceneMesh.sleevePlate(s, width, depth, s.base - grow), s.height + 2.0 * grow);
    }
    var body = part(s.width, s.depth, 0.0);
    if (body < 0) return -1;
    if (s.innerWidth > 0.0) {
      final bore = part(s.innerWidth, s.innerDepth, 1.0);
      if (bore < 0) return -1;
      body = cut(body, bore);
    }
    if (s.round && delta > 0.0) {
      final clip = verticalPanel(BuildingSceneMesh.sleevePlate(s, s.width + 2.0, s.depth + 2.0, s.base), s.height);
      if (clip < 0) return -1;
      body = common(body, clip);
    }
    return body;
  }

  /**
   * Lower a vertical extrusion (`(0, 0, dz)`) of a 3D planar polygon (horizontal or sloped)
   * matching `Materialize.verticalPanel`.
   */
  function verticalPanel(points:Array<RoofVertex>, dz:Float):Int {
    if (points.length < 3 || !Math.isFinite(dz) || Math.abs(dz) <= 1e-9) return -1;
    var minZ = points[0].z;
    var maxZ = points[0].z;
    for (p in points) {
      if (p.z < minZ) minZ = p.z;
      if (p.z > maxZ) maxZ = p.z;
    }
    final xyLoop:Array<ProfilePoint> = [for (p in points) {u: p.x, z: p.y}];
    if (maxZ - minZ <= 1e-6) {
      return extrude(0.0, 0.0, minZ, Vector.X(), Vector.Z(), dz, xyLoop);
    }

    // Sloped planar polygon: compute plane normal with n.z > 0 via Newell's method.
    var nx = 0.0;
    var ny = 0.0;
    var nz = 0.0;
    for (i in 0...points.length) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      nx += (a.y - b.y) * (a.z + b.z);
      ny += (a.z - b.z) * (a.x + b.x);
      nz += (a.x - b.x) * (a.y + b.y);
    }
    final len = Math.sqrt(nx * nx + ny * ny + nz * nz);
    if (!Math.isFinite(len) || len <= 1e-12) return -1;
    nx /= len;
    ny /= len;
    nz /= len;
    if (nz < 0.0) {
      nx = -nx;
      ny = -ny;
      nz = -nz;
    }
    if (nz <= 1e-6) return -1;

    final p0 = points[0];
    var maxRadius = 0.0;
    for (p in points) {
      final dx = p.x - p0.x;
      final dy = p.y - p0.y;
      final ddz = p.z - p0.z;
      final r = Math.sqrt(dx * dx + dy * dy + ddz * ddz);
      if (r > maxRadius) maxRadius = r;
    }

    final zLo = Math.min(minZ, minZ + dz) - 10.0;
    final zHi = Math.max(maxZ, maxZ + dz) + 10.0;
    final prism = extrude(0.0, 0.0, zLo, Vector.X(), Vector.Z(), zHi - zLo, xyLoop);
    if (prism < 0) return -1;

    final normalThickness = Math.abs(dz) * nz;
    if (normalThickness <= 1e-9) return -1;
    final span = maxRadius * 2.0 + Math.abs(dz) + 200.0;
    final slabZStart = dz >= 0.0 ? 0.0 : -normalThickness;
    final rawSlab = box(-span, -span, slabZStart, span * 2.0, span * 2.0, normalThickness);
    final normal = Vector(nx, ny, nz);
    final xAxis = canonicalPerpendicularX(normal);
    final tiltedSlab = transform(rawSlab, p0.x, p0.y, p0.z, xAxis, normal);
    return common(prism, tiltedSlab);
  }

  public function execute(outputOpIndex:Int = -1, circularSegments:Int = 0):Result<MeshExecOutput, String> {
    if (ops.length == 0) return Err("Empty Manifold feature graph");
    try {
      if (profileLoopCounts.length == 0) {
        final out = CadKit.featureGraphExecuteManifoldMeshChecked(ops, outputOpIndex, 0, circularSegments);
        defer out.out_mesh.close();
        return Ok(output(Mesh.fromNativeHandle(out.out_mesh.borrow()), out.out_summary));
      }
      final profileLoops:Array<CadKit.FeatureProfileLoop> = [];
      for (count in profileLoopCounts) {
        final loop = CadKit.FeatureProfileLoop();
        loop.set_vertexCount(count);
        loop.set_reserved(0);
        loop.set_stationZ(0.0);
        profileLoops.push(loop);
      }
      final out = CadKit.featureGraphExecuteManifoldMeshWithProfilesChecked(ops, profileXy, profileLoops, [],
        outputOpIndex, 0, circularSegments);
      defer out.out_mesh.close();
      return Ok(output(Mesh.fromNativeHandle(out.out_mesh.borrow()), out.out_summary));
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  static function output(mesh:Mesh, summary:CadKit.FeatureMeshSummary):MeshExecOutput return {
    mesh: mesh,
    bounds: summary.get_bounds(),
    volume: summary.get_volume(),
    triangleCount: summary.get_triangleCount(),
    watertight: summary.get_watertight() != 0
  };

  static function canonicalPerpendicularX(zDir:Vector):Vector {
    final len = Math.sqrt(zDir.x * zDir.x + zDir.y * zDir.y + zDir.z * zDir.z);
    if (len <= 1e-12) return Vector.X();
    final dzx = zDir.x / len;
    final dzy = zDir.y / len;
    final dzz = zDir.z / len;
    final helper = Math.abs(dzz) < 0.9 ? Vector.Z() : Vector.X();
    final dot = helper.x * dzx + helper.y * dzy + helper.z * dzz;
    final px = helper.x - dzx * dot;
    final py = helper.y - dzy * dot;
    final pz = helper.z - dzz * dot;
    final pLen = Math.sqrt(px * px + py * py + pz * pz);
    return pLen <= 1e-12 ? Vector.X() : Vector(px / pLen, py / pLen, pz / pLen);
  }

  static function cleanLoop2D(points:Array<ProfilePoint>):Null<Array<ProfilePoint>> {
    if (points.length < 3) return null;
    final cleaned:Array<ProfilePoint> = [];
    for (p in points) {
      if (!Math.isFinite(p.u) || !Math.isFinite(p.z)) return null;
      if (cleaned.length > 0) {
        final prev = cleaned[cleaned.length - 1];
        final du = p.u - prev.u;
        final dv = p.z - prev.z;
        if (du * du + dv * dv <= 1e-12) continue;
      }
      cleaned.push(p);
    }
    while (cleaned.length > 2) {
      final first = cleaned[0];
      final last = cleaned[cleaned.length - 1];
      final du = last.u - first.u;
      final dv = last.z - first.z;
      if (du * du + dv * dv <= 1e-12) cleaned.pop();
      else break;
    }
    if (cleaned.length < 3) return null;
    var twiceArea = 0.0;
    for (i in 0...cleaned.length) {
      final a = cleaned[i];
      final b = cleaned[(i + 1) % cleaned.length];
      twiceArea += a.u * b.z - b.u * a.z;
    }
    if (!Math.isFinite(twiceArea) || Math.abs(twiceArea) <= 1e-9) return null;
    return cleaned;
  }
}
