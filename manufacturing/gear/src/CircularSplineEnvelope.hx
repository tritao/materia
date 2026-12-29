package materia.gear;

import materia.spatial.Vec2;

typedef EnvelopeSweepDomain = {
  from:Float,
  to:Float,
  steps:Int,
  circularTeeth:Int,
  rLo:Float,
  rHi:Float,
  bins:Int
}

/** Derives the circular-spline tooth space as the swept union of one rigid flexspline tooth
    (TOOTH_DESIGN_PLAN.md TD-D3). `motion(t)` places the tooth in the circular-spline frame at
    parameter t; the space axis is +Y. For each radius the space half-angle is the largest angular
    extent, over all placements, of the tooth boundary crossing that radius (exact chord-circle
    crossings, so no radial binning error). Placements further than half a circular pitch from the
    space axis belong to a neighbouring space and are ignored; a space wider than that saturates
    there, which reads as zero tooth thickness. */
class CircularSplineEnvelope {
  /** `boundary` is the open tooth outline in the tooth frame (tooth centred on +Y). */
  public static function sweep(boundary:Array<Vec2>,
      motion:(Float) -> ToothPose,
      domain:EnvelopeSweepDomain):SweptSpace {
    final from = domain.from;
    final to = domain.to;
    final steps = domain.steps;
    final circularTeeth = domain.circularTeeth;
    final rLo = domain.rLo;
    final rHi = domain.rHi;
    final bins = domain.bins;
    final radii = [for (k in 0...bins) rLo + (rHi - rLo) * k / (bins - 1)];
    final pos = [for (_ in 0...bins) Math.NEGATIVE_INFINITY];
    final neg = [for (_ in 0...bins) Math.NEGATIVE_INFINITY];
    final half = Math.PI / circularTeeth;
    final n = boundary.length;
    final xs = [for (_ in 0...n) 0.0];
    final ys = [for (_ in 0...n) 0.0];
    for (s in 0...steps + 1) {
      final pose = motion(from + (to - from) * s / steps);
      final c = Math.cos(pose.angle);
      final sn = Math.sin(pose.angle);
      for (i in 0...n) {
        xs[i] = c * boundary[i].x - sn * boundary[i].y + pose.tx;
        ys[i] = sn * boundary[i].x + c * boundary[i].y + pose.ty;
      }
      for (i in 0...n - 1) {
        final ax = xs[i];
        final ay = ys[i];
        final dx = xs[i + 1] - ax;
        final dy = ys[i + 1] - ay;
        final ra = Math.sqrt(ax * ax + ay * ay);
        final rb = Math.sqrt(xs[i + 1] * xs[i + 1] + ys[i + 1] * ys[i + 1]);
        final lo = Math.min(ra, rb);
        final hi = Math.max(ra, rb);
        if (hi < rLo || lo > rHi) continue;
        final kLo = Math.max(0, Math.ceil((lo - rLo) / (rHi - rLo) * (bins - 1))).toInt();
        final kHi = Math.min(bins - 1, Math.floor((hi - rLo) / (rHi - rLo) * (bins - 1))).toInt();
        final qa = dx * dx + dy * dy;
        if (qa == 0) continue;
        final qb = ax * dx + ay * dy;
        final qc0 = ax * ax + ay * ay;
        for (k in kLo...kHi + 1) {
          final r = radii[k];
          // |a + t d| = r with t in [0, 1]: t = (-qb +/- sqrt(qb^2 - qa (|a|^2 - r^2))) / qa
          final disc = qb * qb - qa * (qc0 - r * r);
          if (disc < 0) continue;
          final root = Math.sqrt(disc);
          for (sign in [-1.0, 1.0]) {
            final t = (-qb + sign * root) / qa;
            if (t < 0 || t > 1) continue;
            final x = ax + t * dx;
            final y = ay + t * dy;
            final phi = Math.atan2(x, y);
            if (Math.abs(phi) >= half) continue;
            if (phi > pos[k]) pos[k] = phi;
            if (-phi > neg[k]) neg[k] = -phi;
          }
        }
      }
    }
    final halfAngles:Array<Float> = [];
    var asym = 0.0;
    for (k in 0...bins) {
      if (pos[k] == Math.NEGATIVE_INFINITY
        || neg[k] == Math.NEGATIVE_INFINITY) {
        throw 'swept tooth never reaches radius ${radii[k]}';
      }
      halfAngles.push(Math.max(pos[k], neg[k]));
      asym = Math.max(asym, Math.abs(pos[k] - neg[k]) * radii[k]);
    }
    return SweptSpace(circularTeeth, radii, halfAngles, 0, asym);
  }

  /** Sweep, then again at twice the time, boundary and radial resolution; the second result is
      returned with `deviationBound` set to four times its largest difference from the first. The
      factor is a conservative allowance, because the swept union converges more slowly than
      quadratically near the tip rounding (measured: re-sweep penetration up to 3.6 times the raw difference). */
  public static function derive(boundary:Array<Vec2>,
      refined:Array<Vec2>,
      motion:(Float) -> ToothPose,
      domain:EnvelopeSweepDomain):SweptSpace {
    final coarse = sweep(boundary, motion, domain);
    final fine = sweep(refined, motion, {
      from: domain.from,
      to: domain.to,
      steps: 2 * domain.steps,
      circularTeeth: domain.circularTeeth,
      rLo: domain.rLo,
      rHi: domain.rHi,
      bins: 2 * domain.bins - 1
    });
    var bound = 0.0;
    for (k in 0...coarse.radii.length) {
      final r = coarse.radii[k];
      bound = Math.max(bound, Math.abs(coarse.halfAngleAt(r) - fine.halfAngleAt(r)) * r);
    }
    return SweptSpace(domain.circularTeeth, fine.radii, fine.halfAngles, 4 * bound, fine.asymmetry);
  }
}
