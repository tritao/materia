package materia.motion.kinematics;

import materia.motion.path.OrientationPolicy;
import materia.spatial.Transform3;

/** Optional candidate budget, per-sample orientation freedoms and drive limits for `PathRequest`. */
typedef PathRequestOptions = {
  ?maxCandidates:Int,
  ?freedoms:Array<OrientationPolicy>,
  ?drives:PathDriveLimits
}

/**
 * What `KinematicsSolver.solvePath` is asked for: one joint configuration
 * per sample of a Cartesian path (`poses` at `distances`), starting at
 * `startQ`, no joint moving more than `maxJump` between neighbouring
 * samples. A search weighs each joint's motion by `1 / velocity` (its speed
 * limit) and keeps at most `maxCandidates` configurations per sample.
 */
class PathRequest {
  public final startQ:Array<Float>;
  public final maxJump:Array<Float>;
  public final velocity:Array<Float>;
  public final maxCandidates:Int;
  public final drives:Null<PathDriveLimits>;
  /** One hard orientation policy per sample. */
  public final freedoms:Array<OrientationPolicy>;

  public function new(public final distances:Array<Float>,
      public final poses:Array<Transform3>,
      startQ:Array<Float>,
      public final tolerance:IkTolerance,
      maxJump:Array<Float>,
      velocity:Array<Float>,
      ?options:PathRequestOptions) {
    final maxCandidates = options?.maxCandidates ?? 32;
    final freedoms = options?.freedoms;
    final drives = options?.drives;
    if (distances == null || poses == null
      || distances.length != poses.length || distances.length == 0 || startQ == null || tolerance == null
      || maxJump == null || velocity == null || maxJump.length != startQ.length || velocity.length != startQ.length
      || maxCandidates < 1) {
      throw "A path request needs aligned samples, a start, a tolerance and per-joint limits";
    }
    this.maxCandidates = maxCandidates;
    this.startQ = startQ.copy();
    this.maxJump = maxJump.copy();
    this.velocity = velocity.copy();
    if (drives != null && (drives.acceleration.length != startQ.length || drives.feed.length
      != poses.length)) {
      throw "Drive refinement limits must match path samples and compiled joints";
    }
    this.drives = drives;
    if (freedoms != null && freedoms.length != poses.length) throw "Path freedoms must align with pose samples";
    this.freedoms = freedoms?.copy() ?? [for (_ in poses) OrientationPolicy.Interpolated];
    for (freedom in this.freedoms) {
      if (freedom == null) throw "Path freedom cannot be null";
    }
  }

  /**
   * Each sample solved from the previous one: `startQ`, then `solvePose`
   * seeded by the last answer. A sample that does not solve, and every one
   * after it, is null (the caller reports where the path became unreachable).
   */
  public function followPointByPoint(solver:KinematicsSolver):Array<Null<Array<Float>>> {
    final result:Array<Null<Array<Float>>> = [startQ.copy()];
    var previous:Null<Array<Float>> = startQ;
    for (index in 1...poses.length) {
      final seed:Null<Array<Float>> = previous;
      final solved = seed == null ? null : solver.solvePose(poses[index], seed, tolerance, freedoms[index]);
      result.push(solved);
      previous = solved;
    }
    return result;
  }
}
