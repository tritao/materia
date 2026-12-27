package motionkit.planner;

import TrajectoryCore;

/** Joint limits, optional per-span feed caps, and endpoint path speeds. */
class PathTimingLimits {
  public final maxVelocity:Array<Float>;
  public final clockAdmission:Null<trajectorykit.validation.ClockStepAdmission>;
  public final clockReserve:Null<PathTimingClockReserve>;
  public final maxAcceleration:Array<Float>;
  /** Empty means timing does not claim jerk; affine timing requires every joint. */
  public final maxJerk:Array<Float>;
  public final jerkProvenance:Array<String>;
  /** Empty means no authored feed caps; zero in one span means uncapped. */
  public final speedCaps:Array<Float>;
  public final startPathSpeed:Float;
  public final endPathSpeed:Float;
  public final requireFeasiblePath:Bool;
  /** Hard position bounds used during representation refinement; infinite pair is unclaimed. */
  public final positionBounds:Array<{lower:Float, upper:Float}>;

  public function new(maxVelocity:Array<Float>,
      maxAcceleration:Array<Float>,
      ?speedCaps:Array<Float>,
      startPathSpeed:Float = 0.0,
      endPathSpeed:Float = 0.0,
      requireFeasiblePath:Bool = false,
      ?maxJerk:Array<Float>,
      ?jerkProvenance:Array<String>,
      ?positionBounds:Array<{lower:Float, upper:Float}>,
      ?clockAdmission:trajectorykit.validation.ClockStepAdmission,
      ?clockReserve:PathTimingClockReserve) {
    if (maxVelocity == null || maxAcceleration == null
      || maxVelocity.length == 0 || maxVelocity.length > TrajectoryCoreConstants.MK_MAX_JOINTS
      || maxVelocity.length != maxAcceleration.length) {
      throw "Path timing needs matching per-joint limits";
    }
    for (value in maxVelocity) {
      if (!Math.isFinite(value)
        || value <= 0.0) {
        throw "Path timing joint velocity limits must be finite and positive";
      }
    }
    for (value in maxAcceleration) {
      if (!Math.isFinite(value)
        || value <= 0.0) {
        throw "Path timing joint acceleration limits must be finite and positive";
      }
    }
    var jerks = maxJerk?.copy() ?? [];
    var sources = jerkProvenance?.copy() ?? [];
    if (jerks.length != 0 && jerks.length != maxVelocity.length) throw "Path timing needs one jerk ceiling per joint";
    if (sources.length != jerks.length) throw "Path timing jerk ceilings need provenance";
    for (joint in 0...jerks.length) {
      if (!Math.isFinite(jerks[joint])
        || jerks[joint] <= 0.0) {
        throw "Path timing joint jerk limits must be finite and positive";
      }
      if (sources[joint] == null
        || sources[joint].trim() == "") {
        throw "Path timing jerk ceilings need nonempty provenance";
      }
    }
    this.maxJerk = jerks;
    this.jerkProvenance = sources;
    var caps = speedCaps?.copy() ?? [];
    for (value in caps) {
      if (!Math.isFinite(value)
        || value < 0.0) {
        throw "Path timing speed caps must be finite and non-negative";
      }
    }
    if (!Math.isFinite(startPathSpeed) || startPathSpeed < 0.0 || !Math.isFinite(endPathSpeed)
      || endPathSpeed < 0.0) {
      throw "Path timing endpoint speeds must be finite and non-negative";
    }
    if (clockAdmission != null && clockAdmission.jointCount
      != maxVelocity.length) {
      throw "Path clock admission must match every indexed physical and motor row";
    }
    this.clockAdmission = clockAdmission;
    if (clockReserve != null && clockReserve.jointCount
      != maxVelocity.length) {
      throw "Path clock reserve must cover every physical and motor row";
    }
    this.clockReserve = clockReserve;
    this.maxVelocity = maxVelocity.copy();
    this.maxAcceleration = maxAcceleration.copy();
    this.speedCaps = caps;
    this.startPathSpeed = startPathSpeed;
    this.endPathSpeed = endPathSpeed;
    this.requireFeasiblePath = requireFeasiblePath;
    if (positionBounds != null
      && positionBounds.length != maxVelocity.length) {
      throw "Path timing position-bound count must match joints";
    }
    this.positionBounds = positionBounds == null ? [for (_ in maxVelocity) {
      lower: Math.NEGATIVE_INFINITY, upper: Math.POSITIVE_INFINITY
    }] : [for (bound in positionBounds) {
      if (bound == null || (!(Math.isFinite(bound.lower) && Math.isFinite(bound.upper)
        && bound.lower <= bound.upper)
        && !(bound.lower == Math.NEGATIVE_INFINITY && bound.upper == Math.POSITIVE_INFINITY))) {
        throw "Path timing needs finite ordered position bounds or an unclaimed infinite pair";
      }
      {
        lower: bound.lower, upper: bound.upper
      };
    }];
  }
}
