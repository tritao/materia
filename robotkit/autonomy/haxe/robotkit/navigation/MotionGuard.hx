package robotkit.navigation;

import robotkit.localization.LocalizationQuality;
import robotkit.localization.LocalizationState;
import robotkit.mobile.Footprint;
import robotkit.mobile.FootprintPoint;
import robotkit.mobile.Twist2;
import robotkit.perception.Obstacle;
import robotkit.perception.PerceptionSnapshot;
import robotkit.safety.StoppingEnvelope;
import spatialkit.Pose2;

/**
 * Software collision-avoidance filter for a path follower. Perception obstacles
 * must be in the localization body or reference frame; other frames stop motion
 * until a frame-aware perception stage transforms them. Moving forward or back,
 * the base slows and stops for what lies in its corridor; a base that is only
 * turning, or held short of an obstacle but asked to turn, is held only by an
 * obstacle within reach of its footprint's turning circle, so it can turn away
 * from one it stopped short of.
 */
class MotionGuard {
  public final navigation:Navigation;
  public final footprint:Footprint;
  public final reactionTimeSeconds:Float;
  public final decelerationMetersPerSecondSquared:Float;
  public final marginMeters:Float;
  public final slowdownDistanceMeters:Float;
  /**
   * The costmap whose dynamic layer the guard judges instead of the latest observation, so it holds for
   * what the costmap remembers (an obstacle behind it, or between two rays) and keeps no memory of its own.
   */
  public final costmap:Null<Costmap2>;
  public var state(default, null):MotionGuardState = Blocked("No perception observation");

  final points:Array<FootprintPoint>;
  var observations:Null<PerceptionSnapshot> = null;
  var attached:Bool = true;

  public function new(navigation:Navigation,
      ?footprint:Footprint,
      ?reactionTimeSeconds:Float = 0.2,
      ?decelerationMetersPerSecondSquared:Float,
      ?marginMeters:Float = 0.1,
      ?slowdownDistanceMeters:Float = 0.5,
      ?costmap:Costmap2) {
    if (navigation == null) throw "MotionGuard requires Navigation";
    var selectedFootprint = footprint == null ? navigation.base.footprint : footprint;
    if (selectedFootprint == null) throw "MotionGuard requires a robot footprint";
    var chosenDeceleration = decelerationMetersPerSecondSquared
      == null ? navigation.base.motionLimits.maxLinearAcceleration : cast decelerationMetersPerSecondSquared;
    if (!Math.isFinite(reactionTimeSeconds) || reactionTimeSeconds < 0.0
      || !Math.isFinite(chosenDeceleration) || chosenDeceleration <= 0.0 || !Math.isFinite(marginMeters)
      || marginMeters < 0.0 || !Math.isFinite(slowdownDistanceMeters) || slowdownDistanceMeters
      < 0.0) throw "MotionGuard requires finite nonnegative margins and positive braking limits";
    this.navigation = navigation;
    this.footprint = cast selectedFootprint;
    this.reactionTimeSeconds = reactionTimeSeconds;
    this.decelerationMetersPerSecondSquared = chosenDeceleration;
    this.marginMeters = marginMeters;
    this.slowdownDistanceMeters = slowdownDistanceMeters;
    this.costmap = costmap;
    points = this.footprint.vertices();
    if (navigation.hasCommandFilter()) throw "Navigation already has a command filter";
    navigation.setCommandFilter(filterCommand);
  }

  /** Updates the obstacle set and advances one navigation control iteration. */
  public function update(perception:PerceptionSnapshot, durationSeconds:Float):MotionGuardState {
    updatePerception(perception);
    navigation.update(durationSeconds);
    return state;
  }

  /** Updates localization and obstacle data from the same robot observation. */
  public function updateObservation(snapshot:robotkit.core.RobotSnapshot,
      perception:PerceptionSnapshot,
      durationSeconds:Float):MotionGuardState {
    updatePerception(perception);
    navigation.updateObservation(snapshot, durationSeconds);
    return state;
  }

  /** Replaces guard observations without advancing Navigation. */
  public function updatePerception(perception:PerceptionSnapshot):MotionGuardState {
    if (perception == null) throw "MotionGuard requires a perception snapshot";
    observations = perception;
    evaluate(navigation.base.currentCommand());
    return state;
  }

  /** Removes this guard's command filter. */
  public function detach():Void {
    if (!attached) return;
    attached = false;
    navigation.setCommandFilter(null);
    observations = null;
    state = Clear;
  }

  /** What the guard judges: the costmap's dynamic layer, which remembers, when it has one; else the latest observation. */
  function obstacleSet(latest:PerceptionSnapshot):Array<Obstacle> return costmap == null
    ? latest.obstacles() : costmap.dynamicLayer();

  function filterCommand(desired:Twist2):Twist2 return evaluate(desired);

  function evaluate(desired:Twist2):Twist2 {
    if (!attached) return desired;
    var currentObservations = observations;
    if (currentObservations == null) return block("Perception observation is unavailable");
    var estimate:Null<LocalizationState> = navigation.localization.state();
    if (estimate == null
      || estimate.quality == LocalizationQuality.Invalid) return block("Localization is unavailable or invalid");
    var localization:LocalizationState = cast estimate;

    var current = navigation.base.currentCommand();
    var direction = desired.linear < -1e-9 || (Math.abs(desired.linear) <= 1e-9 && current.linear < -1e-9) ? -1.0 : 1.0;
    var speed = Math.max(Math.abs(desired.linear), Math.abs(current.linear));
    var envelope = new StoppingEnvelope(speed, reactionTimeSeconds, decelerationMetersPerSecondSquared);
    var frontExtent = 0.0;
    var rearExtent = 0.0;
    var lateralExtent = 0.0;
    for (point in points) {
      var longitudinal = point.x * direction;
      frontExtent = Math.max(frontExtent, longitudinal);
      rearExtent = Math.max(rearExtent, -longitudinal);
      lateralExtent = Math.max(lateralExtent, Math.abs(point.y));
    }

    // A base that is not translating only turns: it sweeps its footprint's circumscribed circle, whichever
    // way the obstacle lies, and can turn away from one ahead of it while keeping clear of it.
    var turning = Math.abs(desired.linear) <= 1e-9
      && Math.abs(current.linear) <= 1e-9 && Math.abs(desired.lateral) <= 1e-9;
    var nearest:Null<Obstacle> = null;
    var nearestClearance = 1.0e300;
    var nearestSweep = 1.0e300;
    for (obstacle in obstacleSet(currentObservations)) {
      var radius = obstacle.radiusMeters;
      // A capsule is judged as the disks that cover it, each as a lone disk would be.
      for (at in obstacle.disks(radius)) {
        var localPose:Pose2;
        if (obstacle.detection.frameId == localization.bodyFrame) {
          localPose = at;
        } else if (obstacle.detection.frameId == localization.referenceFrame) {
          localPose = at.relativeTo(localization.pose);
        } else {
          return block('Obstacle ${obstacle.detection.id} has unresolved frame ${obstacle.detection.frameId}');
        }

        var sweepClearance = Math.sqrt(localPose.x
          * localPose.x + localPose.y * localPose.y) - radius - footprint.radius;
        if (sweepClearance < nearestSweep) nearestSweep = sweepClearance;
        if (turning) {
          if (sweepClearance < nearestClearance) {
            nearest = obstacle;
            nearestClearance = sweepClearance;
          }
          continue;
        }
        var along = localPose.x * direction;
        if (Math.abs(localPose.y) > lateralExtent + radius + marginMeters) continue;
        if (along + radius < -rearExtent - marginMeters) continue;
        var clearance = along - frontExtent - radius;
        if (clearance < nearestClearance) {
          nearest = obstacle;
          nearestClearance = clearance;
        }
      }
    }

    if (nearest == null) {
      state = Clear;
      return desired;
    }
    if (turning) {
      if (nearestClearance
        <= marginMeters) return block('Obstacle ${nearest.detection.id} is inside the turning margin');
      state = Clear;
      return desired;
    }
    if (nearestClearance <= marginMeters) {
      // Held short of the obstacle, the base may still pivot away from it as the route asks, when its
      // footprint's turning circle keeps clear of everything.
      if (Math.abs(desired.angular) > 1e-9 && nearestSweep > marginMeters) {
        state = Blocked('Obstacle ${nearest.detection.id} is inside the stopping margin; turning');
        return new Twist2(0.0, desired.angular, 0.0);
      }
      return block('Obstacle ${nearest.detection.id} is inside the stopping margin');
    }

    var slowdownRange = envelope.distanceMeters + slowdownDistanceMeters;
    if (nearestClearance >= marginMeters + slowdownRange) {
      state = Clear;
      return desired;
    }
    var scale = (nearestClearance - marginMeters) / slowdownRange;
    scale = Math.max(0.0, Math.min(1.0, scale));
    state = Approaching(nearest.detection.id, nearestClearance, scale);
    return new Twist2(desired.linear * scale, desired.angular * scale, desired.lateral * scale);
  }

  function block(reason:String):Twist2 {
    state = Blocked(reason);
    return Twist2.zero();
  }
}
