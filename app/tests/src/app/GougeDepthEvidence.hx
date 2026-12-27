package app;

import stockkit.Stock;
import stockkit.StockAxis;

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
      var t:Array<Float> = [];
      for (j in 0...3) {
        for (axis in 0...3) t.push(positions[3 * indices[3 * i + j] + axis]);
      }
      triangles.push(t);
    }
    if (triangles.length == 0) throw "Distance reference has no triangles";
    build([for (i in 0...triangles.length) i]);
  }

  function centre(index:Int, axis:Int):Float {
    var t = triangles[index];
    return (t[axis] + t[3 + axis] + t[6 + axis]) / 3;
  }

  function build(indices:Array<Int>):Int {
    var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (i in indices) {
      for (j in 0...3) {
        for (axis in 0...3) {
          var v = triangles[i][3 * j + axis];
          low[axis] = Math.min(low[axis], v);
          high[axis] = Math.max(high[axis], v);
        }
      }
    }
    var node:DistanceNode = {low: low, high: high, left: -1, right: -1, triangles: []};
    var id = nodes.length;
    nodes.push(node);
    if (indices.length <= 12) {
      node.triangles = indices;
    }
    else {
      var axis = 0;
      for (i in 1...3) {
        if (high[i] - low[i] > high[axis] - low[axis]) axis = i;
      }
      indices.sort((a, b) -> centre(a, axis) < centre(b, axis) ? -1 : centre(a, axis) > centre(b, axis) ? 1 : 0);
      var middle = (indices.length / 2).toInt();
      node.left = build(indices.slice(0, middle));
      node.right = build(indices.slice(middle));
    }
    return id;
  }

  function boundsDistance(node:DistanceNode, p:Array<Float>):Float {
    var total = 0.0;
    for (axis in 0...3) {
      var d = p[axis] < node.low[axis] ? node.low[axis] - p[axis] : p[axis] > node.high[axis]
        ? p[axis] - node.high[axis] : 0;
      total += d * d;
    }
    return total;
  }

  static function edgeDistance(p:Array<Float>, ax:Float, ay:Float, az:Float, bx:Float, by:Float, bz:Float):Float {
    var x = bx - ax, y = by - ay, z = bz - az, len = x * x + y * y + z * z;
    var t = len > 1e-30 ? Math.max(0, Math.min(1, ((p[0] - ax) * x + (p[1] - ay) * y + (p[2] - az) * z) / len)) : 0;
    var dx = p[0] - ax - t * x, dy = p[1] - ay - t * y, dz = p[2] - az - t * z;
    return dx * dx + dy * dy + dz * dz;
  }

  static function triangleDistance(p:Array<Float>, t:Array<Float>):Float {
    var ax = t[0], ay = t[1], az = t[2], bx = t[3], by = t[4], bz = t[5], cx = t[6], cy = t[7], cz = t[8];
    var result = Math.min(edgeDistance(p, ax, ay, az, bx, by, bz),
      Math.min(edgeDistance(p, bx, by, bz, cx, cy, cz), edgeDistance(p, cx, cy, cz, ax, ay, az)));
    var ux = bx - ax, uy = by - ay, uz = bz - az, vx = cx - ax, vy = cy - ay, vz = cz - az;
    var wx = p[0] - ax, wy = p[1] - ay, wz = p[2] - az;
    var uu = ux * ux + uy * uy + uz * uz, uv = ux * vx + uy * vy + uz * vz, vv = vx * vx + vy * vy + vz * vz;
    var wu = wx * ux + wy * uy + wz * uz, wv = wx * vx + wy * vy + wz * vz, den = uu * vv - uv * uv;
    if (den > 1e-30) {
      var b = (vv * wu - uv * wv) / den, c = (uu * wv - uv * wu) / den;
      if (b >= 0 && c >= 0 && b + c <= 1) {
        var dx = wx - b * ux - c * vx, dy = wy - b * uy - c * vy, dz = wz - b * uz - c * vz;
        result = Math.min(result, dx * dx + dy * dy + dz * dz);
      }
    }
    return result;
  }

  function visit(id:Int, p:Array<Float>):Void {
    var node = nodes[id];
    if (boundsDistance(node, p) >= best) return;
    if (node.left < 0) {
      for (i in node.triangles) best = Math.min(best, triangleDistance(p, triangles[i]));
      return;
    }
    var a = node.left, b = node.right;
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
    var index = new GougeSurfaceIndex([-1.0, -1.0, 0.0, 1.0, -1.0, 0.0, 1.0, 1.0, 0.0, -1.0, 1.0, 0.0],
      [0, 1, 2, 0, 2, 3]);
    for (depth in [0.000009, 0.000011]) {
      if (Math.abs(index.distance([0.0, 0.0, -depth]) - depth) > 1e-14)
        throw "Independent plane-distance control failed";
    }
    if (Math.abs(index.distance([1.01, 1.01, 0.0]) - Math.sqrt(2) * 0.01) > 1e-14)
      throw "Triangle-edge control failed";
    var a = Math.sqrt(0.5);
    var oblique = new GougeSurfaceIndex([-a, a, -1.0, a, -a, -1.0, a, -a, 1.0, -a, a, 1.0], [0, 1, 2, 0, 2, 3]);
    for (depth in [0.000009, 0.000011]) {
      if (Math.abs(oblique.distance([a * depth, a * depth, 0.0]) - depth) > 1e-14)
        throw "Rotated-plane distance control failed";
    }
    var tiledPositions:Array<Float> = [], tiledIndices:Array<Int> = [];
    for (i in 0...40) {
      var x = 3.0 * i, base = (tiledPositions.length / 3).toInt();
      for (v in [x - 1.0, -1.0, 0.0, x + 1.0, -1.0, 0.0, x + 1.0, 1.0, 0.0, x - 1.0, 1.0, 0.0])
        tiledPositions.push(v);
      for (v in [0, 1, 2, 0, 2, 3]) tiledIndices.push(base + v);
    }
    var tiled = new GougeSurfaceIndex(tiledPositions, tiledIndices);
    if (Math.abs(tiled.distance([51.1, 0.2, -0.000009]) - 0.000009) > 1e-14) throw "Multi-node BVH control failed";
    // Exercise the full stock-boundary query, including source filtering and units.
    var lattice = stockkit.StockLattice.covering(-0.005, -0.005, -0.01, 0.005, 0.005, 0.001, 0.001);
    var tool = toolpathkit.tool.Tool.shaped(1, 0.0, toolpathkit.tool.CutterProfile.flat(0.002, 0.02));
    var top = [-1.0, -1.0, 0.0, 1.0, -1.0, 0.0, 1.0, 1.0, 0.0, -1.0, 1.0, 0.0];
    for (depth in [0.000009, 0.000011]) {
      var raw = Stock.box(lattice, -0.005, -0.005, -0.01, 0.005, 0.005, 0.001);
      var goal = Stock.box(lattice, -0.005, -0.005, -0.01, 0.005, 0.005, 0.0);
      raw.cut([
        new stockkit.CutMove(tool,
          stockkit.CutMotion.Path(toolpathkit.geometry.PathGeometry.Line(new spatialkit.Vec3(-0.003, 0.0,
          -depth),
          new spatialkit.Vec3(0.003, 0.0, -depth))),
          toolpathkit.path.MoveKind.Cut,
          0,
          toolpathkit.path.Provenance.cam(0))
      ]);
      var measured = measure(raw, goal, top, [0, 1, 2, 0, 2, 3]);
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
    var index = new GougeSurfaceIndex(positions, indices);
    var worst = 0.0, count = 0, overLimit = 0, witness:Null<GougeWitness> = null;
    for (axis in [StockAxis.X, StockAxis.Y, StockAxis.Z]) {
      var grid = stock.lattice.grid(axis);
      var own = stock.rays(0, 0, grid.countU, grid.countV, axis),
        goal = target.rays(0, 0, grid.countU, grid.countV, axis);
      for (ray in 0...own.length) {
        for (span in own[ray]) {
          for (end in 0...2) {
            var source = end == 0 ? span.loSource : span.hiSource;
            if (source < 0) continue;
            var t = end == 0 ? span.lo : span.hi, inside = false;
            for (g in goal[ray]) {
              if (t > g.lo && t < g.hi) {
                inside = true;
                break;
              }
            }
            if (!inside) continue;
            var u = grid.u(ray % grid.countU), v = grid.v((ray / grid.countU).toInt());
            var point = switch axis {
              case X: [t, u, v];
              case Y: [u, t, v];
              case Z: [u, v, t];
            };
            var distance = index.distance(point);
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
