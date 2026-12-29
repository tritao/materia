import materia.motion.kinematics.IkTolerance;
import materia.motion.path.PoseMath;
import std.json.JsonObject;

/** The chosen branches, null when no pair is clear, and the record of the search. */
typedef OutfeedSelection = {
  var clearance:Null<Array<Float>>;
  var approach:Null<Array<Float>>;
  var report:JsonObject;
}

/** Select compatible clearance/approach IK branches for the same physical targets. */
class OriginalOutfeedBranches {
  static function distance(a:Array<Float>, b:Array<Float>):Float {
    var d = 0.0;
    for (i in 0...6) d += (a[i] - b[i]) * (a[i] - b[i]);
    return d;
  }
  static function options(solver:ReferenceKinematics,
      q:Array<Float>,
      worlds:Array<materia.robot.collision.CollisionClearance>):Array<Array<Float>> {
    final wanted = solver.forward(q);
    final out:Array<Array<Float>> = [];
    for (candidate in solver.sampleCandidates(wanted, 16, IkTolerance(1e-6, 1e-6, 400, 0.005))) {
      var bounded = true;
      for (v in candidate) {
        if (!Math.isFinite(v) || v < -Math.PI || v > Math.PI) bounded = false;
      }
      if (!bounded) continue;
      final actual = solver.forward(candidate);
      if (PoseMath.distance(actual,
        wanted) > 1e-6 || PoseMath.angle(actual, wanted) > 1e-6) {
        throw "Outfeed branch IK residual";
      }
      var clear = true;
      for (world in worlds) {
        if (world.violation(candidate) != null) {
          clear = false;
          break;
        }
      }
      if (clear) out.push(candidate);
    }
    return out;
  }
  public static function select(solver:ReferenceKinematics,
      start:Array<Float>,
      clearance:Array<Float>,
      approach:Array<Float>,
      worlds:Array<materia.robot.collision.CollisionClearance>):OutfeedSelection {
    final upper = options(solver, clearance, worlds);
    final lower = options(solver, approach, worlds);
    upper.sort((a,
      b) -> if (distance(start, a) < distance(start, b)) -1 else if (distance(start, a) > distance(start, b)) 1 else 0);
    var checks = 0;
    final failures:Array<JsonObject> = [];
    for (a in upper) {
      final near = lower.copy();
      near.sort((c, d) -> if (distance(a, c) < distance(a, d)) -1 else if (distance(a, c) > distance(a, d)) 1 else 0);
      for (b in near.slice(0, 2)) {
        final descent = CellRegistration.curveReview(worlds, [a, b]);
        checks++;
        if (!descent.clear) {
          failures.push(StudyReport.row(["leg" => "descent", "proof" => descent]));
          continue;
        }
        final transfer = CellRegistration.curveReview(worlds, [start, a]);
        checks++;
        if (transfer.clear) {
          return {
            clearance: a,
            approach: b,
            report: StudyReport.row([
              "clearance" => a,
              "approach" => b,
              "clearanceCandidates" => upper.length,
              "approachCandidates" => lower.length,
              "checks" => checks,
              "transfer" => transfer,
              "descent" => descent,
              "clearancePositionError" => PoseMath.distance(solver.forward(a), solver.forward(clearance)),
              "clearanceAngleError" => PoseMath.angle(solver.forward(a), solver.forward(clearance)),
              "approachPositionError" => PoseMath.distance(solver.forward(b), solver.forward(approach)),
              "approachAngleError" => PoseMath.angle(solver.forward(b), solver.forward(approach)),
              "scope"
                => "Same Cartesian target frames; both segments continuously checked in all four closed-door holding states"
            ])
          };
        }
        failures.push(StudyReport.row(["leg" => "transfer", "proof" => transfer]));
      }
    }
    return {
      clearance: null,
      approach: null,
      report: StudyReport.row([
        "clearance" => null,
        "approach" => null,
        "clearanceCandidates" => upper.length,
        "approachCandidates" => lower.length,
        "checks" => checks,
        "failures" => failures
      ])
    };
  }
}
