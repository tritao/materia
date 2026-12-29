package materia.cam.foam;

import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.spatial.Vec3;

/** Evidence at the checked section planes, not a proof between those planes.
    Lengths are metres in the supplied section frame. */
class RulednessReport {

  /** Station where the largest upper bound occurred. */
  public final station:Float;

  public function new(public final worstDeviation:Float, public final deviationBound:Float, station:Float,
      public final tolerance:Float, public final sections:Int,
      public final samples:Int) {
    this.station = station;
  }

  public function requireRuled():RulednessReport {
    if (deviationBound > tolerance) {
      throw 'Solid is not ruled by these profiles: measured deviation ${worstDeviation * 1000} mm, '
        + 'bound ${deviationBound * 1000} mm at station ${station * 1000} mm '
        + '(tolerance ${tolerance * 1000} mm; $sections section planes)';
    }
    return this;
  }
}

/** Compare a proposed ruled surface against independent B-rep sections.
    The CAD part and frame origin use millimetres; profiles and tolerance use
    metres. Profiles lie in local XY at their two local Z stations. */
class Ruledness {
  public static function validate(part:Part, frame:Plane, profiles:RuledProfiles, tolerance:Float = 0.00005,
      intermediatePlanes:Int = 9, maxSamples:Int = 100000):RulednessReport
    return measure(part, frame, profiles, tolerance, intermediatePlanes, maxSamples).requireRuled();

  public static function measure(part:Part, frame:Plane, profiles:RuledProfiles, tolerance:Float = 0.00005,
      intermediatePlanes:Int = 9, maxSamples:Int = 100000):RulednessReport {
    if (profiles.spans.length < 3 || !Math.isFinite(tolerance) || tolerance <= 0 || intermediatePlanes < 1
      || maxSamples < 1) {
      throw "Ruledness needs a part, section frame, paired profiles and positive tolerance/budgets";
    }
    final stationA = profiles.spans[0].a0.z;
    final stationB = profiles.spans[0].b0.z;
    if (!Math.isFinite(stationA) || !Math.isFinite(stationB) || stationA == stationB) {
      throw "Ruledness profiles need two distinct finite stations";
    }
    for (span in profiles.spans) {
      for (entry in [
        {p: span.a0, z: stationA},
        {p: span.a1, z: stationA},
        {p: span.b0, z: stationB},
        {p: span.b1, z: stationB}
      ]) {
        if (Math.abs(entry.p.z - entry.z) > 1e-12) throw "Ruledness profiles must lie in their section planes";
      }
    }
    final budget = RulednessBudget(maxSamples);
    final local = frame.location().inverse().apply(part.shape);
    var worst = 0.0;
    var bound = 0.0;
    var worstStation = stationA;
    {
      defer local.close();
      for (i in 1...intermediatePlanes + 1) {
        final fraction = i / (intermediatePlanes + 1);
        final station = stationA + (stationB - stationA) * fraction;
        var predicted:Array<Vec3>;
        try {
          predicted = profiles.section(fraction).vertices;
        } catch (error:Exception) {
          throw 'Invalid ruled profile at station ${station * 1000} mm: $error';
        }
        final section = FoamProfile.section(local, station, tolerance / 8, budget.remaining());
        final actual = section.toContour(tolerance / 8, budget.remaining()).vertices;
        budget.take(actual.length);
        final forward = directed(predicted, actual, tolerance / 8, budget);
        final backward = directed(actual, predicted, tolerance / 8, budget);
        final measured = Math.max(forward.measured, backward.measured);
        // CAD boundary approximation plus circular-arc chord approximation.
        // Both use tolerance/8; add their errors by the triangle inequality.
        final upper = Math.max(forward.bound, backward.bound) + tolerance / 4;
        worst = Math.max(worst, measured);
        if (upper > bound) {
          bound = upper;
          worstStation = station;
        }
      }
    }
    return RulednessReport(worst, bound, worstStation, tolerance, intermediatePlanes, budget.used);
  }

  /** Symmetric Hausdorff distance is formed from two directed distances.
      Adaptive subdivision bounds distance over each source segment. Distance
      to a closed set is 1-Lipschitz. If both endpoints choose the same target
      segment, convexity makes their maximum an exact upper bound. */
  static function directed(source:Array<Vec3>, target:Array<Vec3>, resolution:Float,
      budget:RulednessBudget):{
        measured:Float,
        bound:Float
      } {
    var measured = 0.0;
    function nearest(point:Vec3):NearestBoundary {
      budget.take(1);
      var best = Math.POSITIVE_INFINITY;
      var segment = -1;
      for (i in 0...target.length) {
        final a = target[i];
        final b = target[(i + 1) % target.length];
        final dx = b.x - a.x;
        final dy = b.y - a.y;
        final squared = dx * dx + dy * dy;
        final share = squared == 0 ? 0.0 : Math.max(0.0, Math.min(1.0, ((point.x - a.x) * dx + (point.y - a.y) * dy)
          / squared));
        final x = point.x - a.x - share * dx;
        final y = point.y - a.y - share * dy;
        final distance = Math.sqrt(x * x + y * y);
        if (distance < best) {
          best = distance;
          segment = i;
        }
      }
      measured = Math.max(measured, best);
      return NearestBoundary(distance: best, segment:);
    }
    function interval(a:Vec3, b:Vec3, da:NearestBoundary, db:NearestBoundary, depth:Int):Float {
      final lower = Math.max(da.distance, db.distance);
      if (da.segment == db.segment) return lower;
      final upper = (da.distance + db.distance + a.distanceTo(b)) / 2;
      if (upper - lower <= resolution) return upper;
      if (depth >= 50) throw "Ruledness boundary subdivision did not converge";
      final middle = interpolate(a, b, 0.5);
      final dm = nearest(middle);
      return Math.max(interval(a, middle, da, dm, depth + 1), interval(middle, b, dm, db, depth + 1));
    }
    var bound = 0.0;
    final endpoints = [for (point in source) nearest(point)];
    for (i in 0...source.length) {
      bound = Math.max(bound,
        interval(source[i], source[(i + 1) % source.length], endpoints[i], endpoints[(i + 1) % source.length], 0));
    }
    return {measured: measured, bound: bound};
  }

  static function interpolate(a:Vec3, b:Vec3, fraction:Float):Vec3
    return Vec3(a.x + (b.x - a.x) * fraction, a.y + (b.y - a.y) * fraction, a.z + (b.z - a.z) * fraction);
}

private struct NearestBoundary {
  public final distance:Float;
  public final segment:Int;
}

private class RulednessBudget {
  public private(set) var used:Int = 0;
  final limit:Int;

  public function new(limit:Int) this.limit = limit;

  public function remaining():Int return limit - used;

  public function take(count:Int):Void {
    if (count < 0 || count > limit - used) throw 'Ruledness sample budget exhausted ($limit points/queries)';
    used += count;
  }
}
