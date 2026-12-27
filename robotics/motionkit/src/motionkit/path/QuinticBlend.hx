package motionkit.path;

import MotionKitNative;
import TrajectoryCore;
import std.collections.ReadonlyArray;

/** Planar quintic Hermite blend, parameterized numerically by arc length. */
class QuinticBlend implements PathPrimitive {
  /** The arc-length table is piecewise affine, so each table cell is an exact quintic in distance. */
  public function positionErrorBound(actual:Array<Array<Float>>, from:Float, to:Float):Float {
    if (actual == null || actual.length != 3) throw "Position proof needs three Cartesian control rows";
    var flatActual:Array<Float> = [];
    for (row in actual) {
      if (row == null || row.length != 6) throw "Position proof needs six Bernstein ordinates per axis";
      for (value in row) flatActual.push(value);
    }
    var reference = [for (axis in 0...3) for (point in controls) axis == 0 ? point.x : axis == 1 ? point.y : point.z];
    var proof = MotionKitNative.mk_quintic_path_deviation(flatActual, reference, distances, from, to);
    if (proof.status != TrajectoryCoreConstants.MK_OK) throw 'Quintic position proof failed: ${proof.status}';
    return proof.out_bound;
  }
  public function kind():PathPrimitiveKind return PathPrimitiveKind.Blend;
  final controls:Array<PathPoint>;
  final derivativeControls:Array<PathPoint>;
  final secondDerivativeControls:Array<PathPoint>;
  final distances:Array<Float>;
  final blendLength:Float;
  final startTangent:Array<Float>;
  final endTangent:Array<Float>;
  final startCurvature:Float;
  final endCurvature:Float;
  static inline final SAMPLES = 128;

  public function new(before:PathPrimitive,
      beforeDistance:Float, after:PathPrimitive, afterDistance:Float, scale:Float) {
    var a = before.pointAt(beforeDistance);
    var b = after.pointAt(afterDistance);
    var ta = before.tangentAt(beforeDistance);
    var tb = after.tangentAt(afterDistance);
    var ka = before.curvatureAt(beforeDistance);
    var kb = after.curvatureAt(afterDistance);
    startTangent = ta.copy();
    endTangent = tb.copy();
    startCurvature = ka;
    endCurvature = kb;
    var d0 = new PathPoint(ta[0] * scale, ta[1] * scale, 0.0);
    var d1 = new PathPoint(tb[0] * scale, tb[1] * scale, 0.0);
    var dd0 = new PathPoint(-ta[1] * ka * scale * scale, ta[0] * ka * scale * scale, 0.0);
    var dd1 = new PathPoint(-tb[1] * kb * scale * scale, tb[0] * kb * scale * scale, 0.0);
    controls = [
      a,
      new PathPoint(a.x + d0.x / 5.0, a.y + d0.y / 5.0, a.z),
      new PathPoint(a.x + 2.0 * d0.x / 5.0 + dd0.x / 20.0, a.y + 2.0 * d0.y / 5.0 + dd0.y / 20.0, a.z),
      new PathPoint(b.x - 2.0 * d1.x / 5.0 + dd1.x / 20.0, b.y - 2.0 * d1.y / 5.0 + dd1.y / 20.0, b.z),
      new PathPoint(b.x - d1.x / 5.0, b.y - d1.y / 5.0, b.z),
      b
    ];
    // The immutable curve has immutable derivative polygons. Keep the same
    // differences and de Casteljau evaluation, without rebuilding them at
    // every path sample. Evaluation scratch remains local to each call.
    derivativeControls = [for (i in 0...5) new PathPoint(5.0 * (controls[i + 1].x - controls[i].x),
      5.0 * (controls[i + 1].y - controls[i].y),
      0.0)];
    secondDerivativeControls =
      [for (i in 0...4) new PathPoint(20.0 * (controls[i + 2].x - 2.0 * controls[i + 1].x + controls[i].x),
      20.0 * (controls[i + 2].y - 2.0 * controls[i + 1].y + controls[i].y),
      0.0)];
    distances = [0.0];
    var previous = a;
    var total = 0.0;
    for (i in 1...(SAMPLES + 1)) {
      var next = bezier(i / SAMPLES, controls);
      total += previous.distanceTo(next);
      distances.push(total);
      previous = next;
    }
    blendLength = total;
  }

  public function length():Float return blendLength;

  /** Exact Bezier parameter, used for continuous geometric bounds. */
  public function pointAtParameter(parameter:Float):PathPoint {
    if (!Math.isFinite(parameter)
      || parameter < 0.0 || parameter > 1.0) {
      throw "Quintic-blend parameter is outside [0,1]";
    }
    return bezier(parameter, controls);
  }

  /** Control hull of a restricted parameter interval, enclosing the whole curve. */
  public function controlHull(from:Float, to:Float):Array<PathPoint> {
    if (!Math.isFinite(from)
      || !Math.isFinite(to) || from < 0.0 || to > 1.0 || from >= to) {
      throw "Invalid quintic-blend hull interval";
    }
    var axes = [for (axis in 0...3) [for (point in controls) axis == 0 ? point.x : axis == 1 ? point.y : point.z]];
    var restricted = motionkit.math.QuinticPolynomial.slice(axes, from, to);
    return [for (i in 0...6) new PathPoint(restricted[0][i], restricted[1][i], restricted[2][i])];
  }

  /** The derivative is in the convex hull of these derivative controls. */
  public function parameterSpeedBound():Float {
    var maximum = 0.0;
    for (i in 0...5) maximum = Math.max(maximum, 5.0 * controls[i].distanceTo(controls[i + 1]));
    return maximum;
  }

  /** Positive chord projection of every derivative control proves no cusp. */
  public function isRegular():Bool {
    var dx = controls[5].x - controls[0].x, dy = controls[5].y - controls[0].y;
    if (dx * dx + dy * dy <= 0.0) return false;
    for (i in 0...5) {
      if ((controls[i + 1].x - controls[i].x) * dx + (controls[i + 1].y - controls[i].y) * dy
        <= 0.0) {
        return false;
      }
    }
    return true;
  }

  public function pointAt(distance:Float):PathPoint return bezier(parameter(distance), controls);

  public function tangentAt(distance:Float):ReadonlyArray<Float> {
    var t = parameter(distance);
    // Retain the Hermite endpoint jets instead of reconstructing them by
    // cancellation of translated Bezier controls at very small corners.
    if (distance == 0.0) return startTangent;
    if (distance == blendLength) return endTangent;
    var d = derivative(t);
    var magnitude = Math.sqrt(d.x * d.x + d.y * d.y);
    return magnitude <= 0.0 ? [0.0, 0.0, 0.0] : [d.x / magnitude, d.y / magnitude, 0.0];
  }

  public function curvatureAt(distance:Float):Float {
    var t = parameter(distance);
    if (distance == 0.0) return startCurvature;
    if (distance == blendLength) return endCurvature;
    var d = derivative(t);
    var dd = secondDerivative(t);
    var magnitudeSquared = d.x * d.x + d.y * d.y;
    return magnitudeSquared
      <= 1e-24 ? 0.0 : (d.x * dd.y - d.y * dd.x) / (magnitudeSquared * Math.sqrt(magnitudeSquared));
  }

  function parameter(distance:Float):Float {
    if (!Math.isFinite(distance)
      || distance < 0.0 || distance > blendLength) {
      throw "Quintic-blend distance is outside its length";
    }
    var low = 0, high = SAMPLES;
    while (high - low > 1) {
      var middle = (low + high) >> 1;
      if (distances[middle] < distance) low = middle;
      else high = middle;
    }
    var span = distances[high] - distances[low];
    return (low + (span <= 0.0 ? 0.0 : (distance - distances[low]) / span)) / SAMPLES;
  }

  function derivative(t:Float):PathPoint {
    return bezier(t, derivativeControls);
  }

  function secondDerivative(t:Float):PathPoint {
    return bezier(t, secondDerivativeControls);
  }

  static function bezier(t:Float, points:Array<PathPoint>):PathPoint {
    // Preserve de Casteljau's operation order without allocating a PathPoint
    // at each interior node. Scratch is local to this call, including on workers.
    var x = [for (point in points) point.x];
    var y = [for (point in points) point.y];
    var z = [for (point in points) point.z];
    for (remaining in 1...points.length) {
      for (i in 0...(points.length - remaining)) {
        var nextX = x[i] + (x[i + 1] - x[i]) * t;
        var nextY = y[i] + (y[i + 1] - y[i]) * t;
        var nextZ = z[i] + (z[i + 1] - z[i]) * t;
        // The former intermediate PathPoint constructors rejected nonfinite
        // arithmetic here, even if a later interpolation could mask it.
        if (!Math.isFinite(nextX)
          || !Math.isFinite(nextY) || !Math.isFinite(nextZ)) {
          throw "Path point coordinates must be finite";
        }
        x[i] = nextX;
        y[i] = nextY;
        z[i] = nextZ;
      }
    }
    return new PathPoint(x[0], y[0], z[0]);
  }
}
