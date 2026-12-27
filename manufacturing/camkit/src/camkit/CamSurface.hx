package camkit;

import cadkit.Shape;
import spatialkit.LengthUnit;
import spatialkit.Vec3;

/** A point of a guide curve in work XY, millimetres. */
struct CamGuidePoint implements Hashable {
  public final x:Float;
  public final y:Float;

  public function new(x:Float, y:Float) {
    this.x = x;
    this.y = y;
  }
}

/** A path's tip positions, metres, and how far above its start the tool may come down rapid (the stock there along the
 * tool axis), metres. */
struct CamSurfacePath {
  public final points:Array<Vec3>;
  public final above:Float;
}

/** The cutting end dropped onto the part: a ball, or a flat end mill whose bottom rests on what is under it. */
enum CamSurfaceCutter {
  Ball(radius:Float);
  Flat(radius:Float);
}

/**
  Finishing over a part's surface, in work coordinates with the tool along +Z: guide curves drawn in XY are dropped onto
  the part, the cutter's tip coming to rest at each point where it first touches the part from above (the drop-cutter).

  - A ball finishes the surface it rests on; it covers its shank, so a tip height clear of the part is clear for the
    whole cutter.
  - A flat end mill run just off a wall rests on whatever stands below the wall's foot, and its side takes what is left
    on the wall above (a rest lap) at the lowest height the part lets it.

  Holders are left to the caller's stock simulation. The part is tessellated once (`deflection` chordal tolerance) and its
  triangles bucketed by XY; each drop tests the facets, edges and vertices within the cutter's reach. Solids and guides
  are in millimetres; paths come out in metres.
 **/
class CamSurface {
  public final cutter:CamSurfaceCutter;
  public final radius:Float;
  final ball:Bool;

  final xs:Array<Float>;
  final ys:Array<Float>;
  final zs:Array<Float>;
  final triangles:Array<Int>;
  final cell:Float;
  final minX:Float;
  final minY:Float;
  final columns:Int;
  final rows:Int;
  final buckets:Array<Array<Int>>;

  public function new(part:Shape, cutter:CamSurfaceCutter, deflection:Float = 1e-3) {
    this.cutter = cutter;
    var cutterRadius = 0.0;
    var isBall = false;
    switch cutter {
      case Ball(r):
        cutterRadius = r;
        isBall = true;
      case Flat(r):
        cutterRadius = r;
        isBall = false;
    }
    radius = cutterRadius;
    ball = isBall;
    if (!(radius > 0) || !(deflection > 0)) throw "CAM surface needs a positive cutter radius and deflection";
    var mesh = part.tessellate(deflection, 0.05);
    xs = [];
    ys = [];
    zs = [];
    for (k in 0...mesh.vertexCount) {
      xs.push(mesh.vertices.getDouble(24 * k));
      ys.push(mesh.vertices.getDouble(24 * k + 8));
      zs.push(mesh.vertices.getDouble(24 * k + 16));
    }
    triangles = [for (k in 0...mesh.indexCount) mesh.indices.getInt32(4 * k)];
    if (xs.length == 0 || triangles.length == 0) throw "CAM surface part has no triangles";
    var lowX = Math.POSITIVE_INFINITY,
      lowY = Math.POSITIVE_INFINITY,
      highX = Math.NEGATIVE_INFINITY,
      highY = Math.NEGATIVE_INFINITY;
    for (k in 0...xs.length) {
      lowX = Math.min(lowX, xs[k]);
      lowY = Math.min(lowY, ys[k]);
      highX = Math.max(highX, xs[k]);
      highY = Math.max(highY, ys[k]);
    }
    cell = 2 * radius;
    minX = lowX - radius;
    minY = lowY - radius;
    columns = ((highX + radius - minX) / cell).toInt() + 1;
    rows = ((highY + radius - minY) / cell).toInt() + 1;
    buckets = [for (_ in 0...columns * rows) []];
    var t = 0;
    while (t < triangles.length) {
      var a = triangles[t], b = triangles[t + 1], c = triangles[t + 2];
      var i0 = column(Math.min(xs[a], Math.min(xs[b], xs[c])) - radius),
        i1 = column(Math.max(xs[a], Math.max(xs[b], xs[c])) + radius);
      var j0 = row(Math.min(ys[a], Math.min(ys[b], ys[c])) - radius),
        j1 = row(Math.max(ys[a], Math.max(ys[b], ys[c])) + radius);
      for (j in j0...j1 + 1) {
        for (i in i0...i1 + 1) buckets[j * columns + i].push(t);
      }
      t += 3;
    }
  }

  inline function column(x:Float):Int return Math.max(0, Math.min(columns - 1, Math.floor((x - minX) / cell))).toInt();

  inline function row(y:Float):Int return Math.max(0, Math.min(rows - 1, Math.floor((y - minY) / cell))).toInt();

  /** The cutter's tip height over (`x`, `y`) resting on the part, millimetres; negative infinity where nothing is under it. */
  public function tip(x:Float, y:Float):Float return drop(x, y).tip;

  /**
    The cutter resting over (`x`, `y`): its tip height (negative infinity where nothing is under it) and the Z component
    of the part's normal where it touches, which is how much of a stock layer's thickness lies along the tool axis (1
    under a flat end, which rests on its bottom).
   **/
  public function drop(x:Float, y:Float):{tip:Float, normalZ:Float} {
    if (x < minX || y < minY || x > minX + columns * cell || y > minY + rows * cell) {
      return {
        tip: Math.NEGATIVE_INFINITY,
        normalZ: 0
      };
    }
    if (!ball) return {tip: flat(x, y), normalZ: 1};
    var centre = Math.NEGATIVE_INFINITY, normalZ = 0.0, r2 = radius * radius;
    function touch(height:Float, nz:Float):Void if (height > centre) {
      centre = height;
      normalZ = nz;
    }
    for (t in buckets[row(y) * columns + column(x)]) {
      var a = triangles[t], b = triangles[t + 1], c = triangles[t + 2];
      var f = facet(x, y, a, b, c);
      touch(f.centre, f.normalZ);
      for (v in [a, b, c]) {
        var d2 = (x - xs[v]) * (x - xs[v]) + (y - ys[v]) * (y - ys[v]);
        if (d2 <= r2) touch(zs[v] + Math.sqrt(r2 - d2), Math.sqrt(r2 - d2) / radius);
      }
      for (e in [[a, b], [b, c], [c, a]]) {
        var height = edge(x, y, e[0], e[1]);
        if (height > centre) touch(height, (height - along(x, y, e[0], e[1], height)) / radius);
      }
    }
    return {tip: centre - radius, normalZ: normalZ};
  }

  /** The highest point of the part under a flat end of the cutter's radius centred over (`x`, `y`). */
  function flat(x:Float, y:Float):Float {
    var top = Math.NEGATIVE_INFINITY, r2 = radius * radius;
    for (t in buckets[row(y) * columns + column(x)]) {
      var a = triangles[t], b = triangles[t + 1], c = triangles[t + 2];
      for (v in [a, b, c]) {
        if ((x - xs[v]) * (x - xs[v]) + (y - ys[v]) * (y - ys[v]) <= r2) top = Math.max(top, zs[v]);
      }
      // Along an edge the height is linear: the highest of it under the disc is an end of the stretch within it.
      for (e in [[a, b], [b, c], [c, a]]) {
        var p = e[0], q = e[1], ux = xs[q] - xs[p], uy = ys[q] - ys[p], dx = xs[p] - x, dy = ys[p] - y;
        var aa = ux * ux + uy * uy;
        if (aa < 1e-18) continue;
        var bb = 2 * (ux * dx + uy * dy), cc = dx * dx + dy * dy - r2, disc = bb * bb - 4 * aa * cc;
        if (disc < 0) continue;
        var root = Math.sqrt(disc),
          t0 = Math.max(0, (-bb - root) / (2 * aa)),
          t1 = Math.min(1, (-bb + root) / (2 * aa));
        if (t0 > t1) continue;
        top = Math.max(top, zs[p] + Math.max(t0 * (zs[q] - zs[p]), t1 * (zs[q] - zs[p])));
      }
      // Inside the facet the highest point under the disc is on its rim, uphill; or its centre on a level facet.
      var ux = xs[b] - xs[a],
        uy = ys[b] - ys[a],
        uz = zs[b] - zs[a],
        vx = xs[c] - xs[a],
        vy = ys[c] - ys[a],
        vz = zs[c] - zs[a];
      var nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
      if (Math.abs(nz) < 1e-18) continue;
      var gx = -nx / nz, gy = -ny / nz, g = Math.sqrt(gx * gx + gy * gy);
      var px = g < 1e-12 ? x : x + radius * gx / g, py = g < 1e-12 ? y : y + radius * gy / g;
      var det = ux * vy - uy * vx,
        s = ((px - xs[a]) * vy - (py - ys[a]) * vx) / det,
        w = (ux * (py - ys[a]) - uy * (px - xs[a])) / det;
      if (s >= -1e-12 && w >= -1e-12 && s + w <= 1 + 1e-12) top = Math.max(top, zs[a] + s * uz + w * vz);
    }
    return top;
  }

  /** The height of segment pq's point nearest the ball centre (`x`, `y`, `centre`). */
  function along(x:Float, y:Float, p:Int, q:Int, centre:Float):Float {
    var ux = xs[q] - xs[p], uy = ys[q] - ys[p], uz = zs[q] - zs[p];
    var t = ((x - xs[p]) * ux + (y - ys[p]) * uy + (centre - zs[p]) * uz) / (ux * ux + uy * uy + uz * uz);
    return zs[p] + Math.max(0, Math.min(1, t)) * uz;
  }

  /** Centre height touching the inside of triangle abc, if its contact point lies inside it, and the facet's normal Z. */
  function facet(x:Float, y:Float, a:Int, b:Int, c:Int):{centre:Float, normalZ:Float} {
    var none = {centre: Math.NEGATIVE_INFINITY, normalZ: 0.0};
    var ux = xs[b] - xs[a], uy = ys[b] - ys[a], uz = zs[b] - zs[a];
    var vx = xs[c] - xs[a], vy = ys[c] - ys[a], vz = zs[c] - zs[a];
    var nx = uy * vz - uz * vy,
      ny = uz * vx - ux * vz,
      nz = ux * vy - uy * vx,
      length = Math.sqrt(nx * nx + ny * ny + nz * nz);
    if (length == 0) return none;
    nx /= length;
    ny /= length;
    nz /= length;
    if (nz < 0) {
      nx = -nx;
      ny = -ny;
      nz = -nz;
    }
    if (nz < 1e-12) return none;
    // The contact point sits a radius from the centre against the normal; test it inside the triangle in XY.
    var px = x - radius * nx, py = y - radius * ny;
    var det = ux * vy - uy * vx;
    if (Math.abs(det) < 1e-18) return none;
    var s = ((px - xs[a]) * vy - (py - ys[a]) * vx) / det, w = (ux * (py - ys[a]) - uy * (px - xs[a])) / det;
    if (s < -1e-12 || w < -1e-12 || s + w > 1 + 1e-12) return none;
    return {centre: zs[a] + s * uz + w * vz + radius * nz, normalZ: nz};
  }

  /** Centre height touching segment pq along its length (its ends are vertices). */
  function edge(x:Float, y:Float, p:Int, q:Int):Float {
    var ux = xs[q] - xs[p], uy = ys[q] - ys[p], uz = zs[q] - zs[p];
    var flat = ux * ux + uy * uy;
    if (flat < 1e-18) return Math.NEGATIVE_INFINITY;
    var dx = x - xs[p], dy = y - ys[p], along = dx * ux + dy * uy, l2 = flat + uz * uz;
    // |w|² - (w·u)²/|u|² = r² with w = (dx, dy, h): a quadratic in the centre's height h over p.
    var c0 = l2 * (dx * dx + dy * dy) - along * along - l2 * radius * radius;
    var disc = along * along * uz * uz - flat * c0;
    if (disc < 0) return Math.NEGATIVE_INFINITY;
    var h = (along * uz + Math.sqrt(disc)) / flat, t = (along + h * uz) / l2;
    return t < 0 || t > 1 ? Math.NEGATIVE_INFINITY : zs[p] + h;
  }

  /** A layer of stock is never treated as more than this many times its thickness along the tool axis. */
  static inline final STEEPEST_APPROACH:Float = 10;

  /**
    Drops `guide` (closed when `closed`) onto the part, sampled at most `step` apart: the tip paths, split where the tip
    would fall below `floor` (off the surface to be finished). A path is kept to the points where its direction changes
    by more than `tolerance` from the straight line between its neighbours.

    With `stock` millimetres left on the surface (normal to it), each open path starts at its shallower end and keeps
    that stock, as it lies along the tool axis there, plus nothing else above its start for the approach.
   **/
  public function project(guide:Array<CamGuidePoint>, step:Float, floor:Float, closed:Bool, stock:Float,
      tolerance:Float = 1e-4):Array<CamSurfacePath> {
    var runs = drops(guide, step, floor, closed, tolerance);
    return [for (run in runs) {
      var first = run[0], last = run[run.length - 1], open = first.distanceTo(last) > 1e-12;
      var a = drop(LengthUnit.metresToMm(first.x), LengthUnit.metresToMm(first.y)).normalZ,
        b = drop(LengthUnit.metresToMm(last.x), LengthUnit.metresToMm(last.y)).normalZ;
      if (open && b > a) {
        run.reverse();
        a = b;
      }
      new CamSurfacePath(points: run, above: LengthUnit.mmToMetres(stock / Math.max(a, 1 / STEEPEST_APPROACH)));
    }];
  }

  function drops(guide:Array<CamGuidePoint>, step:Float, floor:Float, closed:Bool,
      tolerance:Float):Array<Array<Vec3>> {
    if (guide.length < 2 || !(step > 0)) throw "CAM surface guide needs two points and a positive step";
    var points = closed ? guide.concat([guide[0]]) : guide, runs:Array<Array<Vec3>> = [], run:Array<Vec3> = [];
    function close():Void {
      if (run.length >= 2) runs.push(simplify(run, tolerance));
      run = [];
    }
    for (k in 0...points.length - 1) {
      var from = points[k],
        to = points[k + 1],
        length = Math.sqrt(Math.pow(to.x - from.x, 2) + Math.pow(to.y - from.y, 2));
      var n = Math.max(1, Math.ceil(length / step)).toInt();
      for (i in (k == 0 ? 0 : 1)...n + 1) {
        var x = from.x + (to.x - from.x) * i / n, y = from.y + (to.y - from.y) * i / n, z = tip(x, y);
        if (z < floor) {
          close();
          continue;
        }
        if (run.length > 0) refine(run, run[run.length - 1], x, y, z, 0);
        run.push(new Vec3(LengthUnit.mmToMetres(x), LengthUnit.mmToMetres(y), LengthUnit.mmToMetres(z)));
      }
    }
    close();
    // On a closed guide, a path through the start is one path: its end joins its beginning.
    if (closed && runs.length >= 2) {
      var first = runs[0], last = runs[runs.length - 1];
      if (first[0].distanceTo(last[last.length - 1]) < 1e-12) {
        runs.pop();
        runs[0] = last.concat(first.slice(1));
      }
    }
    return runs;
  }

  /** Rest heights within this of the straight move between two drops are left to it, mm. */
  static inline final CHORD:Float = 0.002;
  /** Halvings of a step where the surface stands above the straight move. */
  static inline final REFINEMENTS:Int = 12;

  /** Adds to `run` the drops between its last point `a` and (`x`, `y`, `z`) where the part stands above the straight move:
   * the rest height can rise faster than a step resolves (a cutter coming onto a round's flank). */
  function refine(run:Array<Vec3>, a:Vec3, x:Float, y:Float, z:Float, depth:Int):Void {
    if (depth >= REFINEMENTS) return;
    var mx = (LengthUnit.metresToMm(a.x) + x) / 2, my = (LengthUnit.metresToMm(a.y) + y) / 2, mz = tip(mx, my);
    if (mz - (LengthUnit.metresToMm(a.z) + z) / 2 <= CHORD) return;
    refine(run, a, mx, my, mz, depth + 1);
    var m = new Vec3(LengthUnit.mmToMetres(mx), LengthUnit.mmToMetres(my), LengthUnit.mmToMetres(mz));
    run.push(m);
    refine(run, m, x, y, z, depth + 1);
  }

  /** The points of `points` that keep every dropped one within `tolerance` (mm) of the straight move replacing it
   * (Douglas–Peucker). */
  static function simplify(points:Array<Vec3>, tolerance:Float):Array<Vec3> {
    var keep = [for (_ in points) false];
    keep[0] = true;
    keep[points.length - 1] = true;
    var spans = [{from: 0, to: points.length - 1}];
    while (spans.length > 0) {
      var span = spans.pop();
      if (span == null) break;
      var a = points[span.from], c = points[span.to], far = 0.0, at = -1;
      for (k in span.from + 1...span.to) {
        var d = offLine(points[k], a, c);
        if (d > far) {
          far = d;
          at = k;
        }
      }
      if (at >= 0 && far > LengthUnit.mmToMetres(tolerance)) {
        keep[at] = true;
        spans.push({from: span.from, to: at});
        spans.push({from: at, to: span.to});
      }
    }
    return [for (k in 0...points.length) if (keep[k]) points[k]];
  }

  /** Distance from `b` to segment ac. */
  static function offLine(b:Vec3, a:Vec3, c:Vec3):Float {
    var ux = c.x - a.x, uy = c.y - a.y, uz = c.z - a.z, l2 = ux * ux + uy * uy + uz * uz;
    var t = l2 == 0 ? 0 : Math.max(0, Math.min(1, ((b.x - a.x) * ux + (b.y - a.y) * uy + (b.z - a.z) * uz) / l2));
    var dx = b.x - a.x - t * ux, dy = b.y - a.y - t * uy, dz = b.z - a.z - t * uz;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }
}
