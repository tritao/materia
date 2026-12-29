package materia.motion.robot;

import materia.motion.kinematics.IkTolerance;
import materia.motion.path.OrientationPolicy;
import materia.motion.robot.AnalyticIk.AnalyticBranch;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Explicit fallback for geometry without a supported analytic family.
 * Numeric branch IDs identify seeds, not persistent geometric branches.
 */
class NumericBranchIk implements AnalyticIk {
  public final diagnostic:String;
  final tolerance:IkTolerance;
  final fixedSeeds:Array<Array<Float>>;

  public function new(public final group:KinematicGroup, reason:String, ?tolerance:IkTolerance) {
    if (group == null || reason == null || reason.trim()
      == "") {
      throw "Numeric fallback requires a group and an unsupported-family diagnostic";
    }
    diagnostic = "Unsupported analytic family: " + reason + "; using multi-seed numeric IK";
    this.tolerance = tolerance ?? IkTolerance();
    final n = group.group.count();
    final centre = [for (i in 0...n) {
      final limits = group.group.limitsOf(i);
      (Math.isFinite(limits.lower)
        && Math.isFinite(limits.upper) && limits.lower < limits.upper) ? (limits.lower + limits.upper) * 0.5 : 0.0;
    }];
    fixedSeeds = [centre];
    for (i in 0...n) {
      if (!group.external[i]) {
        for (fraction in [0.2, 0.8]) {
          final q = centre.copy();
          final limits = group.group.limitsOf(i);
          q[i] = if (Math.isFinite(limits.lower) && Math.isFinite(limits.upper) && limits.lower < limits.upper)
            limits.lower + fraction * (limits.upper - limits.lower) else if (fraction < 0.5) -Math.PI else Math.PI;
          fixedSeeds.push(q);
        }
      }
    }
  }
  public function family():String return "numeric-fallback";
  public function jointCount():Int return group.group.count();
  public function forward(q:Array<Float>):Transform3 return group.tcpPose(q);
  public function branches(target:Transform3,
      seed:Array<Float>, ?freedom:OrientationPolicy):Array<AnalyticBranch> return branchesFromNeighbours(target,
    [seed],
    seed,
    freedom);

  /** Neighbour seeds precede the deterministic fixed set; external coordinates stay held. */
  public function branchesFromNeighbours(target:Transform3,
      neighbours:Array<Array<Float>>,
      cell:Array<Float>,
      ?freedom:OrientationPolicy,
      includeFixedSeeds:Bool = true,
      ?heldJoints:Array<Int>):Array<AnalyticBranch> {
    if (target == null || cell == null || cell.length != jointCount()
      || neighbours == null) {
      throw "Numeric fallback requires a target, neighbours and complete lattice cell";
    }
    final held = [for (i in 0...jointCount()) if (group.external[i]) i];
    if (heldJoints != null) {
      for (j in heldJoints) {
        if (j < 0 || j >= jointCount()) throw "Numeric held joint lies outside the group";
        if (!held.contains(j)) held.push(j);
      }
    }
    for (i in 0...jointCount()) {
      if (!Math.isFinite(cell[i])) throw "Numeric fallback seed must be finite";
      if (group.external[i]) {
        final bounds = group.group.limitsOf(i);
        if (cell[i] < bounds.lower || cell[i] > bounds.upper) return [];
      }
    }
    final answers:Array<AnalyticBranch> = [];
    final seeds = includeFixedSeeds ? neighbours.concat(fixedSeeds) : neighbours;
    final task = ToolFreedom.of(target, freedom, tolerance.orientation);
    final attempted = Map<String, Array<Array<Float>>>();
    for (index in 0...seeds.length) {
      if (seeds[index] == null || seeds[index].length != jointCount()) throw "Numeric fallback neighbour is incomplete";
      final q = seeds[index].copy();
      for (i in held) q[i] = cell[i];
      // Holding a cell can collapse neighbour seeds that differed only in
      // external coordinates. Solve each exact resulting seed once, preserving
      // its first original index and every distinct internal configuration.
      final key = [for (v in q) '$v'].join(",");
      var bucket = attempted.get(key);
      var repeated = false;
      if (bucket != null) {
        for (previous in bucket) {
          var same = true;
          for (j in 0...q.length) {
            if (previous[j] != q[j]) same = false;
          }
          if (same) repeated = true;
        }
      }
      if (repeated) continue;
      if (bucket == null) {
        bucket = [];
        attempted.set(key, bucket);
      }
      bucket.push(q.copy());
      final options = task.options(tolerance);
      options.held = held;
      options.heldValues = [for (i in held) cell[i]];
      final solved = group.solve(Transform3.from(Vec3(task.target.x, task.target.y, task.target.z),
        Quat(task.target.qx, task.target.qy, task.target.qz, task.target.qw)),
        q,
        options);
      if (!solved.converged) continue;
      var duplicate = false;
      for (answer in answers) {
        var distance = 0.0;
        for (i in 0...jointCount()) distance += Math.pow(answer.q[i] - solved.q[i], 2);
        if (Math.sqrt(distance) < tolerance.candidateSeparation) duplicate = true;
      }
      if (!duplicate) answers.push(AnalyticBranch(solved.q, index, false, false));
    }
    return answers;
  }
}
