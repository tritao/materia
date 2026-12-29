package materia.motion.robot;

import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.PathSolution;
import materia.motion.path.OrientationPolicy;
import materia.spatial.Transform3;

/** One configuration in the beam: its cheapest cost from the path's start, and the previous sample's candidate it came from. */
private class Candidate {

  public function new(public final q:Array<Float>, public final cost:Float, public final parent:Int) {}
}

/**
 * Chooses a group's redundancy along a whole path (KINEMATICS.md KK-D19),
 * for any `RedundancyParameterization`:
 *
 * 1. A beam search over a redundancy lattice. Each of a sample's candidates
 *    continues to the next sample with its redundancy held, and moved one
 *    lattice step up or down in each value (the step is the
 *    parameterization's rate times the distance between the samples); where
 *    a limit blocks the held value, it continues with the redundancy as a
 *    preference. Every new configuration gets its cheapest cost from the
 *    start over all the previous candidates it can follow (no joint moving
 *    more than `maxJump`; each DOF's motion weighed by its cost factor over
 *    its speed), and the `maxCandidates` cheapest, one per lattice cell,
 *    go on. Cheap routes survive whichever way they move; the route is read
 *    back through each candidate's best predecessor.
 * 2. Smooth the route's redundancy (a Gaussian over about an eighth of the
 *    samples, the first pinned, the values reflected through each end so a
 *    steady trend stays straight there) and re-solve every sample exactly there, so
 *    the joints do not step between lattice cells. If a sample does not
 *    solve or a joint would jump, the route stands as found.
 */
class RedundancyResolver {

  public function new(public final parameterization:RedundancyParameterization) {
    if (parameterization == null) throw "A redundancy resolver needs a parameterization";
  }

  /** The path for `request`. Throws, naming the sample, where no candidate continues. */
  public function solvePath(solver:KinematicsSolver, request:PathRequest):Array<Null<Array<Float>>> return solve(solver,
    request).configurations;

  /** The path for `request` and, when the route was smoothed, the exact rate of its redundancy along it. */
  public function solve(_solver:KinematicsSolver, request:PathRequest):PathSolution {
    final costs = parameterization.costFactors();
    final weights = [for (j in 0...request.velocity.length) costs[j] / request.velocity[j]];
    final rates = parameterization.ratesPerMetre();
    final layers:Array<Array<Candidate>> = [[Candidate(request.startQ.copy(), 0.0, -1)]];
    for (index in 1...request.poses.length) {
      final spacing = request.distances[index] - request.distances[index - 1];
      final steps = [for (rate in rates) rate * spacing];
      final next = grow(request.poses[index], layers[index - 1], steps, weights, request, request.freedoms[index]);
      if (next.length == 0) throw 'No continuous configuration reaches path sample $index';
      layers.push(next);
    }
    // The cheapest end, traced back.
    final last = layers[layers.length - 1];
    var best = 0;
    for (k in 1...last.length) {
      if (last[k].cost < last[best].cost) best = k;
    }
    final chosen:Array<Array<Float>> = [];
    var at = best;
    var layer = layers.length - 1;
    while (layer >= 0) {
      chosen.push(layers[layer][at].q);
      at = layers[layer][at].parent;
      layer--;
    }
    chosen.reverse();
    final refined = refine(request, chosen);
    final result:Array<Null<Array<Float>>> = [];
    for (q in (refined?.configurations ?? chosen)) result.push(q);
    return PathSolution(result, refined?.rates);
  }

  function grow(target:Transform3,
      previous:Array<Candidate>,
      steps:Array<Float>,
      weights:Array<Float>,
      request:PathRequest,
      freedom:OrientationPolicy):Array<Candidate> {
    final dimension = parameterization.dimension();
    final tolerance = request.tolerance;
    // Held first, then one step up and down along each value.
    final offsets:Array<Array<Float>> = [[for (_ in 0...dimension) 0.0]];
    for (d in 0...dimension) {
      for (sign in [1.0, -1.0]) offsets.push([for (k in 0...dimension) k == d ? sign : 0.0]);
    }
    final found:Array<Candidate> = [];
    final cells = Map<String, Int>();
    for (o in 0...offsets.length) {
      for (seed in previous) {
        final values = parameterization.valuesAt(seed.q);
        if (values == null) continue;
        final goal = [for (d in 0...dimension) values[d] + offsets[o][d] * steps[d]];
        var solved = parameterization.solveAt(target, seed.q, goal, tolerance, freedom);
        if (solved == null && o == 0) solved = parameterization.solveNear(target, seed.q, tolerance, freedom);
        if (solved == null) continue;
        final reached = parameterization.valuesAt(solved);
        if (reached == null) continue;
        // The cheapest way here from any previous candidate.
        var cost = Math.POSITIVE_INFINITY;
        var parent = -1;
        for (p in 0...previous.length) {
          final step = edge(previous[p].q, solved, weights, request.maxJump);
          if (previous[p].cost + step < cost) {
            cost = previous[p].cost + step;
            parent = p;
          }
        }
        if (parent < 0) continue;
        final key = [for (d in 0...dimension) '${steps[d] > 0.0 ? Math.round(reached[d] / steps[d]) : 0}'].join(",");
        final existing = cells.get(key);
        if (existing != null) {
          final index:Int = existing;
          if (cost < found[index].cost) found[index] = Candidate(solved.copy(), cost, parent);
          continue;
        }
        cells.set(key, found.length);
        found.push(Candidate(solved.copy(), cost, parent));
      }
    }
    found.sort((a, b) -> std.Comparison.compare(a.cost, b.cost));
    final kept:Array<Candidate> = [];
    for (candidate in found) {
      if (kept.length >= request.maxCandidates) break;
      var duplicate = false;
      for (other in kept) {
        if (distance(other.q, candidate.q) < tolerance.candidateSeparation) duplicate = true;
      }
      if (!duplicate) kept.push(candidate);
    }
    return kept;
  }

  /** Weighted joint motion between two configurations; infinite where a joint jumps more than allowed. */
  static function edge(from:Array<Float>, to:Array<Float>, weights:Array<Float>, maxJump:Array<Float>):Float {
    var cost = 0.0;
    for (joint in 0...from.length) {
      final move = Math.abs(to[joint] - from[joint]);
      if (move > maxJump[joint]) return Math.POSITIVE_INFINITY;
      cost += weights[joint] * move;
    }
    return cost;
  }

  static function distance(a:Array<Float>, b:Array<Float>):Float {
    var squared = 0.0;
    for (joint in 0...a.length) squared += Math.pow(a[joint] - b[joint], 2);
    return Math.sqrt(squared);
  }

  /**
   * The chosen route with its redundancy smoothed and re-solved exactly, with the rate (per metre) of that
   * smoothed curve at every sample, or null where re-solving fails. The smoothed value at sample i is
   * Σ w_j a_j / Σ w_j, w_j = exp(-½((j-i)/σ)²), a smooth function of i; its derivative in i is
   * Σ w_j' (a_j - v_i) / Σ w_j with w_j' = w_j (j-i)/σ², and a metre of path is the local sample spacing.
   */
  function refine(request:PathRequest, chosen:Array<Array<Float>>):Null<{
    configurations:Array<Array<Float>>,
    rates:Array<Array<Float>>
  }> {
    final count = chosen.length;
    if (count < 3) return null;
    final dimension = parameterization.dimension();
    final values:Array<Array<Float>> = [];
    for (q in chosen) {
      final current = parameterization.valuesAt(q);
      if (current == null) return null;
      final row = current.copy();
      // Unwrapped, so smoothing never averages across the ±π seam.
      if (values.length > 0) {
        for (d in 0...dimension) {
          if (parameterization.periodic(d)) {
            final last = values[values.length - 1][d];
            while (row[d] - last > Math.PI) row[d] -= 2.0 * Math.PI;
            while (row[d] - last < -Math.PI) row[d] += 2.0 * Math.PI;
          }
        }
      }
      values.push(row);
    }
    final radius = Math.max(3, Math.round(count / 8)).toInt();
    final sigma = radius / 2.0;
    // Out to four sigma, where the Gaussian is spent (3e-4): cut earlier, the window's edge would show in its derivative.
    final reach = Math.ceil(4.0 * sigma);
    // Beyond each end the values are reflected through it (v(-k) = 2·v(0) - v(k)), so a window
    // cut short by an end does not bend a steady trend there.
    function at(j:Int, d:Int):Float {
      if (j < 0) return 2.0 * values[0][d] - values[-j][d];
      if (j >= count) return 2.0 * values[count - 1][d] - values[2 * (count - 1) - j][d];
      return values[j][d];
    }
    final smoothed:Array<Array<Float>> = [];
    final rates:Array<Array<Float>> = [];
    for (i in 0...count) {
      final row = [for (_ in 0...dimension) 0.0], slope = [for (_ in 0...dimension) 0.0];
      var weights = 0.0, slopeWeights = 0.0;
      for (j in (i - reach)...(i + reach + 1)) {
        if (j < -(count - 1) || j > 2 * (count - 1)) continue;
        final w = Math.exp(-0.5 * Math.pow((j - i) / sigma, 2));
        final dw = w * (j - i) / (sigma * sigma);
        for (d in 0...dimension) {
          final a = at(j, d);
          row[d] += w * a;
          slope[d] += dw * a;
        }
        weights += w;
        slopeWeights += dw;
      }
      final value = [for (d in 0...dimension) row[d] / weights];
      // Metres per sample here: centred where the neighbours allow.
      final before = i > 0 ? i - 1 : i, after = i + 1 < count ? i + 1 : i;
      final spacing = (request.distances[after] - request.distances[before]) / (after - before);
      smoothed.push(value);
      rates.push([for (d in 0...dimension)(slope[d] - value[d] * slopeWeights) / weights / spacing]);
    }
    // The first sample stays where the route starts.
    smoothed[0] = values[0].copy();
    final refined = [chosen[0].copy()];
    for (i in 1...count) {
      final seed = refined[i - 1];
      final solved = parameterization.solveAt(request.poses[i],
        seed, smoothed[i], request.tolerance, request.freedoms[i]);
      if (solved == null) return null;
      for (joint in 0...solved.length) {
        if (Math.abs(solved[joint] - seed[joint]) > request.maxJump[joint]) return null;
      }
      refined.push(solved.copy());
    }
    return {configurations: refined, rates: rates};
  }
}
