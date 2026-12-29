package materia.process;

import materia.spatial.Pose2;

/** A parking pose supplied by the CAD-derived candidate generator. */
class WeldStationCandidate {
  public function new(public final id:String, public final pose:Pose2) {
    if (id == null || id == "" || pose == null) throw "A welding station requires an id and pose";
  }
}

/** Stations in navigation order, with each required seam assigned exactly once. */
class WeldStationPlan {
  public final stations:Array<WeldStationCandidate>;
  public final seams:Array<Array<String>>;
  public function new(stations:Array<WeldStationCandidate>, seams:Array<Array<String>>, public final travelCost:Float) {
    this.stations = stations.copy();
    this.seams = [for (group in seams) group.copy()];
  }
}

/** A complete scheduled station group failed after its individual seam checks passed. */
class WeldStationPlanFailure {
  public final seams:Array<String>;
  public function new(public final stationId:String, seams:Array<String>, public final reason:String) {
    if (stationId == null || stationId == "" || seams == null || seams.length == 0 || reason == null
      || reason == "") {
      throw "A station-plan failure needs a station, assigned seams and a reason";
    }
    this.seams = seams.copy();
  }
}

/**
 * Exact minimum station cover over a finite candidate set, then minimum directed route cost.
 * Access must check the complete weld motion at its torch angles, including entry and exit.
 * Route cost comes from navigation; null means no route. This policy owns neither CAD nor IK.
 * The caller orders weld runs within each returned station using the existing weld planner.
 */
class WeldStationPlanner {
  /**
   * Use a conservative cheap screen first, then prove only the selected coverage edges.
   * The screen may reject only when it establishes that the motion is impossible.
   * A null screen result is provisional; it never substitutes for the full motion check.
   * Failed edges are removed and selection repeats. A successful optimistic minimum cover is
   * also a minimum proven cover: rejecting other provisional edges cannot improve its count/cost.
   */
  public static function verified(required:Array<String>,
      candidates:Array<WeldStationCandidate>,
      start:Pose2,
      screen:(WeldStationCandidate, String) -> Null<String>,
      verify:(WeldStationCandidate, String) -> Null<String>,
      route:(Pose2, Pose2) -> Null<Float>,
      ?verifyPlan:(WeldStationPlan) -> Null<WeldStationPlanFailure>):WeldStationPlan {
    if (screen == null || verify == null) throw "Verified station planning requires a screen and full motion check";
    return StationVerification(screen, verify, verifyPlan).solve(required, candidates, start, route);
  }

  public static function plan(required:Array<String>,
      candidates:Array<WeldStationCandidate>,
      start:Pose2,
      access:(WeldStationCandidate, String) -> Null<String>,
      route:(Pose2, Pose2) -> Null<Float>):WeldStationPlan {
    if (required == null || candidates == null || start == null || access == null
      || route == null) {
      throw "Station planning requires seams, candidates, start, access and navigation";
    }
    final names = Map<String, Bool>();
    for (name in required) {
      if (name == null || name == "" || names.exists(name)) throw "Station seams must have unique nonempty names";
      names.set(name, true);
    }
    final ids = Map<String, Bool>();
    for (candidate in candidates) {
      if (candidate == null || ids.exists(candidate.id)) throw "Station candidates must have unique ids";
      ids.set(candidate.id, true);
    }
    if (required.length == 0) return WeldStationPlan([], [], 0);
    return StationSearch(required, candidates, start, access, route).solve();
  }
}

private class StationVerification {
  final screened:Map<String, Map<String, Null<String>>> = Map();
  final verified:Map<String, Map<String, Null<String>>> = Map();

  public function new(final screen:(WeldStationCandidate, String) -> Null<String>,
      final verify:(WeldStationCandidate, String) -> Null<String>,
      final verifyPlan:Null<(WeldStationPlan) -> Null<WeldStationPlanFailure>>) {}

  function results(table:Map<String, Map<String, Null<String>>>, id:String):Map<String, Null<String>> {
    final found = table.get(id);
    if (found != null) return found;
    final made:Map<String, Null<String>> = Map();
    table.set(id, made);
    return made;
  }

  function access(station:WeldStationCandidate, seam:String):Null<String> {
    final full = results(verified, station.id);
    if (full.exists(seam)) return full.get(seam);
    final cheap = results(screened, station.id);
    if (!cheap.exists(seam)) cheap.set(seam, screen(station, seam));
    return cheap.get(seam);
  }

  public function solve(required:Array<String>,
      candidates:Array<WeldStationCandidate>,
      start:Pose2,
      route:(Pose2, Pose2) -> Null<Float>):WeldStationPlan {
    while (true) {
      final plan = WeldStationPlanner.plan(required, candidates, start, access, route);
      var complete = true;
      for (index in 0...plan.stations.length) {
        final station = plan.stations[index];
        final full = results(verified, station.id);
        for (seam in plan.seams[index]) {
          if (!full.exists(seam)) full.set(seam, verify(station, seam));
          if (full.get(seam) != null) complete = false;
        }
      }
      if (complete) {
        if (verifyPlan == null) return plan;
        final failure = verifyPlan(plan);
        if (failure == null) return plan;
        var stationIndex = -1;
        for (index in 0...plan.stations.length) {
          if (plan.stations[index].id == failure.stationId) stationIndex = index;
        }
        if (stationIndex < 0) throw "Station-plan verification rejected a station outside the proposed plan";
        final full = results(verified, failure.stationId);
        var rejected = 0;
        for (seam in failure.seams) {
          if (!plan.seams[stationIndex].contains(seam))
            throw 'Station-plan verification rejected unassigned seam "$seam"';
          if (full.get(seam) == null) {
            full.set(seam, failure.reason);
            rejected++;
          }
        }
        if (rejected == 0) throw "Station-plan verification must reject at least one currently valid assigned seam";
      }
    }
  }
}

private class StationSearch {
  final required:Array<String>;
  final candidates:Array<WeldStationCandidate>;
  final covers:Array<Array<Bool>> = [];
  final costs:Map<String, Null<Float>> = Map();
  var best:Array<Int> = [];
  var bestCost:Float = Math.POSITIVE_INFINITY;

  public function new(required:Array<String>,
      candidates:Array<WeldStationCandidate>,
      final start:Pose2,
      access:(WeldStationCandidate, String) -> Null<String>,
      final route:(Pose2, Pose2) -> Null<Float>) {
    this.required = required.copy();
    this.candidates = candidates.copy();
    final failures:Array<Array<String>> = [for (_ in required) []];
    for (candidate in candidates) {
      final covered:Array<Bool> = [];
      for (index in 0...required.length) {
        final problem = access(candidate, required[index]);
        covered.push(problem == null);
        if (problem != null) failures[index].push(candidate.id + ": " + problem);
      }
      covers.push(covered);
    }
    for (index in 0...required.length) {
      var reachable = false;
      for (coverage in covers) {
        if (coverage[index]) reachable = true;
      }
      if (!reachable) throw 'No welding station covers ${required[index]}: ${failures[index].join("; ")}';
    }
  }

  static function checkedCost(value:Null<Float>):Null<Float> {
    if (value != null && (!Math.isFinite(value)
      || value < 0)) {
      throw "Navigation route costs must be finite and nonnegative, or null for unreachable";
    }
    return value;
  }

  function edgeCost(from:Int, to:Int):Null<Float> {
    final key = '$from>$to';
    if (!costs.exists(key)) {
      costs.set(key,
        checkedCost(route(from < 0 ? start : candidates[from].pose, candidates[to].pose)));
    }
    return costs.get(key);
  }

  public function solve():WeldStationPlan {
    for (size in 1...candidates.length + 1) {
      subsets(size);
      if (best.length > 0) {
        final assigned = Map<String, Bool>();
        final groups:Array<Array<String>> = [];
        for (index in best) {
          final group:Array<String> = [];
          for (seam in 0...required.length) {
            if (covers[index][seam] && !assigned.exists(required[seam])) {
              group.push(required[seam]);
              assigned.set(required[seam], true);
            }
          }
          groups.push(group);
        }
        return WeldStationPlan([for (index in best) candidates[index]], groups, bestCost);
      }
    }
    throw "Welding stations cover the seams but no navigation route visits a complete cover";
  }

  function subsets(size:Int):Void {
    final visited = Map<String, Bool>();

    function search(selected:Array<Int>):Void {
      final keyParts = selected.copy();
      keyParts.sort((a, b) -> std.Comparison.compare(a, b));
      final key = keyParts.join(",");
      if (visited.exists(key)) return;
      visited.set(key, true);

      var complete = true;
      var uncovered = 0;
      var maximumGain = 0;
      var pivot:Null<Array<Int>> = null;
      var pivotCount = candidates.length + 1;
      for (seam in 0...required.length) {
        var alreadyCovered = false;
        for (index in selected) {
          if (covers[index][seam]) {
            alreadyCovered = true;
            break;
          }
        }
        if (alreadyCovered) continue;
        complete = false;
        uncovered++;
        final options:Array<Int> = [];
        for (index in 0...candidates.length) {
          if (!selected.contains(index) && covers[index][seam]) options.push(index);
        }
        if (options.length == 0) return;
        if (options.length < pivotCount) {
          pivot = options;
          pivotCount = options.length;
        }
      }

      if (selected.length == size) {
        if (complete) visit(selected, [], 0);
        return;
      }
      if (candidates.length - selected.length < size - selected.length) return;

      if (complete) {
        // A routeable minimum cover can need a redundant station when smaller covers are
        // disconnected. Enumerate the fillers only after all seam coverage is established.
        for (index in 0...candidates.length) {
          if (!selected.contains(index)) {
            final extended = selected.copy();
            extended.push(index);
            search(extended);
          }
        }
        return;
      }

      for (index in 0...candidates.length) {
        if (!selected.contains(index)) {
          var gain = 0;
          for (seam in 0...required.length) {
            var covered = false;
            for (chosen in selected) {
              if (covers[chosen][seam]) {
                covered = true;
                break;
              }
            }
            if (!covered && covers[index][seam]) gain++;
          }
          maximumGain = Math.max(maximumGain, gain).toInt();
        }
      }
      if (maximumGain == 0 || selected.length + Math.ceil(uncovered / maximumGain) > size) return;

      // Cover the seam with the fewest remaining choices first. The visited set removes
      // duplicate subsets reached through overlapping seam coverage.
      if (pivot == null) return;
      for (index in pivot) {
        final extended = selected.copy();
        extended.push(index);
        search(extended);
      }
    }

    search([]);
  }

  function visit(remaining:Array<Int>, order:Array<Int>, cost:Float):Void {
    if (cost >= bestCost) return;
    if (remaining.length == 0) {
      best = order.copy();
      bestCost = cost;
      return;
    }
    for (index in remaining) {
      final edge = edgeCost(order.length == 0 ? -1 : order[order.length - 1], index);
      if (edge == null) continue;
      final pending = remaining.copy();
      pending.remove(index);
      final extended = order.copy();
      extended.push(index);
      visit(pending, extended, cost + edge);
    }
  }
}
