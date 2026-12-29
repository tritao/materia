package materia.motion.robot;

import materia.robot.model.JointSwitch;

/** Drive limits, travel range, overtravel and home coordinate for a homing axis. */
typedef HomingAxisLimits = {
  velocity:Float,
  acceleration:Float,
  lower:Float,
  upper:Float,
  overtravel:Float,
  home:Float
}

/** Optional dynamics, capture limits and drive resolution for a homing axis. */
typedef HomingAxisOptions = {
  ?dynamics:HomingDynamics,
  ?maximumCaptureOverrun:Float,
  ?captureSpeedLimit:Float,
  ?positionResolution:Float
}

/** Physical limits and home switches for one independent coordinate, in SI units. */
class HomingAxis {
  public final acceleration:Float;
  public final switches:Array<JointSwitch>;
  public final seekSpeed:Float;
  public final latchSpeed:Float;
  public final backoffSpeed:Float;
  public final capturedApproachSpeed:Float;
  public final dynamics:HomingDynamics;
  public final releaseSearchDistance:Float;
  public final releaseDistance:Float;
  public final maximumTravel:Float;
  /**
    Where the axis rests after homing: the authored home, the same coordinate every other part of the motion system
    knows as the axis's home (`MotionAxis.homePosition`). A drive that comes to rest a step past a home on a travel limit
    is admitted by the plan validator's start rule, not by moving the home.
   **/
  public final home:Float;
  public final positionTolerance:Float;
  public final lowerTravel:Float;
  public final upperTravel:Float;

  public function new(public final id:String,
      public final joint:Int,
      switches:Array<JointSwitch>,
      limits:HomingAxisLimits,
      public final timestep:Float,
      ?options:HomingAxisOptions) {
    if (id == null || id == "" || joint < 0
      || switches == null || switches.length == 0 || limits == null) {
      throw "Homing axis requires an ID, joint, limits and physical home switches";
    }
    final velocity = limits.velocity;
    final acceleration = limits.acceleration;
    final lower = limits.lower;
    final upper = limits.upper;
    final overtravel = limits.overtravel;
    final home = limits.home;
    final dynamics = options?.dynamics;
    final maximumCaptureOverrun = options?.maximumCaptureOverrun;
    final captureSpeedLimit = options?.captureSpeedLimit;
    final positionResolution = options?.positionResolution ?? 0.0;
    this.acceleration = acceleration;
    for (value in [velocity, acceleration, overtravel, timestep]) {
      if (!Math.isFinite(value)
        || value <= 0) {
        throw "Homing drive limits and timing must be finite and positive";
      }
    }
    if (!Math.isFinite(lower) || !Math.isFinite(upper) || upper <= lower
      || !Math.isFinite(home) || home < lower || home > upper) {
      throw "Homing axis has invalid travel/home";
    }
    this.switches = switches.copy();
    this.home = home;
    if (switches[0] == null) throw "Homing has a null home switch";
    lowerTravel = lower - overtravel;
    upperTravel = upper + overtravel;
    final side = switches[0].side;
    var margin = overtravel;
    var release = 0.0;
    var precision = Math.POSITIVE_INFINITY;
    for (contact in switches) {
      if (contact == null || contact.role != "home" || contact.joint != switches[0].joint
        || contact.side != side) {
        throw "One homing coordinate needs home switches on the same joint and side";
      }
      final beforeStop = side < 0 ? contact.trip - (lower - overtravel) : upper + overtravel - contact.trip;
      margin = Math.min(margin, beforeStop - contact.repeatability);
      release = Math.max(release, contact.hysteresis + 2 * contact.repeatability);
      if (contact.repeatability > 0) precision = Math.min(precision, contact.repeatability);
    }
    if (!(margin > 0)) throw "Home switch leaves no braking distance before the end stop";
    if (!Math.isFinite(positionResolution)
      || positionResolution < 0.0) {
      throw "Homing drive resolution must be finite and non-negative";
    }
    if (!Math.isFinite(precision)) precision = 1e-6;
    // Two owner periods for command admission and one for a fresh switch observation.
    // The jerk limit is an explicit planning policy until a drive supplies a tighter limit.
    this.dynamics = dynamics ?? HomingDynamics(acceleration,
      acceleration / timestep, 3 * timestep, timestep);
    if (this.dynamics.acceleration > acceleration
      || this.dynamics.timestep != timestep) {
      throw "Homing dynamics must respect the physical drive and owner period";
    }
    seekSpeed = this.dynamics.speedForRoom(margin, velocity);
    latchSpeed = Math.min(seekSpeed, precision / timestep * 0.25);
    releaseDistance = Math.max(release, Math.max(precision * 4, positionResolution * 2));
    // Finite backoff plans decelerate at their endpoint; they need no release-triggered stop.
    backoffSpeed = seekSpeed;
    // One coordinate may use the available end-stop room. Independent side holds
    // additionally need an authored racking budget; otherwise retain sampled speed.
    if (maximumCaptureOverrun != null && (!Math.isFinite(maximumCaptureOverrun)
      || maximumCaptureOverrun <= 0)) {
      throw "Captured-edge overrun budget must be finite and positive";
    }
    final captureRoom = maximumCaptureOverrun == null
      ? margin : Math.min(margin, maximumCaptureOverrun - 2 * precision);
    if (captureSpeedLimit != null && (!Math.isFinite(captureSpeedLimit)
      || captureSpeedLimit <= 0)) {
      throw "Homing capture speed cap must be finite and positive";
    }
    final capturedSpeed = if (switches.length > 1
      && maximumCaptureOverrun == null) latchSpeed else if (captureRoom > 0) this.dynamics.speedForRoom(captureRoom,
      seekSpeed) else latchSpeed;
    capturedApproachSpeed = captureSpeedLimit == null ? capturedSpeed : Math.min(capturedSpeed, captureSpeedLimit);
    // A sampled closing observation may already be past the switch by one owner interval.
    releaseSearchDistance = releaseDistance + release + seekSpeed * timestep;
    maximumTravel = upper - lower + 2 * overtravel;
    if (!Math.isFinite(maximumTravel) || !Math.isFinite(seekSpeed) || seekSpeed <= 0 || !Math.isFinite(latchSpeed)
      || latchSpeed <= 0 || !Math.isFinite(backoffSpeed) || backoffSpeed <= 0 || !Math.isFinite(capturedApproachSpeed)
      || capturedApproachSpeed <= 0) {
      throw "Homing derived travel/speeds must be finite and positive";
    }
    positionTolerance = precision + positionResolution;
  }
}
