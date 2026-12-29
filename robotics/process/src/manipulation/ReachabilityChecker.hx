package materia.process.manipulation;

import materia.process.path.Toolpath;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.IKResult;
import materia.robot.manipulation.IkOptions;
import materia.robot.manipulation.IkOptions.IkMethod;
import materia.robot.manipulation.KinematicGroup;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Transform3;

/** Optional IK solver tolerances and tool-clearance settings for `ReachabilityChecker.check`. */
typedef ReachabilityCheckOptions = {
  ?positionTolerance:Float,
  ?orientationTolerance:Float,
  ?maxIterations:Int,
  ?damping:Float,
  ?toolClearance:CollisionClearance,
  ?toolJointStep:Float,
  ?maxToolStep:Float,
  ?checkApproach:Bool
}

/**
 * Outcome of `ReachabilityChecker.check`: the fraction of a `Toolpath`'s
 * points a `Manipulator` could reach from one base placement, the index of
 * the first unreachable point (`-1` if every point converged), and the
 * final joint solution attempted (converged or not), so a caller can seed a
 * following check with it.
 */
class ReachabilityResult {
  public final finalQ:Array<Float>;

  public function new(public final reachableFraction:Float, public final firstFailureIndex:Int, finalQ:Array<Float>) {
    this.finalQ = finalQ.copy();
  }

  public function fullyReachable():Bool return firstFailureIndex < 0;
}

/**
 * For one candidate base placement (folded into `base_T_work`, the
 * manipulator chain's base frame to the toolpath's own frame), solves IK for
 * every point of a `Toolpath` segment, seeded by continuation from the
 * previous point, and reports the reachable fraction rather than aborting
 * at the first failure.
 */
class ReachabilityChecker {
  /**
   * Solves the pose a tool starts a path from, with the arm at `seed`. That pose is far from the seed (the arm unfolds from its
   * rest posture to the work), which is what the reaching method is for: tracking steps from a nearby seed, and from here it
   * can stall at a joint limit or wind a joint a full turn to the same pose, depending on millimetres of base error. Planning
   * (`check`) and running a plan (`SurfacePlanRunner`) both solve it here, so the one that calls a pose reachable is the one
   * that reaches it.
   */
  public static function solveApproach(manipulator:KinematicGroup,
      target:Transform3,
      seed:Array<Float>,
      positionTolerance:Float = 1e-4,
      orientationTolerance:Float = 1e-3,
      maxIterations:Int = 100,
      damping:Float = 0.02):IKResult {
    final options = IkOptions(positionTolerance, orientationTolerance, maxIterations, damping);
    options.method = IkMethod.Reaching;
    return manipulator.solve(target, seed, options);
  }

  public static function check(manipulator:Manipulator,
      toolpath:Toolpath,
      base_T_work:Transform3,
      seed:Array<Float>,
      ?options:ReachabilityCheckOptions):ReachabilityResult {
    final positionTolerance = options?.positionTolerance ?? 1e-4;
    final orientationTolerance = options?.orientationTolerance ?? 1e-3;
    final maxIterations = options?.maxIterations ?? 100;
    final damping = options?.damping ?? 0.02;
    final toolClearance = options?.toolClearance;
    final toolJointStep = options?.toolJointStep;
    final maxToolStep = options?.maxToolStep ?? 0.005;
    final checkApproach = options?.checkApproach ?? false;
    if (manipulator == null || toolpath == null
      || base_T_work == null) {
      throw "Reachability check requires a manipulator, toolpath, and base_T_work transform";
    }
    if (seed == null) throw "Reachability check requires a seed joint configuration";

    // Seeding continues from the last *converged* solution, not a failed
    // attempt's wandering final iterate: a point beyond reach can leave the
    // solver far from any good configuration, which would otherwise poison
    // the seed for every following (possibly reachable) point.
    var seedQ = seed.copy();
    var lastQ = seed.copy();
    var reachableCount = 0;
    var firstFailure = -1;
    for (index in 0...toolpath.points.length) {
      final point = toolpath.points[index];
      final target = base_T_work.compose(point.work_T_tcp);
      // The first point is the approach from the seed posture; the following ones continue from the previous solution.
      final ik = index == 0 ? solveApproach(manipulator,
        target,
        seedQ,
        positionTolerance,
        orientationTolerance,
        maxIterations,
        damping) : manipulator.solve(target,
        seedQ,
        IkOptions(positionTolerance, orientationTolerance, maxIterations, damping));
      lastQ = ik.q;
      final clear = ik.converged && (toolClearance == null
        || (reachableCount == 0 && !checkApproach ? toolClearance.violation(ik.q) == null : toolClearance.sweep(seedQ,
        ik.q,
        false,
        toolJointStep ?? toolClearance.jointStep(seedQ, ik.q, maxToolStep)) == null));
      if (clear) {
        reachableCount++;
        seedQ = ik.q;
      } else if (firstFailure < 0) firstFailure = index;
    }
    final total = toolpath.points.length;
    final fraction = total == 0 ? 1.0 : reachableCount / total;
    return ReachabilityResult(fraction, firstFailure, lastQ);
  }
}
