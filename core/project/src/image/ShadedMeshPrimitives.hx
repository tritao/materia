package materia.image;

import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;

/** PBR appearance parameters shared by primitive shaded-mesh builders. */
typedef ShadedMaterialStyle = {
  final r:Float;
  final g:Float;
  final b:Float;
  final metallic:Float;
  final roughness:Float;
}

/** Axis-aligned box centered at `(cx, cy, cz)` with half-extents `(hx, hy, hz)`. */
typedef ShadedBoxSpec = {
  final cx:Float;
  final cy:Float;
  final cz:Float;
  final hx:Float;
  final hy:Float;
  final hz:Float;
}

/** Vertical cylinder centered in XY at `(cx, cy)`, spanning `[z0, z0 + height]`. */
typedef ShadedCylinderSpec = {
  final cx:Float;
  final cy:Float;
  final z0:Float;
  final radius:Float;
  final height:Float;
}

/** 3D point or vector tuple for pure-data primitive mesh construction. */
typedef ShadedVec3 = {
  final x:Float;
  final y:Float;
  final z:Float;
}

/** 3D line segment connecting `(ax, ay, az)` to `(bx, by, bz)`. */
typedef ShadedSegment3 = {
  final ax:Float;
  final ay:Float;
  final az:Float;
  final bx:Float;
  final by:Float;
  final bz:Float;
}

/**
 * Pure-data, Wasm-safe builders for box, oriented box, cylinder, tube, dashed-segment,
 * and crease-edge `ShadedMeshItem` geometry shared across CAD, CAM, and AEC renderers.
 * Zero OCCT or GPU dependencies.
 */
class ShadedMeshPrimitives {
  static final BOX_EDGE_PAIRS:ReadonlyArray<ReadonlyArray<Int>> = [
    [0, 1], [1, 2], [2, 3], [3, 0],
    [4, 5], [5, 6], [6, 7], [7, 4],
    [0, 4], [1, 5], [2, 6], [3, 7]
  ];

  static final BOX_CORNER_SIGNS:ReadonlyArray<ReadonlyArray<Float>> = [
    [-1.0, -1.0, -1.0],
    [1.0, -1.0, -1.0],
    [1.0, 1.0, -1.0],
    [-1.0, 1.0, -1.0],
    [-1.0, -1.0, 1.0],
    [1.0, -1.0, 1.0],
    [1.0, 1.0, 1.0],
    [-1.0, 1.0, 1.0]
  ];

  /** Indexed corner indices for the 6 box faces in outward CCW order. */
  static final BOX_FACE_CORNERS:ReadonlyArray<ReadonlyArray<Int>> = [
    [4, 5, 6, 7], // +Z
    [3, 2, 1, 0], // -Z
    [1, 2, 6, 5], // +X
    [3, 0, 4, 7], // -X
    [2, 3, 7, 6], // +Y
    [0, 1, 5, 4] // -Y
  ];

  /** Build an axis-aligned box with 24 vertices, flat face normals, 36 indices, and 12 crease edges. */
  public static function box(label:String, spec:ShadedBoxSpec, style:ShadedMaterialStyle):ShadedMeshItem {
    return orientedBox(label, {x: spec.cx, y: spec.cy, z: spec.cz}, {x: spec.hx, y: spec.hy, z: spec.hz},
      null, style);
  }

  /**
   * Build an oriented box with 24 vertices, flat outward face normals, 36 indices, and 12 crease edges.
   *
   * `axes`, when provided with at least 9 elements, supplies the flattened 3x3 basis `[ux, uy, uz, vx, vy, vz, wx, wy, wz]`.
   * `transform`, when provided, maps each world-space vertex before packing (supporting arbitrary rigid or affine transforms).
   */
  public static function orientedBox(label:String, center:ShadedVec3, halfExtents:ShadedVec3,
      axes:Null<ReadonlyArray<Float>>, style:ShadedMaterialStyle,
      ?transform:(Float, Float, Float) -> ShadedVec3):ShadedMeshItem {
    final ax = axes != null && axes.length >= 9 ? axes : null;
    final ux = ax != null ? ax[0] : 1.0;
    final uy = ax != null ? ax[1] : 0.0;
    final uz = ax != null ? ax[2] : 0.0;
    final vx = ax != null ? ax[3] : 0.0;
    final vy = ax != null ? ax[4] : 1.0;
    final vz = ax != null ? ax[5] : 0.0;
    final wx = ax != null ? ax[6] : 0.0;
    final wy = ax != null ? ax[7] : 0.0;
    final wz = ax != null ? ax[8] : 1.0;

    final corners:Array<ShadedVec3> = [];
    for (s in BOX_CORNER_SIGNS) {
      final sx = s[0] * halfExtents.x;
      final sy = s[1] * halfExtents.y;
      final sz = s[2] * halfExtents.z;
      final px = center.x + ux * sx + vx * sy + wx * sz;
      final py = center.y + uy * sx + vy * sy + wy * sz;
      final pz = center.z + uz * sx + vz * sy + wz * sz;
      corners.push(transform == null ? {x: px, y: py, z: pz} : transform(px, py, pz));
    }

    final verts = Bytes.alloc(24 * 24);
    final norms = Bytes.alloc(24 * 24);
    final idxs = Bytes.alloc(36 * 4);
    for (f in 0...6) {
      final fc = BOX_FACE_CORNERS[f];
      final p0 = corners[fc[0]];
      final p1 = corners[fc[1]];
      final p2 = corners[fc[2]];
      final ex1 = p1.x - p0.x;
      final ey1 = p1.y - p0.y;
      final ez1 = p1.z - p0.z;
      final ex2 = p2.x - p0.x;
      final ey2 = p2.y - p0.y;
      final ez2 = p2.z - p0.z;
      var nx = ey1 * ez2 - ez1 * ey2;
      var ny = ez1 * ex2 - ex1 * ez2;
      var nz = ex1 * ey2 - ey1 * ex2;
      final nLen = Math.sqrt(nx * nx + ny * ny + nz * nz);
      if (nLen > 1e-12) {
        nx /= nLen;
        ny /= nLen;
        nz /= nLen;
      }
      for (k in 0...4) {
        final p = corners[fc[k]];
        final v = f * 4 + k;
        final off = v * 24;
        verts.setDouble(off, p.x);
        verts.setDouble(off + 8, p.y);
        verts.setDouble(off + 16, p.z);
        norms.setDouble(off, nx);
        norms.setDouble(off + 8, ny);
        norms.setDouble(off + 16, nz);
      }
      final base = f * 4;
      final io = f * 6;
      idxs.setInt32(io * 4, base);
      idxs.setInt32((io + 1) * 4, base + 1);
      idxs.setInt32((io + 2) * 4, base + 2);
      idxs.setInt32((io + 3) * 4, base);
      idxs.setInt32((io + 4) * 4, base + 2);
      idxs.setInt32((io + 5) * 4, base + 3);
    }

    final edges = Bytes.alloc(12 * 48);
    for (e in 0...12) {
      final a = corners[BOX_EDGE_PAIRS[e][0]];
      final b = corners[BOX_EDGE_PAIRS[e][1]];
      final off = e * 48;
      edges.setDouble(off, a.x);
      edges.setDouble(off + 8, a.y);
      edges.setDouble(off + 16, a.z);
      edges.setDouble(off + 24, b.x);
      edges.setDouble(off + 32, b.y);
      edges.setDouble(off + 40, b.z);
    }

    return makeItem(label, {
      vertices: verts,
      normals: norms,
      indices: idxs,
      edgeSegments: edges,
      vertexCount: 24,
      indexCount: 36
    }, style);
  }

  /** Build a capped vertical cylinder along `+Z` with smooth side normals, flat cap normals, and rim edges. */
  public static function cylinder(label:String, spec:ShadedCylinderSpec, style:ShadedMaterialStyle,
      segments:Int = 28):ShadedMeshItem {
    final segs = segments < 3 ? 3 : segments;
    return buildCylinderFrame(label, {
      origin: {x: spec.cx, y: spec.cy, z: spec.z0},
      u: {x: 1.0, y: 0.0, z: 0.0},
      v: {x: 0.0, y: 1.0, z: 0.0},
      w: {x: 0.0, y: 0.0, z: 1.0},
      radius: spec.radius,
      height: spec.height,
      segs: segs
    }, style);
  }

  /** Build a capped cylinder spanning from `a` to `b`, or `null` when degenerate. */
  public static function cylinderBetween(label:String, a:ShadedVec3, b:ShadedVec3, radius:Float,
      style:ShadedMaterialStyle, segments:Int = 10):Null<ShadedMeshItem> {
    if (radius <= 0.0) return null;
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final dz = b.z - a.z;
    final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (!Math.isFinite(len) || len < 1e-6) return null;
    final w:ShadedVec3 = {x: dx / len, y: dy / len, z: dz / len};
    final rx = Math.abs(w.z) < 0.9 ? 0.0 : 1.0;
    final ry = 0.0;
    final rz = Math.abs(w.z) < 0.9 ? 1.0 : 0.0;
    // Right-handed frame: u x v = w.
    var ux = ry * w.z - rz * w.y;
    var uy = rz * w.x - rx * w.z;
    var uz = rx * w.y - ry * w.x;
    final uLen = Math.sqrt(ux * ux + uy * uy + uz * uz);
    if (uLen < 1e-12) return null;
    ux /= uLen;
    uy /= uLen;
    uz /= uLen;
    final u:ShadedVec3 = {x: ux, y: uy, z: uz};
    final v:ShadedVec3 = {
      x: w.y * uz - w.z * uy,
      y: w.z * ux - w.x * uz,
      z: w.x * uy - w.y * ux
    };
    final segs = segments < 3 ? 3 : segments;
    return buildCylinderFrame(label, {
      origin: a,
      u: u,
      v: v,
      w: w,
      radius: radius,
      height: len,
      segs: segs
    }, style);
  }

  /** Build 4-sided prism tubes around each non-degenerate 3D segment, or `null` when empty. */
  public static function tubeSegments(label:String, segments:ReadonlyArray<ShadedSegment3>, radius:Float,
      style:ShadedMaterialStyle):Null<ShadedMeshItem> {
    if (radius <= 0.0 || segments.length == 0) return null;
    final valid:Array<ShadedSegment3> = [];
    for (s in segments) {
      final dx = s.bx - s.ax;
      final dy = s.by - s.ay;
      final dz = s.bz - s.az;
      if (dx * dx + dy * dy + dz * dz > 1e-4) valid.push(s);
    }
    if (valid.length == 0) return null;

    final vertCount = valid.length * 8;
    final idxCount = valid.length * 24;
    final verts = Bytes.alloc(vertCount * 24);
    final norms = Bytes.alloc(vertCount * 24);
    final idxs = Bytes.alloc(idxCount * 4);
    var vCursor = 0;
    var iCursor = 0;
    for (seg in valid) {
      final dx = seg.bx - seg.ax;
      final dy = seg.by - seg.ay;
      final dz = seg.bz - seg.az;
      final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
      final ux = dx / len;
      final uy = dy / len;
      final uz = dz / len;
      final rx = Math.abs(uz) < 0.9 ? 0.0 : 1.0;
      final ry = 0.0;
      final rz = Math.abs(uz) < 0.9 ? 1.0 : 0.0;
      var px = uy * rz - uz * ry;
      var py = uz * rx - ux * rz;
      var pz = ux * ry - uy * rx;
      final pLen = Math.sqrt(px * px + py * py + pz * pz);
      px /= pLen;
      py /= pLen;
      pz /= pLen;
      final qx = uy * pz - uz * py;
      final qy = uz * px - ux * pz;
      final qz = ux * py - uy * px;
      final dirs = [
        [px, py, pz],
        [qx, qy, qz],
        [-px, -py, -pz],
        [-qx, -qy, -qz]
      ];
      final base = vCursor;
      for (k in 0...4) {
        final nx = dirs[k][0];
        final ny = dirs[k][1];
        final nz = dirs[k][2];
        final offA = (base + k) * 24;
        verts.setDouble(offA, seg.ax + nx * radius);
        verts.setDouble(offA + 8, seg.ay + ny * radius);
        verts.setDouble(offA + 16, seg.az + nz * radius);
        norms.setDouble(offA, nx);
        norms.setDouble(offA + 8, ny);
        norms.setDouble(offA + 16, nz);
        final offB = (base + 4 + k) * 24;
        verts.setDouble(offB, seg.bx + nx * radius);
        verts.setDouble(offB + 8, seg.by + ny * radius);
        verts.setDouble(offB + 16, seg.bz + nz * radius);
        norms.setDouble(offB, nx);
        norms.setDouble(offB + 8, ny);
        norms.setDouble(offB + 16, nz);
      }
      vCursor += 8;
      // Outward CCW winding around tube axis u = b - a.
      for (k in 0...4) {
        final next = (k + 1) % 4;
        final a0 = base + k;
        final a1 = base + next;
        final b0 = base + 4 + k;
        final b1 = base + 4 + next;
        idxs.setInt32(iCursor * 4, a0);
        idxs.setInt32((iCursor + 1) * 4, b1);
        idxs.setInt32((iCursor + 2) * 4, b0);
        idxs.setInt32((iCursor + 3) * 4, a0);
        idxs.setInt32((iCursor + 4) * 4, a1);
        idxs.setInt32((iCursor + 5) * 4, b1);
        iCursor += 6;
      }
    }

    return makeItem(label, {
      vertices: verts,
      normals: norms,
      indices: idxs,
      edgeSegments: null,
      vertexCount: vertCount,
      indexCount: idxCount
    }, style);
  }

  /** Split 3D line segments into alternating dash segments suitable for `tubeSegments`. */
  public static function dashedSegments(segments:ReadonlyArray<ShadedSegment3>, dashLen:Float,
      gapLen:Float):Array<ShadedSegment3> {
    if (dashLen <= 0.0 || segments.length == 0) return [];
    final out:Array<ShadedSegment3> = [];
    final gap = Math.max(0.0, gapLen);
    final stride = dashLen + gap;
    final minTail = Math.min(0.2, dashLen * 0.05);
    for (seg in segments) {
      final dx = seg.bx - seg.ax;
      final dy = seg.by - seg.ay;
      final dz = seg.bz - seg.az;
      final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
      if (!Math.isFinite(len) || len < 1e-3) continue;
      if (gap <= 0.0) {
        out.push(seg);
        continue;
      }
      final ux = dx / len;
      final uy = dy / len;
      final uz = dz / len;
      var s = 0.0;
      while (s < len) {
        final sEnd = Math.min(len, s + dashLen);
        if (sEnd - s > minTail && sEnd - s > 1e-3) {
          out.push({
            ax: seg.ax + ux * s,
            ay: seg.ay + uy * s,
            az: seg.az + uz * s,
            bx: seg.ax + ux * sEnd,
            by: seg.ay + uy * sEnd,
            bz: seg.az + uz * sEnd
          });
        }
        s += stride;
      }
    }
    return out;
  }

  /**
   * Extract boundary edges and sharp crease edges whose adjacent triangle normals satisfy
   * `dot(n0, n1) < cosThreshold`. Returns packed 48-byte segment tuples, or `null` when none remain.
   */
  public static function extractCreaseEdges(vertices:Bytes, indices:Bytes, triangleCount:Int,
      cosThreshold:Float = 0.78):Null<Bytes> {
    if (triangleCount <= 0) return null;
    final vertCount = Math.trunc(vertices.length / 24);
    final maxTris = Math.trunc(indices.length / 12);
    final count = triangleCount < maxTris ? triangleCount : maxTris;
    final edgeMap = Map<String, {a:Int, b:Int, nx:Float, ny:Float, nz:Float, count:Int, sharp:Bool}>();
    for (t in 0...count) {
      final i0 = indices.getInt32(t * 12);
      final i1 = indices.getInt32(t * 12 + 4);
      final i2 = indices.getInt32(t * 12 + 8);
      if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= vertCount || i1 >= vertCount || i2 >= vertCount) continue;
      final x0 = vertices.getDouble(i0 * 24);
      final y0 = vertices.getDouble(i0 * 24 + 8);
      final z0 = vertices.getDouble(i0 * 24 + 16);
      final ex1 = vertices.getDouble(i1 * 24) - x0;
      final ey1 = vertices.getDouble(i1 * 24 + 8) - y0;
      final ez1 = vertices.getDouble(i1 * 24 + 16) - z0;
      final ex2 = vertices.getDouble(i2 * 24) - x0;
      final ey2 = vertices.getDouble(i2 * 24 + 8) - y0;
      final ez2 = vertices.getDouble(i2 * 24 + 16) - z0;
      var nx = ey1 * ez2 - ez1 * ey2;
      var ny = ez1 * ex2 - ex1 * ez2;
      var nz = ex1 * ey2 - ey1 * ex2;
      final nLen = Math.sqrt(nx * nx + ny * ny + nz * nz);
      if (nLen <= 1e-9) continue;
      nx /= nLen;
      ny /= nLen;
      nz /= nLen;

      final pairs = [[i0, i1], [i1, i2], [i2, i0]];
      for (pair in pairs) {
        final lo = pair[0] < pair[1] ? pair[0] : pair[1];
        final hi = pair[0] < pair[1] ? pair[1] : pair[0];
        final key = '$lo:$hi';
        final existing = edgeMap.get(key);
        if (existing == null) {
          edgeMap.set(key, {a: lo, b: hi, nx: nx, ny: ny, nz: nz, count: 1, sharp: false});
        } else {
          final dot = existing.nx * nx + existing.ny * ny + existing.nz * nz;
          edgeMap.set(key, {
            a: existing.a,
            b: existing.b,
            nx: existing.nx,
            ny: existing.ny,
            nz: existing.nz,
            count: existing.count + 1,
            sharp: existing.sharp || dot < cosThreshold
          });
        }
      }
    }

    final kept:Array<{a:Int, b:Int}> = [];
    for (entry in edgeMap) {
      if (entry.count == 1 || entry.sharp) kept.push({a: entry.a, b: entry.b});
    }
    if (kept.length == 0) return null;
    final segs = Bytes.alloc(kept.length * 48);
    for (i in 0...kept.length) {
      final a = kept[i].a;
      final b = kept[i].b;
      final off = i * 48;
      segs.setDouble(off, vertices.getDouble(a * 24));
      segs.setDouble(off + 8, vertices.getDouble(a * 24 + 8));
      segs.setDouble(off + 16, vertices.getDouble(a * 24 + 16));
      segs.setDouble(off + 24, vertices.getDouble(b * 24));
      segs.setDouble(off + 32, vertices.getDouble(b * 24 + 8));
      segs.setDouble(off + 40, vertices.getDouble(b * 24 + 16));
    }
    return segs;
  }

  static function buildCylinderFrame(label:String, frame:CylinderFrameSpec,
      style:ShadedMaterialStyle):ShadedMeshItem {
    final origin = frame.origin;
    final u = frame.u;
    final v = frame.v;
    final w = frame.w;
    final radius = frame.radius;
    final height = frame.height;
    final segs = frame.segs;
    final vertCount = segs * 4 + 2;
    final idxCount = segs * 12;
    final verts = Bytes.alloc(vertCount * 24);
    final norms = Bytes.alloc(vertCount * 24);
    final idxs = Bytes.alloc(idxCount * 4);
    final edges = Bytes.alloc(segs * 2 * 48);

    final topOx = origin.x + w.x * height;
    final topOy = origin.y + w.y * height;
    final topOz = origin.z + w.z * height;

    for (i in 0...segs) {
      final ang = 2.0 * Math.PI * i / segs;
      final ca = Math.cos(ang);
      final sa = Math.sin(ang);
      final nx = u.x * ca + v.x * sa;
      final ny = u.y * ca + v.y * sa;
      final nz = u.z * ca + v.z * sa;
      final rx = nx * radius;
      final ry = ny * radius;
      final rz = nz * radius;

      final bOff = (i * 2) * 24;
      verts.setDouble(bOff, origin.x + rx);
      verts.setDouble(bOff + 8, origin.y + ry);
      verts.setDouble(bOff + 16, origin.z + rz);
      norms.setDouble(bOff, nx);
      norms.setDouble(bOff + 8, ny);
      norms.setDouble(bOff + 16, nz);

      final tOff = (i * 2 + 1) * 24;
      verts.setDouble(tOff, topOx + rx);
      verts.setDouble(tOff + 8, topOy + ry);
      verts.setDouble(tOff + 16, topOz + rz);
      norms.setDouble(tOff, nx);
      norms.setDouble(tOff + 8, ny);
      norms.setDouble(tOff + 16, nz);

      final cbOff = (segs * 2 + i) * 24;
      verts.setDouble(cbOff, origin.x + rx);
      verts.setDouble(cbOff + 8, origin.y + ry);
      verts.setDouble(cbOff + 16, origin.z + rz);
      norms.setDouble(cbOff, -w.x);
      norms.setDouble(cbOff + 8, -w.y);
      norms.setDouble(cbOff + 16, -w.z);

      final ctOff = (segs * 3 + i) * 24;
      verts.setDouble(ctOff, topOx + rx);
      verts.setDouble(ctOff + 8, topOy + ry);
      verts.setDouble(ctOff + 16, topOz + rz);
      norms.setDouble(ctOff, w.x);
      norms.setDouble(ctOff + 8, w.y);
      norms.setDouble(ctOff + 16, w.z);
    }

    final centerBot = segs * 4;
    final centerTop = segs * 4 + 1;
    final centerBotOff = centerBot * 24;
    verts.setDouble(centerBotOff, origin.x);
    verts.setDouble(centerBotOff + 8, origin.y);
    verts.setDouble(centerBotOff + 16, origin.z);
    norms.setDouble(centerBotOff, -w.x);
    norms.setDouble(centerBotOff + 8, -w.y);
    norms.setDouble(centerBotOff + 16, -w.z);
    final centerTopOff = centerTop * 24;
    verts.setDouble(centerTopOff, topOx);
    verts.setDouble(centerTopOff + 8, topOy);
    verts.setDouble(centerTopOff + 16, topOz);
    norms.setDouble(centerTopOff, w.x);
    norms.setDouble(centerTopOff + 8, w.y);
    norms.setDouble(centerTopOff + 16, w.z);

    var io = 0;
    for (i in 0...segs) {
      final next = (i + 1) % segs;
      final b0 = i * 2;
      final t0 = i * 2 + 1;
      final b1 = next * 2;
      final t1 = next * 2 + 1;
      idxs.setInt32(io * 4, b0);
      idxs.setInt32((io + 1) * 4, b1);
      idxs.setInt32((io + 2) * 4, t1);
      idxs.setInt32((io + 3) * 4, b0);
      idxs.setInt32((io + 4) * 4, t1);
      idxs.setInt32((io + 5) * 4, t0);
      idxs.setInt32((io + 6) * 4, centerBot);
      idxs.setInt32((io + 7) * 4, segs * 2 + next);
      idxs.setInt32((io + 8) * 4, segs * 2 + i);
      idxs.setInt32((io + 9) * 4, centerTop);
      idxs.setInt32((io + 10) * 4, segs * 3 + i);
      idxs.setInt32((io + 11) * 4, segs * 3 + next);
      io += 12;

      final b0Off = b0 * 24;
      final b1Off = b1 * 24;
      final t0Off = t0 * 24;
      final t1Off = t1 * 24;
      final e0Off = (i * 2) * 48;
      edges.setDouble(e0Off, verts.getDouble(b0Off));
      edges.setDouble(e0Off + 8, verts.getDouble(b0Off + 8));
      edges.setDouble(e0Off + 16, verts.getDouble(b0Off + 16));
      edges.setDouble(e0Off + 24, verts.getDouble(b1Off));
      edges.setDouble(e0Off + 32, verts.getDouble(b1Off + 8));
      edges.setDouble(e0Off + 40, verts.getDouble(b1Off + 16));
      final e1Off = (i * 2 + 1) * 48;
      edges.setDouble(e1Off, verts.getDouble(t0Off));
      edges.setDouble(e1Off + 8, verts.getDouble(t0Off + 8));
      edges.setDouble(e1Off + 16, verts.getDouble(t0Off + 16));
      edges.setDouble(e1Off + 24, verts.getDouble(t1Off));
      edges.setDouble(e1Off + 32, verts.getDouble(t1Off + 8));
      edges.setDouble(e1Off + 40, verts.getDouble(t1Off + 16));
    }

    return makeItem(label, {
      vertices: verts,
      normals: norms,
      indices: idxs,
      edgeSegments: edges,
      vertexCount: vertCount,
      indexCount: idxCount
    }, style);
  }

  static function makeItem(label:String, buffers:MeshBuffers, style:ShadedMaterialStyle):ShadedMeshItem {
    return {
      label: label,
      vertices: buffers.vertices,
      normals: buffers.normals,
      indices: buffers.indices,
      edgeSegments: buffers.edgeSegments,
      vertexCount: buffers.vertexCount,
      indexCount: buffers.indexCount,
      r: style.r,
      g: style.g,
      b: style.b,
      metallic: style.metallic,
      roughness: style.roughness
    };
  }
}

private typedef CylinderFrameSpec = {
  final origin:ShadedVec3;
  final u:ShadedVec3;
  final v:ShadedVec3;
  final w:ShadedVec3;
  final radius:Float;
  final height:Float;
  final segs:Int;
}

private typedef MeshBuffers = {
  final vertices:Bytes;
  final normals:Null<Bytes>;
  final indices:Bytes;
  final edgeSegments:Null<Bytes>;
  final vertexCount:Int;
  final indexCount:Int;
}
