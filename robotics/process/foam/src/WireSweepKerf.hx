package materia.process.foam;

import materia.toolpath.foam.HotWireMaterial;

struct WireKerfPiece {
  public final from:Float;
  public final to:Float;
  public final start:Float;
  public final end:Float;
  /** Conservative perpendicular sweep radius, metres. */
  public final radius:Float;
  public final minRadius:Float;
}

/** Kerf bounds for the bilinear surface between two observed straight wires.
    Endpoint displacements determine mean velocities; no authored feed enters.
    Temperature/cutting power is held at the caller's sampled value for this
    interval. This is a spatial bound, not a transient thermal/dwell model. */
class WireSweepKerf {
  final a:Array<Float>;
  final d:Array<Float>;
  final change:Array<Float>;
  final velocity:Array<Float>;
  final velocityChange:Array<Float>;
  final normal:Array<Float>;
  final elapsed:Float;
  final power:Float;
  final diameter:Float;

  public function new(before:Array<Float>,
      after:Array<Float>,
      seconds:Float,
      stationNormal:Array<Float>,
      final material:HotWireMaterial,
      powerPerLength:Float,
      wireDiameter:Float) {
    if (before.length != 6 || after.length != 6 || stationNormal.length != 3 || !Math.isFinite(seconds)
      || seconds <= 0 || !Math.isFinite(powerPerLength) || powerPerLength < 0 || !Math.isFinite(wireDiameter)
      || wireDiameter <= 0 || wireDiameter > material.maxKerf) {
      throw "Wire sweep kerf needs finite guide observations, elapsed time, power and covered diameter";
    }
    for (value in before.concat(after).concat(stationNormal)) {
      if (!Math.isFinite(value)) throw "Wire sweep kerf observations must be finite";
    }
    final length = norm(stationNormal);
    if (!(length > 0) || !Math.isFinite(length)) throw "Wire sweep kerf needs a nonzero station normal";
    a = before.copy();
    d = [for (i in 0...3) before[i + 3] - before[i]];
    change = [for (i in 0...3) after[i + 3] - after[i] - d[i]];
    velocity = [for (i in 0...3)(after[i] - before[i]) / seconds];
    velocityChange = [for (value in change) value / seconds];
    normal = [for (value in stationNormal) value / length];
    elapsed = seconds;
    power = powerPerLength;
    diameter = wireDiameter;
    for (value in d.concat(change).concat(velocity).concat(velocityChange)) {
      if (!Math.isFinite(value)) throw "Wire sweep kerf arithmetic overflow";
    }
  }

  /** All cells are resolved before returning. Excessive work refuses without
      giving a caller a partial set to cut. Radius overestimate is at most
      radiusTolerance; StockKit's slab approximation has its own tolerance. */
  public function pieces(radiusTolerance:Float, maxCells:Int = 4096, maxDepth:Int = 24,
      sMin:Float = 0, sMax:Float = 1):Array<WireKerfPiece> {
    if (!Math.isFinite(radiusTolerance) || radiusTolerance <= 0 || maxCells < 1 || maxDepth < 0 || maxDepth > 48
      || !Math.isFinite(sMin) || !Math.isFinite(sMax) || sMin < 0 || sMax > 1 || sMin >= sMax) {
      throw "Wire sweep kerf needs positive accuracy and finite subdivision budgets";
    }
    final result:Array<WireKerfPiece> = [];
    var cells = 0;
    function visit(s0:Float, s1:Float, t0:Float, t1:Float, depth:Int):Void {
      if (++cells > maxCells) throw "Wire sweep kerf exhausted its cell budget";
      final bound = range(s0, s1, t0, t1);
      if (bound.max - bound.min <= radiusTolerance) {
        result.push(WireKerfPiece(from: s0, to: s1, start: t0, end: t1, radius: bound.max, minRadius: bound.min));
        return;
      }
      if (depth >= maxDepth) throw "Wire sweep kerf exhausted its depth budget";
      // Split where it reduces uncertainty most across both halves. Using the
      // sum instead of max avoids starving axial splits when one half saturates
      // at maxKerf while the other still spans the transition. Pure translation
      // needs axial pieces only; do not multiply those by needless time cells.
      final sm = (s0 + s1) / 2;
      final tm = (t0 + t1) / 2;
      final sa = range(s0, sm, t0, t1);
      final sb = range(sm, s1, t0, t1);
      final ta = range(s0, s1, t0, tm);
      final tb = range(s0, s1, tm, t1);
      final sSum = (sa.max - sa.min) + (sb.max - sb.min);
      final tSum = (ta.max - ta.min) + (tb.max - tb.min);
      final width = bound.max - bound.min;
      final sGain = 2 * width - sSum;
      final tGain = 2 * width - tSum;
      // Neither helps yet where the wire turns about a point in the foam: the kerf goes from its largest at the pivot
      // to its smallest within a short stretch, and both halves still hold that stretch or none of it.
      final splitS = if (Math.max(sGain, tGain) < 0.05 * width) variesAlongWire(s0, s1, t0, t1)
        else if (sSum < tSum) true
        else if (tSum < sSum) false
        else variesAlongWire(s0, s1, t0, t1);
      if (splitS) {
        visit(s0, sm, t0, t1, depth + 1);
        visit(sm, s1, t0, t1, depth + 1);
      } else {
        visit(s0, s1, t0, tm, depth + 1);
        visit(s0, s1, tm, t1, depth + 1);
      }
    }
    visit(sMin, sMax, 0, 1, 0);
    return result;
  }

  /** Whether the cutting velocity changes more along this part of the wire than over this part of the time. */
  function variesAlongWire(s0:Float, s1:Float, t0:Float, t1:Float):Bool {
    var along = 0.0;
    var over = 0.0;
    for (t in [t0, t1])
      along = Math.max(along, norm(cross(velocityChange, [for (i in 0...3) d[i] + t * change[i]])));
    for (s in [s0, s1])
      over = Math.max(over, norm(cross([for (i in 0...3) velocity[i] + s * velocityChange[i]], change)));
    return along * (s1 - s0) >= over * (t1 - t0);
  }

  /** The point on the measured bilinear surface, in the observation frame. */
  public function point(fraction:Float, time:Float):Array<Float> {
    if (!Math.isFinite(fraction) || fraction < 0 || fraction > 1 || !Math.isFinite(time) || time < 0 || time > 1)
      throw "Wire sweep point needs fractions inside the measured interval";
    return [for (i in 0...3) a[i] + time * velocity[i] * elapsed + fraction * (d[i] + time * change[i])];
  }

  function range(s0:Float, s1:Float, t0:Float, t1:Float):{min:Float, max:Float} {
    final directions = [for (t in [t0, t1]) [for (i in 0...3) d[i] + t * change[i]]];
    final span = normRange(directions);
    if (!(span.min > 0)) throw "Wire sweep has unresolved coincident guides";
    final dots = [for (v in directions) dot(v, normal)];
    final dotMin = Math.min(dots[0], dots[1]);
    final dotMax = Math.max(dots[0], dots[1]);
    if (dotMin <= 0 && dotMax >= 0) throw "Wire sweep crosses a station-parallel singularity";
    final cosMin = Math.min(Math.abs(dotMin), Math.abs(dotMax)) / span.max;
    final cosMax = Math.min(1, Math.max(Math.abs(dotMin), Math.abs(dotMax)) / span.min);
    // cross(V(s),D(t)) is affine in s and t: the s*t term
    // cross(change,change) vanishes. Its rectangle extrema are at corners.
    final crosses = [
      for (s in [s0, s1]) for (t in [t0, t1]) cross([for (i in 0...3) velocity[i] + s * velocityChange[i]],
        [for (i in 0...3) d[i] + t * change[i]])
    ];
    final speed = normRange(crosses);
    final lowSpeed = speed.min / span.max;
    final highSpeed = speed.max / span.min;
    final baseMin = highSpeed > 0 ? material.k0 + material.k1 * power / highSpeed : Math.POSITIVE_INFINITY;
    final baseMax = lowSpeed > 0 ? material.k0 + material.k1 * power / lowSpeed : Math.POSITIVE_INFINITY;
    // Face kerf is clamped AFTER tilt correction. Undo tilt only once,
    // preserving the physical wire diameter as the perpendicular floor.
    var low = Math.max(diameter, Math.min(material.maxKerf * cosMin, Math.max(material.minKerf * cosMin, baseMin))) / 2;
    var high = Math.max(diameter,
      Math.min(material.maxKerf * cosMax, Math.max(material.minKerf * cosMax, baseMax))) / 2;
    if (power == 0) {
      low = diameter / 2;
      high = diameter / 2;
    }
    final padding = 256 * 2.220446049250313e-16 * Math.max(material.maxKerf, diameter);
    if (!Math.isFinite(low) || !Math.isFinite(high) || high < low) throw "Wire sweep kerf bound overflow";
    return {min: Math.max(diameter / 2, low - padding), max: high + padding};
  }

  static function normRange(vectors:Array<Array<Float>>):{min:Float, max:Float} {
    var low = 0.0;
    var high = 0.0;
    for (axis in 0...3) {
      var a = Math.POSITIVE_INFINITY;
      var b = Math.NEGATIVE_INFINITY;
      for (vector in vectors) {
        a = Math.min(a, vector[axis]);
        b = Math.max(b, vector[axis]);
      }
      final nearest = a <= 0 && b >= 0 ? 0.0 : Math.min(Math.abs(a), Math.abs(b));
      low += nearest * nearest;
      high += Math.max(a * a, b * b);
    }
    final lower = Math.sqrt(low);
    final upper = Math.sqrt(high);
    if (!Math.isFinite(lower) || !Math.isFinite(upper)) throw "Wire sweep vector bound overflow";
    final padding = 128 * 2.220446049250313e-16 * Math.max(1e-30, upper);
    return {min: Math.max(0, lower - padding), max: upper + padding};
  }

  static function norm(v:Array<Float>):Float return Math.sqrt(dot(v, v));

  static function dot(a:Array<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  static function cross(a:Array<Float>, b:Array<Float>):Array<Float>
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
}
