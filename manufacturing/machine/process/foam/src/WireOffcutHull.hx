package materia.machine.process.foam;

internal typedef SimplexPoints = {
  final x:Array<Float>;
  final y:Array<Float>;
  final z:Array<Float>;
}

internal typedef HullRecord = {
  final minX:Float;
  final maxX:Float;
  final minY:Float;
  final maxY:Float;
  final minZ:Float;
  final maxZ:Float;
  final verts:Array<Float>;
}

internal class QuickhullFace {
  public var alive:Bool = true;
  public final outside:Array<Int> = [];
  public var maxDist:Float = 0.0;
  public var farthest:Int = -1;

  public function new(public final a:Int, public final b:Int, public final c:Int, public final nx:Float,
      public final ny:Float, public final nz:Float, public final d:Float) {}
}

/** Convex-hull geometry of wire offcuts: hull records, exact GJK separation and Quickhull enclosure. */
internal class WireOffcutHull {
  static inline final MAX_HULL_VERTS = 64;
  static inline final MAX_HULL_FACES = 384;
  static inline final MAX_HULL_ITERS = 256;

  public static function hullFromVerts(verts:Array<Float>):HullRecord {
    var x0 = Math.POSITIVE_INFINITY;
    var x1 = Math.NEGATIVE_INFINITY;
    var y0 = Math.POSITIVE_INFINITY;
    var y1 = Math.NEGATIVE_INFINITY;
    var z0 = Math.POSITIVE_INFINITY;
    var z1 = Math.NEGATIVE_INFINITY;
    var i = 0;
    while (i < verts.length) {
      final x = verts[i];
      final y = verts[i + 1];
      final z = verts[i + 2];
      if (x < x0) x0 = x;
      if (x > x1) x1 = x;
      if (y < y0) y0 = y;
      if (y > y1) y1 = y;
      if (z < z0) z0 = z;
      if (z > z1) z1 = z;
      i += 3;
    }
    return {
      minX: x0,
      maxX: x1,
      minY: y0,
      maxY: y1,
      minZ: z0,
      maxZ: z1,
      verts: verts
    };
  }

  static function closestOnTriangle(simplex:SimplexPoints, i0:Int, i1:Int, i2:Int,
      outPos:Array<Float>, outMask:Array<Int>):Void {
    final ax = simplex.x[i0];
    final ay = simplex.y[i0];
    final az = simplex.z[i0];
    final bx = simplex.x[i1];
    final by = simplex.y[i1];
    final bz = simplex.z[i1];
    final cx = simplex.x[i2];
    final cy = simplex.y[i2];
    final cz = simplex.z[i2];
    final abx = bx - ax;
    final aby = by - ay;
    final abz = bz - az;
    final acx = cx - ax;
    final acy = cy - ay;
    final acz = cz - az;
    final apx = -ax;
    final apy = -ay;
    final apz = -az;
    final d1 = abx * apx + aby * apy + abz * apz;
    final d2 = acx * apx + acy * apy + acz * apz;
    if (d1 <= 0.0 && d2 <= 0.0) {
      outPos[0] = ax;
      outPos[1] = ay;
      outPos[2] = az;
      outMask[0] = 1;
      return;
    }
    final bpx = -bx;
    final bpy = -by;
    final bpz = -bz;
    final d3 = abx * bpx + aby * bpy + abz * bpz;
    final d4 = acx * bpx + acy * bpy + acz * bpz;
    if (d3 >= 0.0 && d4 <= d3) {
      outPos[0] = bx;
      outPos[1] = by;
      outPos[2] = bz;
      outMask[0] = 2;
      return;
    }
    final vc = d1 * d4 - d3 * d2;
    if (vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0) {
      final v = d1 / (d1 - d3);
      outPos[0] = ax + v * abx;
      outPos[1] = ay + v * aby;
      outPos[2] = az + v * abz;
      outMask[0] = 3;
      return;
    }
    final cpx = -cx;
    final cpy = -cy;
    final cpz = -cz;
    final d5 = abx * cpx + aby * cpy + abz * cpz;
    final d6 = acx * cpx + acy * cpy + acz * cpz;
    if (d6 >= 0.0 && d5 <= d6) {
      outPos[0] = cx;
      outPos[1] = cy;
      outPos[2] = cz;
      outMask[0] = 4;
      return;
    }
    final vb = d5 * d2 - d1 * d6;
    if (vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0) {
      final w = d2 / (d2 - d6);
      outPos[0] = ax + w * acx;
      outPos[1] = ay + w * acy;
      outPos[2] = az + w * acz;
      outMask[0] = 5;
      return;
    }
    final va = d3 * d6 - d5 * d4;
    final d43 = d4 - d3;
    final d56 = d5 - d6;
    if (va <= 0.0 && d43 >= 0.0 && d56 >= 0.0) {
      final w = d43 / (d43 + d56);
      outPos[0] = bx + w * (cx - bx);
      outPos[1] = by + w * (cy - by);
      outPos[2] = bz + w * (cz - bz);
      outMask[0] = 6;
      return;
    }
    final sum = va + vb + vc;
    if (!(sum > 0.0)) {
      outPos[0] = ax;
      outPos[1] = ay;
      outPos[2] = az;
      outMask[0] = 1;
      return;
    }
    final denom = 1.0 / sum;
    final v = vb * denom;
    final w = vc * denom;
    outPos[0] = ax + v * abx + w * acx;
    outPos[1] = ay + v * aby + w * acy;
    outPos[2] = az + v * abz + w * acz;
    outMask[0] = 7;
  }

  /**
   * Exact 3D GJK separation certificate between two convex hulls.
   * Returns true ONLY when an explicit separating hyperplane proves
   * dist(conv(a), conv(b)) > margin. Conservatively returns false on overlap
   * or non-convergence (zero false positives).
   */
  static function gjkDisjoint(a:HullRecord, b:HullRecord, margin:Float = 0.0):Bool {
    if (a.maxX + margin < b.minX || b.maxX + margin < a.minX
      || a.maxY + margin < b.minY || b.maxY + margin < a.minY
      || a.maxZ + margin < b.minZ || b.maxZ + margin < a.minZ) {
      return true;
    }
    final va = a.verts;
    final vb = b.verts;
    if (va.length < 3 || vb.length < 3) return false;
    final marginSq = margin * margin;

    inline function supportDiff(dx:Float, dy:Float, dz:Float, out:Array<Float>):Void {
      var bestA = Math.NEGATIVE_INFINITY;
      var ax = va[0];
      var ay = va[1];
      var az = va[2];
      var i = 0;
      while (i < va.length) {
        final x = va[i];
        final y = va[i + 1];
        final z = va[i + 2];
        final d = x * dx + y * dy + z * dz;
        if (d > bestA) {
          bestA = d;
          ax = x;
          ay = y;
          az = z;
        }
        i += 3;
      }
      var bestB = Math.NEGATIVE_INFINITY;
      var bx = vb[0];
      var by = vb[1];
      var bz = vb[2];
      var j = 0;
      while (j < vb.length) {
        final x = vb[j];
        final y = vb[j + 1];
        final z = vb[j + 2];
        final d = -(x * dx + y * dy + z * dz);
        if (d > bestB) {
          bestB = d;
          bx = x;
          by = y;
          bz = z;
        }
        j += 3;
      }
      out[0] = ax - bx;
      out[1] = ay - by;
      out[2] = az - bz;
    }

    final sx = [0.0, 0.0, 0.0, 0.0];
    final sy = [0.0, 0.0, 0.0, 0.0];
    final sz = [0.0, 0.0, 0.0, 0.0];
    final simplex:SimplexPoints = {x: sx, y: sy, z: sz};
    final wBuf = [0.0, 0.0, 0.0];
    var dirX = 0.5 * ((b.minX + b.maxX) - (a.minX + a.maxX));
    final dirY = 0.5 * ((b.minY + b.maxY) - (a.minY + a.maxY));
    final dirZ = 0.5 * ((b.minZ + b.maxZ) - (a.minZ + a.maxZ));
    if (dirX * dirX + dirY * dirY + dirZ * dirZ <= 1e-24) dirX = 1.0;
    supportDiff(dirX, dirY, dirZ, wBuf);
    var vx = wBuf[0];
    var vy = wBuf[1];
    var vz = wBuf[2];
    sx[0] = vx;
    sy[0] = vy;
    sz[0] = vz;
    var count = 1;
    final triPos = [0.0, 0.0, 0.0];
    final triMask = [0];
    final bestPos = [0.0, 0.0, 0.0];
    final bestMask = [0];

    for (_ in 0...48) {
      final vv = vx * vx + vy * vy + vz * vz;
      if (vv <= marginSq) return false;
      supportDiff(-vx, -vy, -vz, wBuf);
      final wx = wBuf[0];
      final wy = wBuf[1];
      final wz = wBuf[2];
      final vw = vx * wx + vy * wy + vz * wz;
      // Explicit separating hyperplane certificate along v / |v|.
      if (vw > 0.0 && vw * vw > marginSq * vv) return true;
      if (vv - vw <= 1e-12 * vv) return false;
      var dup = false;
      for (k in 0...count) {
        final ex = wx - sx[k];
        final ey = wy - sy[k];
        final ez = wz - sz[k];
        if (ex * ex + ey * ey + ez * ez <= 1e-24) {
          dup = true;
          break;
        }
      }
      if (dup) return false;
      sx[count] = wx;
      sy[count] = wy;
      sz[count] = wz;
      count++;

      if (count == 2) {
        final abx = sx[1] - sx[0];
        final aby = sy[1] - sy[0];
        final abz = sz[1] - sz[0];
        final ab2 = abx * abx + aby * aby + abz * abz;
        final t = ab2 > 0.0 ? -(sx[0] * abx + sy[0] * aby + sz[0] * abz) / ab2 : 0.0;
        if (t <= 0.0) {
          vx = sx[0];
          vy = sy[0];
          vz = sz[0];
          count = 1;
        } else if (t >= 1.0) {
          sx[0] = sx[1];
          sy[0] = sy[1];
          sz[0] = sz[1];
          vx = sx[0];
          vy = sy[0];
          vz = sz[0];
          count = 1;
        } else {
          vx = sx[0] + t * abx;
          vy = sy[0] + t * aby;
          vz = sz[0] + t * abz;
        }
      } else if (count == 3) {
        closestOnTriangle(simplex, 0, 1, 2, triPos, triMask);
        vx = triPos[0];
        vy = triPos[1];
        vz = triPos[2];
        final mask = triMask[0];
        var nextCount = 0;
        for (k in 0...3) {
          if ((mask & (1 << k)) != 0) {
            sx[nextCount] = sx[k];
            sy[nextCount] = sy[k];
            sz[nextCount] = sz[k];
            nextCount++;
          }
        }
        count = nextCount;
      } else {
        // Tetrahedron (0, 1, 2, 3): check all 4 faces for origin outside.
        final faceIdx = [[0, 1, 2, 3], [0, 2, 3, 1], [0, 3, 1, 2], [1, 3, 2, 0]];
        var anyOutside = false;
        var bestD2 = Math.POSITIVE_INFINITY;
        var bestFace = -1;
        for (f in 0...4) {
          final i0 = faceIdx[f][0];
          final i1 = faceIdx[f][1];
          final i2 = faceIdx[f][2];
          final opp = faceIdx[f][3];
          final e1x = sx[i1] - sx[i0];
          final e1y = sy[i1] - sy[i0];
          final e1z = sz[i1] - sz[i0];
          final e2x = sx[i2] - sx[i0];
          final e2y = sy[i2] - sy[i0];
          final e2z = sz[i2] - sz[i0];
          final nx = e1y * e2z - e1z * e2y;
          final ny = e1z * e2x - e1x * e2z;
          final nz = e1x * e2y - e1y * e2x;
          final signO = (sx[opp] - sx[i0]) * nx + (sy[opp] - sy[i0]) * ny + (sz[opp] - sz[i0]) * nz;
          final signP = (-sx[i0]) * nx + (-sy[i0]) * ny + (-sz[i0]) * nz;
          if (signO == 0.0 || signP * signO < 0.0) {
            anyOutside = true;
            closestOnTriangle(simplex, i0, i1, i2, triPos, triMask);
            final d2 = triPos[0] * triPos[0] + triPos[1] * triPos[1] + triPos[2] * triPos[2];
            if (d2 < bestD2) {
              bestD2 = d2;
              bestFace = f;
              bestPos[0] = triPos[0];
              bestPos[1] = triPos[1];
              bestPos[2] = triPos[2];
              bestMask[0] = triMask[0];
            }
          }
        }
        if (!anyOutside) return false;
        vx = bestPos[0];
        vy = bestPos[1];
        vz = bestPos[2];
        final nxS = [0.0, 0.0, 0.0];
        final nyS = [0.0, 0.0, 0.0];
        final nzS = [0.0, 0.0, 0.0];
        var nextCount = 0;
        final mask = bestMask[0];
        for (k in 0...3) {
          if ((mask & (1 << k)) != 0) {
            final src = faceIdx[bestFace][k];
            nxS[nextCount] = sx[src];
            nyS[nextCount] = sy[src];
            nzS[nextCount] = sz[src];
            nextCount++;
          }
        }
        for (k in 0...nextCount) {
          sx[k] = nxS[k];
          sy[k] = nyS[k];
          sz[k] = nzS[k];
        }
        count = nextCount;
      }
    }
    return false;
  }

  public static function firstOverlapping(cand:HullRecord, others:Array<HullRecord>,
      prefixMaxX:Array<Float>, margin:Float = 0.0):Null<HullRecord> {
    if (others.length == 0) return null;
    var lo = 0;
    var hi = others.length - 1;
    var right = -1;
    final limitX = cand.maxX + margin;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (others[mid].minX <= limitX) {
        right = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    var j = right;
    while (j >= 0 && prefixMaxX[j] + margin >= cand.minX) {
      final other = others[j];
      if (other.maxX + margin >= cand.minX && !gjkDisjoint(cand, other, margin)) return other;
      j--;
    }
    return null;
  }

  public static function hullSeparationGroups(partHulls:Array<Array<HullRecord>>):Array<Array<Int>> {
    final lists = [for (hulls in partHulls) {
      final recs = hulls.copy();
      recs.sort((u, v) -> std.Comparison.compare(u.minX, v.minX));
      recs;
    }];
    final prefixMax = [for (recs in lists) {
      final arr:Array<Float> = [];
      var runMax = Math.NEGATIVE_INFINITY;
      for (r in recs) {
        if (r.maxX > runMax) runMax = r.maxX;
        arr.push(runMax);
      }
      arr;
    }];
    final parent = [for (i in 0...lists.length) i];
    function root(id:Int):Int {
      while (parent[id] != id) {
        parent[id] = parent[parent[id]];
        id = parent[id];
      }
      return id;
    }
    for (a in 0...lists.length) {
      for (b in a + 1...lists.length) {
        final firstRoot = root(a);
        final secondRoot = root(b);
        if (firstRoot == secondRoot) continue;
        var contact = false;
        for (r in lists[a]) {
          if (firstOverlapping(r, lists[b], prefixMax[b], 0.0) != null) {
            contact = true;
            break;
          }
        }
        if (contact) {
          parent[firstRoot > secondRoot ? firstRoot : secondRoot] = firstRoot < secondRoot
            ? firstRoot : secondRoot;
        }
      }
    }
    final groups:Array<Array<Int>> = [];
    final byRoot:Map<Int, Array<Int>> = [];
    for (i in 0...lists.length) {
      final id = root(i);
      var group = byRoot.get(id);
      if (group == null) {
        group = [];
        byRoot.set(id, group);
        groups.push(group);
      }
      group.push(i);
    }
    return groups;
  }

  public static function encloseFlatHull(cluster:Array<HullRecord>):HullRecord {
    var x0 = Math.POSITIVE_INFINITY;
    var x1 = Math.NEGATIVE_INFINITY;
    var y0 = Math.POSITIVE_INFINITY;
    var y1 = Math.NEGATIVE_INFINITY;
    var z0 = Math.POSITIVE_INFINITY;
    var z1 = Math.NEGATIVE_INFINITY;
    for (r in cluster) {
      if (r.minX < x0) x0 = r.minX;
      if (r.maxX > x1) x1 = r.maxX;
      if (r.minY < y0) y0 = r.minY;
      if (r.maxY > y1) y1 = r.maxY;
      if (r.minZ < z0) z0 = r.minZ;
      if (r.maxZ > z1) z1 = r.maxZ;
    }
    return {
      minX: x0,
      maxX: x1,
      minY: y0,
      maxY: y1,
      minZ: z0,
      maxZ: z1,
      verts: [
        x0, y0, z0, x1, y0, z0, x0, y1, z0, x1, y1, z0,
        x0, y0, z1, x1, y0, z1, x0, y1, z1, x1, y1, z1
      ]
    };
  }

  /**
   * Exact 3D Quickhull over all vertices of `cluster`, returning a compact
   * convex hull (`<= MAX_HULL_VERTS` vertices) certified to enclose every
   * input corner. Returns null on degeneracy or excessive vertex complexity so
   * the caller cleanly subdivides.
   */
  public static function quickhull3D(cluster:Array<HullRecord>):Null<HullRecord> {
    final px:Array<Float> = [];
    final py:Array<Float> = [];
    final pz:Array<Float> = [];
    var minX = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    var minXi = 0;
    var maxXi = 0;
    var minYi = 0;
    var maxYi = 0;
    var minZi = 0;
    var maxZi = 0;
    for (r in cluster) {
      final v = r.verts;
      var i = 0;
      while (i < v.length) {
        final idx = px.length;
        final x = v[i];
        final y = v[i + 1];
        final z = v[i + 2];
        px.push(x);
        py.push(y);
        pz.push(z);
        if (x < minX) {
          minX = x;
          minXi = idx;
        }
        if (x > maxX) {
          maxX = x;
          maxXi = idx;
        }
        if (y < minY) {
          minY = y;
          minYi = idx;
        }
        if (y > maxY) {
          maxY = y;
          maxYi = idx;
        }
        if (z < minZ) {
          minZ = z;
          minZi = idx;
        }
        if (z > maxZ) {
          maxZ = z;
          maxZi = idx;
        }
        i += 3;
      }
    }
    final nPts = px.length;
    if (nPts < 4) return null;
    final scale = Math.max(maxX - minX, Math.max(maxY - minY, maxZ - minZ));
    if (!(scale > 1e-9)) return null;
    final seedEps = 1e-7 * scale;
    final visEps = 1e-11 * scale;

    final extremes = [minXi, maxXi, minYi, maxYi, minZi, maxZi];
    var i0 = extremes[0];
    var i1 = extremes[1];
    var bestD2 = -1.0;
    for (u in 0...6) {
      for (v in u + 1...6) {
        final a = extremes[u];
        final b = extremes[v];
        final dx = px[b] - px[a];
        final dy = py[b] - py[a];
        final dz = pz[b] - pz[a];
        final d2 = dx * dx + dy * dy + dz * dz;
        if (d2 > bestD2) {
          bestD2 = d2;
          i0 = a;
          i1 = b;
        }
      }
    }
    if (!(bestD2 > seedEps * seedEps)) return null;

    final e0x = px[i1] - px[i0];
    final e0y = py[i1] - py[i0];
    final e0z = pz[i1] - pz[i0];
    var i2 = -1;
    var bestArea2 = 0.0;
    for (k in 0...nPts) {
      final dx = px[k] - px[i0];
      final dy = py[k] - py[i0];
      final dz = pz[k] - pz[i0];
      final cx = e0y * dz - e0z * dy;
      final cy = e0z * dx - e0x * dz;
      final cz = e0x * dy - e0y * dx;
      final area2 = cx * cx + cy * cy + cz * cz;
      if (area2 > bestArea2) {
        bestArea2 = area2;
        i2 = k;
      }
    }
    if (i2 < 0 || !(bestArea2 > 1e-16 * scale * scale * scale * scale)) return null;

    final e1x = px[i2] - px[i0];
    final e1y = py[i2] - py[i0];
    final e1z = pz[i2] - pz[i0];
    var n0x = e0y * e1z - e0z * e1y;
    var n0y = e0z * e1x - e0x * e1z;
    var n0z = e0x * e1y - e0y * e1x;
    final n0Len = Math.sqrt(n0x * n0x + n0y * n0y + n0z * n0z);
    if (!(n0Len > 0.0)) return null;
    n0x /= n0Len;
    n0y /= n0Len;
    n0z /= n0Len;
    var i3 = -1;
    var bestDist = 0.0;
    for (k in 0...nPts) {
      final dist = Math.abs((px[k] - px[i0]) * n0x + (py[k] - py[i0]) * n0y + (pz[k] - pz[i0]) * n0z);
      if (dist > bestDist) {
        bestDist = dist;
        i3 = k;
      }
    }
    if (i3 < 0 || !(bestDist > 1e-7 * scale)) return null;

    final cx = 0.25 * (px[i0] + px[i1] + px[i2] + px[i3]);
    final cy = 0.25 * (py[i0] + py[i1] + py[i2] + py[i3]);
    final cz = 0.25 * (pz[i0] + pz[i1] + pz[i2] + pz[i3]);

    function makeFace(a:Int, b:Int, c:Int):Null<QuickhullFace> {
      final ux = px[b] - px[a];
      final uy = py[b] - py[a];
      final uz = pz[b] - pz[a];
      final vx = px[c] - px[a];
      final vy = py[c] - py[a];
      final vz = pz[c] - pz[a];
      var nx = uy * vz - uz * vy;
      var ny = uz * vx - ux * vz;
      var nz = ux * vy - uy * vx;
      final len = Math.sqrt(nx * nx + ny * ny + nz * nz);
      if (!(len > 1e-18 * scale * scale)) return null;
      nx /= len;
      ny /= len;
      nz /= len;
      var d = nx * px[a] + ny * py[a] + nz * pz[a];
      if (nx * cx + ny * cy + nz * cz - d > 0.0) {
        final tmp = b;
        b = c;
        c = tmp;
        nx = -nx;
        ny = -ny;
        nz = -nz;
        d = -d;
      }
      if (nx * cx + ny * cy + nz * cz - d >= 0.0) return null;
      return QuickhullFace(a, b, c, nx, ny, nz, d);
    }

    final faces:Array<QuickhullFace> = [];
    for (tri in [[i0, i1, i2], [i0, i1, i3], [i0, i2, i3], [i1, i2, i3]]) {
      final f = makeFace(tri[0], tri[1], tri[2]);
      if (f == null) return null;
      faces.push(f);
    }

    for (k in 0...nPts) {
      if (k == i0 || k == i1 || k == i2 || k == i3) continue;
      final x = px[k];
      final y = py[k];
      final z = pz[k];
      var bestF:Null<QuickhullFace> = null;
      var bestD = seedEps;
      for (f in faces) {
        final dist = f.nx * x + f.ny * y + f.nz * z - f.d;
        if (dist > bestD) {
          bestD = dist;
          bestF = f;
        }
      }
      if (bestF != null) {
        bestF.outside.push(k);
        if (bestD > bestF.maxDist) {
          bestF.maxDist = bestD;
          bestF.farthest = k;
        }
      }
    }

    var aliveCount = faces.length;
    for (_ in 0...MAX_HULL_ITERS) {
      var seed:Null<QuickhullFace> = null;
      var seedDist = seedEps;
      for (f in faces) {
        if (f.alive && f.outside.length > 0 && f.maxDist > seedDist) {
          seedDist = f.maxDist;
          seed = f;
        }
      }
      if (seed == null) break;
      final apex = seed.farthest;
      final ax = px[apex];
      final ay = py[apex];
      final az = pz[apex];
      final visSet:Array<QuickhullFace> = [];
      for (f in faces) {
        if (f.alive && f.nx * ax + f.ny * ay + f.nz * az - f.d > visEps) visSet.push(f);
      }
      if (visSet.length == 0) return null;

      // Expand visible set across coplanar/collinear boundary faces until the
      // horizon is a clean manifold loop of strictly outward-facing new faces.
      var newFaces:Null<Array<QuickhullFace>> = null;
      for (_ in 0...16) {
        final edgeU:Array<Int> = [];
        final edgeV:Array<Int> = [];
        for (f in visSet) {
          edgeU.push(f.a);
          edgeV.push(f.b);
          edgeU.push(f.b);
          edgeV.push(f.c);
          edgeU.push(f.c);
          edgeV.push(f.a);
        }
        final horizonU:Array<Int> = [];
        final horizonV:Array<Int> = [];
        for (e in 0...edgeU.length) {
          final u = edgeU[e];
          final v = edgeV[e];
          var hasTwin = false;
          for (o in 0...edgeU.length) {
            if (edgeU[o] == v && edgeV[o] == u) {
              hasTwin = true;
              break;
            }
          }
          if (!hasTwin) {
            horizonU.push(u);
            horizonV.push(v);
          }
        }
        if (horizonU.length < 3) break;
        final outDeg:Map<Int, Int> = [];
        final inDeg:Map<Int, Int> = [];
        for (e in 0...horizonU.length) {
          final u = horizonU[e];
          final v = horizonV[e];
          outDeg.set(u, (outDeg.exists(u) ? outDeg.get(u) : 0) + 1);
          inDeg.set(v, (inDeg.exists(v) ? inDeg.get(v) : 0) + 1);
        }
        var manifold = true;
        for (u => value in outDeg) {
          if (value != 1 || inDeg.get(u) != 1) {
            manifold = false;
            break;
          }
        }
        final built:Array<QuickhullFace> = [];
        final badEdges:Array<Int> = [];
        if (manifold) {
          for (e in 0...horizonU.length) {
            final nf = makeFace(horizonU[e], horizonV[e], apex);
            if (nf == null || nf.a != horizonU[e] || nf.b != horizonV[e]) {
              badEdges.push(e);
            } else {
              built.push(nf);
            }
          }
          if (badEdges.length == 0) {
            newFaces = built;
            break;
          }
        }
        // Absorb non-visible neighbor faces touching bad edges (or coplanar with apex).
        var added = false;
        for (f in faces) {
          if (!f.alive || visSet.contains(f)) continue;
          var touchesBad = false;
          if (!manifold) {
            if (f.nx * ax + f.ny * ay + f.nz * az - f.d > -1e-6 * scale) touchesBad = true;
          } else {
            for (be in badEdges) {
              final u = horizonU[be];
              final v = horizonV[be];
              if ((f.a == v && f.b == u) || (f.b == v && f.c == u) || (f.c == v && f.a == u)) {
                touchesBad = true;
                break;
              }
            }
          }
          if (touchesBad) {
            visSet.push(f);
            added = true;
          }
        }
        if (!added) break;
      }
      if (newFaces == null) return null;

      final orphans:Array<Int> = [];
      for (f in visSet) {
        f.alive = false;
        aliveCount--;
        for (idx in f.outside) {
          if (idx != apex) orphans.push(idx);
        }
      }
      for (nf in newFaces) {
        faces.push(nf);
        aliveCount++;
      }
      if (aliveCount > MAX_HULL_FACES) return null;
      for (k in orphans) {
        final x = px[k];
        final y = py[k];
        final z = pz[k];
        var bestF:Null<QuickhullFace> = null;
        var bestD = seedEps;
        for (f in newFaces) {
          final dist = f.nx * x + f.ny * y + f.nz * z - f.d;
          if (dist > bestD) {
            bestD = dist;
            bestF = f;
          }
        }
        if (bestF != null) {
          bestF.outside.push(k);
          if (bestD > bestF.maxDist) {
            bestF.maxDist = bestD;
            bestF.farthest = k;
          }
        }
      }
    }

    final used:Map<Int, Bool> = [];
    final aliveFaces:Array<QuickhullFace> = [];
    for (f in faces) {
      if (f.alive) {
        if (f.outside.length > 0) return null;
        aliveFaces.push(f);
        used.set(f.a, true);
        used.set(f.b, true);
        used.set(f.c, true);
      }
    }
    final outVerts:Array<Float> = [];
    var uniqueCount = 0;
    for (idx in used.keys()) {
      uniqueCount++;
      if (uniqueCount > MAX_HULL_VERTS) return null;
      outVerts.push(px[idx]);
      outVerts.push(py[idx]);
      outVerts.push(pz[idx]);
    }
    if (uniqueCount < 4) return null;
    // Certify strict enclosure of every input vertex.
    final tol = 2e-7 * scale;
    for (f in aliveFaces) {
      final nx = f.nx;
      final ny = f.ny;
      final nz = f.nz;
      final d = f.d;
      for (k in 0...nPts) {
        if (nx * px[k] + ny * py[k] + nz * pz[k] - d > tol) return null;
      }
    }
    return hullFromVerts(outVerts);
  }
}
