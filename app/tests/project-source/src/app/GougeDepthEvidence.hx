package app;

import materia.stock.Stock;
import materia.stock.StockAxis;

private typedef DistanceNode = {
  var low:Array<Float>;
  var high:Array<Float>;
  var left:Int;
  var right:Int;
  var triangles:Array<Int>;
}

/** The deepest cut end found inside the target: the ray and cutter move it came from, and where it lies. */
typedef GougeWitness = {
  var axis:String;
  var ray:Int;
  var point:Array<Float>;
  var source:Int;
  var distance:Float;
}

/** The depth of a stock's cut boundary below its target's surface, and how many boundary samples that covers. */
typedef GougeMeasurement = {
  var maximumDepth:Float;
  var insideCutBoundarySamples:Int;
  var overLimitSamples:Int;
  var witness:Null<GougeWitness>;
}

/** Exact point-to-triangle distances, accelerated by triangle bounds. */
private class GougeSurfaceIndex {
  final triangles:Array<Array<Float>> = [];
  final nodes:Array<DistanceNode> = [];
  var best:Float = 0.0;

  public function new(positions:Array<Float>, indices:Array<Int>) {
    for (i in 0...(indices.length / 3).toInt()) {
      final t:Array<Float> = [];
      for (j in 0...3) {
        for (axis in 0...3) t.push(positions[3 * indices[3 * i + j] + axis]);
      }
      triangles.push(t);
    }
    if (triangles.length == 0) throw "Distance reference has no triangles";
    build([for (i in 0...triangles.length) i]);
  }

  function centre(index:Int, axis:Int):Float {
    final t = triangles[index];
    return (t[axis] + t[3 + axis] + t[6 + axis]) / 3;
  }

  function build(indices:Array<Int>):Int {
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (i in indices) {
      for (j in 0...3) {
        for (axis in 0...3) {
          final v = triangles[i][3 * j + axis];
          low[axis] = Math.min(low[axis], v);
          high[axis] = Math.max(high[axis], v);
        }
      }
    }
    final node:DistanceNode = {low: low, high: high, left: -1, right: -1, triangles: []};
    final id = nodes.length;
    nodes.push(node);
    if (indices.length <= 12) {
      node.triangles = indices;
    }
    else {
      var axis = 0;
      for (i in 1...3) {
        if (high[i] - low[i] > high[axis] - low[axis]) axis = i;
      }
      indices.sort((a,
        b) -> if (centre(a, axis) < centre(b, axis)) -1 else if (centre(a, axis) > centre(b, axis)) 1 else 0);
      final middle = (indices.length / 2).toInt();
      node.left = build(indices.slice(0, middle));
      node.right = build(indices.slice(middle));
    }
    return id;
  }

  function boundsDistance(node:DistanceNode, p:Array<Float>):Float {
    var total = 0.0;
    for (axis in 0...3) {
      final d = if (p[axis] < node.low[axis]) node.low[axis] - p[axis] else if (p[axis] > node.high[axis]) p[axis]
        - node.high[axis] else 0;
      total += d * d;
    }
    return total;
  }

  static function edgeDistance(p:Array<Float>, ax:Float, ay:Float, az:Float, bx:Float, by:Float, bz:Float):Float {
    final x = bx - ax;
    final y = by - ay;
    final z = bz - az;
    final len = x * x + y * y + z * z;
    final t = len > 1e-30 ? Math.max(0, Math.min(1, ((p[0] - ax) * x + (p[1] - ay) * y + (p[2] - az) * z) / len)) : 0;
    final dx = p[0] - ax - t * x;
    final dy = p[1] - ay - t * y;
    final dz = p[2] - az - t * z;
    return dx * dx + dy * dy + dz * dz;
  }

  static function triangleDistance(p:Array<Float>, t:Array<Float>):Float {
    final ax = t[0];
    final ay = t[1];
    final az = t[2];
    final bx = t[3];
    final by = t[4];
    final bz = t[5];
    final cx = t[6];
    final cy = t[7];
    final cz = t[8];
    var result = Math.min(edgeDistance(p, ax, ay, az, bx, by, bz),
      Math.min(edgeDistance(p, bx, by, bz, cx, cy, cz), edgeDistance(p, cx, cy, cz, ax, ay, az)));
    final ux = bx - ax;
    final uy = by - ay;
    final uz = bz - az;
    final vx = cx - ax;
    final vy = cy - ay;
    final vz = cz - az;
    final wx = p[0] - ax;
    final wy = p[1] - ay;
    final wz = p[2] - az;
    final uu = ux * ux + uy * uy + uz * uz;
    final uv = ux * vx + uy * vy + uz * vz;
    final vv = vx * vx + vy * vy + vz * vz;
    final wu = wx * ux + wy * uy + wz * uz;
    final wv = wx * vx + wy * vy + wz * vz;
    final den = uu * vv - uv * uv;
    if (den > 1e-30) {
      final b = (vv * wu - uv * wv) / den;
      final c = (uu * wv - uv * wu) / den;
      if (b >= 0 && c >= 0 && b + c <= 1) {
        final dx = wx - b * ux - c * vx;
        final dy = wy - b * uy - c * vy;
        final dz = wz - b * uz - c * vz;
        result = Math.min(result, dx * dx + dy * dy + dz * dz);
      }
    }
    return result;
  }

  function visit(id:Int, p:Array<Float>):Void {
    final node = nodes[id];
    if (boundsDistance(node, p) >= best) return;
    if (node.left < 0) {
      for (i in node.triangles) best = Math.min(best, triangleDistance(p, triangles[i]));
      return;
    }
    var a = node.left;
    var b = node.right;
    if (boundsDistance(nodes[a], p) > boundsDistance(nodes[b], p)) {
      a = node.right;
      b = node.left;
    }
    visit(a, p);
    visit(b, p);
  }

  public function distance(p:Array<Float>):Float {
    best = Math.POSITIVE_INFINITY;
    visit(0, p);
    return Math.sqrt(best);
  }
}

/**
 * Physical depth at every cut-generated dexel boundary inside the CAD target.
 * Uses Euclidean distance to the CAD target mesh, never an oblique ray gap or
 * a volume divided by an assumed surface area. Resolution is the stock lattice
 * and the CAD tessellation; this is not a claim about unsampled continuum geometry.
 * Volumes remain the raw tri-dexel comparison, reported separately.
 */
class GougeDepthEvidence {
  /** Review acceptance: 0.01 mm physical depth against the CAD target. */
  public static inline final MAXIMUM_DEPTH = 0.00001;

  public static function controls():Void {
    final index = GougeSurfaceIndex([-1.0, -1.0, 0.0, 1.0, -1.0, 0.0, 1.0, 1.0, 0.0, -1.0, 1.0, 0.0],
      [0, 1, 2, 0, 2, 3]);
    for (depth in [0.000009, 0.000011]) {
      if (Math.abs(index.distance([0.0, 0.0, -depth]) - depth) > 1e-14)
        throw "Independent plane-distance control failed";
    }
    if (Math.abs(index.distance([1.01, 1.01, 0.0]) - Math.sqrt(2) * 0.01) > 1e-14)
      throw "Triangle-edge control failed";
    final a = Math.sqrt(0.5);
    final oblique = GougeSurfaceIndex([-a, a, -1.0, a, -a, -1.0, a, -a, 1.0, -a, a, 1.0], [0, 1, 2, 0, 2, 3]);
    for (depth in [0.000009, 0.000011]) {
      if (Math.abs(oblique.distance([a * depth, a * depth, 0.0]) - depth) > 1e-14)
        throw "Rotated-plane distance control failed";
    }
    final tiledPositions:Array<Float> = [];
    final tiledIndices:Array<Int> = [];
    for (i in 0...40) {
      final x = 3.0 * i;
      final base = (tiledPositions.length / 3).toInt();
      for (v in [x - 1.0, -1.0, 0.0, x + 1.0, -1.0, 0.0, x + 1.0, 1.0, 0.0, x - 1.0, 1.0, 0.0])
        tiledPositions.push(v);
      for (v in [0, 1, 2, 0, 2, 3]) tiledIndices.push(base + v);
    }
    final tiled = GougeSurfaceIndex(tiledPositions, tiledIndices);
    if (Math.abs(tiled.distance([51.1, 0.2, -0.000009]) - 0.000009) > 1e-14) throw "Multi-node BVH control failed";
    // Exercise the full stock-boundary query, including source filtering and units.
    final lattice = materia.stock.StockLattice.covering(-0.005, -0.005, -0.01, 0.005, 0.005, 0.001, 0.001);
    final tool = materia.toolpath.tool.Tool.shaped(1, 0.0, materia.toolpath.tool.CutterProfile.flat(0.002, 0.02));
    final top = [-1.0, -1.0, 0.0, 1.0, -1.0, 0.0, 1.0, 1.0, 0.0, -1.0, 1.0, 0.0];
    for (depth in [0.000009, 0.000011]) {
      final raw = Stock.box(lattice, -0.005, -0.005, -0.01, 0.005, 0.005, 0.001);
      final goal = Stock.box(lattice, -0.005, -0.005, -0.01, 0.005, 0.005, 0.0);
      raw.cut([
        materia.stock.CutMove(tool,
          materia.stock.CutMotion.Path(materia.toolpath.geometry.PathGeometry.Line(materia.spatial.Vec3(-0.003, 0.0,
          -depth),
          materia.spatial.Vec3(0.003, 0.0, -depth))),
          materia.toolpath.path.MoveKind.Cut,
          0,
          materia.toolpath.path.Provenance.cam(0))
      ]);
      final measured = measure(raw, goal, top, [0, 1, 2, 0, 2, 3]);
      raw.dispose();
      goal.dispose();
      if (Math.abs(measured.maximumDepth - depth) > 1e-12 || measured.insideCutBoundarySamples == 0
        || ((measured.maximumDepth <= 0.00001) != (depth < 0.00001))) {
        throw "Stock gouge-depth acceptance control failed";
      }
    }
  }

  public static function measure(stock:Stock, target:Stock, positions:Array<Float>,
      indices:Array<Int>):GougeMeasurement {
    final index = GougeSurfaceIndex(positions, indices);
    var worst = 0.0;
    var count = 0;
    var overLimit = 0;
    var witness:Null<GougeWitness> = null;
    for (axis in [StockAxis.X, StockAxis.Y, StockAxis.Z]) {
      final grid = stock.lattice.grid(axis);
      final own = stock.rays(0, 0, grid.countU, grid.countV, axis);
      final goal = target.rays(0, 0, grid.countU, grid.countV, axis);
      for (ray in 0...own.length) {
        for (span in own[ray]) {
          for (end in 0...2) {
            final source = end == 0 ? span.loSource : span.hiSource;
            if (source < 0) continue;
            final t = end == 0 ? span.lo : span.hi;
            var inside = false;
            for (g in goal[ray]) {
              if (t > g.lo && t < g.hi) {
                inside = true;
                break;
              }
            }
            if (!inside) continue;
            final u = grid.u(ray % grid.countU);
            final v = grid.v((ray / grid.countU).toInt());
            final point = switch axis {
              case X: [t, u, v];
              case Y: [u, t, v];
              case Z: [u, v, t];
            };
            final distance = index.distance(point);
            count++;
            if (distance > MAXIMUM_DEPTH) overLimit++;
            if (distance > worst) {
              worst = distance;
              witness = {axis: '$axis', ray: ray, point: point, source: source, distance: distance};
            }
          }
        }
      }
    }
    // Do not turn a wholly missing/unrepresented cut boundary into a zero-depth pass.
    var volume = 0.0;
    for (comparison in stock.compareAll(target)) volume = Math.max(volume, comparison.gougeVolume());
    if (volume > 1e-18 && count == 0)
      throw "Missing target material has no represented cut boundary for depth measurement";
    return {
      maximumDepth: worst,
      insideCutBoundarySamples: count,
      overLimitSamples: overLimit,
      witness: witness
    };
  }
}
