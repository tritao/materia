package materia.motion.robot;

import MotionKitNative;
import TrajectoryCore;
import materia.motion.robot.CartesianCandidateSampler.LatticeCandidate;

private class JointBin {

  public function new(public var lower:Float, public var upper:Float) {}
}

private typedef LadderSearchRequest = {
  var problem:CandidateProblem;
  var weights:Null<Array<Float>>;
  var rollWeight:Float;
  var stateCost:Null<(Int, LatticeCandidate) -> Float>;
  var coarse:Null<CoarseSearchOptions>;
  var blockedEdges:Null<Array<BlockedLadderEdge>>;
  var maxPacketBytes:Int;
}

/** Native structured selection over all candidates retained by CandidateProblem. */
class StructuredLadder {
  /** Cheapest complete routes with distinct entry configurations, including current-state cost. */
  public static function kBestStarts(problem:CandidateProblem,
      count:Int,
      ?weights:Array<Float>,
      rollWeight:Float = 0,
      ?stateCost:(Int, LatticeCandidate) -> Float,
      ?coarse:CoarseSearchOptions,
      ?blockedEdges:Array<BlockedLadderEdge>):Array<LadderSelection> {
    if (problem == null || count < 1) throw "Alternative starts require a problem and positive count";
    final routes:Array<LadderSelection> = [];
    final excluded = Map<LatticeCandidate, Bool>();
    final baseCost:(Int, LatticeCandidate) -> Float = stateCost ?? ((_, _) -> 0.0);
    for (_ in 0...count) {
      final route = search(problem,
        weights,
        rollWeight,
        (sample, candidate) -> sample == 0 && excluded.exists(candidate) ? Math.POSITIVE_INFINITY : baseCost(sample,
        candidate),
        coarse,
        blockedEdges);
      if (route.diagnostic != null) break;
      routes.push(route);
      // Different IK records can describe the same physical entry (wrap/branch degeneracy).
      final chosen = route.candidates[0];
      for (candidate in problem.samples[0].candidates) {
        var same = true;
        for (joint in 0...chosen.q.length) {
          if (Math.abs(candidate.q[joint] - chosen.q[joint]) > 1e-7) same = false;
        }
        if (same) excluded.set(candidate, true);
      }
    }
    return routes;
  }

  public static function search(problem:CandidateProblem,
      ?weights:Array<Float>,
      rollWeight:Float = 0,
      ?stateCost:(Int, LatticeCandidate) -> Float,
      ?coarse:CoarseSearchOptions,
      ?blockedEdges:Array<BlockedLadderEdge>,
      maxPacketBytes:Int = 268435456):LadderSelection {
    if (problem == null) throw "Ladder search requires a problem";
    if (maxPacketBytes < packetCandidateBytes(problem) || maxPacketBytes
      > 268435456) {
      throw "Ladder packet budget must hold a candidate and stay within the FFI safety limit";
    }
    return searchRegion({
      problem: problem,
      weights: weights,
      rollWeight: rollWeight,
      stateCost: stateCost,
      coarse: coarse,
      blockedEdges: blockedEdges,
      maxPacketBytes: maxPacketBytes
    }, _ -> true);
  }

  public static function packetCandidateBytes(problem:CandidateProblem):Int {
    return problem.request.startQ.length * 8 + (problem.externalJoints.length + 4) * 4 + 8;
  }

  // A gap wider than the jump bound in any joint disconnects the graph.
  // Search those components separately when compact candidate arrays would
  // exceed the FFI packet limit. Every state/edge and its cost is retained.
  static function searchRegion(spec:LadderSearchRequest, allowed:(LatticeCandidate) -> Bool):LadderSelection {
    final problem = spec.problem;
    final weights = spec.weights;
    final rollWeight = spec.rollWeight;
    final stateCost = spec.stateCost;
    final coarse = spec.coarse;
    final blockedEdges = spec.blockedEdges;
    final maxPacketBytes = spec.maxPacketBytes;
    if (problem == null || problem.samples.length == 0) throw "Ladder search requires candidate layers";
    var count = 0;
    for (layer in problem.samples) {
      for (candidate in layer.candidates) {
        if (allowed(candidate)) count++;
      }
    }
    if (count > (maxPacketBytes / packetCandidateBytes(problem)).toInt()) {
      for (joint in 0...problem.request.startQ.length) {
        // Values inside a jump-width bin cannot be separated by a legal
        // disconnection. Retain its extremes, rather than sorting one value
        // for every periodic lift at every path sample.
        final bins = Map<Int, JointBin>();
        var compact = true;
        final width = problem.request.maxJump[joint];
        for (layer in problem.samples) {
          for (candidate in layer.candidates) {
            if (allowed(candidate) && compact) {
              final value = candidate.q[joint];
              final scaled = value / width;
              if (!Math.isFinite(scaled) || scaled < -2147483648.0 || scaled >= 2147483647.0) {
                compact = false;
                continue;
              }
              final index = Math.floor(scaled);
              final bin = bins.get(index);
              if (bin == null) {
                bins.set(index, JointBin(value, value));
              }
              else {
                bin.lower = Math.min(bin.lower, value);
                bin.upper = Math.max(bin.upper, value);
              }
            }
          }
        }
        // Verify the span rather than assuming floating division has exact
        // bin boundaries. Large coordinates retain the exhaustive fallback.
        for (bin in bins) {
          if (bin.upper - bin.lower > width + 1e-12) compact = false;
        }
        final values:Array<Float> = [];
        if (compact) {
          for (bin in bins) {
            values.push(bin.lower);
            values.push(bin.upper);
          }
        } else {
          for (layer in problem.samples) {
            for (candidate in layer.candidates) {
              if (allowed(candidate))
                values.push(candidate.q[joint]);
            }
          }
        }
        values.sort((a, b) -> std.Comparison.compare(a, b));
        final boundaries:Array<Float> = [];
        for (i in 1...values.length) {
          if (values[i] - values[i - 1]
            > problem.request.maxJump[joint] + 1e-12) {
            boundaries.push((values[i] + values[i - 1]) / 2);
          }
        }
        if (boundaries.length == 0) continue;
        var best:Null<LadderSelection> = null;
        var failure:Null<LadderSelection> = null;
        for (part in 0...boundaries.length + 1) {
          final lower = part == 0 ? Math.NEGATIVE_INFINITY : boundaries[part - 1];
          final upper = part == boundaries.length ? Math.POSITIVE_INFINITY : boundaries[part];
          final axis = joint;
          final result = searchRegion(spec,
            candidate -> allowed(candidate) && candidate.q[axis] >= lower && candidate.q[axis] < upper);
          if (result.diagnostic != null) {
            if (failure == null || result.failedSample > failure.failedSample) failure = result;
            continue;
          }
          var replace = best == null || result.cost < best.cost;
          if (best != null && result.cost == best.cost) {
            // Native DP breaks ties by the lowest final index, then predecessor.
            for (reverse in 0...result.candidates.length) {
              final sample = result.candidates.length - 1 - reverse;
              final a = problem.samples[sample].candidates.indexOf(result.candidates[sample]);
              final b = problem.samples[sample].candidates.indexOf(best.candidates[sample]);
              if (a != b) {
                replace = a < b;
                break;
              }
            }
          }
          if (replace) best = result;
        }
        if (best != null) return best;
        if (failure != null) return failure;
        throw "Connected ladder split produced neither a route nor a diagnostic";
      }
      throw "Connected ladder exceeds the FFI packet limit; native streaming candidate search is required";
    }
    final profiling = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
      == "1";
    final packingStarted = profiling ? std.time.Clock.unixTime() : 0.0;
    final path = problem.request;
    final n = path.startQ.length;
    if (weights != null && weights.length != n) throw "Ladder weight count must match joints";
    final request = new mk_ladder_request();
    request.set_struct_size(mk_ladder_request.byteSize());
    request.set_joint_count(n);
    request.set_external_count(problem.externalJoints.length);
    request.set_roll_count(problem.rollCount);
    request.set_tilt_count(problem.tiltCount);
    request.set_azimuth_count(problem.azimuthCount);
    request.set_roll_weight(rollWeight);
    for (e in 0...problem.externalJoints.length) request.set_external_radius(e, problem.externalRadius[e]);
    request.set_roll_radius(problem.rollRadius);
    request.set_tilt_radius(problem.tiltRadius);
    request.set_azimuth_radius(problem.azimuthRadius);
    if (coarse != null) {
      request.set_coarse_sample_stride(coarse.sampleStride);
      request.set_coarse_lattice_stride(coarse.latticeStride);
      request.set_corridor_radius(coarse.radius);
      request.set_corridor_widenings(coarse.widenings);
    }
    for (j in 0...n) {
      request.set_max_jump(j, path.maxJump[j]);
      request.set_velocity(j, path.velocity[j]);
      request.set_weights(j, weights == null ? 1.0 : weights[j]);
      request.set_start_joints(j, path.startQ[j]);
    }
    final samples:Array<mk_configuration_sample> = [];
    final joints:Array<Float> = [];
    final coordinates:Array<Int> = [];
    final costs:Array<Float> = [];
    final originals:Array<LatticeCandidate> = [];
    final localMaps:Array<Array<Int>> = [];
    for (i in 0...problem.samples.length) {
      final layer = problem.samples[i];
      final sample = new mk_configuration_sample();
      sample.set_struct_size(mk_configuration_sample.byteSize());
      sample.set_distance(layer.distance);
      sample.set_first_candidate(originals.length);
      samples.push(sample);
      final localMap:Array<Int> = [];
      var localCount = 0;
      localMaps.push(localMap);
      for (c in layer.candidates) {
        if (!allowed(c)) {
          localMap.push(-1);
          continue;
        }
        localMap.push(localCount++);
        if (c.q.length != n || c.wraps.length != n || c.external.length
          != problem.externalJoints.length) {
          throw "Ladder candidate dimensions must match the problem";
        }
        for (value in c.q) joints.push(value);
        for (value in c.external) coordinates.push(value);
        coordinates.push(c.roll);
        coordinates.push(c.tilt);
        coordinates.push(c.azimuth);
        coordinates.push(c.branch);
        originals.push(c);
      }
      sample.set_candidate_count(localCount);
    }
    final exclusions:Array<mk_ladder_edge> = [];
    if (blockedEdges != null) {
      for (edge in blockedEdges) {
        if (edge == null || edge.sample < 1 || edge.sample >= problem.samples.length || edge.from < 0
          || edge.to < 0 || edge.from >= problem.samples[edge.sample - 1].candidates.length
          || edge.to >= problem.samples[edge.sample].candidates.length) {
          throw "Blocked ladder edge must address adjacent candidate layers";
        }
        final from = localMaps[edge.sample - 1][edge.from];
        final to = localMaps[edge.sample][edge.to];
        if (from < 0 || to < 0) continue;
        final record = new mk_ladder_edge();
        record.set_struct_size(mk_ladder_edge.byteSize());
        record.set_sample(edge.sample);
        record.set_from_candidate(from);
        record.set_to_candidate(to);
        exclusions.push(record);
      }
    }
    final packingSeconds = profiling ? std.time.Clock.unixTime() - packingStarted : 0.0;
    final costStarted = profiling ? std.time.Clock.unixTime() : 0.0;
    for (i in 0...samples.length) {
      final sample = samples[i];
      for (index in sample.get_first_candidate()...sample.get_first_candidate()
        + sample.get_candidate_count()) {
        costs.push(stateCost == null ? 0.0 : stateCost(i,
          originals[index]));
      }
    }
    final costSeconds = profiling ? std.time.Clock.unixTime() - costStarted : 0.0;
    final nativeStarted = profiling ? std.time.Clock.unixTime() : 0.0;
    final result = MotionKitNative.mk_search_ladder_compact_filtered(request,
      samples,
      joints,
      coordinates,
      costs,
      exclusions);
    if (profiling) {
      println("PROCESS_PATH_LADDER_PROFILE "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("samples", std.json.JsonValue.Integer(std.Int64.ofInt(samples.length))),
          std.json.JsonField("candidates", std.json.JsonValue.Integer(std.Int64.ofInt(originals.length))),
          std.json.JsonField("packetBytes",
            std.json.JsonValue.Integer(std.Int64.ofInt(originals.length * packetCandidateBytes(problem)))),
          std.json.JsonField("packingSeconds", std.json.JsonValue.Number(packingSeconds)),
          std.json.JsonField("stateCostSeconds", std.json.JsonValue.Number(costSeconds)),
          std.json.JsonField("nativeCallSeconds",
            std.json.JsonValue.Number(std.time.Clock.unixTime() - nativeStarted))
        ]))));
    }
    if (result.status == TrajectoryCoreConstants.MK_ERROR_GENERATION) {
      final report = result.out_result;
      return LadderSelection([],
        report.get_cost(),
        report.get_failed_sample(),
        report.get_failed_distance(),
        report.get_failure_kind()
        == 1 ? "no candidates (unreachable or joint limits)" : "no legal edges (jump or disabled states)");
    }
    if (result.status != TrajectoryCoreConstants.MK_OK) throw 'Native structured ladder failed: ${result.status}';
    return LadderSelection([for (index in result.out_indices) originals[index]], result.out_result.get_cost());
  }
}
class LadderSelection {
  public final diagnostic:Null<String>;
  public final closestClearance:Null<materia.robot.manipulation.ClearanceViolation>;
  public function new(public final candidates:Array<LatticeCandidate>,
      public final cost:Float,
      public final failedSample:Int = -1,
      public final failedDistance:Float = 0,
      ?diagnostic:String,
      ?closestClearance:materia.robot.manipulation.ClearanceViolation) {
    this.diagnostic = diagnostic;
    this.closestClearance = closestClearance;
  }
  public function joints():Array<Array<Float>> return [for (candidate in candidates) candidate.q.copy()];
}

/** Approximate corridor optimization; disconnected corridors widen or revert to full search. */
class CoarseSearchOptions {
  public function new(public final sampleStride:Int = 10, public final latticeStride:Int = 4,
      public final radius:Int = 2, public final widenings:Int = 2) {
    if (sampleStride < 1
      || latticeStride < 1 || radius < 1 || widenings < 0 || widenings > 16) {
      throw "Invalid coarse ladder resolution";
    }
  }
}

/** Candidate indices are local to adjacent source layers. */
class BlockedLadderEdge {
  public function new(public final sample:Int, public final from:Int, public final to:Int) {}
}
