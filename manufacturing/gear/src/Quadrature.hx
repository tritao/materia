package materia.gear;

import std.collections.ReadonlyArray;

/** Fixed-order Gauss-Legendre quadrature; nodes are found by Newton iteration on P_n. */
class Quadrature {
  static final ORDER = 16;
  /** Published in one write once complete, so a thread sees the whole rule or none of it. */
  @:processWide("a constant rule, published whole and never changed")
  static var rule:Null<QuadratureRule>;

  static function gaussLegendre():QuadratureRule {
    final known = rule;
    if (known != null) return known;
    final n = ORDER;
    final xs:Array<Float> = [];
    final ws:Array<Float> = [];
    for (i in 0...n) {
      var x = Math.cos(Math.PI * (i + 0.75) / (n + 0.5));
      var dp = 1.0;
      for (_ in 0...100) {
        var p0 = 1.0;
        var p1 = x;
        for (k in 2...n + 1) {
          final p2 = ((2 * k - 1) * x * p1 - (k - 1) * p0) / k;
          p0 = p1;
          p1 = p2;
        }
        dp = n * (x * p1 - p0) / (x * x - 1);
        final dx = p1 / dp;
        x -= dx;
        if (Math.abs(dx) < 1e-16) break;
      }
      xs.push(x);
      ws.push(2 / ((1 - x * x) * dp * dp));
    }
    final built = QuadratureRule(xs, ws);
    rule = built;
    return built;
  }

  /** Integral of f over [a, b] on one panel (exact for polynomials up to degree 31). */
  public static function panel(f:(Float) -> Float, a:Float, b:Float):Float {
    final rule = gaussLegendre();
    final nodes = rule.nodes;
    final weights = rule.weights;
    final mid = (a + b) / 2;
    final half = (b - a) / 2;
    var sum = 0.0;
    for (i in 0...ORDER) sum += weights[i] * f(mid + half * nodes[i]);
    return sum * half;
  }

  /** Integral over [a, b], split at the given interior breakpoints and at panels no longer than `maxPanel`. */
  public static function integrate(f:(Float) -> Float, a:Float, b:Float, breaks:ReadonlyArray<Float>,
      maxPanel:Float):Float {
    if (b == a) return 0;
    if (b < a) return -integrate(f, b, a, breaks, maxPanel);
    final cuts = [a];
    for (x in breaks) {
      if (x > a && x < b) cuts.push(x);
    }
    cuts.sort((p, q) -> std.Comparison.compare(p, q));
    cuts.push(b);
    var sum = 0.0;
    for (i in 0...cuts.length - 1) {
      final lo = cuts[i];
      final hi = cuts[i + 1];
      final pieces = Math.max(1, Math.ceil((hi - lo) / maxPanel)).toInt();
      for (k in 0...pieces) sum += panel(f, lo + (hi - lo) * k / pieces, lo + (hi - lo) * (k + 1) / pieces);
    }
    return sum;
  }
}

/** Gauss-Legendre nodes on [-1, 1] and their weights. */
private class QuadratureRule {

  public function new(public final nodes:ReadonlyArray<Float>, public final weights:ReadonlyArray<Float>) {}
}
