package materia.motion.robot;

import materia.motion.robot.CartesianCandidateSampler.LatticeCandidate;
import materia.motion.robot.StructuredLadder.BlockedLadderEdge;
import materia.motion.robot.StructuredLadder.CoarseSearchOptions;
import materia.motion.robot.StructuredLadder.LadderSelection;
import materia.robot.manipulation.ClearanceViolation;
import materia.robot.manipulation.ClearanceWorld;

/** Optional sweep, refinement, transition checks and weighting for `LazyCollisionLadder.selectWithChecks`. */
typedef LazyCollisionOptions = {
  ?sweep:(Array<Float>, Array<Float>) -> Null<ClearanceViolation>,
  ?coarse:CoarseSearchOptions,
  ?refinedCheck:(LadderSelection) -> Null<RefinedCollision>,
  ?stateCost:(Int, LatticeCandidate) -> Float,
  ?entrySweep:(Array<Float>, Array<Float>) -> Null<ClearanceViolation>,
  ?exitCheck:(Array<Float>) -> Null<ClearanceViolation>,
  ?weights:Array<Float>,
  ?rollWeight:Float
}

/** Check only winning routes and disable colliding sample candidates.
 * Failed sweeps exclude transitions; final sweeps report sampled clearance. */
class LazyCollisionLadder {
  public static function select(problem:CandidateProblem,
      clearance:ClearanceWorld,
      rounds:Int = 8,
      contact:Bool = false,
      ?coarse:CoarseSearchOptions):LadderSelection {
    if (clearance == null) throw "Lazy collision selection requires a clearance world";
    final selected = selectWithChecks(problem,
      q -> clearance.violation(q, contact),
      rounds,
      {
        sweep: (from, to) -> clearance.sweep(from, to, contact),
        coarse: coarse
      });
    if (selected.diagnostic != null) return selected;
    var closest:Null<ClearanceViolation> = null;
    for (i in 0...selected.candidates.length) {
      final found = i == 0 ? clearance.closest(selected.candidates[i].q,
        contact) : clearance.closestSweep(selected.candidates[i - 1].q,
        selected.candidates[i].q,
        contact);
      if (found != null && (closest == null || found.distance < closest.distance)) closest = found;
    }
    return LadderSelection(selected.candidates, selected.cost, -1, 0, null, closest);
  }
  public static function selectWithChecks(problem:CandidateProblem,
      check:(Array<Float>) -> Null<ClearanceViolation>,
      rounds:Int = 8,
      ?options:LazyCollisionOptions):LadderSelection {
    final sweep = options?.sweep;
    final coarse = options?.coarse;
    final refinedCheck = options?.refinedCheck;
    final stateCost = options?.stateCost;
    final entrySweep = options?.entrySweep;
    final exitCheck = options?.exitCheck;
    final weights = options?.weights;
    final rollWeight = options?.rollWeight ?? 0;
    if (problem == null || check == null
      || rounds < 1) {
      throw "Lazy collision selection requires a problem, checker and positive round budget";
    }
    final blocked = [for (_ in problem.samples) Map<LatticeCandidate, Bool>()];
    final edges:Array<BlockedLadderEdge> = [];
    var last:Null<ClearanceViolation> = null;
    var lastSample = -1;
    final baseCost:(Int, LatticeCandidate) -> Float = stateCost ?? ((_, _) -> 0.0);
    for (_ in 0...rounds) {
      final route = StructuredLadder.search(problem,
        weights,
        rollWeight,
        (sample, candidate) -> blocked[sample].exists(candidate) ? Math.POSITIVE_INFINITY : baseCost(sample, candidate),
        coarse,
        edges);
      if (route.diagnostic != null) {
        if (last != null) throw 'Collision blocks sample $lastSample (${last.a}, ${last.b}): ${route.diagnostic}';
        return route;
      }
      if (entrySweep != null) {
        final entry = entrySweep(problem.request.startQ, route.candidates[0].q);
        if (entry != null) {
          final chosen = route.candidates[0];
          // Exclude every duplicate representation of this blocked physical start.
          for (candidate in problem.samples[0].candidates) {
            var same = true;
            for (joint in 0...chosen.q.length) {
              if (Math.abs(candidate.q[joint] - chosen.q[joint]) > 1e-7) same = false;
            }
            if (same) blocked[0].set(candidate, true);
          }
          last = entry;
          lastSample = 0;
          continue;
        }
      }
      var rejected = false;
      for (i in 0...route.candidates.length) {
        final c = route.candidates[i];
        final failure = check(c.q);
        if (failure != null) {
          blocked[i].set(c, true);
          last = failure;
          lastSample = i;
          rejected = true;
        }
      }
      if (rejected) continue;
      if (sweep != null) {
        for (i in 1...route.candidates.length) {
          final failure = sweep(route.candidates[i - 1].q, route.candidates[i].q);
          if (failure != null) {
            final from = problem.samples[i - 1].candidates.indexOf(route.candidates[i - 1]);
            final to = problem.samples[i].candidates.indexOf(route.candidates[i]);
            edges.push(BlockedLadderEdge(i, from, to));
            last = failure;
            lastSample = i;
            rejected = true;
          }
        }
      }
      if (rejected) continue;
      if (refinedCheck != null) {
        final failure = refinedCheck(route);
        if (failure != null) {
          final i = failure.sample;
          if (i < 0 || i >= route.candidates.length
            || (failure.edge && i == 0)) {
            throw "Refined collision must address a route sample or incoming edge";
          }
          if (failure.edge) {
            edges.push(BlockedLadderEdge(i,
              problem.samples[i - 1].candidates.indexOf(route.candidates[i - 1]),
              problem.samples[i].candidates.indexOf(route.candidates[i])));
          }
          else {
            blocked[i].set(route.candidates[i], true);
          }
          last = failure.failure;
          lastSample = i;
          continue;
        }
      }
      if (exitCheck != null) {
        final sample = route.candidates.length - 1;
        final chosen = route.candidates[sample];
        final exit = exitCheck(chosen.q);
        if (exit != null) {
          for (candidate in problem.samples[sample].candidates) {
            var same = true;
            for (joint in 0...chosen.q.length) {
              if (Math.abs(candidate.q[joint] - chosen.q[joint]) > 1e-7) same = false;
            }
            if (same) blocked[sample].set(candidate, true);
          }
          last = exit;
          lastSample = sample;
          continue;
        }
      }
      return route;
    }
    if (last != null) throw 'Collision selection exhausted $rounds rounds at sample $lastSample (${last.a}, ${last.b})';
    throw 'Collision selection exhausted $rounds rounds';
  }
}

/** A refined sample failure or the sweep arriving at that sample. */
class RefinedCollision {
  public function new(public final sample:Int, public final edge:Bool, public final failure:ClearanceViolation) {
    if (failure == null) throw "Refined collision requires a blocking pair";
  }
}
