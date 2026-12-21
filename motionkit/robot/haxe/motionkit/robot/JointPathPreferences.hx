package motionkit.robot;

import motionkit.path.PoseMath;
import robotkit.manipulation.KinematicGroup;
import spatialkit.Transform3;

/** Immutable request preferences; FK always uses the planning worker's group.
 * A preference is a cost per metre of path, so resampling a path does not
 * change how strongly it is preferred. */
class JointPathPreferences {
  /** Weight of one rad² of posture or orientation departure held over one
   * metre; equal to one per sample at the weld planners' 2 mm step. */
  public static inline final PER_METRE = 500.0;
  /** A limit clearance shortfall outweighs a comfort departure of the same size. */
  public static inline final CLEARANCE = 10.0;
  final posture:Null<Array<Float>>;
  /** Posture is the arm's: external axes stay free to bring the work to it. */
  final external:Array<Bool>;
  final orientation:Null<Transform3>;
  final preferTarget:Bool;
  /** Per arm joint, the positions inside which a limit's clearance falls short; null without clearance. */
  final clearedLower:Null<Array<Float>>;
  final clearedUpper:Null<Array<Float>>;

  public function new(source:ManipulatorKinematics) {
    posture = source.preferredPosture == null ? null : source.preferredPosture.copy();
    external = source.manipulator.external.copy();
    if (posture != null) {
      if (posture.length != source.jointCount()) throw "Preferred posture must match compiled joints";
      for (value in posture) if (!Math.isFinite(value)) throw "Preferred posture must be finite";
    }
    var pose = source.preferredOrientation;
    orientation = pose == null ? null : new Transform3(pose.x, pose.y, pose.z, pose.qx, pose.qy, pose.qz, pose.qw);
    preferTarget = source.preferTargetOrientation;
    var clearance = source.limitClearance;
    if (clearance == null) {
      clearedLower = null;
      clearedUpper = null;
      return;
    }
    if (clearance.length != source.jointCount()) throw "Limit clearance must match compiled joints";
    var group = source.manipulator.group;
    clearedLower = [];
    clearedUpper = [];
    for (joint in 0...clearance.length) {
      var value = clearance[joint], limit = group.limitsOf(joint);
      if (!Math.isFinite(value) || value < 0) throw "Limit clearance must be finite and nonnegative";
      var cleared = !external[joint] && value > 0 && limit.lower < limit.upper;
      clearedLower.push(cleared ? limit.lower + value : Math.NEGATIVE_INFINITY);
      clearedUpper.push(cleared ? limit.upper - value : Math.POSITIVE_INFINITY);
    }
  }

  /** The preferred position of an arm joint; null for an external axis or without a posture. */
  public function armPosture(joint:Int):Null<Float>
    return posture == null || external[joint] ? null : posture[joint];

  /** Where an arm joint's limit clearance starts to fall short, below and above; null without clearance. */
  public function armClearance(joint:Int):Null<{lower:Float, upper:Float}>
    return clearedLower == null || !Math.isFinite(clearedLower[joint]) ? null
      : {lower: clearedLower[joint], upper: clearedUpper[joint]};

  /** The preferred tool orientation at a task target, if any. */
  public function orientationAt(target:Transform3):Null<Transform3>
    return orientation == null && preferTarget ? target : orientation;

  public function cost(group:KinematicGroup, target:Transform3, q:Array<Float>):Float {
    return postureCost(q) + orientationCost(group, target, q);
  }

  function postureCost(q:Array<Float>):Float {
    var value = 0.0;
    if (posture != null) for (joint in 0...q.length) if (!external[joint]) {
      var delta = q[joint] - posture[joint];
      value += delta * delta;
    }
    if (clearedLower != null) for (joint in 0...q.length) {
      var below = Math.max(0.0, clearedLower[joint] - q[joint]),
        above = Math.max(0.0, q[joint] - clearedUpper[joint]);
      value += CLEARANCE * (below * below + above * above);
    }
    return value;
  }

  function orientationCost(group:KinematicGroup, target:Transform3, q:Array<Float>):Float {
    var value = 0.0;
    var desired = orientation == null && preferTarget ? target : orientation;
    if (desired != null) {
      var fk = group.tcpPose(q);
      var reached = new Transform3(fk.translation.x,
        fk.translation.y,
        fk.translation.z,
        fk.rotation.x,
        fk.rotation.y,
        fk.rotation.z,
        fk.rotation.w);
      var angle = PoseMath.angle(reached, desired);
      value += angle * angle;
    }
    return value;
  }

  /** Exact analytic branches and physical turns share one task orientation
   * per lattice cell (their native FK witnesses are within 1e-9). Posture and
   * caller costs still use every physical joint vector independently. */
  public function forProblem(group:KinematicGroup, problem:CandidateProblem):(Int,
    motionkit.robot.CartesianCandidateSampler.LatticeCandidate) -> Float {
      var distances = problem.request.distances;
      var share = [for (i in 0...distances.length) sampleWeight(distances, i)];
      var perSample = perSampleCost(group, problem);
      return (sample, candidate) -> share[sample] * perSample(sample, candidate);
    }

  /** A sample's preference weight: it stands for half the path to each neighbour. */
  public static function sampleWeight(distances:Array<Float>, sample:Int):Float {
    var n = distances.length;
    return PER_METRE * ((sample > 0 ? distances[sample] - distances[sample - 1] : 0)
      + (sample + 1 < n ? distances[sample + 1] - distances[sample] : 0)) / 2;
  }

  function perSampleCost(group:KinematicGroup, problem:CandidateProblem):(Int,
    motionkit.robot.CartesianCandidateSampler.LatticeCandidate) -> Float {
      var analytic = problem.family == "EAIK"
        || problem.family == "XYZ" || problem.family == "XYZ+C" || problem.family == "XYZ+C+A";
      var cells = 1.0 * problem.rollCount * problem.tiltCount * problem.azimuthCount;
      if (!analytic || cells > 2147483647.0) return (sample, candidate) -> cost(group,
        problem.request.poses[sample],
        candidate.q);
      var cache = [for (_ in problem.samples) new Map<Int, Float>()];
      return (sample, candidate) -> {
        var key = candidate.roll
          + problem.rollCount * (candidate.azimuth + problem.azimuthCount * candidate.tilt);
        var angle = cache[sample].get(key);
        if (angle == null) {
          angle = orientationCost(group, problem.request.poses[sample], candidate.q);
          cache[sample].set(key, angle);
        }
        return postureCost(candidate.q) + angle;
      };
    }
}
