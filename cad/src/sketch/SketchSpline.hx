package materia.cad.sketch;

/**
  Clamped uniform B-splines on the unit interval, as the solver needs them: the knots, the basis functions and
  their first derivatives, points and tangents of the curve, and the nearest point of the curve to a point. Control points are
  coordinate arrays `xs`, `ys`; the curve starts at the first and ends at the last. The native handle evaluates the same curves
  (OCCT's `Geom2d_BSplineCurve`); `SketchSplineSmoke` checks the two against each other.
 */
class SketchSpline {
  /** `n` control points of degree `p`: p + 1 zeros, the interior knots evenly spaced, p + 1 ones. */
  public static function knots(n:Int, p:Int):Array<Float> {
    final result:Array<Float> = [];
    final interior = n - p - 1;
    for (_ in 0...p + 1)
      result.push(0.0);
    for (i in 1...interior + 1)
      result.push(i / (interior + 1));
    for (_ in 0...p + 1)
      result.push(1.0);
    return result;
  }

  /** The knot span holding `u` (the last one for u = 1): the index k with knots[k] <= u < knots[k + 1]. */
  public static function span(u:Float, n:Int, p:Int, knotList:Array<Float>):Int {
    if (u >= knotList[n])
      return n - 1;
    if (u <= knotList[p])
      return p;
    var low = p;
    var high = n;
    var mid = (low + high) >> 1;
    while (u < knotList[mid] || u >= knotList[mid + 1]) {
      if (u < knotList[mid])
        high = mid;
      else
        low = mid;
      mid = (low + high) >> 1;
    }
    return mid;
  }

  /** The p + 1 basis functions that are not zero on span `k`, for control points k - p .. k, at u (Cox-de Boor). */
  public static function basis(u:Float, k:Int, p:Int, knotList:Array<Float>):Array<Float> {
    final result = [for (_ in 0...p + 1) 0.0];
    final left = [for (_ in 0...p + 1) 0.0];
    final right = [for (_ in 0...p + 1) 0.0];
    result[0] = 1;
    for (j in 1...p + 1) {
      left[j] = u - knotList[k + 1 - j];
      right[j] = knotList[k + j] - u;
      var saved = 0.0;
      for (r in 0...j) {
        final denominator = right[r + 1] + left[j - r];
        final temp = denominator == 0 ? 0.0 : result[r] / denominator;
        result[r] = saved + right[r + 1] * temp;
        saved = left[j - r] * temp;
      }
      result[j] = saved;
    }
    return result;
  }

  /** The first derivatives of the same p + 1 basis functions at u. */
  public static function basisDerivative(u:Float, k:Int, p:Int, knotList:Array<Float>):Array<Float> {
    final result = [for (_ in 0...p + 1) 0.0];
    if (p < 1)
      return result;
    // N'_{i,p} = p (N_{i,p-1} / (U_{i+p} - U_i) - N_{i+1,p-1} / (U_{i+p+1} - U_{i+1})), the lower degree functions living on i = k-p+1 .. k.
    final lower = basis(u, k, p - 1, knotList);
    for (j in 0...p + 1) {
      final i = k - p + j;
      var a = 0.0;
      var b = 0.0;
      if (j >= 1) {
        final denominator = knotList[i + p] - knotList[i];
        a = denominator == 0 ? 0.0 : lower[j - 1] / denominator;
      }
      if (j <= p - 1) {
        final denominator = knotList[i + p + 1] - knotList[i + 1];
        b = denominator == 0 ? 0.0 : lower[j] / denominator;
      }
      result[j] = p * (a - b);
    }
    return result;
  }

  /** The second derivatives of the same p + 1 basis functions at u. */
  public static function basisSecondDerivative(u:Float, k:Int, p:Int, knotList:Array<Float>):Array<Float> {
    final result = [for (_ in 0...p + 1) 0.0];
    if (p < 2)
      return result;
    // Differentiating N'_{i,p} = p (N_{i,p-1} / (U_{i+p} - U_i) - N_{i+1,p-1} / (U_{i+p+1} - U_{i+1})) once more, the lower degree functions on i = k-p+1 .. k.
    final lower = basisDerivative(u, k, p - 1, knotList);
    for (j in 0...p + 1) {
      final i = k - p + j;
      var a = 0.0;
      var b = 0.0;
      if (j >= 1) {
        final denominator = knotList[i + p] - knotList[i];
        a = denominator == 0 ? 0.0 : lower[j - 1] / denominator;
      }
      if (j <= p - 1) {
        final denominator = knotList[i + p + 1] - knotList[i + 1];
        b = denominator == 0 ? 0.0 : lower[j] / denominator;
      }
      result[j] = p * (a - b);
    }
    return result;
  }

  /**
    How the first and second derivatives of a curve of `n` control points and degree `p` at its start (or end) depend on the control points: the
    coefficients of control points `first` .. `first + p`, so that C' = sum c1[j] Q[first + j] and C'' = sum c2[j] Q[first + j]. Constants for the curve's shape,
    which is what makes the end tangent and curvature easy to constrain.
   */
  public static function endCoefficients(n:Int, p:Int, atEnd:Bool):SplineEnd {
    final knotList = knots(n, p);
    final u = atEnd ? 1.0 : 0.0;
    final k = span(u, n, p, knotList);
    return SplineEnd(k - p, basisDerivative(u, k, p, knotList), basisSecondDerivative(u, k, p, knotList));
  }

  /** The point of the curve at u. */
  public static function point(xs:Array<Float>, ys:Array<Float>, p:Int, u:Float):Array<Float> {
    final n = xs.length;
    final knotList = knots(n, p);
    final k = span(u, n, p, knotList);
    final values = basis(u, k, p, knotList);
    var x = 0.0;
    var y = 0.0;
    for (j in 0...p + 1) {
      x += values[j] * xs[k - p + j];
      y += values[j] * ys[k - p + j];
    }
    return [x, y];
  }

  /** The derivative of the curve with respect to u. */
  public static function tangent(xs:Array<Float>, ys:Array<Float>, p:Int, u:Float):Array<Float> {
    final n = xs.length;
    final knotList = knots(n, p);
    final k = span(u, n, p, knotList);
    final values = basisDerivative(u, k, p, knotList);
    var x = 0.0;
    var y = 0.0;
    for (j in 0...p + 1) {
      x += values[j] * xs[k - p + j];
      y += values[j] * ys[k - p + j];
    }
    return [x, y];
  }

  /**
    The parameter of the point of the curve nearest (px, py): the best of a coarse sampling, refined by golden-section search around it.
    `hint` (when not negative) is tried too, so a point that sits on the curve keeps its place on it between solves.
   */
  public static function nearest(xs:Array<Float>, ys:Array<Float>, p:Int, px:Float, py:Float, hint:Float = -1):Float {
    final n = xs.length;
    final samples = Math.max(16, 8 * n).toInt();
    var best = 0.0;
    var bestDistance = Math.POSITIVE_INFINITY;
    final consider = function(u:Float):Void {
      final at = point(xs, ys, p, u);
      final distance = (at[0] - px) * (at[0] - px) + (at[1] - py) * (at[1] - py);
      if (distance < bestDistance) {
        bestDistance = distance;
        best = u;
      }
    };
    for (i in 0...samples + 1)
      consider(i / samples);
    if (hint >= 0 && hint <= 1)
      consider(hint);
    var low = Math.max(0.0, best - 1.0 / samples);
    var high = Math.min(1.0, best + 1.0 / samples);
    // The nearest point is where (S - P) . S' = 0; bisecting that is far better conditioned than comparing distances, which go flat at the minimum.
    final slope = function(u:Float):Float {
      final at = point(xs, ys, p, u);
      final d = tangent(xs, ys, p, u);
      return (at[0] - px) * d[0] + (at[1] - py) * d[1];
    };
    final lowSlope = slope(low);
    final highSlope = slope(high);
    if (lowSlope < 0 && highSlope > 0) {
      for (_ in 0...60) {
        final mid = (low + high) / 2;
        if (slope(mid) < 0)
          low = mid;
        else
          high = mid;
      }
      final refined = (low + high) / 2;
      return squaredDistance(xs, ys, p, refined, px, py) <= bestDistance ? refined : best;
    }
    // No interior minimum in the bracket (an end of the curve, or several): the best sample.
    return best;
  }

  private static function squaredDistance(xs:Array<Float>, ys:Array<Float>, p:Int, u:Float, px:Float, py:Float):Float {
    final at = point(xs, ys, p, u);
    return (at[0] - px) * (at[0] - px) + (at[1] - py) * (at[1] - py);
  }

  /**
    Where the curve is nearest (px, py), as the constraint "point on the spline" needs it: the signed distance r = (P - S(u*)) . n, with n the unit normal
    of the curve at the nearest point u* (the tangent turned a quarter turn counterclockwise), and the basis weights of the control points that
    matter there. Because the foot is the nearest point, r changes with the control points only through them (not through u*): the gradient of r
    is n for P and -N_i(u*) n for control point i.
   */
  public static function foot(xs:Array<Float>, ys:Array<Float>, p:Int, px:Float, py:Float, hint:Float = -1):SplineFoot {
    final n = xs.length;
    final knotList = knots(n, p);
    final u = nearest(xs, ys, p, px, py, hint);
    final k = span(u, n, p, knotList);
    final weights = basis(u, k, p, knotList);
    final slopes = basisDerivative(u, k, p, knotList);
    var sx = 0.0;
    var sy = 0.0;
    var tx = 0.0;
    var ty = 0.0;
    for (j in 0...p + 1) {
      sx += weights[j] * xs[k - p + j];
      sy += weights[j] * ys[k - p + j];
      tx += slopes[j] * xs[k - p + j];
      ty += slopes[j] * ys[k - p + j];
    }
    final length = Math.sqrt(tx * tx + ty * ty);
    final dx = px - sx;
    final dy = py - sy;
    final away = Math.sqrt(dx * dx + dy * dy);
    // The sign says which side of the curve the point is on, by the normal there; the distance is the true one, which is also correct when the nearest
    // point is an end of the curve (where the point is beyond it and the normal alone would not give a smooth distance).
    var nx = length > 1e-14 ? -ty / length : 0.0;
    var ny = length > 1e-14 ? tx / length : 0.0;
    final side = dx * nx + dy * ny < 0 ? -1.0 : 1.0;
    var ex = nx;
    var ey = ny;
    var signed = (px - sx) * nx + (py - sy) * ny;
    if (away > 1e-14) {
      ex = side * dx / away;
      ey = side * dy / away;
      signed = side * away;
    }
    nx = ex;
    ny = ey;
    return SplineFoot(signed, u, nx, ny, k - p, weights);
  }

  /**
    The parameter where the curve touches the line through (ax, ay) and (bx, by): a stationary point of the curve's signed distance from the line
    (where its tangent is parallel to the line), the one nearest the line. With no such point, the nearest approach.
   */
  public static function contact(xs:Array<Float>, ys:Array<Float>, p:Int, ax:Float, ay:Float, bx:Float,
      by:Float):SplineContact {
    final n = xs.length;
    final knotList = knots(n, p);
    final tx = bx - ax;
    final ty = by - ay;
    final length = Math.sqrt(tx * tx + ty * ty);
    final ux = tx / length;
    final uy = ty / length;
    final distance = function(u:Float):Float {
      final at = point(xs, ys, p, u);
      return (at[0] - ax) * uy - (at[1] - ay) * ux;
    };
    final slope = function(u:Float):Float {
      final d = tangent(xs, ys, p, u);
      return d[0] * uy - d[1] * ux;
    };
    final samples = Math.max(32, 16 * n).toInt();
    var best = 0.0;
    var bestMiss = Math.POSITIVE_INFINITY;
    var previous = slope(0);
    for (i in 0...samples + 1) {
      final u = i / samples;
      final current = slope(u);
      if (i > 0 && ((previous < 0 && current >= 0) || (previous > 0 && current <= 0))) {
        // A stationary point of the distance between these samples: bisect to it.
        var low = (i - 1) / samples;
        var high = u;
        var lowSlope = previous;
        for (_ in 0...50) {
          final mid = (low + high) / 2;
          final midSlope = slope(mid);
          if ((lowSlope < 0) == (midSlope < 0) && midSlope != 0) {
            low = mid;
            lowSlope = midSlope;
          } else {
            high = mid;
          }
        }
        final root = (low + high) / 2;
        final rootMiss = Math.abs(distance(root));
        if (rootMiss < bestMiss) {
          bestMiss = rootMiss;
          best = root;
        }
      }
      previous = current;
    }
    if (bestMiss == Math.POSITIVE_INFINITY) {
      // The curve never runs parallel to the line: its nearest approach is at a sample (or an end).
      for (i in 0...samples + 1) {
        final miss = Math.abs(distance(i / samples));
        if (miss < bestMiss) {
          bestMiss = miss;
          best = i / samples;
        }
      }
    }
    final k = span(best, n, p, knotList);
    final weights = basis(best, k, p, knotList);
    final at = point(xs, ys, p, best);
    return SplineContact(best, k - p, weights, at[0], at[1]);
  }

  /**
    Control points of the clamped uniform B-spline of `degree` that passes through the points (fx, fy) at chord-length parameters, as [xs, ys]; null when
    the points do not determine one (fewer than degree + 1, or coincident ones). There are as many control points as points.
   */
  public static function interpolate(fx:Array<Float>, fy:Array<Float>, degree:Int):Null<Array<Array<Float>>> {
    final n = fx.length;
    if (n < degree + 1)
      return null;
    final parameters = [0.0];
    var total = 0.0;
    for (i in 1...n) {
      total += Math.sqrt((fx[i] - fx[i - 1]) * (fx[i] - fx[i - 1]) + (fy[i] - fy[i - 1]) * (fy[i] - fy[i - 1]));
      parameters.push(total);
    }
    if (total <= 1e-12)
      return null;
    for (i in 0...n)
      parameters[i] /= total;
    final knotList = knots(n, degree);
    // The system N c = f, one row per point.
    final matrix:Array<Array<Float>> = [];
    for (i in 0...n) {
      final row = [for (_ in 0...n) 0.0];
      final k = span(parameters[i], n, degree, knotList);
      final values = basis(parameters[i], k, degree, knotList);
      for (j in 0...degree + 1)
        row[k - degree + j] = values[j];
      row.push(fx[i]);
      row.push(fy[i]);
      matrix.push(row);
    }
    // Gaussian elimination with partial pivoting, both right-hand sides at once.
    for (column in 0...n) {
      var pivot = column;
      for (row in column + 1...n) {
        if (Math.abs(matrix[row][column]) > Math.abs(matrix[pivot][column]))
          pivot = row;
      }
      if (Math.abs(matrix[pivot][column]) < 1e-12)
        return null;
      final swap = matrix[column];
      matrix[column] = matrix[pivot];
      matrix[pivot] = swap;
      for (row in column + 1...n) {
        final factor = matrix[row][column] / matrix[column][column];
        if (factor == 0)
          continue;
        for (k in column...n + 2)
          matrix[row][k] -= factor * matrix[column][k];
      }
    }
    final xs = [for (_ in 0...n) 0.0];
    final ys = [for (_ in 0...n) 0.0];
    var row = n - 1;
    while (row >= 0) {
      var sumX = matrix[row][n];
      var sumY = matrix[row][n + 1];
      for (k in row + 1...n) {
        sumX -= matrix[row][k] * xs[k];
        sumY -= matrix[row][k] * ys[k];
      }
      xs[row] = sumX / matrix[row][row];
      ys[row] = sumY / matrix[row][row];
      row--;
    }
    return [xs, ys];
  }

  /** The signed curvature of the curve at u (positive when it turns counterclockwise), or 0 where it stalls. */
  public static function curvature(xs:Array<Float>, ys:Array<Float>, p:Int, u:Float):Float {
    final n = xs.length;
    final knotList = knots(n, p);
    final k = span(u, n, p, knotList);
    final d1 = basisDerivative(u, k, p, knotList);
    final d2 = basisSecondDerivative(u, k, p, knotList);
    var x1 = 0.0;
    var y1 = 0.0;
    var x2 = 0.0;
    var y2 = 0.0;
    for (j in 0...p + 1) {
      x1 += d1[j] * xs[k - p + j];
      y1 += d1[j] * ys[k - p + j];
      x2 += d2[j] * xs[k - p + j];
      y2 += d2[j] * ys[k - p + j];
    }
    final speed = Math.sqrt(x1 * x1 + y1 * y1);
    return speed < 1e-14 ? 0.0 : (x1 * y2 - y1 * x2) / (speed * speed * speed);
  }
}
