package cadkit.sketch;

/**
  Conic arcs by rho: a rational quadratic Bezier from S to E whose control point is the apex P, where the tangents at S and E
  meet. The weight of P is w = rho / (1 - rho), so rho = 1/2 is a parabola, less is an ellipse (a circular arc for the right value) and more a hyperbola.
  C(u) = ((1-u)^2 S + 2 w u (1-u) P + u^2 E) / ((1-u)^2 + 2 w u (1-u) + u^2). Rho is also where the curve crosses the segment from the middle of the chord to the
  apex, as a fraction of that segment, which is how the tool reads it from a clicked point. The native handle evaluates the same curve.
 */
class SketchConic {
  /** rho is kept inside this much of 0 and 1 where it is turned into a weight, so the curve stays a curve while the solver moves it. */
  static inline final LIMIT:Float = 1e-6;

  public static function weight(rho:Float):Float {
    final r = Math.min(1 - LIMIT, Math.max(LIMIT, rho));
    return r / (1 - r);
  }

  /** d(weight)/d(rho). */
  public static function weightSlope(rho:Float):Float {
    final r = Math.min(1 - LIMIT, Math.max(LIMIT, rho));
    return 1 / ((1 - r) * (1 - r));
  }

  /** The three Bernstein terms and the denominator at u: [B0, w B1, B2, D]. */
  static function terms(u:Float, w:Float):Array<Float> {
    final b0 = (1 - u) * (1 - u);
    final b1 = 2 * u * (1 - u) * w;
    final b2 = u * u;
    return [b0, b1, b2, b0 + b1 + b2];
  }

  /** The point of the curve at u, for S = (sx, sy), apex (px, py), E = (ex, ey) and weight w. */
  public static function point(sx:Float, sy:Float, px:Float, py:Float, ex:Float, ey:Float, w:Float,
      u:Float):Array<Float> {
    final t = terms(u, w);
    return [(t[0] * sx + t[1] * px + t[2] * ex) / t[3], (t[0] * sy + t[1] * py + t[2] * ey) / t[3]];
  }

  /** The derivative with respect to u: (N' D - N D') / D^2. */
  public static function tangent(sx:Float, sy:Float, px:Float, py:Float, ex:Float, ey:Float, w:Float,
      u:Float):Array<Float> {
    final t = terms(u, w);
    final d0 = -2 * (1 - u);
    final d1 = 2 * w * (1 - 2 * u);
    final d2 = 2 * u;
    final dd = d0 + d1 + d2;
    final nx = t[0] * sx + t[1] * px + t[2] * ex;
    final ny = t[0] * sy + t[1] * py + t[2] * ey;
    final dnx = d0 * sx + d1 * px + d2 * ex;
    final dny = d0 * sy + d1 * py + d2 * ey;
    return [(dnx * t[3] - nx * dd) / (t[3] * t[3]), (dny * t[3] - ny * dd) / (t[3] * t[3])];
  }

  /** The parameter of the point of the curve nearest (qx, qy): the best of a sampling, refined by golden-section search; `hint` is tried too. */
  public static function nearest(sx:Float, sy:Float, px:Float, py:Float, ex:Float, ey:Float, w:Float, qx:Float,
      qy:Float, hint:Float = -1):Float {
    final samples = 48;
    var best = 0.0;
    var bestDistance = Math.POSITIVE_INFINITY;
    final gap = function(u:Float):Float {
      final at = point(sx, sy, px, py, ex, ey, w, u);
      return (at[0] - qx) * (at[0] - qx) + (at[1] - qy) * (at[1] - qy);
    };
    for (i in 0...samples + 1) {
      final distance = gap(i / samples);
      if (distance < bestDistance) {
        bestDistance = distance;
        best = i / samples;
      }
    }
    if (hint >= 0 && hint <= 1 && gap(hint) < bestDistance)
      best = hint;
    var low = Math.max(0.0, best - 1.0 / samples);
    var high = Math.min(1.0, best + 1.0 / samples);
    final slope = function(u:Float):Float {
      final at = point(sx, sy, px, py, ex, ey, w, u);
      final d = tangent(sx, sy, px, py, ex, ey, w, u);
      return (at[0] - qx) * d[0] + (at[1] - qy) * d[1];
    };
    if (slope(low) < 0 && slope(high) > 0) {
      for (_ in 0...60) {
        final mid = (low + high) / 2;
        if (slope(mid) < 0)
          low = mid;
        else
          high = mid;
      }
      final refined = (low + high) / 2;
      return gap(refined) <= gap(best) ? refined : best;
    }
    return best;
  }

  /**
    How far the curve is from a point, as `SketchSpline.foot` does for splines: the signed distance (Q - C(u*)) . n at the nearest point, with its gradient
    over [Q.x, Q.y, S.x, S.y, P.x, P.y, E.x, E.y, rho]. The foot is optimal, so the gradient is n for Q and -n . dC/dparameter for the others.
   */
  public static function foot(sx:Float, sy:Float, px:Float, py:Float, ex:Float, ey:Float, rho:Float, qx:Float, qy:Float,
      hint:Float = -1):ConicFoot {
    final w = weight(rho);
    final u = nearest(sx, sy, px, py, ex, ey, w, qx, qy, hint);
    final at = point(sx, sy, px, py, ex, ey, w, u);
    final d = tangent(sx, sy, px, py, ex, ey, w, u);
    final speed = Math.sqrt(d[0] * d[0] + d[1] * d[1]);
    final gapX = qx - at[0];
    final gapY = qy - at[1];
    final away = Math.sqrt(gapX * gapX + gapY * gapY);
    // The sign by the normal there; the distance is the true one (see `SketchSpline.foot`), also right when the nearest point is an end.
    var nx = speed > 1e-14 ? -d[1] / speed : 0.0;
    var ny = speed > 1e-14 ? d[0] / speed : 0.0;
    final side = gapX * nx + gapY * ny < 0 ? -1.0 : 1.0;
    var signed = gapX * nx + gapY * ny;
    if (away > 1e-14) {
      nx = side * gapX / away;
      ny = side * gapY / away;
      signed = side * away;
    }
    final t = terms(u, w);
    // dC/dS = B0 / D, dC/dP = w B1' / D (already in terms), dC/dE = B2 / D, dC/dw = 2 u (1-u) (P - C) / D.
    final wS = t[0] / t[3];
    final wP = t[1] / t[3];
    final wE = t[2] / t[3];
    final dw = 2 * u * (1 - u) / t[3] * weightSlope(rho);
    final g = [
      nx,
      ny,
      -wS * nx,
      -wS * ny,
      -wP * nx,
      -wP * ny,
      -wE * nx,
      -wE * ny,
      -dw * ((px - at[0]) * nx + (py - at[1]) * ny)
    ];
    return ConicFoot(signed, u, g);
  }

  /** The parameter where the curve touches the line through A and B (a stationary point of its distance from the line), with the point and its distance. */
  public static function contact(sx:Float, sy:Float, px:Float, py:Float, ex:Float, ey:Float, rho:Float, ax:Float,
      ay:Float, bx:Float, by:Float):ConicContact {
    final w = weight(rho);
    final tx = bx - ax;
    final ty = by - ay;
    final length = Math.sqrt(tx * tx + ty * ty);
    final ux = tx / length;
    final uy = ty / length;
    final distance = function(u:Float):Float {
      final at = point(sx, sy, px, py, ex, ey, w, u);
      return (at[0] - ax) * uy - (at[1] - ay) * ux;
    };
    final slope = function(u:Float):Float {
      final d = tangent(sx, sy, px, py, ex, ey, w, u);
      return d[0] * uy - d[1] * ux;
    };
    final samples = 64;
    var best = 0.0;
    var bestMiss = Math.POSITIVE_INFINITY;
    var previous = slope(0);
    for (i in 0...samples + 1) {
      final u = i / samples;
      final current = slope(u);
      if (i > 0 && ((previous < 0 && current >= 0) || (previous > 0 && current <= 0))) {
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
        final miss = Math.abs(distance(root));
        if (miss < bestMiss) {
          bestMiss = miss;
          best = root;
        }
      }
      previous = current;
    }
    if (bestMiss == Math.POSITIVE_INFINITY) {
      for (i in 0...samples + 1) {
        final miss = Math.abs(distance(i / samples));
        if (miss < bestMiss) {
          bestMiss = miss;
          best = i / samples;
        }
      }
    }
    final t = terms(best, w);
    final at = point(sx, sy, px, py, ex, ey, w, best);
    return ConicContact(best, at[0], at[1], t[0] / t[3], t[1] / t[3], t[2] / t[3], 2 * best * (1 - best) / t[3]);
  }
}
