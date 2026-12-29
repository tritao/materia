package materia.robot.tool;

/** The nearest point of a simplex to the origin, and which of the simplex's points it is made of. */
private struct Nearest {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final keep:Array<Int>;
  /** The origin is inside the (tetrahedral) simplex. */
  public final inside:Bool;
}

/**
 * The distance between two convex hulls, from their corners: the Gilbert-Johnson-Keerthi algorithm. It looks for the point of
 * the Minkowski difference of the two hulls nearest the origin, by repeatedly taking the difference's extreme point toward
 * the origin and finding the nearest point of the small simplex they make. A hull is its corners (any points whose hull it is),
 * a few dozen for a part's collision hull, so a query costs a few hundred operations however big the parts are.
 *
 * The distance is exact for hulls that are apart. Hulls that touch or overlap give zero (how deep they overlap is not worked
 * out). When a separating plane shows the hulls are farther apart than `enough`, the search stops with that plane's gap, a lower
 * bound of the distance: the caller asking whether bodies keep a margin need not know more.
 */
class ConvexDistance {
  public static inline final ITERATIONS:Int = 48;

  /** `a` and `b` are corners as x, y, z triples in one frame. */
  public static function between(a:Array<Float>, b:Array<Float>, enough:Float):Float {
    final countA = (a.length / 3).toInt();
    final countB = (b.length / 3).toInt();
    if (countA == 0 || countB == 0) throw "Convex distance needs points on both hulls";
    var vx = a[0] - b[0];
    var vy = a[1] - b[1];
    var vz = a[2] - b[2];
    var simplex:Array<Array<Float>> = [];
    var separated = 0.0;
    for (_ in 0...ITERATIONS) {
      final vv = vx * vx + vy * vy + vz * vz;
      if (vv < 1e-18) return 0.0;
      // The point of the difference farthest from the origin's side: a's extreme point away from v, minus b's toward it.
      var bestA = 0;
      var highA = Math.NEGATIVE_INFINITY;
      for (i in 0...countA) {
        final d = -(a[3 * i] * vx + a[3 * i + 1] * vy + a[3 * i + 2] * vz);
        if (d > highA) {
          highA = d;
          bestA = i;
        }
      }
      var bestB = 0;
      var highB = Math.NEGATIVE_INFINITY;
      for (i in 0...countB) {
        final d = b[3 * i] * vx + b[3 * i + 1] * vy + b[3 * i + 2] * vz;
        if (d > highB) {
          highB = d;
          bestB = i;
        }
      }
      final wx = a[3 * bestA] - b[3 * bestB];
      final wy = a[3 * bestA + 1] - b[3 * bestB + 1];
      final wz = a[3 * bestA + 2] - b[3 * bestB + 2];
      final vw = vx * wx + vy * wy + vz * wz;
      // v.w is the least v.p over the difference: when it is positive, the plane through w square to v separates the hulls.
      if (vw > 0.0) {
        separated = Math.max(separated, vw / Math.sqrt(vv));
        if (separated > enough) return separated;
      }
      if (vv - vw <= 1e-10 * vv) return Math.sqrt(vv);
      for (point in simplex) {
        if (point[0] == wx && point[1] == wy && point[2] == wz) return Math.sqrt(vv);
      }
      simplex.push([wx, wy, wz]);
      final near = nearest(simplex);
      if (near.inside) return 0.0;
      vx = near.x;
      vy = near.y;
      vz = near.z;
      simplex = [for (index in near.keep) simplex[index]];
    }
    // At the iteration bound, retain a proven lower bound; an unfinished simplex gives an upper bound that could miss a collision.
    return separated;
  }

  /** The nearest point to the origin of the simplex of one to four points. */
  static function nearest(p:Array<Array<Float>>):Nearest {
    return switch p.length {
      case 1:
        Nearest(x: p[0][0], y: p[0][1], z: p[0][2], keep: [0], inside: false);
      case 2:
        segment(p[0], p[1], 0, 1);
      case 3:
        triangle(p[0], p[1], p[2], 0, 1, 2);
      case _:
        tetrahedron(p);
    };
  }

  static function segment(a:Array<Float>, b:Array<Float>, ia:Int, ib:Int):Nearest {
    final abx = b[0] - a[0];
    final aby = b[1] - a[1];
    final abz = b[2] - a[2];
    final length2 = abx * abx + aby * aby + abz * abz;
    final t = length2 > 0.0 ? -(a[0] * abx + a[1] * aby + a[2] * abz) / length2 : 0.0;
    if (t <= 0.0) return Nearest(x: a[0], y: a[1], z: a[2], keep: [ia], inside: false);
    if (t >= 1.0) return Nearest(x: b[0], y: b[1], z: b[2], keep: [ib], inside: false);
    return Nearest(x: a[0] + abx * t, y: a[1] + aby * t, z: a[2] + abz * t, keep: [ia, ib], inside: false);
  }

  /** Ericson's closest point of a triangle to a point, here the origin. */
  static function triangle(a:Array<Float>, b:Array<Float>, c:Array<Float>, ia:Int, ib:Int, ic:Int):Nearest {
    final abx = b[0] - a[0];
    final aby = b[1] - a[1];
    final abz = b[2] - a[2];
    final acx = c[0] - a[0];
    final acy = c[1] - a[1];
    final acz = c[2] - a[2];
    final d1 = -(abx * a[0] + aby * a[1] + abz * a[2]);
    final d2 = -(acx * a[0] + acy * a[1] + acz * a[2]);
    if (d1 <= 0.0 && d2 <= 0.0) return Nearest(x: a[0], y: a[1], z: a[2], keep: [ia], inside: false);
    final d3 = -(abx * b[0] + aby * b[1] + abz * b[2]);
    final d4 = -(acx * b[0] + acy * b[1] + acz * b[2]);
    if (d3 >= 0.0 && d4 <= d3) return Nearest(x: b[0], y: b[1], z: b[2], keep: [ib], inside: false);
    final vc = d1 * d4 - d3 * d2;
    if (vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0) {
      final v = d1 / (d1 - d3);
      return Nearest(x: a[0] + abx * v, y: a[1] + aby * v, z: a[2] + abz * v, keep: [ia, ib], inside: false);
    }
    final d5 = -(abx * c[0] + aby * c[1] + abz * c[2]);
    final d6 = -(acx * c[0] + acy * c[1] + acz * c[2]);
    if (d6 >= 0.0 && d5 <= d6) return Nearest(x: c[0], y: c[1], z: c[2], keep: [ic], inside: false);
    final vb = d5 * d2 - d1 * d6;
    if (vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0) {
      final w = d2 / (d2 - d6);
      return Nearest(x: a[0] + acx * w, y: a[1] + acy * w, z: a[2] + acz * w, keep: [ia, ic], inside: false);
    }
    final va = d3 * d6 - d5 * d4;
    if (va <= 0.0 && d4 - d3 >= 0.0 && d5 - d6 >= 0.0) {
      final w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
      return Nearest(x: b[0] + (c[0] - b[0]) * w,
        y: b[1] + (c[1] - b[1]) * w,
        z: b[2] + (c[2] - b[2]) * w,
        keep: [ib, ic],
        inside: false);
    }
    final denominator = va + vb + vc;
    if (!(Math.abs(denominator) > 1e-30)) return Nearest(x: a[0], y: a[1], z: a[2], keep: [ia], inside: false);
    final v = vb / denominator;
    final w = vc / denominator;
    return Nearest(x: a[0] + abx * v + acx * w,
      y: a[1] + aby * v + acy * w,
      z: a[2] + abz * v + acz * w,
      keep: [ia, ib, ic],
      inside: false);
  }

  /** The nearest point of a tetrahedron to the origin: zero (inside) when no face has the origin outside it, else the nearest of those faces (of all four when it is flat). */
  static function tetrahedron(p:Array<Array<Float>>):Nearest {
    final faces = [[0, 1, 2, 3], [0, 3, 1, 2], [0, 2, 3, 1], [1, 3, 2, 0]];
    var best:Null<Nearest> = null;
    var bestDistance = Math.POSITIVE_INFINITY;
    for (face in faces) {
      final a = p[face[0]];
      final b = p[face[1]];
      final c = p[face[2]];
      final d = p[face[3]];
      final abx = b[0] - a[0];
      final aby = b[1] - a[1];
      final abz = b[2] - a[2];
      final acx = c[0] - a[0];
      final acy = c[1] - a[1];
      final acz = c[2] - a[2];
      final nx = aby * acz - abz * acy;
      final ny = abz * acx - abx * acz;
      final nz = abx * acy - aby * acx;
      // Which side of the face's plane the fourth point and the origin are on.
      final sideD = nx * (d[0] - a[0]) + ny * (d[1] - a[1]) + nz * (d[2] - a[2]);
      final sideO = nx * (-a[0]) + ny * (-a[1]) + nz * (-a[2]);
      // A flat tetrahedron (four coplanar points, as symmetric hulls give) has no inside: every face counts.
      final dx = d[0] - a[0];
      final dy = d[1] - a[1];
      final dz = d[2] - a[2];
      final flat = sideD * sideD <= 1e-18 * (nx * nx + ny * ny + nz * nz) * (dx * dx + dy * dy + dz * dz);
      if (flat || sideD * sideO < 0.0) {
        final near = triangle(a, b, c, face[0], face[1], face[2]);
        final distance = near.x * near.x + near.y * near.y + near.z * near.z;
        if (distance < bestDistance) {
          bestDistance = distance;
          best = near;
        }
      }
    }
    return best ?? Nearest(x: 0.0, y: 0.0, z: 0.0, keep: [0, 1, 2, 3], inside: true);
  }
}
